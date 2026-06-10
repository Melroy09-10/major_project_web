"""
CaseManager — groups weapon detections into cases.

A case opens on the first confirmed weapon detection and stays open until
no weapon is seen for CASE_TIMEOUT_SECONDS (1 minute).  Each case gets a
sequential ID (CASE-001, CASE-002, …) and stores up to MAX_EVIDENCE_PER_CASE
images ranked by detector confidence.
"""

import os
import threading
from datetime import datetime

import firebase_admin
from firebase_admin import credentials, firestore

from config import (
    FIREBASE_CREDENTIALS, COLLECTION_CASES,
    CASE_TIMEOUT_SECONDS, MAX_EVIDENCE_PER_CASE,
)

_THREAT_ORDER = {'Low': 1, 'Medium': 2, 'High': 3, 'Critical': 4}


def _max_threat(t1, t2):
    o1 = _THREAT_ORDER.get(t1 or '', 0)
    o2 = _THREAT_ORDER.get(t2 or '', 0)
    return t1 if o1 >= o2 else t2


class CaseManager:
    """
    Groups weapon detections into cases and persists them to Firestore.

    Call process() every frame from the detection loop.
    Returns (case_id, is_new_case) when a weapon is present, else (None, False).
    """

    def __init__(self):
        self._lock      = threading.Lock()
        self._active    = None   # currently open case dict (in-memory)
        self._next_num  = 1      # next CASE-NNN number
        self._db        = None
        self._fs_ok     = False
        self._init_firebase()
        self._load_next_number()

    # ── Public API ────────────────────────────────────────────────────────────

    def process(self, threat_level, weapon_detections,
                camera_name, location,
                image_path, annotated_path, confidence,
                person_ids, video_path=''):
        """
        Call every frame.  Returns (case_id, is_new_case).

        Parameters
        ----------
        threat_level        : str | None   — 'Low'/'Medium'/'High'/'Critical'
        weapon_detections   : list         — confirmed detection dicts from detector
        camera_name         : str
        location            : str
        image_path          : str          — saved evidence image path (or '')
        annotated_path      : str          — saved annotated image path (or '')
        confidence          : float        — detector confidence for this frame
        person_ids          : list[int]    — raw numeric person IDs (not strings)
        video_path          : str          — expected video clip path (or '')
        """
        now = datetime.now()
        with self._lock:
            if threat_level is not None and weapon_detections:
                is_new = False
                if self._active is None:
                    self._active = self._create_case(
                        now, threat_level, weapon_detections,
                        camera_name, location,
                    )
                    is_new = True

                self._add_evidence(
                    self._active, image_path, annotated_path,
                    confidence, person_ids, now, video_path, threat_level,
                )
                self._active['_last_event'] = now

                if is_new:
                    self._write(self._active, full=True)
                elif image_path:
                    self._write(self._active, full=False)

                return self._active['caseId'], is_new

            else:
                if self._active is not None:
                    elapsed = (now - self._active['_last_event']).total_seconds()
                    if elapsed >= CASE_TIMEOUT_SECONDS:
                        self._close_case(now)
                return None, False

    def get_active_case_id(self):
        with self._lock:
            return self._active['caseId'] if self._active else None

    # ── Case lifecycle ────────────────────────────────────────────────────────

    def _create_case(self, now, threat_level, weapon_detections,
                     camera_name, location):
        num     = self._next_num
        self._next_num += 1
        weapon  = weapon_detections[0]['class'] if weapon_detections else 'Unknown'
        parts   = camera_name.split(' - ')
        floor   = parts[0] if parts else ''
        camera  = parts[1] if len(parts) > 1 else ''
        case_id = f'CASE-{num:03d}'
        print(f'[Case] Opened: {case_id}  ({weapon} detected at {camera_name})')
        return {
            'caseId':              case_id,
            'caseNumber':          num,
            'status':              'Open',
            'weaponType':          weapon,
            'threatLevel':         threat_level or 'High',
            'cameraName':          camera_name,
            'floor':               floor,
            'camera':              camera,
            'location':            location,
            'openedAt':            now.isoformat(),
            'lastEventAt':         now.isoformat(),
            'closedAt':            None,
            'timestampMillis':     int(now.timestamp() * 1000),
            'personIds':           [],
            'imagePaths':          [],
            'annotatedImagePaths': [],
            'videoPath':           '',
            'imageCount':          0,
            'alertCount':          0,
            # Internal — not written to Firestore
            '_last_event':         now,
            '_scored':             [],  # (confidence, img_path, ann_path)
        }

    def _add_evidence(self, case, image_path, annotated_path,
                      confidence, person_ids, now, video_path, threat_level):
        case['threatLevel']  = _max_threat(case['threatLevel'], threat_level)
        case['lastEventAt']  = now.isoformat()

        # Accumulate unique person IDs
        for pid in person_ids:
            if pid is not None:
                pid_str = f'P-{pid}'
                if pid_str not in case['personIds']:
                    case['personIds'].append(pid_str)

        # Track best N images by confidence
        if image_path:
            case['alertCount'] += 1
            case['_scored'].append((confidence, image_path, annotated_path))
            case['_scored'].sort(key=lambda x: x[0], reverse=True)
            best = case['_scored'][:MAX_EVIDENCE_PER_CASE]
            case['imagePaths']          = [x[1] for x in best]
            case['annotatedImagePaths'] = [x[2] for x in best]
            case['imageCount']          = len(best)

        # First video path wins
        if video_path and not case['videoPath']:
            case['videoPath'] = video_path

    def _close_case(self, now):
        case             = self._active
        case['status']   = 'Closed'
        case['closedAt'] = now.isoformat()
        self._write(case, full=False)
        print(f"[Case] Closed: {case['caseId']}  "
              f"({case['imageCount']} images, {case['alertCount']} events, "
              f"{len(case['personIds'])} persons)")
        self._active = None

    # ── Firestore ─────────────────────────────────────────────────────────────

    def _write(self, case, full=False):
        if not self._fs_ok:
            return
        doc = {k: v for k, v in case.items() if not k.startswith('_')}
        threading.Thread(
            target=self._do_write,
            args=(case['caseId'], doc, full),
            daemon=True,
        ).start()

    def _do_write(self, case_id, doc, full):
        try:
            ref = self._db.collection(COLLECTION_CASES).document(case_id)
            if full:
                ref.set(doc)
            else:
                ref.update(doc)
        except Exception as e:
            print(f'[Case] Firestore write failed: {e}')

    def _load_next_number(self):
        if not self._fs_ok:
            return
        try:
            docs  = list(self._db.collection(COLLECTION_CASES).stream())
            max_n = 0
            for doc in docs:
                n = doc.to_dict().get('caseNumber', 0)
                if isinstance(n, int) and n > max_n:
                    max_n = n
            self._next_num = max_n + 1
            print(f'[Case] Resuming from case #{self._next_num}')
        except Exception as e:
            print(f'[Case] Could not load case numbers (starting at 1): {e}')

    def _init_firebase(self):
        if not os.path.exists(FIREBASE_CREDENTIALS):
            print('[Case] No serviceAccountKey.json — case data is in-memory only.')
            return
        try:
            if not firebase_admin._apps:
                cred = credentials.Certificate(FIREBASE_CREDENTIALS)
                firebase_admin.initialize_app(cred)
            self._db    = firestore.client()
            self._fs_ok = True
        except Exception as e:
            print(f'[Case] Firebase init failed: {e}')
