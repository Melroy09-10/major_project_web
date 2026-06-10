import time
import cv2
import numpy as np
from pose_estimator import SKELETON
from config import (
    CLR_SKELETON_NORMAL, CLR_SKELETON_THREAT,
    CLR_WEAPON_BOX, CLR_PERSON_BOX,
    CLR_WHITE, CLR_BLACK, THREAT_COLORS,
)

_RED   = (0, 0, 255)
_DARK  = (15, 15, 15)
_GRAY  = (160, 160, 160)


class Renderer:
    """Draws all visual annotations onto video frames."""

    # ── Skeleton ─────────────────────────────────────────────────────────────

    def draw_skeletons(self, frame, persons, threat_person_idx):
        for i, person in enumerate(persons):
            color = CLR_SKELETON_THREAT if i == threat_person_idx else CLR_SKELETON_NORMAL
            self._draw_skeleton(frame, person['keypoints'], person['confidences'], color)
        return frame

    def _draw_skeleton(self, frame, kpts, confs, color):
        for a, b in SKELETON:
            if confs[a] < 0.3 or confs[b] < 0.3:
                continue
            pt1 = (int(kpts[a][0]), int(kpts[a][1]))
            pt2 = (int(kpts[b][0]), int(kpts[b][1]))
            cv2.line(frame, pt1, pt2, color, 2, cv2.LINE_AA)
        for kp, conf in zip(kpts, confs):
            if conf < 0.3:
                continue
            cx, cy = int(kp[0]), int(kp[1])
            cv2.circle(frame, (cx, cy), 4, color,    -1, cv2.LINE_AA)
            cv2.circle(frame, (cx, cy), 4, CLR_WHITE,  1, cv2.LINE_AA)

    # ── Weapon box ───────────────────────────────────────────────────────────

    def draw_weapon_box(self, frame, bbox, weapon_class, confidence, track_id=None):
        x1, y1, x2, y2 = bbox

        # Semi-transparent red fill so the box is visible even when partially
        # covered by the person's body.
        overlay = frame.copy()
        cv2.rectangle(overlay, (x1, y1), (x2, y2), _RED, -1)
        cv2.addWeighted(overlay, 0.18, frame, 0.82, 0, frame)

        # Bold red border
        cv2.rectangle(frame, (x1, y1), (x2, y2), _RED, 3, cv2.LINE_AA)

        # Corner brackets (visually distinct from person box)
        blen = max(10, min(20, (x2 - x1) // 4, (y2 - y1) // 4))
        for cx, cy, dx, dy in [
            (x1, y1,  1,  1), (x2, y1, -1,  1),
            (x1, y2,  1, -1), (x2, y2, -1, -1),
        ]:
            cv2.line(frame, (cx, cy), (cx + dx * blen, cy), _RED, 4, cv2.LINE_AA)
            cv2.line(frame, (cx, cy), (cx, cy + dy * blen), _RED, 4, cv2.LINE_AA)

        # Label above box — includes track ID so you can confirm it stays stable
        id_tag = f" #{track_id}" if track_id is not None else ""
        label  = f"!! {weapon_class.upper()}{id_tag} ({confidence:.0%})"
        self._put_label(frame, label, x1, y1, _RED, scale=0.55, bold=True)

        return frame

    # ── Weapon → hand connection line ────────────────────────────────────────

    def draw_weapon_connection(self, frame, weapon_bbox, person):
        """
        Draw a dashed line from the weapon centre to the nearest wrist keypoint.
        Visually shows which hand is holding the weapon.
        """
        wx1, wy1, wx2, wy2 = weapon_bbox
        wc = ((wx1 + wx2) // 2, (wy1 + wy2) // 2)

        kpts  = person['keypoints']
        confs = person['confidences']

        best_pt   = None
        best_dist = float('inf')
        for idx in (9, 10):   # LEFT_WRIST, RIGHT_WRIST
            if confs[idx] < 0.25:
                continue
            pt = (int(kpts[idx][0]), int(kpts[idx][1]))
            d  = ((pt[0] - wc[0]) ** 2 + (pt[1] - wc[1]) ** 2) ** 0.5
            if d < best_dist:
                best_dist = d
                best_pt   = pt

        if best_pt is None:
            return frame

        # Draw dashed line
        self._dashed_line(frame, wc, best_pt, _RED, thickness=2, gap=8)
        # Highlight the wrist
        cv2.circle(frame, best_pt, 8, _RED, 2, cv2.LINE_AA)
        cv2.circle(frame, best_pt, 3, _RED, -1, cv2.LINE_AA)

        return frame

    def _dashed_line(self, frame, pt1, pt2, color, thickness=2, gap=10):
        """Draw a dashed line between two points."""
        import math as _math
        dx = pt2[0] - pt1[0]
        dy = pt2[1] - pt1[1]
        length = _math.hypot(dx, dy)
        if length < 1:
            return
        segments = int(length / gap)
        if segments < 1:
            cv2.line(frame, pt1, pt2, color, thickness, cv2.LINE_AA)
            return
        for i in range(0, segments, 2):
            x1 = int(pt1[0] + dx * i / segments)
            y1 = int(pt1[1] + dy * i / segments)
            x2 = int(pt1[0] + dx * min(i + 1, segments) / segments)
            y2 = int(pt1[1] + dy * min(i + 1, segments) / segments)
            cv2.line(frame, (x1, y1), (x2, y2), color, thickness, cv2.LINE_AA)

    # ── Threat person box ────────────────────────────────────────────────────

    def draw_person_box(self, frame, person, person_id=None):
        x1, y1, x2, y2 = person['bbox']
        # Semi-transparent red fill on person holding weapon
        overlay = frame.copy()
        cv2.rectangle(overlay, (x1, y1), (x2, y2), CLR_PERSON_BOX, -1)
        cv2.addWeighted(overlay, 0.08, frame, 0.92, 0, frame)
        cv2.rectangle(frame, (x1, y1), (x2, y2), CLR_PERSON_BOX, 2, cv2.LINE_AA)
        label = f'ARMED  P-{person_id}' if person_id is not None else 'ARMED'
        self._put_label(frame, label, x1, y1, CLR_PERSON_BOX,
                        scale=0.45, bold=True)
        return frame

    # ── Top info banner ───────────────────────────────────────────────────────
    #
    # Layout (70 px tall):
    #   Left  — alert status + weapon info          Right — threat level + timestamp
    #
    # Flashes between bright-red and dark-red at 2 Hz while any threat is active.

    def draw_threat_overlay(self, frame, threat_level,
                            weapon_class=None, confidence=None, timestamp=None):
        h, w = frame.shape[:2]

        if threat_level is None:
            # ── No threat: slim green "MONITORING" bar ───────────────────────
            self._fill_banner(frame, 0, 36, _DARK, alpha=0.70)
            cv2.putText(frame, "MONITORING", (12, 24),
                        cv2.FONT_HERSHEY_DUPLEX, 0.65, (0, 200, 0), 1, cv2.LINE_AA)
            if timestamp:
                self._right_text(frame, timestamp, w, 24, scale=0.48, color=_GRAY)
            return frame

        # ── Threat active ─────────────────────────────────────────────────────
        flash_on   = int(time.time() * 4) % 2 == 0     # 2 Hz flash
        threat_clr = THREAT_COLORS.get(threat_level, CLR_WHITE)
        banner_h   = 70

        # Semi-transparent background; flashes darker red when alert is on
        bg = (40, 0, 0) if flash_on else _DARK
        self._fill_banner(frame, 0, banner_h, bg, alpha=0.82)

        # Top divider line in threat colour
        cv2.line(frame, (0, banner_h), (w, banner_h), threat_clr, 2)

        # ── Left column ───────────────────────────────────────────────────────
        alert_clr = _RED if flash_on else (180, 0, 0)
        cv2.putText(frame, "!! ALERT TRIGGERED", (12, 28),
                    cv2.FONT_HERSHEY_DUPLEX, 0.85, alert_clr, 2, cv2.LINE_AA)

        if weapon_class and confidence is not None:
            detail = f"{weapon_class}   Confidence: {confidence:.0%}"
            cv2.putText(frame, detail, (14, 56),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.52, (220, 220, 220), 1, cv2.LINE_AA)

        # ── Right column ──────────────────────────────────────────────────────
        threat_text = f"THREAT: {threat_level.upper()}"
        self._right_text(frame, threat_text, w, 28, scale=0.85,
                         color=threat_clr, font=cv2.FONT_HERSHEY_DUPLEX, thickness=2)

        if timestamp:
            self._right_text(frame, timestamp, w, 56, scale=0.50, color=_GRAY)

        # Alert status tag (bottom-right of banner) — req 14 "Alert Status"
        self._right_text(frame, "ALERT STATUS: TRIGGERED", w, banner_h - 6,
                         scale=0.40, color=alert_clr)

        # Flashing full-frame red border on Critical (req 5)
        if threat_level == 'Critical':
            border_clr = _RED if flash_on else (120, 0, 0)
            cv2.rectangle(frame, (0, 0), (w - 1, h - 1), border_clr, 5)

        return frame

    # ── Bottom camera bar ─────────────────────────────────────────────────────
    #
    # Shows: camera name  |  location                               [FPS]

    def draw_camera_info(self, frame, camera_name, location):
        h, w = frame.shape[:2]
        self._fill_banner(frame, h - 30, h, _DARK, alpha=0.65)
        text = f"{camera_name}  |  {location}"
        cv2.putText(frame, text, (10, h - 10),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.48, (200, 200, 200), 1, cv2.LINE_AA)
        return frame

    def draw_fps(self, frame, fps):
        h, w = frame.shape[:2]
        cv2.putText(frame, f"FPS: {fps:.1f}", (w - 95, h - 10),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.45, (110, 110, 110), 1, cv2.LINE_AA)
        return frame

    # ── Helpers ───────────────────────────────────────────────────────────────

    def _fill_banner(self, frame, y0, y1, color, alpha=0.75):
        overlay = frame.copy()
        cv2.rectangle(overlay, (0, y0), (frame.shape[1], y1), color, -1)
        cv2.addWeighted(overlay, alpha, frame, 1 - alpha, 0, frame)

    def _right_text(self, frame, text, frame_w, y, scale=0.5, color=_GRAY,
                    font=cv2.FONT_HERSHEY_SIMPLEX, thickness=1):
        (tw, _), _ = cv2.getTextSize(text, font, scale, thickness)
        cv2.putText(frame, text, (frame_w - tw - 12, y),
                    font, scale, color, thickness, cv2.LINE_AA)

    def _put_label(self, frame, text, x, y, bg_color, scale=0.5, bold=False):
        thickness = 2 if bold else 1
        (tw, th), _ = cv2.getTextSize(text, cv2.FONT_HERSHEY_SIMPLEX, scale, thickness)
        pad = 5
        ly  = max(y - 4, th + pad + 2)
        cv2.rectangle(frame,
                      (x, ly - th - pad),
                      (x + tw + pad * 2, ly + pad - 2),
                      bg_color, -1)
        cv2.putText(frame, text, (x + pad, ly),
                    cv2.FONT_HERSHEY_SIMPLEX, scale, CLR_WHITE, thickness, cv2.LINE_AA)
