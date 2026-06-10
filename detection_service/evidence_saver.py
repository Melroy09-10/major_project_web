import cv2
import os
import threading
from collections import deque
from datetime import datetime
from config import (
    IMAGES_DIR, ANNOTATED_DIR, VIDEO_DIR,
    PRE_EVENT_SECONDS, POST_EVENT_SECONDS, TARGET_FPS,
)

# Codec preference order — first one that actually opens a writer is used.
# XVID/AVI is the most portable on Windows; mp4v/MP4 is second choice.
_CODEC_CANDIDATES = [
    ('XVID', '.avi'),
    ('mp4v', '.mp4'),
    ('avc1', '.mp4'),
    ('MJPG', '.avi'),
]


def _pick_codec(frame_size):
    """
    Try each codec candidate and return (fourcc, extension) for the first one
    that successfully opens a VideoWriter. Falls back to MJPG if all fail.
    """
    w, h = frame_size
    tmp  = os.path.join(VIDEO_DIR, '_codec_test.tmp')
    for name, ext in _CODEC_CANDIDATES:
        try:
            fourcc = cv2.VideoWriter_fourcc(*name)
            test   = cv2.VideoWriter(tmp, fourcc, TARGET_FPS, (w, h))
            if test.isOpened():
                test.release()
                try:
                    os.remove(tmp)
                except OSError:
                    pass
                print(f"[Evidence] Using codec {name} ({ext})")
                return fourcc, ext
            test.release()
        except Exception:
            pass
    # Last-resort fallback
    print("[Evidence] WARNING: No preferred codec found — using MJPG/AVI")
    return cv2.VideoWriter_fourcc(*'MJPG'), '.avi'


class EvidenceSaver:
    """
    Saves original image, annotated image, and a short video clip for each alert.
    Video = [PRE_EVENT_SECONDS before detection] + [POST_EVENT_SECONDS after].

    All disk I/O runs in background threads so the detection loop is never blocked.
    """

    def __init__(self):
        os.makedirs(IMAGES_DIR,    exist_ok=True)
        os.makedirs(ANNOTATED_DIR, exist_ok=True)
        os.makedirs(VIDEO_DIR,     exist_ok=True)
        print(f"[Evidence] Saving to: {os.path.abspath(IMAGES_DIR)}")

        buf_size = max(1, PRE_EVENT_SECONDS * TARGET_FPS)
        self._raw_buf  = deque(maxlen=buf_size)
        self._ann_buf  = deque(maxlen=buf_size)

        # Post-event capture state
        self._lock        = threading.Lock()
        self._recording   = False
        self._post_raw    = []
        self._post_ann    = []
        self._post_target = max(1, POST_EVENT_SECONDS * TARGET_FPS)
        self._pending_ts  = None
        self._frame_size  = (1280, 720)
        self._fourcc      = None
        self._clip_ext    = '.avi'

    # ── Called every frame ───────────────────────────────────────────────────

    def buffer_frame(self, raw_frame, annotated_frame):
        """Buffer every frame; trigger clip save once post-event frames are collected."""
        self._raw_buf.append(raw_frame.copy())
        self._ann_buf.append(annotated_frame.copy())

        with self._lock:
            if not self._recording:
                return
            self._post_raw.append(raw_frame.copy())
            self._post_ann.append(annotated_frame.copy())
            ready = len(self._post_ann) >= self._post_target
            if ready:
                # Snapshot the data and reset state before handing off to a thread
                ts       = self._pending_ts
                pre_ann  = list(self._ann_buf)
                post_ann = list(self._post_ann)
                size     = self._frame_size
                fourcc   = self._fourcc
                ext      = self._clip_ext
                self._recording = False
                self._post_raw  = []
                self._post_ann  = []

        if ready:
            threading.Thread(
                target=self._write_clip,
                args=(ts, pre_ann, post_ann, size, fourcc, ext),
                daemon=True,
            ).start()

    # ── Called on alert ──────────────────────────────────────────────────────

    def save_evidence(self, raw_frame, annotated_frame, timestamp_str):
        """
        Write images immediately (background thread) and begin post-event capture.
        Returns (image_path, annotated_path, expected_video_path).
        The video file is written asynchronously; the path is returned immediately
        so callers can store it before the file appears on disk.
        """
        img_path = os.path.join(IMAGES_DIR,    f"{timestamp_str}.jpg")
        ann_path = os.path.join(ANNOTATED_DIR, f"{timestamp_str}.jpg")

        raw_copy = raw_frame.copy()
        ann_copy = annotated_frame.copy()

        threading.Thread(
            target=self._write_images,
            args=(img_path, ann_path, raw_copy, ann_copy, timestamp_str),
            daemon=True,
        ).start()

        h, w = raw_frame.shape[:2]
        with self._lock:
            self._frame_size = (w, h)
            self._pending_ts = timestamp_str
            self._recording  = True
            self._post_raw   = []
            self._post_ann   = []
            if self._fourcc is None:
                self._fourcc, self._clip_ext = _pick_codec((w, h))

        video_path = os.path.join(VIDEO_DIR, f"{timestamp_str}{self._clip_ext}")
        return img_path, ann_path, video_path

    # ── Background writers ────────────────────────────────────────────────────

    @staticmethod
    def _write_images(img_path, ann_path, raw_frame, ann_frame, ts):
        try:
            ok1 = cv2.imwrite(img_path, raw_frame)
            ok2 = cv2.imwrite(ann_path, ann_frame)
            if ok1 and ok2:
                print(f"[Evidence] Images saved: {ts}.jpg")
            else:
                print(f"[Evidence] ERROR: imwrite failed for {ts}"
                      f" (raw={ok1}, ann={ok2})")
                print(f"           Paths: {img_path}")
        except Exception as e:
            print(f"[Evidence] ERROR saving images: {e}")

    @staticmethod
    def _write_clip(ts, pre_frames, post_frames, frame_size, fourcc, ext):
        path = os.path.join(VIDEO_DIR, f"{ts}{ext}")
        w, h = frame_size
        try:
            writer = cv2.VideoWriter(path, fourcc, TARGET_FPS, (w, h))
            if not writer.isOpened():
                print(f"[Evidence] ERROR: VideoWriter failed to open for {ts}")
                writer.release()
                return

            for frame in pre_frames:
                writer.write(frame)
            for frame in post_frames:
                writer.write(frame)

            writer.release()
            total = len(pre_frames) + len(post_frames)
            print(f"[Evidence] Video saved: {ts}{ext}  ({total} frames)")
        except Exception as e:
            print(f"[Evidence] ERROR saving video clip: {e}")
