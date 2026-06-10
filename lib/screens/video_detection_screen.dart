import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

// ── Theme constants ────────────────────────────────────────────────────────────
const _kBg      = Color(0xFF0A0E1A);
const _kCard    = Color(0xFF111827);
const _kBorder  = Color(0xFF1F2937);
const _kBlue    = Color(0xFF3B82F6);
const _kGreen   = Color(0xFF10B981);
const _kRed     = Color(0xFFEF4444);
const _kOrange  = Color(0xFFF97316);
const _kYellow  = Color(0xFFF59E0B);
const _kMuted   = Color(0xFF9CA3AF);
const _kDim     = Color(0xFF6B7280);
const _kSubdued = Color(0xFF4B5563);

const _kLiveUrl  = 'http://127.0.0.1:8765';
const _kVideoUrl = 'http://127.0.0.1:8766';

// ── Screen ─────────────────────────────────────────────────────────────────────

class VideoDetectionScreen extends StatefulWidget {
  const VideoDetectionScreen({super.key});

  @override
  State<VideoDetectionScreen> createState() => _VideoDetectionScreenState();
}

class _VideoDetectionScreenState extends State<VideoDetectionScreen>
    with SingleTickerProviderStateMixin {
  final _db     = FirebaseFirestore.instance;
  final _client = http.Client();

  // ── Camera list from Firestore ─────────────────────────────────────────────
  Map<String, List<String>> _floorCameras = {};
  List<String>              _floors       = [];
  String?                   _selectedFloor;
  String?                   _selectedCamera;
  bool                      _camerasLoaded = false;
  StreamSubscription<QuerySnapshot>? _camerasSub;

  // ── Monitoring state ───────────────────────────────────────────────────────
  bool   _isMonitoring   = false;
  bool   _disposed       = false;
  bool   _frameFetching  = false;
  bool   _frameConnected = false;
  Timer? _frameTicker;
  Timer? _statusTicker;

  // ── Live feed ──────────────────────────────────────────────────────────────
  Uint8List? _frame;

  // ── Backend status ─────────────────────────────────────────────────────────
  String _threatLevel      = 'None';
  int    _weaponsDetected  = 0;
  int    _personsDetected  = 0;
  double _fps              = 0.0;
  String _backendCamName   = '';

  // ── Alert banner ───────────────────────────────────────────────────────────
  bool                    _showBanner    = false;
  Map<String, dynamic>?   _bannerData;
  Timer?                  _bannerTimer;
  StreamSubscription<QuerySnapshot>? _alertSub;
  int                     _lastAlertMs   = 0;

  // ── Pulse animation for threat indicator ──────────────────────────────────
  late final AnimationController _pulseCtrl;
  late final Animation<double>   _pulseAnim;

  @override
  void initState() {
    super.initState();

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.4, end: 1.0).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );

    _loadCameras();
    _startStatusPoll();
    _startAlertListener();
  }

  @override
  void dispose() {
    _disposed = true;
    _pulseCtrl.dispose();
    _frameTicker?.cancel();
    _statusTicker?.cancel();
    _bannerTimer?.cancel();
    _alertSub?.cancel();
    _camerasSub?.cancel();
    _client.close();
    super.dispose();
  }

  // ── Camera loading ─────────────────────────────────────────────────────────

  void _loadCameras() {
    _camerasSub = _db
        .collection('locations')
        .orderBy('order')
        .snapshots()
        .listen((snap) {
      if (_disposed) return;
      final map = <String, List<String>>{};
      for (final doc in snap.docs) {
        final data  = doc.data();
        final floor = data['name']    as String? ?? '';
        final cams  = List<String>.from(data['cameras'] as List? ?? []);
        if (floor.isNotEmpty && cams.isNotEmpty) map[floor] = cams;
      }
      if (!mounted) return;
      setState(() {
        _floorCameras  = map;
        _floors        = map.keys.toList();
        _camerasLoaded = true;
        _validateSelection();
      });
    }, onError: (_) {
      if (mounted) setState(() => _camerasLoaded = true);
    });
  }

  void _validateSelection() {
    if (_selectedFloor == null && _floors.isNotEmpty) {
      _selectedFloor  = _floors.first;
      final cams      = _floorCameras[_selectedFloor] ?? [];
      _selectedCamera = cams.isNotEmpty ? cams.first : null;
      return;
    }
    if (_selectedFloor != null && !_floors.contains(_selectedFloor)) {
      _selectedFloor  = _floors.isNotEmpty ? _floors.first : null;
      _selectedCamera = null;
    }
    if (_selectedFloor != null && _selectedCamera != null) {
      final cams = _floorCameras[_selectedFloor!] ?? [];
      if (!cams.contains(_selectedCamera)) {
        _selectedCamera = cams.isNotEmpty ? cams.first : null;
      }
    }
  }

  // ── Monitoring control ─────────────────────────────────────────────────────

  void _startMonitoring() {
    if (_isMonitoring) return;
    setState(() => _isMonitoring = true);
    _frameTicker = Timer.periodic(
        const Duration(milliseconds: 50), (_) => _fetchFrame());
    _notifyBackendCameraSwitch();
  }

  void _stopMonitoring() {
    if (!_isMonitoring) return;
    _frameTicker?.cancel();
    _frameTicker = null;
    setState(() {
      _isMonitoring   = false;
      _frame          = null;
      _frameConnected = false;
    });
  }

  void _applyCamera() {
    if (_selectedFloor == null || _selectedCamera == null) return;
    final wasMonitoring = _isMonitoring;
    if (wasMonitoring) _stopMonitoring();
    _notifyBackendCameraSwitch();
    if (wasMonitoring) {
      Future.delayed(const Duration(milliseconds: 400), () {
        if (mounted && !_disposed) _startMonitoring();
      });
    }
  }

  Future<void> _notifyBackendCameraSwitch() async {
    if (_selectedFloor == null || _selectedCamera == null) return;
    final fullName = '$_selectedFloor - $_selectedCamera';
    final location = _selectedCamera!;

    // Compute a sequential webcam index from the ordered list
    int webcamIndex = 0;
    for (final floor in _floors) {
      final cams = _floorCameras[floor] ?? [];
      if (floor == _selectedFloor) {
        final ci = cams.indexOf(_selectedCamera!);
        webcamIndex += ci.clamp(0, cams.length - 1);
        break;
      }
      webcamIndex += cams.length;
    }

    try {
      await _client
          .post(
            Uri.parse('$_kLiveUrl/switch_camera'),
            headers: {'Content-Type': 'application/json'},
            body: json.encode({
              'webcamIndex': webcamIndex,
              'name':        fullName,
              'location':    location,
              'floor':       _selectedFloor,
            }),
          )
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  // ── Frame polling ──────────────────────────────────────────────────────────

  void _startStatusPoll() {
    _statusTicker = Timer.periodic(
        const Duration(milliseconds: 500), (_) => _fetchStatus());
  }

  Future<void> _fetchFrame() async {
    if (_frameFetching || _disposed) return;
    _frameFetching = true;
    try {
      final res = await _client
          .get(Uri.parse('$_kLiveUrl/'))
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
          .get(Uri.parse('$_kLiveUrl/status'))
          .timeout(const Duration(seconds: 2));
      if (res.statusCode == 200 && !_disposed && mounted) {
        final d = json.decode(res.body) as Map<String, dynamic>;
        setState(() {
          _threatLevel     = d['threat_level']  as String? ?? 'None';
          _weaponsDetected = (d['weapon_count'] as num? ?? 0).toInt();
          _personsDetected = (d['person_count'] as num? ?? 0).toInt();
          _fps             = (d['fps']          as num? ?? 0.0).toDouble();
          _backendCamName  = d['camera_name']   as String? ?? '';
        });
      }
    } catch (_) {}
  }

  // ── Alert listener (for banner) ────────────────────────────────────────────

  void _startAlertListener() {
    final startMs = DateTime.now().millisecondsSinceEpoch;
    _alertSub = _db
        .collection('alerts')
        .where('timestampMillis', isGreaterThan: startMs)
        .orderBy('timestampMillis', descending: true)
        .limit(5)
        .snapshots()
        .listen((snap) {
      if (_disposed || !mounted || snap.docs.isEmpty) return;
      final latest = snap.docs.first.data();
      final ms     = (latest['timestampMillis'] as num? ?? 0).toInt();
      if (ms > _lastAlertMs) {
        _lastAlertMs = ms;
        _triggerBanner(latest);
      }
    }, onError: (_) {});
  }

  void _triggerBanner(Map<String, dynamic> alert) {
    if (!mounted) return;
    _bannerTimer?.cancel();
    setState(() {
      _showBanner = true;
      _bannerData = alert;
    });
    _bannerTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _showBanner = false);
    });
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  String get _selectedFullName {
    if (_selectedFloor == null || _selectedCamera == null) return '';
    return '$_selectedFloor - $_selectedCamera';
  }

  Color _threatColor(String level) {
    switch (level.toLowerCase()) {
      case 'critical': return _kRed;
      case 'high':     return _kOrange;
      case 'medium':   return _kYellow;
      case 'low':      return _kGreen;
      default:         return _kDim;
    }
  }

  String _formatAlertTime(dynamic ts) {
    if (ts == null) return '';
    try {
      final dt = DateTime.parse(ts.toString()).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:'
             '${dt.minute.toString().padLeft(2, '0')}:'
             '${dt.second.toString().padLeft(2, '0')}';
    } catch (_) {
      return ts.toString();
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Build
  // ═══════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final hasThreat  = _threatLevel != 'None' && _threatLevel.isNotEmpty
        && _weaponsDetected > 0;

    return Scaffold(
      backgroundColor: _kBg,
      body: Column(
        children: [
          // Alert banner (slides in when weapon detected)
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            child: _showBanner && _bannerData != null
                ? _buildAlertBanner()
                : const SizedBox.shrink(),
          ),

          // Main content
          Expanded(
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                final wide = constraints.maxWidth >= 680;
                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Left: live feed
                      Expanded(
                        flex: 3,
                        child: _buildLiveFeed(hasThreat),
                      ),
                      // Right: side panel
                      Container(
                        width: 280,
                        decoration: const BoxDecoration(
                          color: Color(0xFF0D1421),
                          border: Border(
                              left: BorderSide(color: _kBorder)),
                        ),
                        child: _buildSidePanel(),
                      ),
                    ],
                  );
                }
                // Narrow layout: stack vertically
                return Column(children: [
                  SizedBox(
                    height: 220,
                    child: _buildLiveFeed(hasThreat),
                  ),
                  Expanded(child: SingleChildScrollView(
                    child: _buildSidePanel(),
                  )),
                ]);
              },
            ),
          ),
        ],
      ),
    );
  }

  // ── Alert banner ───────────────────────────────────────────────────────────

  Widget _buildAlertBanner() {
    final d       = _bannerData!;
    final weapon  = d['weaponType']  as String? ?? 'Weapon';
    final person  = d['personId']    as String? ?? '';
    final threat  = d['threatLevel'] as String? ?? 'Unknown';
    final ts      = _formatAlertTime(d['timestamp']);
    final color   = _threatColor(threat);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border(bottom: BorderSide(color: color.withValues(alpha: 0.4))),
      ),
      child: Row(
        children: [
          FadeTransition(
            opacity: _pulseAnim,
            child: Container(
              width: 8, height: 8,
              decoration: BoxDecoration(
                color: color, shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 8)
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Icon(Icons.warning_amber_rounded, color: color, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(color: color, fontSize: 12,
                    fontWeight: FontWeight.w700, letterSpacing: 0.3),
                children: [
                  const TextSpan(text: 'WEAPON DETECTED: '),
                  TextSpan(text: weapon,
                      style: const TextStyle(fontWeight: FontWeight.w900)),
                  if (person.isNotEmpty)
                    TextSpan(text: '  ·  $person'),
                  TextSpan(text: '  ·  $threat'),
                  if (ts.isNotEmpty)
                    TextSpan(text: '  ·  $ts',
                        style: TextStyle(color: color.withValues(alpha: 0.7),
                            fontWeight: FontWeight.w500)),
                ],
              ),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _showBanner = false),
            child: Icon(Icons.close_rounded, color: color, size: 16),
          ),
        ],
      ),
    );
  }

  // ── Live feed area ─────────────────────────────────────────────────────────

  Widget _buildLiveFeed(bool hasThreat) {
    return Container(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Frame or placeholder
          _isMonitoring && _frame != null
              ? Image.memory(
                  _frame!,
                  gaplessPlayback: true,
                  fit: BoxFit.contain,
                )
              : _buildFeedPlaceholder(),

          // Threat border glow
          if (hasThreat && _isMonitoring)
            Positioned.fill(
              child: FadeTransition(
                opacity: _pulseAnim,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                        color: _threatColor(_threatLevel).withValues(alpha: 0.6),
                        width: 3),
                  ),
                ),
              ),
            ),

          // Top-left: connection status
          if (_isMonitoring)
            Positioned(
              top: 12, left: 12,
              child: _buildConnectionBadge(),
            ),

          // Top-right: REC badge
          if (_isMonitoring && _frameConnected)
            Positioned(
              top: 12, right: 12,
              child: _buildRecBadge(),
            ),

          // Bottom gradient bar
          if (_isMonitoring)
            Positioned(
              bottom: 0, left: 0, right: 0,
              child: _buildFeedFooter(),
            ),
        ],
      ),
    );
  }

  Widget _buildFeedPlaceholder() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72, height: 72,
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _kBorder),
            ),
            child: const Icon(Icons.videocam_off_outlined,
                color: _kSubdued, size: 36),
          ),
          const SizedBox(height: 16),
          const Text(
            'MONITORING INACTIVE',
            style: TextStyle(
              color: _kDim, fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Select a camera and press Start Monitoring',
            style: TextStyle(color: _kSubdued, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectionBadge() {
    final connected = _frameConnected;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: _kBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7, height: 7,
            decoration: BoxDecoration(
              color: connected ? _kGreen : _kDim,
              shape: BoxShape.circle,
              boxShadow: connected
                  ? [BoxShadow(color: _kGreen.withValues(alpha: 0.6), blurRadius: 5)]
                  : null,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            connected ? 'LIVE' : 'CONNECTING…',
            style: TextStyle(
              color:       connected ? _kGreen : _kDim,
              fontSize:    10,
              fontWeight:  FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: _kRed.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(4),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.fiber_manual_record, color: Colors.white, size: 8),
          SizedBox(width: 4),
          Text('REC',
              style: TextStyle(
                  color: Colors.white, fontSize: 10,
                  fontWeight: FontWeight.w900, letterSpacing: 1.2)),
        ],
      ),
    );
  }

  Widget _buildFeedFooter() {
    final name = _selectedFullName.isNotEmpty
        ? _selectedFullName
        : _backendCamName;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withValues(alpha: 0.85),
            Colors.transparent,
          ],
        ),
      ),
      child: Row(
        children: [
          if (name.isNotEmpty) ...[
            const Icon(Icons.location_on_outlined,
                color: _kMuted, size: 12),
            const SizedBox(width: 4),
            Text(name,
                style: const TextStyle(color: _kMuted, fontSize: 11)),
          ],
          const Spacer(),
          if (_fps > 0)
            Text(
              '${_fps.toStringAsFixed(0)} FPS',
              style: const TextStyle(color: _kDim, fontSize: 10),
            ),
        ],
      ),
    );
  }

  // ── Side panel ─────────────────────────────────────────────────────────────

  Widget _buildSidePanel() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeaderCard(),
          const SizedBox(height: 12),
          _buildCameraCard(),
          const SizedBox(height: 12),
          _buildStatsCard(),
          const SizedBox(height: 12),
          _buildControlsCard(),
        ],
      ),
    );
  }

  Widget _buildHeaderCard() {
    final monColor = _isMonitoring ? _kGreen : _kDim;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'VIDEO ANALYSIS',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 3),
              Row(children: [
                Container(
                  width: 6, height: 6,
                  decoration: BoxDecoration(
                    color: monColor, shape: BoxShape.circle,
                    boxShadow: _isMonitoring
                        ? [BoxShadow(
                            color: _kGreen.withValues(alpha: 0.6),
                            blurRadius: 5)]
                        : null,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  _isMonitoring ? 'Monitoring Active' : 'Monitoring Inactive',
                  style: TextStyle(color: monColor, fontSize: 10),
                ),
              ]),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCameraCard() {
    final floorCams = _floorCameras[_selectedFloor ?? ''] ?? [];
    final connected = _frameConnected && _isMonitoring;

    return _Card(
      title: 'CAMERA',
      icon: Icons.videocam_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Floor selector
          _FieldLabel('Floor'),
          const SizedBox(height: 5),
          if (!_camerasLoaded)
            _loadingRow()
          else if (_floors.isEmpty)
            _noCamerasNote()
          else
            _StyledDropdown<String>(
              value: _selectedFloor,
              items: _floors,
              onChanged: (v) {
                if (v == null) return;
                final cams = _floorCameras[v] ?? [];
                setState(() {
                  _selectedFloor  = v;
                  _selectedCamera = cams.isNotEmpty ? cams.first : null;
                });
              },
            ),

          const SizedBox(height: 10),

          // Camera selector
          _FieldLabel('Camera / Location'),
          const SizedBox(height: 5),
          if (floorCams.isEmpty)
            const SizedBox.shrink()
          else
            _StyledDropdown<String>(
              value: floorCams.contains(_selectedCamera)
                  ? _selectedCamera
                  : null,
              items: floorCams,
              onChanged: (v) {
                if (v == null) return;
                setState(() => _selectedCamera = v);
              },
            ),

          const SizedBox(height: 12),

          // Location + online status row
          Row(children: [
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _FieldLabel('Status'),
                const SizedBox(height: 4),
                Row(children: [
                  Container(
                    width: 7, height: 7,
                    decoration: BoxDecoration(
                      color: connected ? _kGreen : _kDim,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    connected ? 'Online' : 'Offline',
                    style: TextStyle(
                      color: connected ? _kGreen : _kDim,
                      fontSize: 12,
                    ),
                  ),
                ]),
              ],
            )),
          ]),
        ],
      ),
    );
  }

  Widget _buildStatsCard() {
    final tc = _threatColor(_threatLevel);
    final activeThreat = _threatLevel != 'None'
        && _threatLevel.isNotEmpty && _weaponsDetected > 0;

    return _Card(
      title: 'DETECTION STATS',
      icon: Icons.analytics_outlined,
      child: Column(children: [
        _StatRow(
          label: 'Persons Detected',
          value: '$_personsDetected',
          icon: Icons.people_outline,
          color: _kBlue,
        ),
        const SizedBox(height: 10),
        _StatRow(
          label: 'Weapons Detected',
          value: '$_weaponsDetected',
          icon: Icons.crisis_alert_outlined,
          color: _weaponsDetected > 0 ? _kRed : _kDim,
        ),
        const SizedBox(height: 10),
        Row(children: [
          Icon(Icons.shield_outlined,
              color: activeThreat ? tc : _kDim, size: 14),
          const SizedBox(width: 8),
          const Text('Threat Level',
              style: TextStyle(color: _kMuted, fontSize: 12)),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: tc.withValues(alpha: activeThreat ? 0.15 : 0.07),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: tc.withValues(alpha: activeThreat ? 0.5 : 0.2)),
            ),
            child: Text(
              activeThreat ? _threatLevel.toUpperCase() : 'CLEAR',
              style: TextStyle(
                color: activeThreat ? tc : _kDim,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
              ),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _buildControlsCard() {
    final canStart = _selectedCamera != null && !_isMonitoring;
    final canStop  = _isMonitoring;
    final canApply = _selectedCamera != null;

    return _Card(
      title: 'CONTROLS',
      icon: Icons.settings_remote_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Start Monitoring
          ElevatedButton.icon(
            onPressed: canStart ? _startMonitoring : null,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('Start Monitoring',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            style: ElevatedButton.styleFrom(
              backgroundColor:
                  canStart ? _kGreen : const Color(0xFF1C2A1E),
              foregroundColor:
                  canStart ? Colors.white : _kSubdued,
              disabledBackgroundColor: const Color(0xFF1C2A1E),
              disabledForegroundColor: _kSubdued,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
          ),
          const SizedBox(height: 8),

          // Stop Monitoring
          ElevatedButton.icon(
            onPressed: canStop ? _stopMonitoring : null,
            icon: const Icon(Icons.stop_rounded, size: 18),
            label: const Text('Stop Monitoring',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            style: ElevatedButton.styleFrom(
              backgroundColor:
                  canStop ? _kRed : const Color(0xFF2A1C1C),
              foregroundColor:
                  canStop ? Colors.white : _kSubdued,
              disabledBackgroundColor: const Color(0xFF2A1C1C),
              disabledForegroundColor: _kSubdued,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
          ),
          const SizedBox(height: 8),

          // Apply / Change Camera
          OutlinedButton.icon(
            onPressed: canApply ? _applyCamera : null,
            icon: const Icon(Icons.switch_camera_outlined, size: 18),
            label: const Text('Apply Camera',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            style: OutlinedButton.styleFrom(
              foregroundColor: _kBlue,
              side: BorderSide(
                  color: canApply
                      ? _kBlue.withValues(alpha: 0.6)
                      : _kBorder),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),

          const SizedBox(height: 12),
          const Divider(color: _kBorder, height: 1),
          const SizedBox(height: 12),

          // Video File Analysis
          ElevatedButton.icon(
            onPressed: _openVideoAnalysis,
            icon: const Icon(Icons.video_file_outlined, size: 18),
            label: const Text('Analyse Video File',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            style: ElevatedButton.styleFrom(
              backgroundColor: _kYellow,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
          ),
        ],
      ),
    );
  }

  // ── Video file analysis ────────────────────────────────────────────────────

  void _openVideoAnalysis() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _VideoAnalysisDialog(
        floor:          _selectedFloor,
        camera:         _selectedCamera,
        floorCameras:   _floorCameras,
        floors:         _floors,
      ),
    );
  }

  // ── Micro widgets ──────────────────────────────────────────────────────────

  Widget _loadingRow() => const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          SizedBox(
              width: 14, height: 14,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: _kBlue)),
          SizedBox(width: 10),
          Text('Loading cameras…',
              style: TextStyle(color: _kDim, fontSize: 12)),
        ]),
      );

  Widget _noCamerasNote() => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: _kCard,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _kBorder),
        ),
        child: const Text(
          'No cameras found. Add cameras in Manage Cameras.',
          style: TextStyle(color: _kDim, fontSize: 11, height: 1.4),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════════
// Reusable local widgets
// ═══════════════════════════════════════════════════════════════════════════════

class _Card extends StatelessWidget {
  final String  title;
  final IconData icon;
  final Widget  child;
  const _Card({
    required this.title,
    required this.icon,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, color: _kDim, size: 13),
            const SizedBox(width: 6),
            Text(
              title,
              style: const TextStyle(
                color: _kDim,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
          ]),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);
  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
            color: _kDim, fontSize: 10, fontWeight: FontWeight.w600),
      );
}

class _StyledDropdown<T> extends StatelessWidget {
  final T?              value;
  final List<T>         items;
  final ValueChanged<T?> onChanged;
  const _StyledDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<T>(
      initialValue: value,
      dropdownColor: const Color(0xFF0D1117),
      iconEnabledColor: _kDim,
      isExpanded: true,
      style: const TextStyle(color: Colors.white, fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        filled: true,
        fillColor: const Color(0xFF0D1117),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: const BorderSide(color: _kBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: const BorderSide(color: _kBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: const BorderSide(color: _kBlue),
        ),
      ),
      items: items
          .map((v) => DropdownMenuItem<T>(
                value: v,
                child: Text(v.toString(),
                    overflow: TextOverflow.ellipsis),
              ))
          .toList(),
      onChanged: onChanged,
    );
  }
}

class _StatRow extends StatelessWidget {
  final String  label;
  final String  value;
  final IconData icon;
  final Color   color;
  const _StatRow({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Icon(icon, color: color, size: 14),
      const SizedBox(width: 8),
      Expanded(
        child: Text(label,
            style: const TextStyle(color: _kMuted, fontSize: 12)),
      ),
      Text(value,
          style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold)),
    ]);
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Video File Analysis Dialog
// ══════════════════════════════════════════════════════════════════════════════

class _VideoAnalysisDialog extends StatefulWidget {
  final String?                    floor;
  final String?                    camera;
  final Map<String, List<String>>  floorCameras;
  final List<String>               floors;

  const _VideoAnalysisDialog({
    required this.floor,
    required this.camera,
    required this.floorCameras,
    required this.floors,
  });

  @override
  State<_VideoAnalysisDialog> createState() => _VideoAnalysisDialogState();
}

class _VideoAnalysisDialogState extends State<_VideoAnalysisDialog> {
  final _client = http.Client();
  final _db     = FirebaseFirestore.instance;

  // Camera selection (inherits from parent, user can change)
  late String? _selectedFloor;
  late String? _selectedCamera;

  // File
  PlatformFile? _pickedFile;

  // Phase: setup | uploading | processing | done | error
  String  _phase    = 'setup';
  String? _errorMsg;

  // Backend status
  Map<String, dynamic> _status = {
    'state': 'idle', 'progress': 0,
    'current_frame': 0, 'total_frames': 0,
    'detections': 0, 'message': '',
    'last_detection': null,
  };

  // Live frame
  Uint8List? _frame;
  bool _frameConnected = false;
  bool _frameFetching  = false;
  bool _disposed       = false;

  // Live alerts during processing
  StreamSubscription<QuerySnapshot>? _alertSub;
  final List<Map<String, dynamic>> _liveAlerts = [];

  Timer? _frameTicker;
  Timer? _statusTicker;

  @override
  void initState() {
    super.initState();
    _selectedFloor  = widget.floor;
    _selectedCamera = widget.camera;
    _frameTicker  = Timer.periodic(
        const Duration(milliseconds: 50),  (_) => _fetchFrame());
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
    super.dispose();
  }

  // ── Camera helpers ─────────────────────────────────────────────────────────

  String get _camLocKey {
    if (_selectedFloor == null || _selectedCamera == null) return '';
    return '$_selectedFloor - $_selectedCamera';
  }

  List<String> get _currentFloorCams =>
      widget.floorCameras[_selectedFloor ?? ''] ?? [];

  // ── File picker ────────────────────────────────────────────────────────────

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.video,
      allowMultiple: false,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first;
    if (picked.bytes == null) {
      setState(() => _errorMsg = 'Could not read the selected file.');
      return;
    }
    setState(() {
      _pickedFile = picked;
      _errorMsg   = null;
    });
  }

  // ── Upload ─────────────────────────────────────────────────────────────────

  Future<void> _startAnalysis() async {
    final picked = _pickedFile;
    if (picked == null || picked.bytes == null) return;

    final uploadStart = DateTime.now().millisecondsSinceEpoch;

    setState(() {
      _phase          = 'uploading';
      _errorMsg       = null;
      _frame          = null;
      _frameConnected = false;
      _liveAlerts.clear();
    });

    _startAlertListener(uploadStart);

    try {
      final req = http.Request('POST', Uri.parse('$_kVideoUrl/upload'))
        ..headers['Content-Type']  = 'application/octet-stream'
        ..headers['X-Filename']    = picked.name
        ..headers['X-Camera-Name'] = _camLocKey
        ..headers['X-Location']    = _selectedCamera ?? ''
        ..headers['X-Floor']       = _selectedFloor  ?? ''
        ..bodyBytes                = picked.bytes!;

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
        _errorMsg = 'Cannot reach the video analysis server.\n'
                    'Make sure video_detector.py is running (port 8766).';
      });
    }
  }

  // ── Frame + status polling ─────────────────────────────────────────────────

  Future<void> _fetchFrame() async {
    if (_frameFetching || _disposed) return;
    _frameFetching = true;
    try {
      final res = await _client
          .get(Uri.parse('$_kVideoUrl/'))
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
          .get(Uri.parse('$_kVideoUrl/status'))
          .timeout(const Duration(seconds: 2));
      if (res.statusCode == 200 && !_disposed && mounted) {
        final decoded = json.decode(res.body);
        if (decoded is Map<String, dynamic>) {
          final serverState = decoded['state'] as String? ?? 'idle';
          setState(() {
            _status = decoded;
            if (_phase == 'uploading' && serverState == 'processing') {
              _phase = 'processing';
            } else if (_phase == 'processing' &&
                (serverState == 'done' || serverState == 'completed')) {
              _phase = 'done';
            } else if (serverState == 'error' && _phase != 'setup') {
              _phase = 'error';
            }
          });
        }
      }
    } catch (_) {}
  }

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
          ..addAll(snap.docs
              .map((d) => d.data()));
      });
    }, onError: (_) {});
  }

  void _reset() {
    _alertSub?.cancel();
    setState(() {
      _phase          = 'setup';
      _pickedFile     = null;
      _errorMsg       = null;
      _frame          = null;
      _frameConnected = false;
      _liveAlerts.clear();
      _status = {
        'state': 'idle', 'progress': 0,
        'current_frame': 0, 'total_frames': 0,
        'detections': 0, 'message': '',
        'last_detection': null,
      };
    });
  }

  // ── Derived ────────────────────────────────────────────────────────────────

  int    get _progress => (_status['progress']      as num? ?? 0).toInt();
  int    get _curFrame => (_status['current_frame'] as num? ?? 0).toInt();
  int    get _totFrame => (_status['total_frames']  as num? ?? 0).toInt();
  int    get _detCount => (_status['detections']    as num? ?? 0).toInt();

  Color _levelColor(String l) {
    switch (l.toLowerCase()) {
      case 'critical': return _kRed;
      case 'high':     return _kOrange;
      case 'medium':   return _kYellow;
      default:         return _kGreen;
    }
  }

  String? get _activeThreatLevel {
    if (_liveAlerts.isNotEmpty) {
      return _liveAlerts.first['threatLevel'] as String?;
    }
    final det = _status['last_detection'];
    if (det is Map) return det['threatLevel'] as String?;
    return null;
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _kCard,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: _kBorder),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth:  900,
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        child: Column(children: [
          // ── Dialog header ──────────────────────────────────────────────
          _buildDialogHeader(),
          const Divider(color: Color(0xFF1F2937), height: 1),

          // ── Body ──────────────────────────────────────────────────────
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Setup phase: camera + file selection
                  if (_phase == 'setup') ...[
                    _buildCameraCard(),
                    const SizedBox(height: 12),
                    _buildFileCard(),
                    const SizedBox(height: 12),
                    _buildActionButtons(),
                    if (_errorMsg != null) ...[
                      const SizedBox(height: 10),
                      _buildErrorBanner(),
                    ],
                  ],

                  // Active phases: frame viewer
                  if (_phase != 'setup') ...[
                    _buildFrameViewer(),

                    if (_activeThreatLevel != null) ...[
                      const SizedBox(height: 12),
                      _buildThreatBanner(),
                    ],

                    if (_phase == 'processing') ...[
                      const SizedBox(height: 12),
                      _buildProgressBar(),
                    ],

                    if (_phase == 'done' || _phase == 'error') ...[
                      const SizedBox(height: 12),
                      _buildSummary(),
                      const SizedBox(height: 12),
                      _buildResetButton(),
                    ],

                    // Live alerts during processing
                    if (_liveAlerts.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _buildAlertsList(),
                    ],
                  ],

                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _buildDialogHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 12),
      child: Row(children: [
        const Icon(Icons.video_file_outlined, color: _kYellow, size: 20),
        const SizedBox(width: 10),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Video File Analysis',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700)),
              Text('Upload a recorded video for weapon detection',
                  style: TextStyle(color: _kDim, fontSize: 11)),
            ],
          ),
        ),
        if (_phase == 'processing')
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: _kRed.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kRed.withValues(alpha: 0.4)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.fiber_manual_record, color: _kRed, size: 7),
                SizedBox(width: 5),
                Text('ANALYSING',
                    style: TextStyle(
                        color: _kRed,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8)),
              ],
            ),
          ),
        IconButton(
          icon: const Icon(Icons.close, color: _kMuted, size: 20),
          onPressed: () => Navigator.pop(context),
          tooltip: 'Close',
        ),
      ]),
    );
  }

  // ── Camera card ────────────────────────────────────────────────────────────

  Widget _buildCameraCard() {
    final floorCams = _currentFloorCams;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1117),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.videocam_outlined, color: _kBlue, size: 14),
          SizedBox(width: 7),
          Text('CAMERA LOCATION',
              style: TextStyle(
                  color: _kDim,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1)),
        ]),
        const SizedBox(height: 12),

        if (widget.floors.isEmpty)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _kBorder),
            ),
            child: const Text(
              'No cameras configured. Add cameras in Manage Cameras.',
              style: TextStyle(color: _kDim, fontSize: 12),
            ),
          )
        else ...[
          Row(children: [
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Floor',
                    style: TextStyle(color: _kDim, fontSize: 10,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 5),
                _StyledDropdown<String>(
                  value: _selectedFloor,
                  items: widget.floors,
                  onChanged: (v) {
                    if (v == null) return;
                    final cams = widget.floorCameras[v] ?? [];
                    setState(() {
                      _selectedFloor  = v;
                      _selectedCamera = cams.isNotEmpty ? cams.first : null;
                    });
                  },
                ),
              ],
            )),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Camera',
                    style: TextStyle(color: _kDim, fontSize: 10,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 5),
                if (floorCams.isEmpty)
                  const SizedBox.shrink()
                else
                  _StyledDropdown<String>(
                    value: floorCams.contains(_selectedCamera)
                        ? _selectedCamera : null,
                    items: floorCams,
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _selectedCamera = v);
                    },
                  ),
              ],
            )),
          ]),
          if (_camLocKey.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(children: [
              const Icon(Icons.location_on_outlined,
                  color: _kDim, size: 13),
              const SizedBox(width: 5),
              Text(_camLocKey,
                  style: const TextStyle(color: _kMuted, fontSize: 12)),
            ]),
          ],
        ],
      ]),
    );
  }

  // ── File card ──────────────────────────────────────────────────────────────

  Widget _buildFileCard() {
    final has = _pickedFile != null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1117),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: has ? _kYellow.withValues(alpha: 0.4) : _kBorder,
        ),
      ),
      child: Row(children: [
        Container(
          width: 44, height: 44,
          decoration: BoxDecoration(
            color: has
                ? _kYellow.withValues(alpha: 0.1)
                : const Color(0xFF1F2937),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: has
                  ? _kYellow.withValues(alpha: 0.4) : _kBorder,
            ),
          ),
          child: Icon(
            has ? Icons.video_file_outlined : Icons.video_library_outlined,
            color: has ? _kYellow : _kDim, size: 22,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              has ? 'Video Selected' : 'No Video Selected',
              style: TextStyle(
                color: has ? Colors.white : _kMuted,
                fontSize: 13, fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              has ? _pickedFile!.name : 'Tap "Select Video" to choose a file',
              style: TextStyle(
                  color: has ? _kMuted : _kDim, fontSize: 11),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        )),
        if (has)
          GestureDetector(
            onTap: () => setState(() => _pickedFile = null),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(Icons.close, color: _kDim, size: 16),
            ),
          ),
      ]),
    );
  }

  // ── Action buttons ─────────────────────────────────────────────────────────

  Widget _buildActionButtons() {
    final canStart = _pickedFile != null && _selectedCamera != null;
    return Row(children: [
      Expanded(
        child: OutlinedButton.icon(
          onPressed: _pickFile,
          icon: const Icon(Icons.upload_file_outlined,
              color: _kBlue, size: 18),
          label: const Text('Select Video',
              style: TextStyle(
                  color: _kBlue, fontWeight: FontWeight.w600)),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            side: const BorderSide(color: _kBlue),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: ElevatedButton.icon(
          onPressed: canStart ? _startAnalysis : null,
          icon: Icon(Icons.play_circle_outline,
              color: canStart ? Colors.white : _kDim,
              size: 18),
          label: Text('Start Analysis',
              style: TextStyle(
                color: canStart ? Colors.white : _kDim,
                fontWeight: FontWeight.w700,
              )),
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            backgroundColor:
                canStart ? _kYellow : const Color(0xFF1F2937),
            disabledBackgroundColor: const Color(0xFF1F2937),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10)),
            elevation: 0,
          ),
        ),
      ),
    ]);
  }

  // ── Frame viewer ───────────────────────────────────────────────────────────

  Widget _buildFrameViewer() {
    final hasDetection = _liveAlerts.isNotEmpty || _detCount > 0;
    return Container(
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasDetection && _frameConnected
              ? _kRed.withValues(alpha: 0.6)
              : _kBorder,
          width: hasDetection && _frameConnected ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.hardEdge,
      child: Stack(children: [
        _frameConnected && _frame != null
            ? AspectRatio(
                aspectRatio: 16 / 9,
                child: Image.memory(
                    _frame!, gaplessPlayback: true,
                    fit: BoxFit.contain),
              )
            : _buildFramePlaceholder(),

        // Camera label
        if (_frameConnected && _camLocKey.isNotEmpty)
          Positioned(
            top: 8, left: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(_camLocKey,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600)),
            ),
          ),

        // Processing badge
        if (_phase == 'processing')
          Positioned(
            top: 8, right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: _kRed.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(5),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.fiber_manual_record,
                      color: Colors.white, size: 8),
                  SizedBox(width: 4),
                  Text('ANALYSING',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1)),
                ],
              ),
            ),
          ),
      ]),
    );
  }

  Widget _buildFramePlaceholder() {
    String text;
    IconData icon;
    bool loading = false;
    switch (_phase) {
      case 'uploading':
        icon = Icons.upload_outlined;
        text = 'Uploading video…';
        loading = true;
        break;
      case 'processing':
        icon = Icons.hourglass_empty_outlined;
        text = 'Connecting to stream…';
        break;
      default:
        icon = Icons.video_library_outlined;
        text = 'No video playing';
    }
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          loading
              ? const CircularProgressIndicator(
                  color: _kYellow, strokeWidth: 2)
              : Icon(icon, color: _kDim, size: 44),
          const SizedBox(height: 12),
          Text(text,
              style: const TextStyle(color: _kMuted, fontSize: 13)),
        ],
      ),
    );
  }

  // ── Threat banner ──────────────────────────────────────────────────────────

  Widget _buildThreatBanner() {
    final level = _activeThreatLevel ?? 'Low';
    final color = _levelColor(level);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(children: [
        Icon(Icons.shield_outlined, color: color, size: 16),
        const SizedBox(width: 8),
        Text('Threat Level Detected: ',
            style: TextStyle(color: _kMuted, fontSize: 12)),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.5)),
          ),
          child: Text(
            level.toUpperCase(),
            style: TextStyle(
                color: color,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8),
          ),
        ),
      ]),
    );
  }

  // ── Progress bar ───────────────────────────────────────────────────────────

  Widget _buildProgressBar() {
    final pct = _progress.clamp(0, 100) / 100.0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1117),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kBorder),
      ),
      child: Column(children: [
        Row(children: [
          const Icon(Icons.movie_filter_outlined,
              color: _kYellow, size: 14),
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
                  color: _kYellow,
                  fontSize: 12,
                  fontWeight: FontWeight.bold)),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct,
            backgroundColor: const Color(0xFF1F2937),
            valueColor:
                const AlwaysStoppedAnimation<Color>(_kYellow),
            minHeight: 6,
          ),
        ),
      ]),
    );
  }

  // ── Summary ────────────────────────────────────────────────────────────────

  Widget _buildSummary() {
    if (_phase == 'error') {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _kRed.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _kRed.withValues(alpha: 0.3)),
        ),
        child: Row(children: [
          const Icon(Icons.error_outline, color: _kRed, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_errorMsg ?? 'An error occurred.',
                style: const TextStyle(
                    color: _kMuted, fontSize: 12, height: 1.4)),
          ),
        ]),
      );
    }
    final count  = _detCount > 0 ? _detCount : _liveAlerts.length;
    final hasAny = count > 0;
    final color  = hasAny ? _kRed : _kGreen;
    final msg    = hasAny
        ? '$count armed ${count == 1 ? 'person' : 'persons'} detected. '
          'Alerts and evidence recorded in the Evidence Management tab.'
        : 'No weapons detected. Analysis complete.';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(children: [
        Icon(
          hasAny
              ? Icons.warning_amber_outlined
              : Icons.verified_user_outlined,
          color: color, size: 16,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(msg,
              style: const TextStyle(
                  color: _kMuted, fontSize: 12, height: 1.4)),
        ),
      ]),
    );
  }

  // ── Live alerts list ───────────────────────────────────────────────────────

  Widget _buildAlertsList() {
    final unique = <String, Map<String, dynamic>>{};
    for (final a in _liveAlerts) {
      final pid = a['personId'] as String?;
      final key = pid ?? 'u_${a['weaponType'] ?? 'w'}';
      unique.putIfAbsent(key, () => a);
    }
    final items = unique.values.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'DETECTIONS (${items.length})',
          style: const TextStyle(
              color: _kDim,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1),
        ),
        const SizedBox(height: 8),
        ...items.take(6).map((a) {
          final weapon = a['weaponType']  as String? ?? '—';
          final threat = a['threatLevel'] as String? ?? '—';
          final pid    = a['personId']    as String?;
          final color  = _levelColor(threat);
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(
                horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF0D1117),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: color.withValues(alpha: 0.35)),
            ),
            child: Row(children: [
              Icon(Icons.crisis_alert_outlined,
                  color: color, size: 14),
              const SizedBox(width: 8),
              Text(weapon,
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 13)),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(threat,
                    style: TextStyle(
                        color: color,
                        fontSize: 9,
                        fontWeight: FontWeight.w800)),
              ),
              const Spacer(),
              if (pid != null)
                Text(pid,
                    style: const TextStyle(
                        color: _kBlue,
                        fontSize: 11,
                        fontWeight: FontWeight.w600)),
            ]),
          );
        }),
      ],
    );
  }

  // ── Reset button ───────────────────────────────────────────────────────────

  Widget _buildResetButton() {
    return OutlinedButton.icon(
      onPressed: _reset,
      icon: const Icon(Icons.refresh, color: _kMuted, size: 18),
      label: const Text('Analyse Another Video',
          style: TextStyle(color: _kMuted, fontSize: 14)),
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: _kBorder),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(vertical: 14),
      ),
    );
  }

  // ── Error banner ───────────────────────────────────────────────────────────

  Widget _buildErrorBanner() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kRed.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _kRed.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        const Icon(Icons.error_outline, color: _kRed, size: 16),
        const SizedBox(width: 10),
        Expanded(
          child: Text(_errorMsg ?? '',
              style: const TextStyle(
                  color: _kMuted, fontSize: 12, height: 1.4)),
        ),
      ]),
    );
  }
}
