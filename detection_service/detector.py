import math
import os
import torch
from ultralytics import YOLO
from config import (
    WEAPON_MODEL_PATH, WEAPON_CONFIDENCE,
    WEAPON_CLASS_MAP, COCO_WEAPON_CLASSES, WEAPON_INFERENCE_SIZE,
)

# Lower confidence threshold for arm/hand region focused search.
# We can afford more false-positive candidates there because the region is small
# and NMS will suppress duplicates.
_ARM_CONF = max(0.25, WEAPON_CONFIDENCE - 0.20)

# Padding (px) around arm keypoints when cropping the arm region.
_ARM_PAD = 60

# Keypoint indices for elbows + wrists
_ARM_INDICES = [7, 8, 9, 10]   # L_ELBOW, R_ELBOW, L_WRIST, R_WRIST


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


def dedup_by_track_id(detections):
    """
    Keep only the highest-confidence detection for each unique track_id.
    Detections without a track_id are always kept (they are untracked arm-region hits).
    """
    seen   = set()
    result = []
    # Sort so the highest-confidence box wins when IDs collide
    for d in sorted(detections, key=lambda x: x['confidence'], reverse=True):
        tid = d.get('track_id')
        if tid is None or tid not in seen:
            result.append(d)
            if tid is not None:
                seen.add(tid)
    return result


# ── Detector ──────────────────────────────────────────────────────────────────

class WeaponDetector:
    """
    Detects gun / knife / scissors using YOLOv8.

    Standard detection (detect):
      Frames wider than WEAPON_INFERENCE_SIZE are split into overlapping horizontal
      tiles so weapons at any position are processed at near-native resolution.

    Arm-region detection (detect_arm_regions):
      After pose estimation, crops each person's elbow+wrist region and runs a
      second focused pass with a lower confidence threshold. This recovers weapons
      that are partially occluded by the body or held close to the torso.

    Tracking (track):
      Uses YOLOv8's built-in ByteTrack tracker to maintain weapon IDs across
      frames. Helps with brief occlusion — a weapon that disappears for 1-2 frames
      keeps its track-ID and is treated as still present.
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
            self.model = YOLO('yolov8s.pt')
            self.custom = False
        print(f"[Detector] device={self._device.upper()}  "
              f"imgsz={WEAPON_INFERENCE_SIZE}  arm_conf={_ARM_CONF:.2f}")

    # ── Public: standard full-frame detection ─────────────────────────────────

    def detect(self, frame):
        """
        Returns list of dicts:
            { 'class': str, 'confidence': float, 'bbox': [x1,y1,x2,y2] }
        Tiles wide frames to preserve small weapon detail.
        """
        h, w = frame.shape[:2]
        tile_w = WEAPON_INFERENCE_SIZE

        if w <= tile_w:
            return self._infer(frame, 0, 0)

        all_dets = []
        for x0 in self._tile_starts(w, tile_w):
            tile = frame[:, x0: x0 + tile_w]
            all_dets.extend(self._infer(tile, x0, 0))
        return _nms(all_dets)

    # ── Public: arm/hand region focused detection ─────────────────────────────

    def detect_arm_regions(self, frame, persons, tracked_dets=None):
        """
        Second-pass detection focused on arm/hand areas.
        Call this AFTER pose estimation so arm keypoints are available.

        tracked_dets: detections already found by track() this frame.
          If an arm-region detection overlaps an existing tracked detection
          (IoU > 0.3) it inherits that detection's track_id. This ensures
          NMS correctly collapses them into one box instead of showing two.

        Returns additional detections (already in full-frame coordinates).
        Merge with main detections using _nms().
        """
        if not persons:
            return []

        h, w  = frame.shape[:2]
        extra = []

        for person in persons:
            region = self._arm_region(person, w, h)
            if region is None:
                continue
            rx1, ry1, rx2, ry2 = region
            crop = frame[ry1:ry2, rx1:rx2]
            if crop.size == 0:
                continue
            dets = self._infer(crop, offset_x=rx1, offset_y=ry1,
                               conf_override=_ARM_CONF)

            # Inherit track_id from any overlapping tracked detection.
            # This stops NMS from keeping two boxes for the same weapon.
            for d in dets:
                if tracked_dets:
                    for td in tracked_dets:
                        if _iou(d['bbox'], td['bbox']) > 0.30:
                            d['track_id'] = td.get('track_id')
                            break

            extra.extend(dets)

        return extra

    # ── Public: tracking mode (for live camera) ───────────────────────────────

    def track(self, frame):
        """
        Uses YOLOv8 ByteTrack to maintain weapon identity across frames.
        Falls back to detect() if tracking is unavailable.

        Returns same format as detect() with optional 'track_id' key.
        """
        try:
            results = self.model.track(
                frame,
                conf=WEAPON_CONFIDENCE,
                verbose=False,
                persist=True,          # keep tracker state between calls
                tracker='bytetrack.yaml',
                device=self._device,
            )
            detections = []
            for result in results:
                if result.boxes is None:
                    continue
                boxes = result.boxes
                ids   = boxes.id       # None until first track is established

                for i, box in enumerate(boxes):
                    cls_id = int(box.cls[0])
                    conf   = float(box.conf[0])
                    x1, y1, x2, y2 = map(int, box.xyxy[0])

                    if self.custom:
                        label = WEAPON_CLASS_MAP.get(result.names[cls_id].lower())
                    else:
                        label = COCO_WEAPON_CLASSES.get(cls_id)

                    if label:
                        det = {
                            'class':      label,
                            'confidence': conf,
                            'bbox':       [x1, y1, x2, y2],
                        }
                        if ids is not None:
                            det['track_id'] = int(ids[i])
                        detections.append(det)
            return detections

        except Exception:
            # Tracker not available — fall back to standard inference
            return self.detect(frame)

    # ── Tiling ────────────────────────────────────────────────────────────────

    @staticmethod
    def _tile_starts(w, tile_w):
        n = max(2, math.ceil(w / tile_w))
        step = (w - tile_w) // (n - 1)
        starts = [i * step for i in range(n)]
        starts[-1] = w - tile_w
        return starts

    # ── Single-tile inference ─────────────────────────────────────────────────

    def _infer(self, tile, offset_x, offset_y=0, conf_override=None):
        conf = conf_override if conf_override is not None else WEAPON_CONFIDENCE
        results = self.model(
            tile, conf=conf, verbose=False,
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
                        'bbox':       [x1 + offset_x, y1 + offset_y,
                                       x2 + offset_x, y2 + offset_y],
                    })
        return detections

    # ── Arm region helper ─────────────────────────────────────────────────────

    def _arm_region(self, person, frame_w, frame_h):
        """
        Return (x1, y1, x2, y2) bounding box of the arm/hand region for one
        person, or None if arm keypoints are not visible.
        """
        kpts  = person['keypoints']
        confs = person['confidences']

        visible = [
            (kpts[i][0], kpts[i][1])
            for i in _ARM_INDICES
            if confs[i] > 0.25
        ]
        if not visible:
            return None

        xs = [p[0] for p in visible]
        ys = [p[1] for p in visible]
        x1 = max(0,        int(min(xs)) - _ARM_PAD)
        y1 = max(0,        int(min(ys)) - _ARM_PAD)
        x2 = min(frame_w,  int(max(xs)) + _ARM_PAD)
        y2 = min(frame_h,  int(max(ys)) + _ARM_PAD)

        # Ignore tiny or degenerate regions
        if x2 - x1 < 48 or y2 - y1 < 48:
            return None

        return x1, y1, x2, y2
