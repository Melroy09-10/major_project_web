import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

const _kBlue   = Color(0xFF2979FF);
const _kGreen  = Color(0xFF3FB950);
const _kYellow = Color(0xFFF0A500);
const _kOrange = Color(0xFFE15F00);
const _kRed    = Color(0xFFE53935);
const _kCard   = Color(0xFF161B22);
const _kBg     = Color(0xFF0D1117);
const _kBorder = Color(0xFF30363D);
const _kMuted  = Color(0xFF8B949E);
const _kDim    = Color(0xFF484F58);

class VideoDetectionScreen extends StatefulWidget {
  const VideoDetectionScreen({super.key});

  @override
  State<VideoDetectionScreen> createState() => _VideoDetectionScreenState();
}

class _VideoDetectionScreenState extends State<VideoDetectionScreen> {
  final _db     = FirebaseFirestore.instance;
  final _client = http.Client();

  // ── Config ────────────────────────────────────────────────────────────────
  String _serverUrl = 'http://127.0.0.1:8766';

  // Camera fields
  String _selectedCamera = 'Camera 1';
  final _locationCtrl    = TextEditingController(text: 'Main Entrance');
  final _floorCtrl       = TextEditingController(text: 'Floor 1');

  static const _cameraList = [
    'Camera 1', 'Camera 2', 'Camera 3', 'Camera 4',
    'Camera 5', 'Camera 6', 'Camera 7', 'Camera 8',
  ];

  // ── Frame stream ──────────────────────────────────────────────────────────
  Timer?     _frameTicker;
  Timer?     _statusTicker;
  Uint8List? _frame;
  bool       _frameConnected = false;
  bool       _frameFetching  = false;
  bool       _disposed       = false;

  // ── Upload/processing state ────────────────────────────────────────────────
  // phase: setup | uploading | processing | done | error
  String  _phase        = 'setup';
  String? _selectedFile;
  String? _errorMsg;

  Map<String, dynamic> _status = {
    'state':         'idle',
    'progress':      0,
    'current_frame': 0,
    'total_frames':  0,
    'detections':    0,
    'message':       '',
  };

  // ── Live detections from Firestore ────────────────────────────────────────
  StreamSubscription<QuerySnapshot>? _alertSub;
  final List<Map<String, dynamic>> _liveAlerts = [];

  // ── Init / Dispose ────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _frameTicker = Timer.periodic(
        const Duration(milliseconds: 50), (_) => _fetchFrame());
    _statusTicker = Timer.periodic(
        const Duration(milliseconds: 400), (_) => _fetchStatus());
  }

  @override
  void dispose() {
    _disposed = true;
    _frameTicker?.cancel();
    _statusTicker?.cancel();
    _alertSub?.cancel();
    _client.close();
    _locationCtrl.dispose();
    _floorCtrl.dispose();
    super.dispose();
  }

  // ── Frame polling ─────────────────────────────────────────────────────────

  Future<void> _fetchFrame() async {
    if (_frameFetching || _disposed) return;
    _frameFetching = true;
    try {
      final res = await _client
          .get(Uri.parse('$_serverUrl/'))
          .timeout(const Duration(seconds: 2));
      if (res.statusCode == 200 && !_disposed && mounted) {
        setState(() {
          _frame          = res.bodyBytes;
          _frameConnected = true;
        });
      }
    } catch (_) {
      if (!_disposed && mounted && _frameConnected) {
        setState(() => _frameConnected = false);
      }
    } finally {
      _frameFetching = false;
    }
  }

  Future<void> _fetchStatus() async {
    if (_disposed) return;
    try {
      final res = await _client
          .get(Uri.parse('$_serverUrl/status'))
          .timeout(const Duration(seconds: 2));
      if (res.statusCode == 200 && !_disposed && mounted) {
        final decoded = json.decode(res.body);
        if (decoded is Map<String, dynamic>) {
          final serverState = decoded['state'] as String? ?? 'idle';
          setState(() {
            _status = decoded;
            // Auto-advance phase based on server state
            if (_phase == 'uploading' && serverState == 'processing') {
              _phase = 'processing';
            } else if (_phase == 'processing' && serverState == 'done') {
              _phase = 'done';
            } else if (serverState == 'error' && _phase != 'setup') {
              _phase = 'error';
            }
          });
        }
      }
    } catch (_) {}
  }

  // ── Firestore live alert listener ─────────────────────────────────────────

  void _startAlertListener(int sinceMillis) {
    _alertSub?.cancel();
    _liveAlerts.clear();
    _alertSub = _db
        .collection('alerts')
        .where('timestampMillis', isGreaterThanOrEqualTo: sinceMillis)
        .orderBy('timestampMillis', descending: true)
        .snapshots()
        .listen((snap) {
      if (_disposed || !mounted) return;
      setState(() {
        _liveAlerts
          ..clear()
          ..addAll(snap.docs.map((d) => d.data() as Map<String, dynamic>));
      });
    }, onError: (_) {});
  }

  // ── Upload ────────────────────────────────────────────────────────────────

  Future<void> _pickAndUpload() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.video,
      allowMultiple: false,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    final picked = result.files.first;
    final bytes  = picked.bytes;
    if (bytes == null) {
      setState(() {
        _phase    = 'error';
        _errorMsg = 'Could not read the selected file.';
      });
      return;
    }

    final uploadStart = DateTime.now().millisecondsSinceEpoch;

    setState(() {
      _phase        = 'uploading';
      _selectedFile = picked.name;
      _errorMsg     = null;
      _frame        = null;
      _frameConnected = false;
      _liveAlerts.clear();
    });

    _startAlertListener(uploadStart);

    try {
      final req = http.Request('POST', Uri.parse('$_serverUrl/upload'))
        ..headers['Content-Type']  = 'application/octet-stream'
        ..headers['X-Filename']    = picked.name
        ..headers['X-Camera-Name'] = _selectedCamera
        ..headers['X-Location']    = _locationCtrl.text.trim()
        ..headers['X-Floor']       = _floorCtrl.text.trim()
        ..bodyBytes = bytes;

      final streamed = await req.send().timeout(const Duration(minutes: 5));
      final resp     = await http.Response.fromStream(streamed);

      if (!mounted) return;

      if (resp.statusCode == 200) {
        setState(() => _phase = 'processing');
      } else if (resp.statusCode == 409) {
        setState(() {
          _phase    = 'error';
          _errorMsg = 'A video is already being processed. Please wait.';
        });
      } else {
        setState(() {
          _phase    = 'error';
          _errorMsg = 'Upload failed (HTTP ${resp.statusCode}).';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase    = 'error';
        _errorMsg =
            'Cannot reach the video detection server.\n'
            'Make sure python video_detector.py is running, then '
            'tap the server URL bar above to verify the address.';
      });
    }
  }

  void _reset() {
    _alertSub?.cancel();
    setState(() {
      _phase        = 'setup';
      _selectedFile = null;
      _errorMsg     = null;
      _frame        = null;
      _frameConnected = false;
      _liveAlerts.clear();
      _status = {
        'state': 'idle', 'progress': 0,
        'current_frame': 0, 'total_frames': 0, 'detections': 0, 'message': '',
      };
    });
  }

  // ── Derived ───────────────────────────────────────────────────────────────

  int    get _progress => (_status['progress']      as num? ?? 0).toInt();
  int    get _curFrame => (_status['current_frame'] as num? ?? 0).toInt();
  int    get _totFrame => (_status['total_frames']  as num? ?? 0).toInt();
  int    get _detCount => (_status['detections']    as num? ?? 0).toInt();
  String get _message  => _status['message']        as String? ?? '';

  // ── Server URL dialog ─────────────────────────────────────────────────────

  Future<void> _editServer() async {
    final ctrl   = TextEditingController(text: _serverUrl);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: _kBorder),
        ),
        title: const Text('Server URL',
            style: TextStyle(color: Colors.white, fontSize: 15)),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: _inputDecor('http://127.0.0.1:8766'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel',
                  style: TextStyle(color: _kMuted))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _kBlue),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (result != null && result.isNotEmpty) {
      setState(() {
        _serverUrl      = result;
        _frameConnected = false;
        _frame          = null;
      });
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Build
  // ═══════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildServerBar(),
          const SizedBox(height: 12),

          // ── Setup phase ────────────────────────────────────────────────────
          if (_phase == 'setup') ...[
            _buildCameraCard(),
            const SizedBox(height: 12),
            _buildUploadButton(),
          ],

          // ── Uploading / Processing / Done / Error ──────────────────────────
          if (_phase != 'setup') ...[
            _buildFrameViewer(),
            const SizedBox(height: 12),
            _buildStatusBanner(),

            if (_phase == 'processing') ...[
              const SizedBox(height: 12),
              _buildProgressBar(),
            ],

            const SizedBox(height: 12),
            _buildLiveDetections(),

            if (_phase == 'done' || _phase == 'error') ...[
              const SizedBox(height: 12),
              _buildResetButton(),
            ],
          ],

          const SizedBox(height: 24),
        ],
      ),
    );
  }

  // ── Server bar ────────────────────────────────────────────────────────────

  Widget _buildServerBar() {
    return GestureDetector(
      onTap: _editServer,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: _kCard,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _kBorder),
        ),
        child: Row(
          children: [
            const Icon(Icons.dns_outlined, color: _kMuted, size: 13),
            const SizedBox(width: 7),
            Expanded(
              child: Text(_serverUrl,
                  style: const TextStyle(color: _kMuted, fontSize: 11),
                  overflow: TextOverflow.ellipsis),
            ),
            const Icon(Icons.edit_outlined, color: _kDim, size: 13),
          ],
        ),
      ),
    );
  }

  // ── Camera config card ────────────────────────────────────────────────────

  Widget _buildCameraCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title
          const Row(
            children: [
              Icon(Icons.videocam_outlined, color: _kBlue, size: 16),
              SizedBox(width: 8),
              Text('Camera & Location',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 14),

          // Camera dropdown
          _Label('Select Camera'),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            value: _selectedCamera,
            dropdownColor: _kBg,
            iconEnabledColor: _kMuted,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: _inputDecor('Choose camera'),
            items: _cameraList
                .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _selectedCamera = v);
            },
          ),
          const SizedBox(height: 12),

          // Location + Floor row
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Label('Location'),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _locationCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: _inputDecor('e.g. Main Entrance'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 110,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Label('Floor'),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _floorCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: _inputDecor('Floor 1'),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Info row
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _kBlue.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _kBlue.withValues(alpha: 0.2)),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, color: _kBlue, size: 13),
                SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Camera info is attached to every detected weapon alert and '
                    'visible to all security guards in real time.',
                    style: TextStyle(color: _kMuted, fontSize: 11, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Upload button (setup phase) ───────────────────────────────────────────

  Widget _buildUploadButton() {
    return SizedBox(
      height: 54,
      child: ElevatedButton.icon(
        onPressed: _pickAndUpload,
        icon: const Icon(Icons.upload_file_outlined,
            color: Colors.white, size: 20),
        label: const Text(
          'Select Video & Start Analysis',
          style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: _kBlue,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12)),
          elevation: 0,
        ),
      ),
    );
  }

  // ── Frame viewer ──────────────────────────────────────────────────────────

  Widget _buildFrameViewer() {
    final hasWeapon = _liveAlerts.isNotEmpty || _detCount > 0;
    return Container(
      decoration: BoxDecoration(
        color: _kBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _frameConnected && hasWeapon
              ? _kRed.withValues(alpha: 0.7)
              : _frameConnected
                  ? _kBorder
                  : const Color(0xFF21262D),
          width: hasWeapon && _frameConnected ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        children: [
          _frameConnected && _frame != null
              ? AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Image.memory(
                    _frame!,
                    gaplessPlayback: true,
                    fit: BoxFit.contain,
                  ),
                )
              : _buildFramePlaceholder(),

          // Camera label overlay
          if (_frameConnected)
            Positioned(
              top: 8, left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _selectedCamera,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ),

          // LIVE badge
          if (_phase == 'processing')
            Positioned(
              top: 8, right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _kRed,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.fiber_manual_record,
                        color: Colors.white, size: 8),
                    SizedBox(width: 4),
                    Text('LIVE',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFramePlaceholder() {
    String text;
    String sub;
    IconData icon;
    switch (_phase) {
      case 'uploading':
        icon = Icons.upload_outlined;
        text = 'Uploading video…';
        sub  = 'Please wait while the file is sent to the server';
        break;
      case 'processing':
        icon = Icons.hourglass_empty_outlined;
        text = 'Connecting to stream…';
        sub  = 'Annotated frames will appear here shortly';
        break;
      default:
        icon = Icons.video_library_outlined;
        text = 'No video playing';
        sub  = '';
    }
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (_phase == 'uploading')
            const CircularProgressIndicator(color: _kBlue, strokeWidth: 2)
          else
            Icon(icon, color: _kDim, size: 44),
          const SizedBox(height: 12),
          Text(text,
              style: const TextStyle(color: _kMuted, fontSize: 13)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(sub,
                style: const TextStyle(color: _kDim, fontSize: 11)),
          ],
        ],
      ),
    );
  }

  // ── Status banner ─────────────────────────────────────────────────────────

  Widget _buildStatusBanner() {
    Color   color;
    String  label;
    String  msg;
    IconData statusIcon;

    switch (_phase) {
      case 'uploading':
        color = _kBlue;   label = 'UPLOADING';
        statusIcon = Icons.upload_outlined;
        msg = _selectedFile ?? 'Sending video to server…';
        break;
      case 'processing':
        color = _kYellow; label = 'PROCESSING';
        statusIcon = Icons.analytics_outlined;
        msg = _message.isNotEmpty ? _message : 'Analysing video for weapons…';
        break;
      case 'done':
        color = _detCount > 0 ? _kRed : _kGreen;
        label = 'COMPLETE';
        statusIcon = _detCount > 0
            ? Icons.warning_amber_outlined
            : Icons.verified_user_outlined;
        msg = _detCount > 0
            ? '$_detCount weapon detection${_detCount == 1 ? '' : 's'} found — alerts sent to all guards'
            : 'Analysis complete — no weapons detected';
        break;
      case 'error':
        color = _kRed;    label = 'ERROR';
        statusIcon = Icons.error_outline;
        msg = _errorMsg ?? 'An error occurred.';
        break;
      default:
        color = _kMuted;  label = 'IDLE';
        statusIcon = Icons.hourglass_empty;
        msg = '';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(statusIcon, color: color, size: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(
                        color: color,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.5)),
                const SizedBox(height: 3),
                Text(msg,
                    style: const TextStyle(
                        color: _kMuted, fontSize: 12, height: 1.4)),
              ],
            ),
          ),
          if (_phase == 'done')
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: color.withValues(alpha: 0.5)),
              ),
              child: Text(
                _detCount > 0
                    ? '$_detCount WEAPON${_detCount == 1 ? '' : 'S'}'
                    : 'ALL CLEAR',
                style: TextStyle(
                    color: color,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8),
              ),
            ),
        ],
      ),
    );
  }

  // ── Progress bar ──────────────────────────────────────────────────────────

  Widget _buildProgressBar() {
    final pct = _progress.clamp(0, 100) / 100.0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.movie_filter_outlined, color: _kBlue, size: 14),
              const SizedBox(width: 8),
              Text(
                _totFrame > 0
                    ? 'Frame $_curFrame of $_totFrame'
                    : 'Frame $_curFrame',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text('$_progress%',
                  style: const TextStyle(
                      color: _kBlue,
                      fontSize: 12,
                      fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: pct,
              backgroundColor: const Color(0xFF21262D),
              valueColor: const AlwaysStoppedAnimation<Color>(_kBlue),
              minHeight: 6,
            ),
          ),
        ],
      ),
    );
  }

  // ── Live detections list ──────────────────────────────────────────────────

  Widget _buildLiveDetections() {
    return Container(
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_outlined,
                    color: _kRed, size: 16),
                const SizedBox(width: 8),
                const Text('Weapon Detections',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                const Spacer(),
                // Spinner while processing
                if (_phase == 'processing') ...[
                  const SizedBox(
                    width: 12, height: 12,
                    child: CircularProgressIndicator(
                        color: _kBlue, strokeWidth: 1.5),
                  ),
                  const SizedBox(width: 8),
                ],
                // Count badge
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: _liveAlerts.isNotEmpty
                        ? _kRed.withValues(alpha: 0.15)
                        : const Color(0xFF21262D),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _liveAlerts.isNotEmpty
                          ? _kRed.withValues(alpha: 0.4)
                          : const Color(0xFF30363D),
                    ),
                  ),
                  child: Text(
                    '${_liveAlerts.length} detected',
                    style: TextStyle(
                        color: _liveAlerts.isNotEmpty ? _kRed : _kMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          const Divider(color: Color(0xFF21262D), height: 1),

          if (_liveAlerts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Column(
                children: [
                  Icon(
                    _phase == 'done'
                        ? Icons.verified_user_outlined
                        : Icons.radar,
                    color: _phase == 'done' ? _kGreen : _kDim,
                    size: 32,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _phase == 'done'
                        ? 'No weapons detected'
                        : 'Monitoring for weapons…',
                    style: const TextStyle(color: _kMuted, fontSize: 12),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _liveAlerts.length,
              separatorBuilder: (_, __) =>
                  const Divider(color: Color(0xFF21262D), height: 1),
              itemBuilder: (ctx, i) =>
                  _DetectionTile(data: _liveAlerts[i]),
            ),
        ],
      ),
    );
  }

  // ── Reset button ──────────────────────────────────────────────────────────

  Widget _buildResetButton() {
    return OutlinedButton.icon(
      onPressed: _reset,
      icon: const Icon(Icons.refresh, color: _kMuted, size: 18),
      label: const Text('Upload Another Video',
          style: TextStyle(color: _kMuted, fontSize: 14)),
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: _kBorder),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(vertical: 14),
      ),
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  InputDecoration _inputDecor(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: _kDim, fontSize: 12),
        filled: true,
        fillColor: _kBg,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kBorder)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kBorder)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kBlue)),
      );
}

// ── Field label ───────────────────────────────────────────────────────────────

class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
            color: _kMuted, fontSize: 11, fontWeight: FontWeight.w600),
      );
}

// ── Detection tile (real-time) ────────────────────────────────────────────────

class _DetectionTile extends StatelessWidget {
  final Map<String, dynamic> data;
  const _DetectionTile({required this.data});

  Color _levelColor(String l) {
    switch (l.toLowerCase()) {
      case 'critical': return _kRed;
      case 'high':     return _kOrange;
      case 'medium':   return _kYellow;
      default:         return _kGreen;
    }
  }

  IconData _weaponIcon(String w) {
    switch (w.toLowerCase()) {
      case 'gun':      return Icons.crisis_alert;
      case 'knife':    return Icons.colorize;
      case 'scissors': return Icons.content_cut;
      default:         return Icons.warning_amber;
    }
  }

  String _fmt(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    try {
      final dt = DateTime.parse(iso).toLocal();
      final h  = dt.hour.toString().padLeft(2, '0');
      final m  = dt.minute.toString().padLeft(2, '0');
      final s  = dt.second.toString().padLeft(2, '0');
      return '$h:$m:$s';
    } catch (_) { return iso; }
  }

  @override
  Widget build(BuildContext context) {
    final weapon     = data['weaponType']  as String? ?? '—';
    final threat     = data['threatLevel'] as String? ?? '—';
    final camera     = data['cameraName']  as String? ??
                       data['camera']      as String? ?? '';
    final floor      = data['floor']       as String? ?? '';
    final location   = data['location']    as String? ?? '';
    final ts         = data['timestamp']   as String? ?? '';
    final confidence = data['confidence']  as num?;
    final color      = _levelColor(threat);

    return Container(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Icon
          Container(
            width: 42, height: 42,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Icon(_weaponIcon(weapon), color: color, size: 20),
          ),
          const SizedBox(width: 12),

          // Info
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Weapon + threat + confidence
                Row(
                  children: [
                    Text(weapon,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 14)),
                    const SizedBox(width: 8),
                    _Pill(label: threat.toUpperCase(), color: color),
                    if (confidence != null) ...[
                      const SizedBox(width: 6),
                      _Pill(
                        label:
                            '${(confidence * 100).toStringAsFixed(0)}%',
                        color: _kMuted,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),

                // Location row
                Row(
                  children: [
                    if (camera.isNotEmpty) ...[
                      const Icon(Icons.videocam_outlined,
                          color: _kDim, size: 12),
                      const SizedBox(width: 4),
                      Text(camera,
                          style: const TextStyle(
                              color: _kMuted, fontSize: 11)),
                      const SizedBox(width: 8),
                    ],
                    if (floor.isNotEmpty) ...[
                      const Icon(Icons.layers_outlined,
                          color: _kDim, size: 12),
                      const SizedBox(width: 4),
                      Text(floor,
                          style: const TextStyle(
                              color: _kMuted, fontSize: 11)),
                      const SizedBox(width: 8),
                    ],
                    if (location.isNotEmpty) ...[
                      const Icon(Icons.location_on_outlined,
                          color: _kDim, size: 12),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(location,
                            style: const TextStyle(
                                color: _kMuted, fontSize: 11),
                            overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          // Time
          Text(_fmt(ts),
              style: const TextStyle(color: _kDim, fontSize: 10)),
        ],
      ),
    );
  }
}

// ── Pill badge ────────────────────────────────────────────────────────────────

class _Pill extends StatelessWidget {
  final String label;
  final Color  color;
  const _Pill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 9, fontWeight: FontWeight.w700)),
    );
  }
}
