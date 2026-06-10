"""
Video Detection Service
Run:  python video_detector.py  (from the detection_service/ folder)

Endpoints
---------
POST /upload   — raw video bytes (Content-Type: application/octet-stream,
                 X-Filename header carries the original file name)
GET  /         — latest annotated JPEG frame (same protocol as main.py)
GET  /status   — JSON processing status
"""

import json
import os
import tempfile
import threading
import time
from datetime import datetime
from http.server import BaseHTTPRequestHandler, HTTPServer

import cv2

from alert_manager     import AlertManager
from case_manager      import CaseManager
from evidence_saver    import EvidenceSaver
from threat_classifier import ThreatClassifier
from config            import NO_WEAPON_CLEAR_FRAMES, WEAPON_CONFIRM_FRAMES
from detector          import WeaponDetector, _nms as _det_nms, dedup_by_track_id
from pose_estimator    import PoseEstimator
from renderer          import Renderer

# Run AI detection on every Nth frame; reuse cached results in between.
DETECT_EVERY = 5


# ── Shared state ──────────────────────────────────────────────────────────────

_frame_lock  = threading.Lock()
_latest_jpeg = None          # bytes

_status_lock = threading.Lock()
_status: dict = {
    'state':          'idle',
    'progress':       0,
    'current_frame':  0,
    'total_frames':   0,
    'detections':     0,        # unique armed persons count (not frame count)
    'filename':       '',
    'message':        'Upload a video to begin analysis',
    # Populated whenever a confirmed armed person is detected.
    # Flutter polls this every 400 ms so the panel updates in real time
    # without waiting for a Firestore write.
    'last_detection': None,     # {personId, weaponType, threatLevel, firstSeen}
}

_processing      = False
_proc_guard_lock = threading.Lock()

# Module-level model singletons (initialised once)
_detector   = None
_pose       = None
_classifier = None
_renderer   = None
_evidence   = None
_alerts     = None
_cases      = None


# ── Helpers ───────────────────────────────────────────────────────────────────

def _init_models():
    global _detector, _pose, _classifier, _renderer, _evidence, _alerts, _cases
    print('[VideoDetector] Loading models…')
    _detector   = WeaponDetector()
    _pose       = PoseEstimator()
    _classifier = ThreatClassifier()
    _renderer   = Renderer()
    _evidence   = EvidenceSaver()
    _alerts     = AlertManager()
    _cases      = CaseManager()
    print('[VideoDetector] Models ready.')


def _set_status(**kwargs):
    with _status_lock:
        _status.update(kwargs)


def _push_frame(frame):
    global _latest_jpeg
    ok, buf = cv2.imencode('.jpg', frame, [cv2.IMWRITE_JPEG_QUALITY, 80])
    if ok:
        with _frame_lock:
            _latest_jpeg = buf.tobytes()


# ── Video processing thread ───────────────────────────────────────────────────

def _process_video(video_path: str, filename: str,
                   cam_name: str = 'Video Analysis',
                   location: str = 'Uploaded File',
                   floor: str    = ''):

    try:
        cap = cv2.VideoCapture(video_path)
        if not cap.isOpened():
            _set_status(state='error',
                        message='Cannot open video file — unsupported format?')
            return

        total    = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
        fps_src  = cap.get(cv2.CAP_PROP_FPS) or 25.0
        frame_delay = max(0.0, 1.0 / fps_src - 0.015)   # pace output to video speed

        _set_status(
            state='processing',
            total_frames=max(total, 0),
            current_frame=0,
            detections=0,
            filename=filename,
            progress=0,
            message=f'Analysing {filename}…',
        )

        no_wpn_cnt         = 0
        weapon_confirm_cnt = 0
        frame_idx          = 0
        unique_armed_ids   = set()    # unique person IDs seen armed
        first_seen_map     = {}       # person_id -> ISO timestamp

        # Cached AI results — reused on skipped frames
        cached_weapon_dets  = []
        cached_persons      = []
        cached_confirmed    = []
        cached_threat_level = None
        cached_threat_idx   = None

        while True:
            ret, frame = cap.read()
            if not ret:
                break

            frame_idx += 1
            raw_frame = frame.copy()   # save before annotation
            h, w = frame.shape[:2]

            # ── AI runs only every DETECT_EVERY frames ────────────────────────
            if frame_idx % DETECT_EVERY == 1:
                # Use track() so each weapon and person gets a stable unique ID
                weapon_dets = _detector.track(frame)
                persons     = _pose.track(frame)

                # Arm-region pass inherits track IDs → NMS keeps one box per weapon
                arm_dets = _detector.detect_arm_regions(
                    frame, persons, tracked_dets=weapon_dets)
                if arm_dets:
                    weapon_dets = _det_nms(weapon_dets + arm_dets)

                # One box per unique weapon ID
                weapon_dets = dedup_by_track_id(weapon_dets)

                weapon_confirm_cnt = weapon_confirm_cnt + 1 if weapon_dets else 0
                confirmed = weapon_dets if weapon_confirm_cnt >= WEAPON_CONFIRM_FRAMES else []

                threat_level, threat_idx = _classifier.classify(confirmed, persons, w, h)

                # Update cache
                cached_weapon_dets  = weapon_dets
                cached_persons      = persons
                cached_confirmed    = confirmed
                cached_threat_level = threat_level
                cached_threat_idx   = threat_idx
            else:
                # ── Skipped frame — reuse last AI results ─────────────────────
                persons      = cached_persons
                confirmed    = cached_confirmed
                threat_level = cached_threat_level
                threat_idx   = cached_threat_idx

            # Resolve which person is armed (using pose tracker ID)
            armed_person_id = None
            if threat_idx is not None and threat_idx < len(persons):
                armed_person_id = persons[threat_idx].get('person_id')

            # No-weapon timeout counts every real frame
            if confirmed:
                no_wpn_cnt = 0
                # Track unique armed person IDs (only on AI frames to avoid stale data)
                if frame_idx % DETECT_EVERY == 1 and threat_level is not None:
                    if armed_person_id is not None:
                        if armed_person_id not in first_seen_map:
                            first_seen_map[armed_person_id] = datetime.now().isoformat()
                        unique_armed_ids.add(armed_person_id)
                    else:
                        unique_armed_ids.add('unknown')
            else:
                no_wpn_cnt += 1
                if no_wpn_cnt >= NO_WEAPON_CLEAR_FRAMES:
                    _alerts.clear_threat()

            # ── Draw annotations ──────────────────────────────────────────────
            frame = _renderer.draw_skeletons(frame, persons, threat_idx)
            for det in confirmed:
                frame = _renderer.draw_weapon_box(
                    frame, det['bbox'], det['class'], det['confidence'],
                    track_id=det.get('track_id'),
                )
            if threat_idx is not None and threat_idx < len(persons):
                threat_person = persons[threat_idx]
                frame = _renderer.draw_person_box(
                    frame, threat_person, person_id=armed_person_id)
                if confirmed:
                    frame = _renderer.draw_weapon_connection(
                        frame, confirmed[0]['bbox'], threat_person
                    )

            top = confirmed[0] if confirmed else None
            frame = _renderer.draw_threat_overlay(
                frame, threat_level,
                weapon_class=top['class']      if top else None,
                confidence  =top['confidence'] if top else None,
                timestamp   =datetime.now().strftime('%H:%M:%S   %Y-%m-%d'),
            )
            frame = _renderer.draw_camera_info(frame, cam_name, location)

            # ── Buffer every frame; save evidence image on AI frames with a weapon ──
            _evidence.buffer_frame(raw_frame, frame)
            img_path = ann_path = video_path = ''
            if confirmed and threat_level is not None and frame_idx % DETECT_EVERY == 1:
                ts_str = datetime.now().strftime('%Y%m%d_%H%M%S_%f')
                img_path, ann_path, video_path = _evidence.save_evidence(
                    raw_frame, frame, ts_str)

            _push_frame(frame)

            # ── Case grouping ─────────────────────────────────────────────────
            confidence = confirmed[0]['confidence'] if confirmed else 0.0
            person_ids = ([armed_person_id] if armed_person_id is not None else [])
            case_id, _ = _cases.process(
                threat_level, confirmed, cam_name, location,
                img_path, ann_path, confidence, person_ids, video_path,
            )

            # ── Fire alerts / Firestore ───────────────────────────────────────
            _alerts.process(threat_level, confirmed, cam_name, location,
                            img_path, ann_path,
                            armed_person_id=armed_person_id,
                            case_id=case_id)

            # ── Progress + last detection info ────────────────────────────────
            progress = int(frame_idx / max(total, 1) * 100) if total else 0
            status_update = dict(
                current_frame=frame_idx,
                progress=min(progress, 99),
                detections=len(unique_armed_ids),
                message=f'Frame {frame_idx} / {total}',
            )
            if confirmed and threat_level is not None:
                top = confirmed[0]
                pid_label = f'P-{armed_person_id}' if armed_person_id is not None else None
                first_seen = first_seen_map.get(armed_person_id) if armed_person_id else None
                status_update['last_detection'] = {
                    'personId':   pid_label,
                    'weaponType': top['class'],
                    'threatLevel': threat_level,
                    'firstSeen':  first_seen or datetime.now().isoformat(),
                }
            _set_status(**status_update)

            time.sleep(frame_delay)

        armed_count = len(unique_armed_ids)
        cap.release()
        _set_status(
            state='done',
            progress=100,
            current_frame=frame_idx,
            message=(
                f'Done — {armed_count} unique armed person(s) detected '
                f'across {frame_idx} frames'
            ),
        )
        print(f'[VideoDetector] Finished: {armed_count} unique armed persons in {frame_idx} frames')

    except Exception as exc:
        print(f'[VideoDetector] Error: {exc}')
        _set_status(state='error', message=str(exc))
    finally:
        _processing = False
        try:
            os.unlink(video_path)
        except OSError:
            pass


# ── HTTP handler ──────────────────────────────────────────────────────────────

class _Handler(BaseHTTPRequestHandler):

    # ── Routing ───────────────────────────────────────────────────────────────

    def do_OPTIONS(self):
        self.send_response(200)
        self._cors()
        self.end_headers()

    def do_GET(self):
        if self.path.startswith('/status'):
            self._get_status()
        else:
            self._get_frame()

    def do_POST(self):
        if self.path.startswith('/upload'):
            self._post_upload()
        else:
            self.send_response(404)
            self.end_headers()

    # ── CORS headers ──────────────────────────────────────────────────────────

    def _cors(self):
        self.send_header('Access-Control-Allow-Origin',  '*')
        self.send_header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        self.send_header('Access-Control-Allow-Headers',
                         'Content-Type, X-Filename, X-Camera-Name, X-Location, X-Floor')

    # ── GET /  →  latest JPEG frame ───────────────────────────────────────────

    def _get_frame(self):
        with _frame_lock:
            jpeg = _latest_jpeg
        if jpeg is None:
            self.send_response(503)
            self._cors()
            self.end_headers()
            return
        self.send_response(200)
        self.send_header('Content-Type',   'image/jpeg')
        self.send_header('Content-Length', str(len(jpeg)))
        self.send_header('Cache-Control',  'no-cache, no-store')
        self._cors()
        self.end_headers()
        self.wfile.write(jpeg)

    # ── GET /status  →  JSON ──────────────────────────────────────────────────

    def _get_status(self):
        with _status_lock:
            body = json.dumps(_status).encode()
        self.send_response(200)
        self.send_header('Content-Type',   'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control',  'no-cache')
        self._cors()
        self.end_headers()
        self.wfile.write(body)

    # ── POST /upload  →  receive raw video bytes ──────────────────────────────

    def _post_upload(self):
        global _processing

        with _proc_guard_lock:
            if _processing:
                self._json_response(409, {'error': 'already processing'})
                return
            _processing = True

        length    = int(self.headers.get('Content-Length', 0))
        filename  = self.headers.get('X-Filename',    'video.mp4')
        cam_name  = self.headers.get('X-Camera-Name', 'Video Analysis')
        location  = self.headers.get('X-Location',    'Uploaded File')
        floor     = self.headers.get('X-Floor',       '')
        data      = self.rfile.read(length)

        ext = os.path.splitext(filename)[1] or '.mp4'
        tmp = tempfile.NamedTemporaryFile(suffix=ext, delete=False)
        tmp.write(data)
        tmp.close()

        print(f'[VideoDetector] Received {filename!r}  ({len(data)//1024} KB)'
              f'  camera={cam_name!r}  location={location!r}  floor={floor!r}')

        threading.Thread(
            target=_process_video,
            args=(tmp.name, filename, cam_name, location, floor),
            daemon=True,
        ).start()

        self._json_response(200, {'status': 'started', 'filename': filename})

    # ── Helpers ───────────────────────────────────────────────────────────────

    def _json_response(self, code: int, payload: dict):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header('Content-Type',   'application/json')
        self.send_header('Content-Length', str(len(body)))
        self._cors()
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass   # suppress per-request console noise


# ── Entry point ───────────────────────────────────────────────────────────────

def main():
    _init_models()
    port   = 8766
    server = HTTPServer(('0.0.0.0', port), _Handler)
    print(f'\n[VideoDetector] Running on port {port}  (accessible from all network interfaces)')
    print(f'  Local:   http://127.0.0.1:{port}/')
    print(f'  Network: use your PC\'s local IP, e.g. http://192.168.x.x:{port}/')
    print('  POST  /upload   — send raw video bytes')
    print('  GET   /         — latest annotated JPEG frame')
    print('  GET   /status   — JSON processing status')
    print('\nPress Ctrl+C to stop.\n')
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print('\n[VideoDetector] Stopped.')


if __name__ == '__main__':
    main()
