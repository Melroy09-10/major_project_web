import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:cloud_firestore/cloud_firestore.dart';

const _kGreen  = Color(0xFF3FB950);
const _kYellow = Color(0xFFF0A500);
const _kOrange = Color(0xFFE15F00);
const _kRed    = Color(0xFFE53935);
const _kBlue   = Color(0xFF2979FF);
const _kCard   = Color(0xFF161B22);
const _kBorder = Color(0xFF30363D);

class LiveCameraScreen extends StatefulWidget {
  const LiveCameraScreen({super.key});

  @override
  State<LiveCameraScreen> createState() => _LiveCameraScreenState();
}

class _LiveCameraScreenState extends State<LiveCameraScreen>
    with SingleTickerProviderStateMixin {
  final _db = FirebaseFirestore.instance;

  // Configurable stream URL — default localhost (works when Python runs on same machine).
  String _streamUrl  = 'http://127.0.0.1:8765/';
  bool   _monitoring = true;   // when false, video polling is paused to save CPU

  late AnimationController _pulseCtrl;
  late Animation<double>   _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.4, end: 1.0).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  // ── Server URL dialog ─────────────────────────────────────────────────────

  Future<void> _editStreamUrl() async {
    final ctrl = TextEditingController(text: _streamUrl);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: _kBorder),
        ),
        title: const Text('Camera Stream URL',
            style: TextStyle(color: Colors.white, fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'http://127.0.0.1:8765/',
                hintStyle: const TextStyle(color: Color(0xFF484F58)),
                filled: true,
                fillColor: const Color(0xFF0D1117),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: _kBlue),
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Use 127.0.0.1 when Python runs on this machine.\n'
              'On Android, enter your PC\'s local network IP\n'
              '(e.g. http://192.168.1.5:8765/).',
              style: TextStyle(color: Color(0xFF8B949E), fontSize: 11, height: 1.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel',
                style: TextStyle(color: Color(0xFF8B949E))),
          ),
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
      setState(() => _streamUrl = result);
    }
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  Color _threatColor(String level) {
    switch (level.toLowerCase()) {
      case 'critical': return _kRed;
      case 'high':     return _kOrange;
      case 'medium':   return _kYellow;
      default:         return _kGreen;
    }
  }

  IconData _weaponIcon(String weapon) {
    switch (weapon.toLowerCase()) {
      case 'gun':      return Icons.crisis_alert;
      case 'knife':    return Icons.colorize;
      case 'scissors': return Icons.content_cut;
      default:         return Icons.warning_amber_outlined;
    }
  }

  String _fmtTime(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    try {
      final dt = DateTime.parse(iso).toLocal();
      final h  = dt.hour.toString().padLeft(2, '0');
      final m  = dt.minute.toString().padLeft(2, '0');
      final s  = dt.second.toString().padLeft(2, '0');
      return '$h:$m:$s';
    } catch (_) {
      return iso;
    }
  }

  String _fmtDate(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    try {
      final dt = DateTime.parse(iso).toLocal();
      const months = [
        'Jan','Feb','Mar','Apr','May','Jun',
        'Jul','Aug','Sep','Oct','Nov','Dec',
      ];
      return '${months[dt.month - 1]} ${dt.day}';
    } catch (_) {
      return '';
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _db.collection('system').doc('status').snapshots(),
      builder: (ctx, sysSnap) {
        final sys         = (sysSnap.data?.data() as Map<String, dynamic>?) ?? {};
        final threatLevel = sys['threatLevel'] as String? ?? 'Low';
        final isAlert     = threatLevel.toLowerCase() != 'low';
        final threatColor = _threatColor(threatLevel);

        return StreamBuilder<QuerySnapshot>(
          stream: _db
              .collection('alerts')
              .orderBy('timestampMillis', descending: true)
              .limit(20)
              .snapshots(),
          builder: (ctx, alertSnap) {
            final docs   = alertSnap.data?.docs ?? [];
            final latest = docs.isNotEmpty
                ? docs.first.data() as Map<String, dynamic>
                : null;

            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Stream URL bar + monitoring toggle ─────────────────
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: _editStreamUrl,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: _kCard,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: _kBorder),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.dns_outlined,
                                    color: Color(0xFF8B949E), size: 15),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _streamUrl,
                                    style: const TextStyle(
                                        color: Color(0xFF8B949E),
                                        fontSize: 12),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const Icon(Icons.edit_outlined,
                                    color: Color(0xFF484F58), size: 15),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Pause / Resume monitoring button
                      Tooltip(
                        message: _monitoring
                            ? 'Pause live feed (saves CPU)'
                            : 'Resume live feed',
                        child: GestureDetector(
                          onTap: () =>
                              setState(() => _monitoring = !_monitoring),
                          child: Container(
                            width: 42, height: 42,
                            decoration: BoxDecoration(
                              color: _monitoring
                                  ? _kGreen.withValues(alpha: 0.12)
                                  : _kCard,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _monitoring
                                    ? _kGreen.withValues(alpha: 0.5)
                                    : _kBorder,
                              ),
                            ),
                            child: Icon(
                              _monitoring
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: _monitoring
                                  ? _kGreen
                                  : const Color(0xFF8B949E),
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // ── Live video feed from Python ────────────────────────
                  _LiveFeedWidget(url: _streamUrl, paused: !_monitoring),
                  const SizedBox(height: 14),

                  // ── Live status banner ─────────────────────────────────
                  _StatusBanner(
                    threatLevel: threatLevel,
                    color: threatColor,
                    isAlert: isAlert,
                    pulseAnim: _pulseAnim,
                  ),
                  const SizedBox(height: 14),

                  // ── Latest detection card ──────────────────────────────
                  if (latest != null) ...[
                    _LatestDetectionCard(
                      data: latest,
                      weaponIcon: _weaponIcon(
                          latest['weaponType'] as String? ?? ''),
                      fmtTime: _fmtTime,
                      threatColor: _threatColor(
                          latest['threatLevel'] as String? ?? 'Low'),
                    ),
                    const SizedBox(height: 14),
                  ] else ...[
                    _NoDetectionCard(),
                    const SizedBox(height: 14),
                  ],

                  // ── Detection history ──────────────────────────────────
                  _SectionLabel(
                      title: 'Detection History', count: docs.length),
                  const SizedBox(height: 8),
                  if (docs.isEmpty)
                    const _EmptyHistory()
                  else
                    Container(
                      decoration: BoxDecoration(
                        color: _kCard,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _kBorder),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: docs.length,
                        separatorBuilder: (context, index) => const Divider(
                            color: Color(0xFF21262D), height: 1),
                        itemBuilder: (ctx, i) {
                          final d =
                              docs[i].data() as Map<String, dynamic>;
                          return _HistoryTile(
                            data: d,
                            threatColor: _threatColor(
                                d['threatLevel'] as String? ?? 'Low'),
                            weaponIcon: _weaponIcon(
                                d['weaponType'] as String? ?? ''),
                            fmtTime: _fmtTime,
                            fmtDate: _fmtDate,
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 24),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

// ── Live Feed Widget ──────────────────────────────────────────────────────────
// Polls the Python frame server every 50 ms and renders the JPEG as a video-like stream.

class _LiveFeedWidget extends StatefulWidget {
  final String url;
  final bool   paused;
  const _LiveFeedWidget({required this.url, this.paused = false});

  @override
  State<_LiveFeedWidget> createState() => _LiveFeedWidgetState();
}

class _LiveFeedWidgetState extends State<_LiveFeedWidget> {
  http.Client _client = http.Client();
  Timer?     _timer;
  Uint8List? _frame;
  bool       _connected = false;
  bool       _fetching  = false;
  bool       _disposed  = false;
  String     _lastUrl   = '';

  @override
  void initState() {
    super.initState();
    _lastUrl = widget.url;
    if (!widget.paused) _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(
        const Duration(milliseconds: 50), (_) => _fetchFrame());
  }

  @override
  void didUpdateWidget(_LiveFeedWidget old) {
    super.didUpdateWidget(old);
    // URL changed — reset client and connection state.
    if (widget.url != _lastUrl) {
      _client.close();
      _client    = http.Client();
      _lastUrl   = widget.url;
      _connected = false;
      _frame     = null;
    }
    // Pause / resume the polling timer.
    if (widget.paused != old.paused) {
      if (widget.paused) {
        _timer?.cancel();
        _timer = null;
      } else {
        _startTimer();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _client.close();
    super.dispose();
  }

  Future<void> _fetchFrame() async {
    if (_fetching || _disposed) return;
    _fetching = true;
    try {
      final response = await _client
          .get(Uri.parse(widget.url))
          .timeout(const Duration(seconds: 2));
      if (response.statusCode == 200 && !_disposed && mounted) {
        setState(() {
          _frame     = response.bodyBytes;
          _connected = true;
        });
      }
    } catch (_) {
      if (!_disposed && mounted && _connected) {
        setState(() => _connected = false);
      }
    } finally {
      _fetching = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0D1117),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _connected ? const Color(0xFF30363D) : const Color(0xFF21262D),
        ),
      ),
      clipBehavior: Clip.hardEdge,
      child: widget.paused
          ? _pausedOverlay()
          : (_connected && _frame != null
              ? AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Image.memory(
                    _frame!,
                    gaplessPlayback: true,
                    fit: BoxFit.contain,
                  ),
                )
              : _placeholder()),
    );
  }

  Widget _pausedOverlay() {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Show last frame dimmed behind the overlay (if we have one)
          if (_frame != null)
            ColorFiltered(
              colorFilter: const ColorFilter.mode(
                Color(0x99000000), BlendMode.darken),
              child: Image.memory(
                _frame!,
                gaplessPlayback: true,
                fit: BoxFit.contain,
              ),
            ),
          // Paused badge
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xCC0D1117),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF30363D)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.pause_circle_outline,
                      color: Color(0xFF8B949E), size: 22),
                  SizedBox(width: 10),
                  Text('Live feed paused',
                      style: TextStyle(
                          color: Color(0xFF8B949E),
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder() {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.videocam_off_outlined,
            color: Color(0xFF484F58),
            size: 40,
          ),
          const SizedBox(height: 10),
          const Text(
            'Waiting for stream…',
            style: TextStyle(color: Color(0xFF8B949E), fontSize: 13),
          ),
          const SizedBox(height: 4),
          const Text(
            'Run  python main.py  to start the detection system',
            style: TextStyle(color: Color(0xFF484F58), fontSize: 11),
          ),
          const SizedBox(height: 4),
          const Text(
            'Tap the URL bar above to change the server address',
            style: TextStyle(color: Color(0xFF30363D), fontSize: 10),
          ),
        ],
      ),
    );
  }
}

// ── Status Banner ─────────────────────────────────────────────────────────────

class _StatusBanner extends StatelessWidget {
  final String threatLevel;
  final Color  color;
  final bool   isAlert;
  final Animation<double> pulseAnim;

  const _StatusBanner({
    required this.threatLevel,
    required this.color,
    required this.isAlert,
    required this.pulseAnim,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pulseAnim,
      builder: (context, child) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        decoration: BoxDecoration(
          color: isAlert
              ? color.withValues(alpha: 0.08 + 0.06 * pulseAnim.value)
              : const Color(0xFF161B22),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isAlert
                ? color.withValues(alpha: 0.4 + 0.4 * pulseAnim.value)
                : _kBorder,
            width: isAlert ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            // Pulsing dot
            Container(
              width: 14, height: 14,
              decoration: BoxDecoration(
                color: isAlert
                    ? color.withValues(alpha: pulseAnim.value)
                    : _kGreen,
                shape: BoxShape.circle,
                boxShadow: isAlert
                    ? [BoxShadow(
                        color: color.withValues(alpha: 0.6 * pulseAnim.value),
                        blurRadius: 8,
                        spreadRadius: 1,
                      )]
                    : null,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isAlert ? '!! WEAPON DETECTED' : 'SYSTEM MONITORING',
                    style: TextStyle(
                      color: isAlert ? color : _kGreen,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isAlert
                        ? 'Active threat — check latest detection below'
                        : 'No weapon detected — all clear',
                    style: const TextStyle(
                        color: Color(0xFF8B949E), fontSize: 12),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: color.withValues(alpha: 0.5)),
              ),
              child: Text(
                threatLevel.toUpperCase(),
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Latest Detection Card ─────────────────────────────────────────────────────

class _LatestDetectionCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final IconData weaponIcon;
  final String Function(String?) fmtTime;
  final Color threatColor;

  const _LatestDetectionCard({
    required this.data,
    required this.weaponIcon,
    required this.fmtTime,
    required this.threatColor,
  });

  @override
  Widget build(BuildContext context) {
    final weapon     = data['weaponType']   as String? ?? '—';
    final threat     = data['threatLevel']  as String? ?? '—';
    final camera     = data['cameraName']   as String? ?? '—';
    final location   = data['location']     as String? ?? '—';
    final floor      = data['floor']        as String? ?? '—';
    final ts         = data['timestamp']    as String? ?? '';
    final confidence = data['confidence']   as num?;
    final resolved   = data['resolved']     as bool? ?? false;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: threatColor.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              const Text('LATEST DETECTION',
                  style: TextStyle(
                      color: Color(0xFF8B949E),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5)),
              const Spacer(),
              if (resolved)
                const Icon(Icons.check_circle,
                    color: _kGreen, size: 14),
              const SizedBox(width: 4),
              Text(fmtTime(ts),
                  style: const TextStyle(
                      color: Color(0xFF8B949E), fontSize: 11)),
            ],
          ),
          const SizedBox(height: 14),

          // Weapon + threat row
          Row(
            children: [
              Container(
                width: 56, height: 56,
                decoration: BoxDecoration(
                  color: threatColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color: threatColor.withValues(alpha: 0.4)),
                ),
                child: Icon(weaponIcon, color: threatColor, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      weapon.toUpperCase(),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        _Badge(
                            label: '${threat.toUpperCase()} THREAT',
                            color: threatColor),
                        if (confidence != null) ...[
                          const SizedBox(width: 6),
                          _Badge(
                              label:
                                  '${(confidence * 100).toStringAsFixed(0)}% conf.',
                              color: const Color(0xFF8B949E)),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Details grid
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0D1117),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _kBorder),
            ),
            child: Column(
              children: [
                if (data['personId'] != null) ...[
                  _DetailRow(
                      icon: Icons.person_pin_outlined,
                      label: 'Person ID',
                      value: data['personId'] as String),
                  const SizedBox(height: 8),
                ],
                if (data['firstSeen'] != null) ...[
                  _DetailRow(
                      icon: Icons.access_time_outlined,
                      label: 'First Seen',
                      value: fmtTime(data['firstSeen'] as String?)),
                  const SizedBox(height: 8),
                ],
                _DetailRow(
                    icon: Icons.videocam_outlined,
                    label: 'Camera',
                    value: camera),
                const SizedBox(height: 8),
                _DetailRow(
                    icon: Icons.layers_outlined,
                    label: 'Floor',
                    value: floor),
                const SizedBox(height: 8),
                _DetailRow(
                    icon: Icons.location_on_outlined,
                    label: 'Location',
                    value: location),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── No Detection Card ─────────────────────────────────────────────────────────

class _NoDetectionCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kBorder),
      ),
      child: Column(
        children: [
          Container(
            width: 56, height: 56,
            decoration: BoxDecoration(
              color: _kGreen.withValues(alpha: 0.1),
              shape: BoxShape.circle,
              border: Border.all(
                  color: _kGreen.withValues(alpha: 0.3)),
            ),
            child: const Icon(Icons.verified_user_outlined,
                color: _kGreen, size: 26),
          ),
          const SizedBox(height: 12),
          const Text('No Detections Yet',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          const Text('Weapon detection is active and monitoring',
              style: TextStyle(
                  color: Color(0xFF8B949E), fontSize: 12)),
        ],
      ),
    );
  }
}

// ── Section label ─────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final String title;
  final int    count;
  const _SectionLabel({required this.title, required this.count});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(title,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        if (count > 0)
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: _kBlue.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                  color: _kBlue.withValues(alpha: 0.35)),
            ),
            child: Text('$count',
                style: const TextStyle(
                    color: Color(0xFF82B1FF),
                    fontSize: 11,
                    fontWeight: FontWeight.w600)),
          ),
      ],
    );
  }
}

// ── History tile ──────────────────────────────────────────────────────────────

class _HistoryTile extends StatelessWidget {
  final Map<String, dynamic> data;
  final Color    threatColor;
  final IconData weaponIcon;
  final String Function(String?) fmtTime;
  final String Function(String?) fmtDate;

  const _HistoryTile({
    required this.data,
    required this.threatColor,
    required this.weaponIcon,
    required this.fmtTime,
    required this.fmtDate,
  });

  @override
  Widget build(BuildContext context) {
    final weapon     = data['weaponType']  as String? ?? '—';
    final threat     = data['threatLevel'] as String? ?? '—';
    final floor      = data['floor']       as String? ?? '';
    final camera     = data['camera']      as String? ?? '';
    final ts         = data['timestamp']   as String? ?? '';
    final confidence = data['confidence']  as num?;
    final resolved   = data['resolved']    as bool? ?? false;
    final personId   = data['personId']    as String?;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: threatColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: threatColor.withValues(alpha: 0.35)),
            ),
            child: Icon(weaponIcon, color: threatColor, size: 17),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(weapon,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 13)),
                    const SizedBox(width: 6),
                    _Badge(
                        label: threat,
                        color: threatColor,
                        small: true),
                    if (confidence != null) ...[
                      const SizedBox(width: 4),
                      Text(
                        '${(confidence * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(
                            color: Color(0xFF8B949E), fontSize: 10),
                      ),
                    ],
                    if (resolved) ...[
                      const SizedBox(width: 5),
                      const Icon(Icons.check_circle,
                          color: _kGreen, size: 11),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    ?personId,
                    floor,
                    camera,
                  ].where((s) => s.isNotEmpty).join('  •  '),
                  style: const TextStyle(
                      color: Color(0xFF8B949E), fontSize: 11),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(fmtTime(ts),
                  style: const TextStyle(
                      color: Color(0xFF484F58), fontSize: 10)),
              Text(fmtDate(ts),
                  style: const TextStyle(
                      color: Color(0xFF30363D), fontSize: 9)),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Empty history ─────────────────────────────────────────────────────────────

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 40),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kBorder),
      ),
      child: const Column(
        children: [
          Icon(Icons.history, color: Color(0xFF30363D), size: 36),
          SizedBox(height: 10),
          Text('No detections recorded',
              style: TextStyle(color: Color(0xFF8B949E), fontSize: 13)),
        ],
      ),
    );
  }
}

// ── Small reusables ───────────────────────────────────────────────────────────

class _Badge extends StatelessWidget {
  final String label;
  final Color  color;
  final bool   small;
  const _Badge(
      {required this.label, required this.color, this.small = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: small ? 5 : 8, vertical: small ? 1 : 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
            color: color,
            fontSize: small ? 9 : 10,
            fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String   label;
  final String   value;
  const _DetailRow(
      {required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xFF8B949E), size: 15),
        const SizedBox(width: 8),
        Text('$label:',
            style: const TextStyle(
                color: Color(0xFF8B949E), fontSize: 12)),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            value.isNotEmpty ? value : '—',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
