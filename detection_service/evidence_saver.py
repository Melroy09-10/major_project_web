import cv2
import os
import threading
from collections import deque
from config import (
    IMAGES_DIR, ANNOTATED_DIR, VIDEO_DIR,
    PRE_EVENT_SECONDS, POST_EVENT_SECONDS, TARGET_FPS,
)


class EvidenceSaver:
    """
    Saves original image, annotated image, and a short video clip for each alert.
    Video = [PRE_EVENT_SECONDS before detection] + [POST_EVENT_SECONDS after].
    """

    def __init__(self):
        os.makedirs(IMAGES_DIR,   exist_ok=True)
        os.makedirs(ANNOTATED_DIR, exist_ok=True)
        os.makedirs(VIDEO_DIR,     exist_ok=True)

        buf_size = PRE_EVENT_SECONDS * TARGET_FPS
        self._raw_buf  = deque(maxlen=buf_size)
        self._ann_buf  = deque(maxlen=buf_size)

        # Post-event state
        self._recording    = False
        self._post_raw     = []
        self._post_ann     = []
        self._post_target  = POST_EVENT_SECONDS * TARGET_FPS
        self._pending_ts   = None
        self._frame_size   = (1280, 720)

    # ── Called every frame ───────────────────────────────────────────────────

    def buffer_frame(self, raw_frame, annotated_frame):
        self._raw_buf.append(raw_frame.copy())
        self._ann_buf.append(annotated_frame.copy())

        if self._recording:
            self._post_raw.append(raw_frame.copy())
            self._post_ann.append(annotated_frame.copy())
            if len(self._post_ann) >= self._post_target:
                self._finalize_clip()

    # ── Called on alert ──────────────────────────────────────────────────────

    def save_evidence(self, raw_frame, annotated_frame, timestamp_str):
        """
        Starts clip recording and writes images in a background thread.
        Returns (image_path, annotated_path) immediately.
        """
        img_path = os.path.join(IMAGES_DIR,   f"{timestamp_str}.jpg")
        ann_path = os.path.join(ANNOTATED_DIR, f"{timestamp_str}.jpg")

        raw_copy = raw_frame.copy()
        ann_copy = annotated_frame.copy()

        def _write():
            cv2.imwrite(img_path, raw_copy)
            cv2.imwrite(ann_path, ann_copy)
            print(f"[Evidence] Images saved: {timestamp_str}.jpg")

        threading.Thread(target=_write, daemon=True).start()

        h, w = raw_frame.shape[:2]
        self._frame_size  = (w, h)
        self._pending_ts  = timestamp_str
        self._recording   = True
        self._post_raw    = []
        self._post_ann    = []

        return img_path, ann_path

    # ── Internal ─────────────────────────────────────────────────────────────

    def _finalize_clip(self):
        ts   = self._pending_ts
        path = os.path.join(VIDEO_DIR, f"{ts}.mp4")
        w, h = self._frame_size

        fourcc = cv2.VideoWriter_fourcc(*'mp4v')
        writer = cv2.VideoWriter(path, fourcc, TARGET_FPS, (w, h))

        for frame in list(self._ann_buf):    # pre-event frames
            writer.write(frame)
        for frame in self._post_ann:         # post-event frames
            writer.write(frame)

        writer.release()
        self._recording = False
        print(f"[Evidence] Video clip saved: {ts}.mp4")
