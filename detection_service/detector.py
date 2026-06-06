import math
import os
import torch
from ultralytics import YOLO
from config import (
    WEAPON_MODEL_PATH, WEAPON_CONFIDENCE,
    WEAPON_CLASS_MAP, COCO_WEAPON_CLASSES, WEAPON_INFERENCE_SIZE,
)


# ── NMS helpers ───────────────────────────────────────────────────────────────

def _iou(a, b):
    """IoU for two [x1,y1,x2,y2] boxes."""
    ix1 = max(a[0], b[0]);  iy1 = max(a[1], b[1])
    ix2 = min(a[2], b[2]);  iy2 = min(a[3], b[3])
    if ix2 <= ix1 or iy2 <= iy1:
        return 0.0
    inter  = (ix2 - ix1) * (iy2 - iy1)
    area_a = (a[2] - a[0]) * (a[3] - a[1])
    area_b = (b[2] - b[0]) * (b[3] - b[1])
    return inter / (area_a + area_b - inter + 1e-6)


def _nms(detections, iou_thr=0.45):
    """Greedy NMS: keep highest-confidence boxes, suppress overlapping duplicates."""
    detections = sorted(detections, key=lambda d: d['confidence'], reverse=True)
    kept = []
    for det in detections:
        if all(_iou(det['bbox'], k['bbox']) < iou_thr for k in kept):
            kept.append(det)
    return kept


# ── Detector ──────────────────────────────────────────────────────────────────

class WeaponDetector:
    """
    Detects gun / knife / scissors using YOLOv8.

    Frames wider than WEAPON_INFERENCE_SIZE are split into overlapping horizontal
    tiles so weapons at any position — including edges and far corners — are
    processed at near-native resolution rather than being shrunk into a tiny patch.
    """

    def __init__(self):
        self._device = 'cuda' if torch.cuda.is_available() else 'cpu'
        if os.path.exists(WEAPON_MODEL_PATH):
            print(f"[Detector] Loading custom weapon model: {WEAPON_MODEL_PATH}")
            self.model = YOLO(WEAPON_MODEL_PATH)
            self.custom = True
        else:
            print("[Detector] WARNING: Custom weapon detection model not loaded. "
                  "Detection accuracy may be limited.")
            print("           Place weapon_model.pt in the detection_service directory.")
            self.model = YOLO('yolov8s.pt')   # small model — better COCO knife detection than nano
            self.custom = False
        print(f"[Detector] device={self._device.upper()}  imgsz={WEAPON_INFERENCE_SIZE}")

    # ── Public ────────────────────────────────────────────────────────────────

    def detect(self, frame):
        """
        Returns list of dicts:
            { 'class': str, 'confidence': float, 'bbox': [x1,y1,x2,y2] }
        """
        h, w = frame.shape[:2]
        tile_w = WEAPON_INFERENCE_SIZE

        if w <= tile_w:
            return self._infer(frame, offset_x=0)

        all_dets = []
        for x0 in self._tile_starts(w, tile_w):
            tile = frame[:, x0: x0 + tile_w]
            all_dets.extend(self._infer(tile, offset_x=x0))
        return _nms(all_dets)

    # ── Tiling ────────────────────────────────────────────────────────────────

    @staticmethod
    def _tile_starts(w, tile_w):
        """
        Compute left-edge x-coordinates for equally-spaced overlapping tiles
        that together cover [0, w).  Tiles have width tile_w; the last tile
        is right-anchored to ensure full coverage.
        """
        n = max(2, math.ceil(w / tile_w))
        step = (w - tile_w) // (n - 1)
        starts = [i * step for i in range(n)]
        starts[-1] = w - tile_w          # right-anchor last tile
        return starts

    # ── Single-tile inference ─────────────────────────────────────────────────

    def _infer(self, tile, offset_x):
        results = self.model(
            tile, conf=WEAPON_CONFIDENCE, verbose=False,
            imgsz=WEAPON_INFERENCE_SIZE, device=self._device,
        )
        detections = []
        for result in results:
            for box in result.boxes:
                cls_id = int(box.cls[0])
                conf   = float(box.conf[0])
                x1, y1, x2, y2 = map(int, box.xyxy[0])

                if self.custom:
                    label = WEAPON_CLASS_MAP.get(result.names[cls_id].lower())
                else:
                    label = COCO_WEAPON_CLASSES.get(cls_id)

                if label:
                    detections.append({
                        'class':      label,
                        'confidence': conf,
                        'bbox':       [x1 + offset_x, y1, x2 + offset_x, y2],
                    })
        return detections
