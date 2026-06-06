import os
import threading
from datetime import datetime

import firebase_admin
from firebase_admin import credentials, firestore, messaging

from config import FIREBASE_CREDENTIALS, COLLECTION_ALERTS, SYSTEM_DOC


class AlertManager:
    """
    Manages alert state, writes to Firestore, and pushes FCM notifications
    to all active security guards when a new threat level is detected.
    Alert fires ONLY when threat level changes (not on every frame).
    """

    def __init__(self):
        self._last_level = None
        self._db         = None
        self._fs_ok      = False
        self._init_firebase()

    # ── Firebase setup ────────────────────────────────────────────────────────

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
                location, image_path, annotated_path):
        """
        Call every frame with the current threat level.
        Returns alert dict if a new alert was fired, else None.
        """
        if threat_level is None:
            return None

        if threat_level == self._last_level:
            return None                  # same level — no new alert

        self._last_level = threat_level

        weapon_class = weapon_detections[0]['class']      if weapon_detections else 'Unknown'
        confidence   = weapon_detections[0]['confidence'] if weapon_detections else 0.0

        alert = self._build_alert(
            threat_level, weapon_class, confidence,
            camera_name, location, image_path, annotated_path,
        )

        self._write_to_firestore(alert, threat_level)  # async
        self._send_fcm(alert)                          # async
        self._print_alert(alert)
        return alert

    def clear_threat(self):
        """Reset after sustained no-weapon period. Updates Firestore to Low."""
        if self._last_level is None:
            return
        self._last_level = None
        self._update_system_threat('Low')

    # ── Alert document ────────────────────────────────────────────────────────

    def _build_alert(self, threat_level, weapon_class, confidence,
                     camera_name, location, image_path, annotated_path):
        now    = datetime.now()
        parts  = camera_name.split(' - ')
        floor  = parts[0] if len(parts) >= 1 else ''
        camera = parts[1] if len(parts) >= 2 else ''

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
            'resolved':           False,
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
                    'threatLevel': threat_level,
                    'weaponType':  weapon_type,
                    'cameraName':  camera_name,
                    'floor':       alert.get('floor', ''),
                    'camera':      alert.get('camera', ''),
                    'location':    location,
                    'timestamp':   alert['timestamp'],
                    'confidence':  str(confidence),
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
