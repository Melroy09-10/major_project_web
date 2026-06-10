"""
Weapon Detection System — Entry Point
Run: python main.py   |   Press Ctrl+C to stop
"""

import os
import sys
import time
import json
import threading
import cv2
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from http.server import BaseHTTPRequestHandler, HTTPServer

import mimetypes

from config import (
    WEBCAM_INDEX, FRAME_WIDTH, FRAME_HEIGHT,
    CAMERAS, NO_WEAPON_CLEAR_FRAMES, WEAPON_CONFIRM_FRAMES,
    AUTO_CAMERA_INDEX, IMAGES_DIR, ANNOTATED_DIR, VIDEO_DIR,
    COLLECTION_LOCATIONS,
)
from detector          import WeaponDetector, _nms as _det_nms, dedup_by_track_id
from pose_estimator    import PoseEstimator
from threat_classifier import ThreatClassifier
from renderer          import Renderer
from evidence_saver    import EvidenceSaver
from alert_manager     import AlertManager
from case_manager      import CaseManager

DETECT_EVERY = 5

# ── Shared globals ─────────────────────────────────────────────────────────────

_frame_lock  = threading.Lock()
_latest_jpeg = None

_switch_lock    = threading.Lock()
_switch_request = None   # dict: {index, name, location, floor} | None

_status_lock   = threading.Lock()
_system_status = {
    'state': 'starting',
    'camera_name': '',
    'location': '',
    'floor': '',
    'fps': 0.0,
    'threat_level': None,
    'weapon_count': 0,
    'person_count': 0,
}

_cameras_lock = threading.Lock()
_cameras_list = []   # list of {index, floor, name, location, fullName}


# ── Frame helpers ─────────────────────────────────────────────────────────────

def _update_frame(frame):
    global _latest_jpeg
    ok, buf = cv2.imencode('.jpg', frame, [cv2.IMWRITE_JPEG_QUALITY, 80])
    if ok:
        with _frame_lock:
            _latest_jpeg = buf.tobytes()


# ── HTTP handler ──────────────────────────────────────────────────────────────

class _FrameHandler(BaseHTTPRequestHandler):

    def do_GET(self):
        if self.path.startswith('/evidence/'):
            self._serve_evidence()
        elif self.path == '/cameras':
            self._serve_cameras()
        elif self.path == '/status':
            self._serve_status()
        else:
            self._serve_frame()

    def do_POST(self):
        if self.path == '/switch_camera':
            self._handle_switch_camera()
        else:
            self._respond(404, b'Not Found')

    def do_OPTIONS(self):
        self.send_response(200)
        self._add_cors()
        self.end_headers()

    # ── GET handlers ───────────────────────────────────────────────────────────

    def _serve_frame(self):
        with _frame_lock:
            jpeg = _latest_jpeg
        if jpeg is None:
            self.send_response(503)
            self._add_cors()
            self.end_headers()
            return
        self.send_response(200)
        self.send_header('Content-Type',   'image/jpeg')
        self.send_header('Content-Length', str(len(jpeg)))
        self.send_header('Cache-Control',  'no-cache, no-store')
        self._add_cors()
        self.end_headers()
        self.wfile.write(jpeg)

    def _serve_cameras(self):
        with _cameras_lock:
            data = list(_cameras_list)
        body = json.dumps(data).encode()
        self.send_response(200)
        self.send_header('Content-Type',   'application/json')
        self.send_header('Content-Length', str(len(body)))
        self._add_cors()
        self.end_headers()
        self.wfile.write(body)

    def _serve_status(self):
        with _status_lock:
            data = dict(_system_status)
        body = json.dumps(data).encode()
        self.send_response(200)
        self.send_header('Content-Type',   'application/json')
        self.send_header('Content-Length', str(len(body)))
        self._add_cors()
        self.end_headers()
        self.wfile.write(body)

    def _serve_evidence(self):
        parts = self.path.lstrip('/').split('/')
        if len(parts) != 3 or parts[0] != 'evidence':
            self._respond(403, b'Forbidden')
            return
        subdir, filename = parts[1], parts[2]
        base = {
            'images':           IMAGES_DIR,
            'annotated_images': ANNOTATED_DIR,
            'video_clips':      VIDEO_DIR,
        }.get(subdir)
        if base is None:
            self._respond(403, b'Forbidden')
            return
        if '..' in filename or '/' in filename or '\\' in filename:
            self._respond(403, b'Forbidden')
            return
        file_path = os.path.join(base, filename)
        if not os.path.isfile(file_path):
            self._respond(404, b'Not Found')
            return
        with open(file_path, 'rb') as f:
            data = f.read()
        ct = mimetypes.guess_type(filename)[0] or 'application/octet-stream'
        self.send_response(200)
        self.send_header('Content-Type',   ct)
        self.send_header('Content-Length', str(len(data)))
        self.send_header('Cache-Control',  'public, max-age=3600')
        self._add_cors()
        self.end_headers()
        self.wfile.write(data)

    # ── POST handlers ──────────────────────────────────────────────────────────

    def _handle_switch_camera(self):
        global _switch_request
        try:
            length = int(self.headers.get('Content-Length', 0))
            body   = self.rfile.read(length)
            data   = json.loads(body.decode())
            with _switch_lock:
                _switch_request = data
            self._respond(200, b'{"ok":true}')
        except Exception as e:
            self._respond(400, json.dumps({'error': str(e)}).encode())

    # ── Utility ────────────────────────────────────────────────────────────────

    def _respond(self, code, body):
        self.send_response(code)
        self._add_cors()
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _add_cors(self):
        self.send_header('Access-Control-Allow-Origin',  '*')
        self.send_header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        self.send_header('Access-Control-Allow-Headers', 'Content-Type')

    def log_message(self, *_):
        pass


def _start_frame_server(port=8765):
    server = HTTPServer(('0.0.0.0', port), _FrameHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(f"[Stream] Frame server running at http://127.0.0.1:{port}/  (also accessible on local network)")
    return server


# ── Camera loading ────────────────────────────────────────────────────────────

def _build_fallback_cameras():
    """Build camera list from hardcoded config.CAMERAS as fallback."""
    cameras = []
    for i, (cam, loc) in enumerate(CAMERAS):
        parts = cam.split(' - ', 1)
        floor = parts[0] if len(parts) > 1 else ''
        name  = parts[1] if len(parts) > 1 else cam
        cameras.append({
            'index':    i,
            'floor':    floor,
            'name':     name,
            'location': loc,
            'fullName': cam,
        })
    return cameras


def _load_cameras_from_firestore():
    """Try loading cameras from Firestore 'locations' collection."""
    try:
        import firebase_admin
        from firebase_admin import firestore as fstore
        if not firebase_admin._apps:
            return None
        db = fstore.client()
        docs = db.collection(COLLECTION_LOCATIONS).order_by('order').get()
        cameras = []
        idx = 0
        for doc in docs:
            data      = doc.to_dict()
            floor     = data.get('name', '')
            cam_names = list(data.get('cameras', []))
            for cam in cam_names:
                cameras.append({
                    'index':    idx,
                    'floor':    floor,
                    'name':     cam,
                    'location': cam,
                    'fullName': f'{floor} - {cam}',
                })
                idx += 1
        if cameras:
            print(f"[Cameras] Loaded {len(cameras)} cameras from Firestore.")
            return cameras
    except Exception as e:
        print(f"[Cameras] Firestore load skipped: {e}")
    return None


def select_camera():
    """Populate _cameras_list and return (camera_name, location, floor, webcam_index)."""
    global _cameras_list

    firestore_cams = _load_cameras_from_firestore()
    cams = firestore_cams if firestore_cams else _build_fallback_cameras()

    with _cameras_lock:
        _cameras_list = cams

    if AUTO_CAMERA_INDEX is not None:
        idx = int(AUTO_CAMERA_INDEX)
        if 0 <= idx < len(cams):
            c = cams[idx]
            print(f"\n[Auto] Camera: {c['fullName']}  |  {c['location']}")
            return c['fullName'], c['location'], c['floor'], WEBCAM_INDEX

    # Manual selection
    print("\n" + "=" * 55)
    print("   WEAPON DETECTION SYSTEM")
    print("=" * 55)
    print("   Select camera location:\n")
    for i, c in enumerate(cams, 1):
        print(f"   {i:2}.  {c['fullName']:<30}  {c['location']}")
    print()
    while True:
        try:
            choice = int(input("   Enter number: "))
            if 1 <= choice <= len(cams):
                c = cams[choice - 1]
                return c['fullName'], c['location'], c['floor'], WEBCAM_INDEX
        except (ValueError, KeyboardInterrupt):
            pass
        print("   Invalid choice — try again.")


# ── Main loop ─────────────────────────────────────────────────────────────────

def main():
    global _switch_request

    _start_frame_server()

    camera_name, location, floor, webcam_idx = select_camera()
    print(f"\n[Starting]  {camera_name}  |  {location}\n")

    with _status_lock:
        _system_status.update({
            'state':       'running',
            'camera_name': camera_name,
            'location':    location,
            'floor':       floor,
        })

    detector   = WeaponDetector()
    pose       = PoseEstimator()
    classifier = ThreatClassifier()
    renderer   = Renderer()
    evidence   = EvidenceSaver()
    alerts     = AlertManager()
    cases      = CaseManager()
    _executor  = ThreadPoolExecutor(max_workers=2)

    cap = cv2.VideoCapture(webcam_idx)
    cap.set(cv2.CAP_PROP_FRAME_WIDTH,  FRAME_WIDTH)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, FRAME_HEIGHT)
    cap.set(cv2.CAP_PROP_FPS, 30)

    if not cap.isOpened():
        print("[ERROR] Cannot open webcam. Check WEBCAM_INDEX in config.py")
        sys.exit(1)

    print("Press Ctrl+C to stop.\n")

    fps_count          = 0
    fps_val            = 0.0
    fps_timer          = time.time()
    no_wpn_cnt         = 0
    weapon_confirm_cnt = 0
    last_ts            = None
    frame_count        = 0

    cached_weapon_dets  = []
    cached_persons      = []
    cached_confirmed    = []
    cached_threat_level = None
    cached_threat_idx   = None

    try:
        while True:
            # ── Camera switch request from Flutter ────────────────────────────
            with _switch_lock:
                req = _switch_request
                if req:
                    _switch_request = None

            if req:
                new_idx   = req.get('webcamIndex', req.get('index', webcam_idx))
                new_name  = req.get('name',  camera_name)
                new_loc   = req.get('location', location)
                new_floor = req.get('floor',  floor)

                cap.release()
                cap = cv2.VideoCapture(new_idx)
                cap.set(cv2.CAP_PROP_FRAME_WIDTH,  FRAME_WIDTH)
                cap.set(cv2.CAP_PROP_FRAME_HEIGHT, FRAME_HEIGHT)
                cap.set(cv2.CAP_PROP_FPS, 30)

                webcam_idx  = new_idx
                camera_name = new_name
                location    = new_loc
                floor       = new_floor

                with _status_lock:
                    _system_status.update({
                        'camera_name': camera_name,
                        'location':    location,
                        'floor':       floor,
                    })

                weapon_confirm_cnt = no_wpn_cnt = 0
                cached_weapon_dets = cached_persons = cached_confirmed = []
                cached_threat_level = cached_threat_idx = None
                alerts.clear_threat()
                print(f"[Camera] Switched → {camera_name}  |  {location}")

            # ── Read frame ────────────────────────────────────────────────────
            ret, frame = cap.read()
            if not ret:
                print("[ERROR] Failed to read frame.")
                break

            raw_frame    = frame.copy()
            h, w         = frame.shape[:2]
            frame_count += 1

            # ── AI pipeline (every DETECT_EVERY frames) ───────────────────────
            if frame_count % DETECT_EVERY == 1:
                fut_weapon = _executor.submit(detector.track, frame)
                fut_pose   = _executor.submit(pose.track, frame)
                weapon_detections = fut_weapon.result()
                persons           = fut_pose.result()

                arm_dets = detector.detect_arm_regions(
                    frame, persons, tracked_dets=weapon_detections)
                if arm_dets:
                    weapon_detections = _det_nms(weapon_detections + arm_dets)

                weapon_detections = dedup_by_track_id(weapon_detections)

                if weapon_detections:
                    weapon_confirm_cnt += 1
                else:
                    weapon_confirm_cnt = 0

                confirmed_detections = (
                    weapon_detections
                    if weapon_confirm_cnt >= WEAPON_CONFIRM_FRAMES else []
                )

                threat_level, threat_person_idx = classifier.classify(
                    confirmed_detections, persons, w, h
                )

                cached_weapon_dets  = weapon_detections
                cached_persons      = persons
                cached_confirmed    = confirmed_detections
                cached_threat_level = threat_level
                cached_threat_idx   = threat_person_idx

                with _status_lock:
                    _system_status.update({
                        'threat_level': threat_level,
                        'weapon_count': len(confirmed_detections),
                        'person_count': len(persons),
                        'fps':          fps_val,
                    })
            else:
                weapon_detections    = cached_weapon_dets
                persons              = cached_persons
                confirmed_detections = cached_confirmed
                threat_level         = cached_threat_level
                threat_person_idx    = cached_threat_idx

            armed_person_id = None
            if threat_person_idx is not None and threat_person_idx < len(persons):
                armed_person_id = persons[threat_person_idx].get('person_id')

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
                    frame, det['bbox'], det['class'], det['confidence'],
                    track_id=det.get('track_id'),
                )

            if threat_person_idx is not None and threat_person_idx < len(persons):
                threat_person = persons[threat_person_idx]
                frame = renderer.draw_person_box(
                    frame, threat_person, person_id=armed_person_id)
                if confirmed_detections:
                    frame = renderer.draw_weapon_connection(
                        frame, confirmed_detections[0]['bbox'], threat_person
                    )

            top_weapon = confirmed_detections[0] if confirmed_detections else None
            frame = renderer.draw_threat_overlay(
                frame, threat_level,
                weapon_class = top_weapon['class']      if top_weapon else None,
                confidence   = top_weapon['confidence'] if top_weapon else None,
                timestamp    = datetime.now().strftime('%H:%M:%S   %Y-%m-%d'),
            )
            frame = renderer.draw_camera_info(frame, camera_name, location)
            frame = renderer.draw_fps(frame, fps_val)

            _update_frame(frame)

            # ── Evidence & alerts ─────────────────────────────────────────────
            ts = datetime.now().strftime('%Y%m%d_%H%M%S')
            need_save = threat_level is not None and (
                last_ts is None or ts != last_ts
            )
            img_path = ann_path = video_path = ''
            if need_save and confirmed_detections:
                img_path, ann_path, video_path = evidence.save_evidence(
                    raw_frame, frame, ts)
                last_ts = ts

            confidence = (confirmed_detections[0]['confidence']
                          if confirmed_detections else 0.0)
            person_ids = ([armed_person_id]
                          if armed_person_id is not None else [])

            case_id, _ = cases.process(
                threat_level, confirmed_detections,
                camera_name, location,
                img_path, ann_path, confidence,
                person_ids, video_path,
            )

            alerts.process(
                threat_level, confirmed_detections,
                camera_name, location, img_path, ann_path,
                armed_person_id=armed_person_id,
                case_id=case_id,
            )

            evidence.buffer_frame(raw_frame, frame)

            # ── FPS ───────────────────────────────────────────────────────────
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
