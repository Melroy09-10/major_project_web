"""
Weapon Detection System — Entry Point
Run: python main.py   |   Press Ctrl+C to stop
"""

import sys
import time
import threading
import cv2
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from http.server import BaseHTTPRequestHandler, HTTPServer

from config import (
    WEBCAM_INDEX, FRAME_WIDTH, FRAME_HEIGHT,
    CAMERAS, NO_WEAPON_CLEAR_FRAMES, WEAPON_CONFIRM_FRAMES,
)
from detector          import WeaponDetector
from pose_estimator    import PoseEstimator
from threat_classifier import ThreatClassifier
from renderer          import Renderer
from evidence_saver    import EvidenceSaver
from alert_manager     import AlertManager


# ── MJPEG-style single-frame HTTP server ──────────────────────────────────────
# Flutter polls GET http://127.0.0.1:8765/ and receives the latest JPEG frame.

_frame_lock  = threading.Lock()
_latest_jpeg = None          # bytes — updated every frame by main loop


def _update_frame(frame):
    """Encode the annotated frame as JPEG and store it for the HTTP server."""
    global _latest_jpeg
    ok, buf = cv2.imencode('.jpg', frame, [cv2.IMWRITE_JPEG_QUALITY, 80])
    if ok:
        with _frame_lock:
            _latest_jpeg = buf.tobytes()


class _FrameHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        with _frame_lock:
            jpeg = _latest_jpeg
        if jpeg is None:
            self.send_response(503)
            self.end_headers()
            return
        self.send_response(200)
        self.send_header('Content-Type',  'image/jpeg')
        self.send_header('Content-Length', str(len(jpeg)))
        self.send_header('Cache-Control', 'no-cache, no-store')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.end_headers()
        self.wfile.write(jpeg)

    def log_message(self, *_):
        pass   # suppress per-request console noise


def _start_frame_server(port=8765):
    server = HTTPServer(('0.0.0.0', port), _FrameHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(f"[Stream] Frame server running at http://127.0.0.1:{port}/  (also accessible on local network)")
    return server


# ── Camera selector ───────────────────────────────────────────────────────────

def select_camera():
    print("\n" + "="*55)
    print("   WEAPON DETECTION SYSTEM")
    print("="*55)
    print("   Select simulated camera location:\n")
    for i, (cam, loc) in enumerate(CAMERAS, 1):
        print(f"   {i:2}.  {cam:<30}  {loc}")
    print()
    while True:
        try:
            choice = int(input("   Enter number: "))
            if 1 <= choice <= len(CAMERAS):
                return CAMERAS[choice - 1]
        except (ValueError, KeyboardInterrupt):
            pass
        print("   Invalid choice — try again.")


# ── Main loop ─────────────────────────────────────────────────────────────────

def main():
    camera_name, location = select_camera()
    print(f"\n[Starting]  {camera_name}  |  {location}\n")

    # Start HTTP frame server (Flutter reads from here)
    _start_frame_server()

    # Initialise modules
    detector   = WeaponDetector()
    pose       = PoseEstimator()
    classifier = ThreatClassifier()
    renderer   = Renderer()
    evidence   = EvidenceSaver()
    alerts     = AlertManager()
    _executor  = ThreadPoolExecutor(max_workers=2)

    # Open webcam
    cap = cv2.VideoCapture(WEBCAM_INDEX)
    cap.set(cv2.CAP_PROP_FRAME_WIDTH,  FRAME_WIDTH)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, FRAME_HEIGHT)
    cap.set(cv2.CAP_PROP_FPS,          30)

    if not cap.isOpened():
        print("[ERROR] Cannot open webcam. Check WEBCAM_INDEX in config.py")
        sys.exit(1)

    print("Press Ctrl+C to stop.\n")

    # State
    fps_count          = 0
    fps_val            = 0.0
    fps_timer          = time.time()
    no_wpn_cnt         = 0
    weapon_confirm_cnt = 0
    last_ts            = None

    try:
        while True:
            ret, frame = cap.read()
            if not ret:
                print("[ERROR] Failed to read frame.")
                break

            raw_frame = frame.copy()
            h, w = frame.shape[:2]

            # ── Run detection (weapon + pose in parallel) ─────────────────────
            fut_weapon = _executor.submit(detector.detect, frame)
            fut_pose   = _executor.submit(pose.estimate, frame)
            weapon_detections = fut_weapon.result()
            persons           = fut_pose.result()

            # ── Confirmation filter (3 consecutive frames) ────────────────────
            if weapon_detections:
                weapon_confirm_cnt += 1
            else:
                weapon_confirm_cnt = 0

            confirmed_detections = (
                weapon_detections if weapon_confirm_cnt >= WEAPON_CONFIRM_FRAMES else []
            )

            threat_level, threat_person_idx = classifier.classify(
                confirmed_detections, persons, w, h
            )

            # ── Track no-weapon frames ────────────────────────────────────────
            if not confirmed_detections:
                no_wpn_cnt += 1
                if no_wpn_cnt >= NO_WEAPON_CLEAR_FRAMES:
                    alerts.clear_threat()
            else:
                no_wpn_cnt = 0

            # ── Draw annotations ──────────────────────────────────────────────
            frame = renderer.draw_skeletons(frame, persons, threat_person_idx)

            for det in confirmed_detections:
                frame = renderer.draw_weapon_box(
                    frame, det['bbox'], det['class'], det['confidence']
                )

            if threat_person_idx is not None and threat_person_idx < len(persons):
                frame = renderer.draw_person_box(frame, persons[threat_person_idx])

            top_weapon = confirmed_detections[0] if confirmed_detections else None
            frame = renderer.draw_threat_overlay(
                frame, threat_level,
                weapon_class = top_weapon['class']      if top_weapon else None,
                confidence   = top_weapon['confidence'] if top_weapon else None,
                timestamp    = datetime.now().strftime('%H:%M:%S   %Y-%m-%d'),
            )
            frame = renderer.draw_camera_info(frame, camera_name, location)
            frame = renderer.draw_fps(frame, fps_val)

            # ── Push annotated frame to HTTP server ───────────────────────────
            _update_frame(frame)

            # ── Alert + evidence ──────────────────────────────────────────────
            ts = datetime.now().strftime('%Y%m%d_%H%M%S')
            need_save = threat_level is not None and (
                last_ts is None or ts != last_ts
            )
            img_path, ann_path = '', ''
            if need_save and confirmed_detections:
                img_path, ann_path = evidence.save_evidence(raw_frame, frame, ts)
                last_ts = ts

            alerts.process(
                threat_level, confirmed_detections,
                camera_name, location, img_path, ann_path,
            )

            evidence.buffer_frame(raw_frame, frame)

            # ── FPS counter ───────────────────────────────────────────────────
            fps_count += 1
            elapsed = time.time() - fps_timer
            if elapsed >= 1.0:
                fps_val   = fps_count / elapsed
                fps_count = 0
                fps_timer = time.time()

    except KeyboardInterrupt:
        pass

    cap.release()
    print("\n[System stopped]")


if __name__ == '__main__':
    main()
