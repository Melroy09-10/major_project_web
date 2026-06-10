import os
import socket
import threading
from datetime import datetime

import firebase_admin
from firebase_admin import credentials, firestore, messaging

from config import FIREBASE_CREDENTIALS, COLLECTION_ALERTS, COLLECTION_EVIDENCE, SYSTEM_DOC


class AlertManager:
    """
    Manages alert state, writes to Firestore, and pushes FCM notifications
    to all active security guards when a new threat level is detected.
    Alert fires ONLY when threat level changes (not on every frame).
    """

    def __init__(self):
        self._last_level         = None
        self._alerted_person_ids = set()   # person IDs that already triggered an alert
        self._first_seen_map     = {}      # person_id -> ISO timestamp of first detection
        self._unknown_evidence_id = None   # doc ID reused for untracked person evidence
        self._db                 = None
        self._fs_ok              = False
        self._init_firebase()

    # ── Firebase setup ────────────────────────────────────────────────────────

    @staticmethod
    def _local_ip() -> str:
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect(('8.8.8.8', 80))
            ip = s.getsockname()[0]
            s.close()
            return ip
        except Exception:
            return '127.0.0.1'

    def _init_firebase(self):
        if not os.path.exists(FIREBASE_CREDENTIALS):
            print(f"[Alert] serviceAccountKey.json not found at:")
            print(f"        {FIREBASE_CREDENTIALS}")
            print("[Alert] Alerts will be logged to console only.\n")
            return

        try:
            if not firebase_admin._apps:
                cred = credentials.Certificate(FIREBASE_CREDENTIALS)
                firebase_admin.initialize_app(cred)
            self._db    = firestore.client()
            self._fs_ok = True
            print("[Alert] Firebase connected.")
        except Exception as e:
            print(f"[Alert] Firebase init failed: {e}")

    # ── Public API ────────────────────────────────────────────────────────────

    def process(self, threat_level, weapon_detections, camera_name,
                location, image_path, annotated_path,
                armed_person_id=None, case_id=None):
        """
        Call every frame with the current threat level and confirmed detections.
        Returns alert dict if a new alert was fired, else None.

        Alert fires ONLY when:
          • A NEW armed person ID is first detected (never alerted before), OR
          • Threat level escalates for a known person, OR
          • No person ID is available (fallback) and the threat level changed.
        """
        if threat_level is None:
            return None

        now = datetime.now()

        if armed_person_id is not None:
            is_new        = armed_person_id not in self._alerted_person_ids
            level_escalated = (threat_level != self._last_level and
                               self._last_level is not None and not is_new)
            should_fire   = is_new or level_escalated
        else:
            should_fire   = (threat_level != self._last_level)

        if not should_fire:
            if threat_level != self._last_level:
                self._last_level = threat_level
                self._update_system_threat(threat_level)
            # Still update evidence with the new image even though no new alert fires
            if image_path:
                pid_str = f'P-{armed_person_id}' if armed_person_id is not None else None
                parts   = camera_name.split(' - ')
                floor   = parts[0] if len(parts) >= 1 else ''
                wc      = weapon_detections[0]['class']      if weapon_detections else 'Unknown'
                cf      = weapon_detections[0]['confidence'] if weapon_detections else 0.0
                self._update_evidence_record(
                    pid_str, wc, cf,
                    threat_level, camera_name, floor, location,
                    image_path, annotated_path,
                )
            return None

        # Record first-seen time for this person
        if armed_person_id is not None:
            if armed_person_id not in self._first_seen_map:
                self._first_seen_map[armed_person_id] = now.isoformat()
            self._alerted_person_ids.add(armed_person_id)

        self._last_level = threat_level

        first_seen   = (self._first_seen_map.get(armed_person_id, now.isoformat())
                        if armed_person_id is not None else now.isoformat())
        weapon_class = weapon_detections[0]['class']      if weapon_detections else 'Unknown'
        confidence   = weapon_detections[0]['confidence'] if weapon_detections else 0.0

        alert = self._build_alert(
            threat_level, weapon_class, confidence,
            camera_name, location, image_path, annotated_path,
            armed_person_id, first_seen, case_id,
        )

        self._write_to_firestore(alert, threat_level)
        self._send_fcm(alert)
        self._print_alert(alert)

        # Update grouped evidence record for this person
        if image_path:
            pid_str = f'P-{armed_person_id}' if armed_person_id is not None else None
            parts   = camera_name.split(' - ')
            floor   = parts[0] if len(parts) >= 1 else ''
            self._update_evidence_record(
                pid_str, weapon_class, confidence,
                threat_level, camera_name, floor, location,
                image_path, annotated_path,
            )

        return alert

    def get_unique_armed_count(self):
        """Number of distinct armed persons detected this session."""
        return len(self._alerted_person_ids)

    def get_first_seen(self, person_id):
        """ISO timestamp when person_id was first seen armed, or None."""
        return self._first_seen_map.get(person_id)

    def clear_threat(self):
        """Reset after sustained no-weapon period. Updates Firestore to Low."""
        if self._last_level is None and not self._alerted_person_ids:
            return
        self._last_level          = None
        self._alerted_person_ids  = set()
        self._first_seen_map      = {}
        self._unknown_evidence_id = None
        self._update_system_threat('Low')

    # ── Alert document ────────────────────────────────────────────────────────

    def _build_alert(self, threat_level, weapon_class, confidence,
                     camera_name, location, image_path, annotated_path,
                     person_id=None, first_seen=None, case_id=None):
        now    = datetime.now()
        parts  = camera_name.split(' - ')
        floor  = parts[0] if len(parts) >= 1 else ''
        camera = parts[1] if len(parts) >= 2 else ''

        ip = self._local_ip()
        ann_file = os.path.basename(annotated_path.replace('\\', '/')) if annotated_path else ''
        img_file = os.path.basename(image_path.replace('\\', '/'))     if image_path     else ''
        annotated_url = f'http://{ip}:8765/evidence/annotated_images/{ann_file}' if ann_file else ''
        image_url     = f'http://{ip}:8765/evidence/images/{img_file}'            if img_file else ''

        return {
            'threatLevel':        threat_level,
            'weaponType':         weapon_class,
            'confidence':         round(float(confidence), 2),
            'cameraName':         camera_name,
            'floor':              floor,
            'camera':             camera,
            'location':           location,
            'timestamp':          now.isoformat(),
            'timestampMillis':    int(now.timestamp() * 1000),
            'imagePath':          image_path,
            'annotatedImagePath': annotated_path,
            'annotatedImageUrl':  annotated_url,
            'imageUrl':           image_url,
            'resolved':           False,
            'personId':           f'P-{person_id}' if person_id is not None else None,
            'firstSeen':          first_seen or now.isoformat(),
            'caseId':             case_id,
        }

    # ── Firestore write ───────────────────────────────────────────────────────

    def _write_to_firestore(self, alert, threat_level):
        if not self._fs_ok or self._db is None:
            return
        threading.Thread(
            target=self._do_firestore_write,
            args=(alert, threat_level),
            daemon=True,
        ).start()

    def _do_firestore_write(self, alert, threat_level):
        try:
            self._db.collection(COLLECTION_ALERTS).add(alert)
            self._update_system_threat(threat_level)
        except Exception as e:
            print(f"[Alert] Firestore write failed: {e}")

    # ── Evidence grouping (one Firestore doc per person) ─────────────────────

    def _update_evidence_record(self, person_id_str, weapon_class, confidence,
                                threat_level, camera_name, floor, location,
                                image_path, annotated_path):
        """Upsert one evidence document per person in the 'evidence' collection."""
        if not self._fs_ok or self._db is None:
            return
        # Determine stable document ID
        if person_id_str is not None:
            doc_id = person_id_str
        else:
            if self._unknown_evidence_id is None:
                self._unknown_evidence_id = (
                    f'unknown_{int(datetime.now().timestamp() * 1000)}'
                )
            doc_id = self._unknown_evidence_id

        threading.Thread(
            target=self._do_update_evidence,
            args=(doc_id, person_id_str, weapon_class, confidence,
                  threat_level, camera_name, floor, location,
                  image_path, annotated_path),
            daemon=True,
        ).start()

    def _do_update_evidence(self, doc_id, person_id_str, weapon_class, confidence,
                            threat_level, camera_name, floor, location,
                            image_path, annotated_path):
        try:
            now       = datetime.now()
            ts_millis = int(now.timestamp() * 1000)
            ref       = self._db.collection(COLLECTION_EVIDENCE).document(doc_id)
            doc       = ref.get()

            if doc.exists:
                data      = doc.to_dict()
                img_paths = list(data.get('imagePaths', []))
                ann_paths = list(data.get('annotatedImagePaths', []))
                if image_path and image_path not in img_paths:
                    img_paths.append(image_path)
                if annotated_path and annotated_path not in ann_paths:
                    ann_paths.append(annotated_path)
                ref.update({
                    'lastSeen':            now.isoformat(),
                    'timestampMillis':     ts_millis,
                    'imageCount':          len(img_paths),
                    'imagePaths':          img_paths,
                    'annotatedImagePaths': ann_paths,
                    'threatLevel':         threat_level,
                })
            else:
                ref.set({
                    'personId':            person_id_str,
                    'weaponType':          weapon_class,
                    'confidence':          round(float(confidence), 2),
                    'threatLevel':         threat_level,
                    'cameraName':          camera_name,
                    'floor':               floor,
                    'location':            location,
                    'firstSeen':           now.isoformat(),
                    'lastSeen':            now.isoformat(),
                    'timestampMillis':     ts_millis,
                    'imageCount':          1 if image_path else 0,
                    'imagePaths':          [image_path]      if image_path      else [],
                    'annotatedImagePaths': [annotated_path]  if annotated_path  else [],
                })
        except Exception as e:
            print(f'[Alert] Evidence record update failed: {e}')

    def _update_system_threat(self, level):
        if not self._fs_ok or self._db is None:
            return
        try:
            col, doc = SYSTEM_DOC
            self._db.collection(col).document(doc).set(
                {'threatLevel': level}, merge=True
            )
        except Exception as e:
            print(f"[Alert] System status update failed: {e}")

    # ── FCM push notifications ────────────────────────────────────────────────

    def _send_fcm(self, alert):
        """Send push notification to all active guard devices (background thread)."""
        if not self._fs_ok or self._db is None:
            return
        threading.Thread(
            target=self._do_fcm_send,
            args=(alert,),
            daemon=True,
        ).start()

    def _do_fcm_send(self, alert):
        try:
            # Collect FCM tokens from all active security guards
            guard_docs = (
                self._db.collection('users')
                .where('role', '==', 'security_guard')
                .stream()
            )
            tokens = []
            for doc in guard_docs:
                data  = doc.to_dict()
                token = data.get('fcmToken')
                if token and data.get('isActive', True):
                    tokens.append(token)

            if not tokens:
                return

            threat_level = alert['threatLevel']
            weapon_type  = alert['weaponType']
            camera_name  = alert['cameraName']
            location     = alert['location']
            confidence   = alert['confidence']

            msg = messaging.MulticastMessage(
                tokens=tokens,
                notification=messaging.Notification(
                    title=f'!! WEAPON DETECTED — {threat_level.upper()} THREAT',
                    body=(
                        f'{weapon_type} detected ({confidence:.0%}) at '
                        f'{camera_name} — {location}'
                    ),
                ),
                data={
                    'threatLevel':       threat_level,
                    'weaponType':        weapon_type,
                    'cameraName':        camera_name,
                    'floor':             alert.get('floor', ''),
                    'camera':            alert.get('camera', ''),
                    'location':          location,
                    'timestamp':         alert['timestamp'],
                    'confidence':        str(confidence),
                    'annotatedImageUrl': alert.get('annotatedImageUrl', ''),
                    'imageUrl':          alert.get('imageUrl', ''),
                },
                android=messaging.AndroidConfig(
                    priority='high',
                    notification=messaging.AndroidNotification(
                        channel_id='weapon_alerts',
                        priority='high',
                        sound='default',
                    ),
                ),
                apns=messaging.APNSConfig(
                    payload=messaging.APNSPayload(
                        aps=messaging.Aps(sound='default'),
                    ),
                ),
            )

            response = messaging.send_each_for_multicast(msg)
            print(f"[Alert] FCM sent to {response.success_count}/{len(tokens)} guard(s)")

            if response.failure_count > 0:
                print(f"[Alert] FCM failures: {response.failure_count}")

        except Exception as e:
            print(f"[Alert] FCM send failed: {e}")

    # ── Console log ───────────────────────────────────────────────────────────

    def _print_alert(self, alert):
        conf_pct = f"{alert['confidence']:.0%}"
        print(f"\n{'='*55}")
        print(f"  ALERT  |  {alert['threatLevel'].upper()}")
        print(f"  Weapon : {alert['weaponType']}  ({conf_pct} confidence)")
        print(f"  Camera : {alert['cameraName']}  ({alert['location']})")
        print(f"  Time   : {alert['timestamp']}")
        print(f"{'='*55}\n")
