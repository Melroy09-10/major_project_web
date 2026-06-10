import numpy as np
import torch
from ultralytics import YOLO
from config import POSE_MODEL_NAME, POSE_CONFIDENCE, POSE_INFERENCE_SIZE

# COCO keypoint indices
NOSE           = 0
LEFT_SHOULDER  = 5
RIGHT_SHOULDER = 6
LEFT_ELBOW     = 7
RIGHT_ELBOW    = 8
LEFT_WRIST     = 9
RIGHT_WRIST    = 10
LEFT_HIP       = 11
RIGHT_HIP      = 12
LEFT_KNEE      = 13
RIGHT_KNEE     = 14
LEFT_ANKLE     = 15
RIGHT_ANKLE    = 16

# Skeleton connections (pairs of keypoint indices)
SKELETON = [
    (0, 1), (0, 2), (1, 3), (2, 4),             # face
    (5, 6),                                        # shoulders
    (5, 7), (7, 9), (6, 8), (8, 10),             # arms
    (5, 11), (6, 12), (11, 12),                   # torso
    (11, 13), (13, 15), (12, 14), (14, 16),       # legs
]


class PoseEstimator:
    """Multi-person pose estimation using YOLOv8-pose."""

    def __init__(self):
        self._device = 'cuda' if torch.cuda.is_available() else 'cpu'
        print(f"[Pose] Loading {POSE_MODEL_NAME} ...")
        self.model = YOLO(POSE_MODEL_NAME)
        print(f"[Pose] Ready — running on {self._device.upper()}, imgsz={POSE_INFERENCE_SIZE}")

    def estimate(self, frame):
        """
        Returns list of person dicts:
            {
                'bbox':        [x1,y1,x2,y2],
                'keypoints':   np.array shape (17,2)  — pixel coords,
                'confidences': np.array shape (17,)   — per-keypoint confidence,
            }
        """
        results = self.model(
            frame, conf=POSE_CONFIDENCE, verbose=False,
            imgsz=POSE_INFERENCE_SIZE, device=self._device,
        )
        persons = []

        result = results[0]
        if result.keypoints is None or result.boxes is None:
            return persons

        for i in range(len(result.boxes)):
            bbox = result.boxes[i].xyxy[0].cpu().numpy().astype(int).tolist()
            kpts = result.keypoints[i].xy.cpu().numpy()[0]     # (17, 2)
            confs = result.keypoints[i].conf                   # may be None

            if confs is not None:
                confs = confs.cpu().numpy()[0]                 # (17,)
            else:
                confs = np.ones(17, dtype=np.float32)

            persons.append({
                'bbox':        bbox,
                'keypoints':   kpts,
                'confidences': confs,
            })

        return persons

    def track(self, frame):
        """
        Track persons across frames using ByteTrack.
        Returns same format as estimate() with optional 'person_id' key.
        Falls back to estimate() if tracking unavailable.
        """
        try:
            results = self.model.track(
                frame, conf=POSE_CONFIDENCE, verbose=False,
                imgsz=POSE_INFERENCE_SIZE, device=self._device,
                persist=True, tracker='bytetrack.yaml',
            )
            persons = []
            result = results[0]
            if result.keypoints is None or result.boxes is None:
                return persons

            ids = result.boxes.id  # None until first track is established
            for i in range(len(result.boxes)):
                bbox  = result.boxes[i].xyxy[0].cpu().numpy().astype(int).tolist()
                kpts  = result.keypoints[i].xy.cpu().numpy()[0]
                confs = result.keypoints[i].conf
                if confs is not None:
                    confs = confs.cpu().numpy()[0]
                else:
                    confs = np.ones(17, dtype=np.float32)

                person = {
                    'bbox':        bbox,
                    'keypoints':   kpts,
                    'confidences': confs,
                }
                if ids is not None:
                    person['person_id'] = int(ids[i])
                persons.append(person)
            return persons
        except Exception:
            return self.estimate(frame)

    def kpt(self, person, index):
        """
        Return (x, y, conf) for keypoint index, or None if not visible.
        Visibility threshold: 0.3
        """
        conf = person['confidences'][index]
        if conf < 0.3:
            return None
        x, y = person['keypoints'][index]
        return (int(x), int(y), float(conf))
