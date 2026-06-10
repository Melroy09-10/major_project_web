import numpy as np
from pose_estimator import (
    NOSE, LEFT_SHOULDER, RIGHT_SHOULDER,
    LEFT_ELBOW, RIGHT_ELBOW,
    LEFT_WRIST, RIGHT_WRIST,
    LEFT_HIP, RIGHT_HIP,
)

THREAT_LOW      = 'Low'
THREAT_MEDIUM   = 'Medium'
THREAT_HIGH     = 'High'
THREAT_CRITICAL = 'Critical'


def _dist(p1, p2):
    if p1 is None or p2 is None:
        return float('inf')
    return float(np.linalg.norm(np.array(p1[:2]) - np.array(p2[:2])))


def _box_contains_point(box, pt):
    """True if (px, py) is inside [x1,y1,x2,y2]."""
    if pt is None:
        return False
    x1, y1, x2, y2 = box
    return x1 <= pt[0] <= x2 and y1 <= pt[1] <= y2


def _boxes_overlap(a, b):
    """True if two [x1,y1,x2,y2] boxes have any intersection."""
    return (a[0] < b[2] and a[2] > b[0] and
            a[1] < b[3] and a[3] > b[1])


class ThreatClassifier:
    """
    Classifies threat level using weapon detections + body pose.

    Low      — weapon visible, NOT in hand (person nearby but passive)
    Medium   — weapon held in hand (near wrist OR wrist inside weapon bbox)
    High     — weapon raised above shoulder OR arm extended with weapon
    Critical — weapon aimed at face level OR attack/charge posture

    Partial-occlusion robustness:
      _weapon_in_hand() uses THREE methods so weapons held close to the body
      (possibly partially occluded) are still detected as in-hand:
        1. Center-to-wrist distance (generous threshold: 12% of frame width)
        2. Wrist keypoint is INSIDE the weapon bounding box
        3. Weapon bbox overlaps with the forearm region (elbow→wrist segment)
    """

    def classify(self, weapon_detections, persons, frame_w, frame_h):
        """
        Returns (threat_level: str | None, threat_person_idx: int | None).
        threat_level is None when no weapon detected.
        """
        if not weapon_detections:
            return None, None

        weapon = weapon_detections[0]
        wx1, wy1, wx2, wy2 = weapon['bbox']
        weapon_center = ((wx1 + wx2) // 2, (wy1 + wy2) // 2)

        person, person_idx = self._closest_person(persons, weapon_center)

        if person is None:
            return THREAT_MEDIUM, None

        def kpt(idx):
            conf = person['confidences'][idx]
            if conf < 0.3:
                return None
            x, y = person['keypoints'][idx]
            return (int(x), int(y), float(conf))

        l_wrist    = kpt(LEFT_WRIST)
        r_wrist    = kpt(RIGHT_WRIST)
        l_elbow    = kpt(LEFT_ELBOW)
        r_elbow    = kpt(RIGHT_ELBOW)
        l_shoulder = kpt(LEFT_SHOULDER)
        r_shoulder = kpt(RIGHT_SHOULDER)
        l_hip      = kpt(LEFT_HIP)
        r_hip      = kpt(RIGHT_HIP)
        nose       = kpt(NOSE)

        # ── Feature checks ──────────────────────────────────────────────────

        weapon_in_hand = self._weapon_in_hand(
            weapon['bbox'], weapon_center,
            l_wrist, r_wrist, l_elbow, r_elbow, frame_w,
        )
        weapon_raised  = self._weapon_raised(wy1, wy2, l_shoulder, r_shoulder)
        arm_extended   = self._arm_extended(
            l_wrist, r_wrist, l_elbow, r_elbow, l_shoulder, r_shoulder)
        weapon_at_face = self._weapon_at_face_level(
            weapon_center[1], nose, frame_h)
        charge_posture = self._charging_posture(
            nose, l_shoulder, r_shoulder, l_hip, r_hip, frame_w)

        # ── Classification ──────────────────────────────────────────────────

        if weapon_at_face or (weapon_raised and arm_extended) or charge_posture:
            level = THREAT_CRITICAL
        elif weapon_raised or (weapon_in_hand and arm_extended):
            level = THREAT_HIGH
        elif weapon_in_hand:
            level = THREAT_MEDIUM
        else:
            level = THREAT_LOW

        return level, person_idx

    # ── Feature detectors ────────────────────────────────────────────────────

    def _closest_person(self, persons, weapon_center):
        if not persons:
            return None, None
        best_idx = 0
        best_d   = float('inf')
        for i, p in enumerate(persons):
            bx1, by1, bx2, by2 = p['bbox']
            pcx = (bx1 + bx2) // 2
            pcy = (by1 + by2) // 2
            d = _dist((pcx, pcy), weapon_center)
            if d < best_d:
                best_d   = d
                best_idx = i
        return persons[best_idx], best_idx

    def _weapon_in_hand(self, weapon_bbox, weapon_center,
                        l_wrist, r_wrist, l_elbow, r_elbow, frame_w):
        """
        Three complementary checks for weapon-in-hand detection.
        Any one match returns True so partially-occluded weapons still count.
        """
        wx1, wy1, wx2, wy2 = weapon_bbox

        # 1. Distance from weapon center to either wrist (generous threshold).
        threshold = frame_w * 0.12   # 12% — wider than before (was 8%)
        dl = _dist(weapon_center, l_wrist[:2] if l_wrist else None)
        dr = _dist(weapon_center, r_wrist[:2] if r_wrist else None)
        if min(dl, dr) < threshold:
            return True

        # 2. Wrist keypoint is INSIDE the weapon bounding box.
        #    Handles: weapon partially covers the hand (held very close).
        for wrist in (l_wrist, r_wrist):
            if _box_contains_point(weapon_bbox, wrist):
                return True

        # 3. Weapon bbox overlaps with the forearm segment region.
        #    Build a loose bounding box around [elbow → wrist] for each arm.
        for wrist, elbow in ((l_wrist, l_elbow), (r_wrist, r_elbow)):
            if wrist is None or elbow is None:
                continue
            pad = max(20, int(frame_w * 0.04))
            fx1 = min(wrist[0], elbow[0]) - pad
            fy1 = min(wrist[1], elbow[1]) - pad
            fx2 = max(wrist[0], elbow[0]) + pad
            fy2 = max(wrist[1], elbow[1]) + pad
            if _boxes_overlap(weapon_bbox, [fx1, fy1, fx2, fy2]):
                return True

        return False

    def _weapon_raised(self, wy1, wy2, l_shoulder, r_shoulder):
        """Weapon is above shoulder line (top of weapon box above shoulders)."""
        ys = [p[1] for p in [l_shoulder, r_shoulder] if p and p[2] > 0.4]
        if not ys:
            return False
        shoulder_y = sum(ys) / len(ys)
        weapon_top = wy1   # use top edge of weapon box — more sensitive
        return weapon_top < shoulder_y

    def _arm_extended(self, l_wrist, r_wrist, l_elbow, r_elbow,
                      l_shoulder, r_shoulder):
        for wrist, elbow, shoulder in [
            (l_wrist, l_elbow, l_shoulder),
            (r_wrist, r_elbow, r_shoulder),
        ]:
            if not all([wrist, elbow, shoulder]):
                continue
            upper  = _dist(shoulder[:2], elbow[:2])
            lower  = _dist(elbow[:2], wrist[:2])
            direct = _dist(shoulder[:2], wrist[:2])
            if upper + lower < 1:
                continue
            if direct / (upper + lower) > 0.82:   # slightly relaxed (was 0.85)
                return True
        return False

    def _weapon_at_face_level(self, weapon_cy, nose, frame_h):
        if nose is None:
            return False
        return abs(weapon_cy - nose[1]) < frame_h * 0.14   # slightly wider (was 0.12)

    def _charging_posture(self, nose, l_shoulder, r_shoulder,
                          l_hip, r_hip, frame_w):
        if nose is None:
            return False
        sh_xs = [p[0] for p in [l_shoulder, r_shoulder] if p and p[2] > 0.4]
        if not sh_xs:
            return False
        sh_mid_x = sum(sh_xs) / len(sh_xs)
        return abs(nose[0] - sh_mid_x) > frame_w * 0.07
