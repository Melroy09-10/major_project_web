import os

# ── Paths ─────────────────────────────────────────────────────────────────────
BASE_DIR        = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SERVICE_DIR     = os.path.dirname(os.path.abspath(__file__))

EVIDENCE_DIR    = os.path.join(BASE_DIR, 'evidence')
IMAGES_DIR      = os.path.join(EVIDENCE_DIR, 'images')
ANNOTATED_DIR   = os.path.join(EVIDENCE_DIR, 'annotated_images')
VIDEO_DIR       = os.path.join(EVIDENCE_DIR, 'video_clips')

# ── Firebase ──────────────────────────────────────────────────────────────────
FIREBASE_CREDENTIALS    = os.path.join(SERVICE_DIR, 'serviceAccountKey.json')
COLLECTION_ALERTS       = 'alerts'
COLLECTION_EVIDENCE     = 'evidence'
COLLECTION_CASES        = 'cases'
COLLECTION_LOCATIONS    = 'locations'   # camera locations managed by admin
SYSTEM_DOC              = ('system', 'status')   # collection, document

# ── Case grouping ─────────────────────────────────────────────────────────────
CASE_TIMEOUT_SECONDS  = 60   # close case after this many seconds without a weapon
MAX_EVIDENCE_PER_CASE = 6    # keep only the N highest-confidence images per case

# ── Models ────────────────────────────────────────────────────────────────────
# Place your custom weapon model here. If absent, COCO model is used
# (COCO detects knife + scissors but NOT gun).
WEAPON_MODEL_PATH = os.path.join(SERVICE_DIR, 'weapon_model.pt')

# YOLOv8-pose model for multi-person skeleton (auto-downloaded on first run)
POSE_MODEL_NAME = 'yolov8n-pose.pt'

WEAPON_CONFIDENCE      = 0.55   # raise to reduce false positives (phone, bottle, etc.)
WEAPON_CONFIRM_FRAMES  = 3      # weapon must appear in this many consecutive frames before alert fires
POSE_CONFIDENCE     = 0.50

# ── Inference performance ─────────────────────────────────────────────────────
# Weapon detector uses 640 (YOLO training default) so small/distant weapons are
# visible. Frames wider than this are split into overlapping tiles automatically.
WEAPON_INFERENCE_SIZE = 640
# Pose estimator works on whole-body keypoints — lower resolution is fine.
POSE_INFERENCE_SIZE   = 416

# ── Webcam ────────────────────────────────────────────────────────────────────
WEBCAM_INDEX    = 0
FRAME_WIDTH     = 1280
FRAME_HEIGHT    = 720
TARGET_FPS      = 30

# ── Evidence video ────────────────────────────────────────────────────────────
PRE_EVENT_SECONDS   = 3     # seconds of footage saved before detection
POST_EVENT_SECONDS  = 3     # seconds of footage saved after detection

# ── Weapon class mapping ──────────────────────────────────────────────────────
# Maps model class names (lowercase) → display label
WEAPON_CLASS_MAP = {
    # Custom model names
    'gun':       'Gun',
    'pistol':    'Gun',
    'handgun':   'Gun',
    'revolver':  'Gun',
    'rifle':     'Gun',
    'weapon':    'Gun',
    'knife':     'Knife',
    'blade':     'Knife',
    'scissors':  'Scissors',
}

# COCO class indices that count as weapons (used when no custom model)
# YOLOv8 COCO 0-indexed: 43=knife, 76=scissors (49 is orange — not knife)
COCO_WEAPON_CLASSES = {
    43: 'Knife',
    76: 'Scissors',
}

# ── Camera locations (from requirements) ─────────────────────────────────────
CAMERAS = [
    ('Floor 1 - Camera 1', 'Main Entrance'),
    ('Floor 1 - Camera 2', 'Reception Area'),
    ('Floor 1 - Camera 3', 'Waiting Hall'),
    ('Floor 1 - Camera 4', 'Security Checkpoint'),
    ('Floor 1 - Camera 5', 'Parking Entrance'),
    ('Floor 2 - Camera 1', 'Staircase Area'),
    ('Floor 2 - Camera 2', 'Main Corridor'),
    ('Floor 2 - Camera 3', 'Meeting Room Entrance'),
    ('Floor 2 - Camera 4', 'Office Section'),
    ('Floor 2 - Camera 5', 'Emergency Exit'),
    ('Floor 3 - Camera 1', 'Staircase Area'),
    ('Floor 3 - Camera 2', 'Main Corridor'),
    ('Floor 3 - Camera 3', 'Conference Hall Entrance'),
    ('Floor 3 - Camera 4', 'Restricted Area Entrance'),
    ('Floor 3 - Camera 5', 'Emergency Exit'),
]

# ── Drawing colors (BGR) ──────────────────────────────────────────────────────
CLR_SKELETON_NORMAL = (0, 220, 0)      # Green  — normal person
CLR_SKELETON_THREAT = (0, 0, 220)      # Red    — person near weapon
CLR_WEAPON_BOX      = (0, 0, 255)      # Red    — weapon bbox
CLR_PERSON_BOX      = (0, 0, 220)      # Red    — threat person bbox
CLR_WHITE           = (255, 255, 255)
CLR_BLACK           = (0, 0, 0)

THREAT_COLORS = {
    'Low':      (0, 200, 0),
    'Medium':   (0, 140, 255),
    'High':     (0, 0, 220),
    'Critical': (0, 0, 180),
}

# ── No-weapon clear delay ─────────────────────────────────────────────────────
# How many consecutive no-weapon frames before threat is cleared
NO_WEAPON_CLEAR_FRAMES = TARGET_FPS * 2   # 2 seconds

# ── Auto-start ────────────────────────────────────────────────────────────────
# Index into the CAMERAS list above (0-based).
# When set, main.py skips the interactive camera selection and starts immediately.
# Change this to the camera you want to use by default, e.g. 1 = Camera 2.
# Set to None to show the selection menu on every startup.
AUTO_CAMERA_INDEX = 0   # default: Floor 1 - Camera 1 / Main Entrance
