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


def _midpoint(p1, p2):
    if p1 is None or p2 is None:
        return None
    return ((p1[0] + p2[0]) // 2, (p1[1] + p2[1]) // 2)


class ThreatClassifier:
    """
    Classifies threat level using weapon detections + body pose.

    Low      — weapon visible, passive posture (weapon not in hand)
    Medium   — weapon held in hand (near wrist)
    High     — weapon raised above shoulder OR arm extended with weapon
    Critical — weapon aimed (at face level) OR attack/charge posture
    """

    def classify(self, weapon_detections, persons, frame_w, frame_h):
        """
        Returns (threat_level: str | None, threat_person_idx: int | None)
        threat_level is None when no weapon detected.
        threat_person_idx is the index in `persons` closest to the weapon.
        """
        if not weapon_detections:
            return None, None

        weapon   = weapon_detections[0]
        wx1, wy1, wx2, wy2 = weapon['bbox']
        w_cx = (wx1 + wx2) // 2
        w_cy = (wy1 + wy2) // 2
        weapon_center = (w_cx, w_cy)

        # Find the person closest to the weapon
        person, person_idx = self._closest_person(persons, weapon_center)

        if person is None:
            # Weapon detected but no person in frame
            return THREAT_MEDIUM, None

        from pose_estimator import PoseEstimator
        # Use a helper accessor instead of PoseEstimator instance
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

        weapon_in_hand  = self._weapon_in_hand(weapon_center, l_wrist, r_wrist, frame_w)
        weapon_raised   = self._weapon_raised(w_cy, l_shoulder, r_shoulder)
        arm_extended    = self._arm_extended(l_wrist, r_wrist, l_elbow, r_elbow, l_shoulder, r_shoulder)
        weapon_at_face  = self._weapon_at_face_level(w_cy, nose, frame_h)
        charge_posture  = self._charging_posture(nose, l_shoulder, r_shoulder, l_hip, r_hip, frame_w)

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

    def _weapon_in_hand(self, weapon_center, l_wrist, r_wrist, frame_w):
        threshold = frame_w * 0.08   # 8 % of frame width
        dl = _dist(weapon_center, l_wrist[:2] if l_wrist else None)
        dr = _dist(weapon_center, r_wrist[:2] if r_wrist else None)
        return min(dl, dr) < threshold

    def _weapon_raised(self, weapon_y, l_shoulder, r_shoulder):
        ys = [p[1] for p in [l_shoulder, r_shoulder] if p and p[2] > 0.4]
        if not ys:
            return False
        shoulder_y = sum(ys) / len(ys)
        return weapon_y < shoulder_y    # weapon is above shoulder line

    def _arm_extended(self, l_wrist, r_wrist, l_elbow, r_elbow, l_shoulder, r_shoulder):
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
            if direct / (upper + lower) > 0.85:    # arm mostly straight
                return True
        return False

    def _weapon_at_face_level(self, weapon_y, nose, frame_h):
        if nose is None:
            return False
        return abs(weapon_y - nose[1]) < frame_h * 0.12

    def _charging_posture(self, nose, l_shoulder, r_shoulder, l_hip, r_hip, frame_w):
        """
        Detect forward lean / lunge: nose x-position significantly offset
        from the shoulder midpoint (person leaning aggressively forward).
        """
        if nose is None:
            return False
        sh_xs = [p[0] for p in [l_shoulder, r_shoulder] if p and p[2] > 0.4]
        if not sh_xs:
            return False
        sh_mid_x = sum(sh_xs) / len(sh_xs)
        return abs(nose[0] - sh_mid_x) > frame_w * 0.07
