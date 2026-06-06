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
from threat_classifier import ThreatClassifier
from config            import NO_WEAPON_CLEAR_FRAMES, WEAPON_CONFIRM_FRAMES
from detector          import WeaponDetector
from pose_estimator    import PoseEstimator
from renderer          import Renderer


# ── Shared state ──────────────────────────────────────────────────────────────

_frame_lock  = threading.Lock()
_latest_jpeg = None          # bytes

_status_lock = threading.Lock()
_status: dict = {
    'state':         'idle',
    'progress':      0,
    'current_frame': 0,
    'total_frames':  0,
    'detections':    0,
    'filename':      '',
    'message':       'Upload a video to begin analysis',
}

_processing      = False
_proc_guard_lock = threading.Lock()

# Module-level model singletons (initialised once)
_detector   = None
_pose       = None
_classifier = None
_renderer   = None
_alerts     = None


# ── Helpers ───────────────────────────────────────────────────────────────────

def _init_models():
    global _detector, _pose, _classifier, _renderer, _alerts
    print('[VideoDetector] Loading models…')
    _detector   = WeaponDetector()
    _pose       = PoseEstimator()
    _classifier = ThreatClassifier()
    _renderer   = Renderer()
    _alerts     = AlertManager()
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
        detection_events   = 0
        frame_idx          = 0

        while True:
            ret, frame = cap.read()
            if not ret:
                break

            frame_idx += 1
            h, w = frame.shape[:2]

            # ── Detection pipeline (same as live camera) ──────────────────────
            weapon_dets = _detector.detect(frame)
            persons     = _pose.estimate(frame)

            weapon_confirm_cnt = weapon_confirm_cnt + 1 if weapon_dets else 0
            confirmed = weapon_dets if weapon_confirm_cnt >= WEAPON_CONFIRM_FRAMES else []

            threat_level, threat_idx = _classifier.classify(confirmed, persons, w, h)

            if confirmed:
                no_wpn_cnt       = 0
                detection_events += 1
            else:
                no_wpn_cnt += 1
                if no_wpn_cnt >= NO_WEAPON_CLEAR_FRAMES:
                    _alerts.clear_threat()

            # ── Draw annotations ──────────────────────────────────────────────
            frame = _renderer.draw_skeletons(frame, persons, threat_idx)
            for det in confirmed:
                frame = _renderer.draw_weapon_box(
                    frame, det['bbox'], det['class'], det['confidence'])
            if threat_idx is not None and threat_idx < len(persons):
                frame = _renderer.draw_person_box(frame, persons[threat_idx])

            top = confirmed[0] if confirmed else None
            frame = _renderer.draw_threat_overlay(
                frame, threat_level,
                weapon_class=top['class']      if top else None,
                confidence  =top['confidence'] if top else None,
                timestamp   =datetime.now().strftime('%H:%M:%S   %Y-%m-%d'),
            )
            frame = _renderer.draw_camera_info(frame, cam_name, location)

            _push_frame(frame)

            # ── Fire alerts / Firestore ───────────────────────────────────────
            _alerts.process(threat_level, confirmed, cam_name, location, floor, '')

            # ── Progress ──────────────────────────────────────────────────────
            progress = int(frame_idx / max(total, 1) * 100) if total else 0
            _set_status(
                current_frame=frame_idx,
                progress=min(progress, 99),
                detections=detection_events,
                message=f'Frame {frame_idx} / {total}',
            )

            time.sleep(frame_delay)

        cap.release()
        _set_status(
            state='done',
            progress=100,
            current_frame=frame_idx,
            message=(
                f'Done — {detection_events} weapon detection event(s) '
                f'across {frame_idx} frames'
            ),
        )
        print(f'[VideoDetector] Finished: {detection_events} events in {frame_idx} frames')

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
