import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../models/app_user.dart';
import '../services/auth_service.dart';
import 'login_screen.dart';

const _kBlue     = Color(0xFF2979FF);
const _kBlueDark = Color(0xFF0D2137);
const _kGreen    = Color(0xFF3FB950);
const _kYellow   = Color(0xFFF0A500);
const _kOrange   = Color(0xFFE15F00);
const _kRed      = Color(0xFFE53935);

class GuardDashboard extends StatefulWidget {
  final AppUser user;
  const GuardDashboard({super.key, required this.user});

  @override
  State<GuardDashboard> createState() => _GuardDashboardState();
}

class _GuardDashboardState extends State<GuardDashboard> {
  final _firestore = FirebaseFirestore.instance;
  final _player    = AudioPlayer();

  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  // Alert listener state
  StreamSubscription<QuerySnapshot>? _alertSub;
  final Set<String> _shownAlertIds = {};
  final List<Map<String, dynamic>> _alertQueue = [];
  bool _popupVisible = false;

  // Startup timestamp — ignore alerts older than this
  late final DateTime _startedAt;

  @override
  void initState() {
    super.initState();
    _startedAt = DateTime.now();
    _clockTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() => _now = DateTime.now()),
    );
    _startAlertListener();
    _registerFcmToken();
  }

  // ── FCM registration ─────────────────────────────────────────────────────

  Future<void> _registerFcmToken() async {
    try {
      final messaging = FirebaseMessaging.instance;

      // Request permission (required on iOS; no-op on Android)
      await messaging.requestPermission(alert: true, sound: true, badge: true);

      // Web requires a VAPID key — get yours from:
      // Firebase Console → Project Settings → Cloud Messaging → Web Push certificates
      const vapidKey = 'YOUR_VAPID_KEY_HERE';
      final token = kIsWeb
          ? await messaging.getToken(vapidKey: vapidKey)
          : await messaging.getToken();
      if (token != null) {
        await _firestore
            .collection('users')
            .doc(widget.user.uid)
            .update({'fcmToken': token});
      }

      // Keep token fresh if it rotates
      messaging.onTokenRefresh.listen((newToken) {
        _firestore
            .collection('users')
            .doc(widget.user.uid)
            .update({'fcmToken': newToken});
      });

      // Show alert popup when a notification arrives and the app is in foreground
      FirebaseMessaging.onMessage.listen((RemoteMessage msg) {
        final data = msg.data;
        if (data['threatLevel'] != null) {
          final millis = int.tryParse(data['timestamp'] ?? '') ??
              DateTime.now().millisecondsSinceEpoch;
          _enqueue({
            'threatLevel':        data['threatLevel']        ?? '',
            'weaponType':         data['weaponType']         ?? '',
            'cameraName':         data['cameraName']         ?? '',
            'floor':              data['floor']              ?? '',
            'camera':             data['camera']             ?? '',
            'location':           data['location']           ?? '',
            'timestamp':          data['timestamp']          ?? '',
            'timestampMillis':    millis,
            'annotatedImageUrl':  data['annotatedImageUrl']  ?? '',
          });
        }
      });
    } catch (e) {
      debugPrint('[FCM] Registration failed: $e');
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _alertSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  // ── Alert listener ───────────────────────────────────────────────────────

  void _startAlertListener() {
    _alertSub = _firestore
        .collection('alerts')
        .orderBy('timestampMillis', descending: true)
        .limit(5)
        .snapshots()
        .listen(_onAlertsSnapshot, onError: (_) {});
  }

  void _onAlertsSnapshot(QuerySnapshot snapshot) {
    for (final change in snapshot.docChanges) {
      if (change.type != DocumentChangeType.added) continue;

      final docId = change.doc.id;
      if (_shownAlertIds.contains(docId)) continue;

      final data = change.doc.data() as Map<String, dynamic>;

      // Ignore alerts that existed before the app started
      final millis = data['timestampMillis'] as int? ?? 0;
      final alertTime = DateTime.fromMillisecondsSinceEpoch(millis);
      if (alertTime.isBefore(_startedAt)) continue;

      _shownAlertIds.add(docId);
      _enqueue({...data, '_docId': docId});
    }
  }

  void _enqueue(Map<String, dynamic> alertData) {
    _alertQueue.add(alertData);
    if (!_popupVisible) _showNextAlert();
  }

  void _showNextAlert() {
    if (_alertQueue.isEmpty || !mounted) return;
    final alert = _alertQueue.removeAt(0);
    _popupVisible = true;
    _playAlertSound();

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.88),
      builder: (_) => _AlertPopup(data: alert),
    ).then((_) {
      _popupVisible = false;
      _showNextAlert();
    });
  }

  Future<void> _playAlertSound() async {
    try {
      await _player.stop();
      await _player.play(AssetSource('sounds/alert.wav'));
    } catch (_) {}
  }

  // ── Other actions ────────────────────────────────────────────────────────

  Future<void> _toggleDuty(String uid, bool current) async {
    await _firestore
        .collection('users')
        .doc(uid)
        .update({'isActive': !current});
  }

  Future<void> _logout() async {
    await AuthService().signOut();
    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  void _showActionSnack(String msg, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ── Helpers ──────────────────────────────────────────────────────────────

  String _timeStr() {
    final h = _now.hour.toString().padLeft(2, '0');
    final m = _now.minute.toString().padLeft(2, '0');
    final s = _now.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String _dateStr() {
    const days = [
      'Monday','Tuesday','Wednesday','Thursday',
      'Friday','Saturday','Sunday',
    ];
    const months = [
      'Jan','Feb','Mar','Apr','May','Jun',
      'Jul','Aug','Sep','Oct','Nov','Dec',
    ];
    return '${days[_now.weekday - 1]}, ${months[_now.month - 1]} ${_now.day}, ${_now.year}';
  }

  String _initials(String name, String email) {
    final src   = name.isNotEmpty ? name : email;
    final parts = src.trim().split(' ');
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return src.isNotEmpty ? src[0].toUpperCase() : 'G';
  }

  Color _threatColor(String level) {
    switch (level.toLowerCase()) {
      case 'medium':   return _kYellow;
      case 'high':     return _kOrange;
      case 'critical': return _kRed;
      default:         return _kGreen;
    }
  }

  String _threatDescription(String level) {
    switch (level.toLowerCase()) {
      case 'medium':
        return 'Elevated vigilance required. Monitor assigned area closely.';
      case 'high':
        return 'High alert. Report any suspicious activity immediately.';
      case 'critical':
        return 'CRITICAL — Immediate action required. Contact supervisor now.';
      default:
        return 'Situation normal. Continue standard patrol protocol.';
    }
  }

  int _threatIndex(String level) {
    switch (level.toLowerCase()) {
      case 'medium':   return 1;
      case 'high':     return 2;
      case 'critical': return 3;
      default:         return 0;
    }
  }

  // ── Root build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _firestore
          .collection('users')
          .doc(widget.user.uid)
          .snapshots(),
      builder: (ctx, guardSnap) {
        final data        = (guardSnap.data?.data() as Map<String, dynamic>?) ?? {};
        final name        = data['name']     as String? ?? '';
        final location    = data['location'] as String? ?? '';
        final isActive    = data['isActive'] as bool?   ?? true;
        final displayName = name.isNotEmpty
            ? name
            : widget.user.email.split('@').first;

        return StreamBuilder<DocumentSnapshot>(
          stream: _firestore.collection('system').doc('status').snapshots(),
          builder: (ctx, sysSnap) {
            final sysData     = (sysSnap.data?.data() as Map<String, dynamic>?) ?? {};
            final threatLevel = sysData['threatLevel'] as String? ?? 'Low';

            return Scaffold(
              backgroundColor: const Color(0xFF0D1117),
              appBar: _buildAppBar(displayName, location, isActive),
              body: LayoutBuilder(
                builder: (ctx, constraints) {
                  final isWide = constraints.maxWidth >= 700;
                  if (isWide) {
                    return _buildWideLayout(
                        displayName, location, isActive, threatLevel);
                  }
                  return _buildMobileLayout(
                      displayName, location, isActive, threatLevel);
                },
              ),
            );
          },
        );
      },
    );
  }

  // ── AppBar ────────────────────────────────────────────────────────────────

  PreferredSizeWidget _buildAppBar(
      String name, String location, bool isActive) {
    return AppBar(
      backgroundColor: const Color(0xFF161B22),
      elevation: 0,
      automaticallyImplyLeading: false,
      title: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _kBlueDark,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _kBlue.withValues(alpha: 0.5)),
            ),
            child: const Icon(Icons.shield_outlined, color: _kBlue, size: 20),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Guard Station',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600)),
              if (location.isNotEmpty)
                Text(location,
                    style: const TextStyle(
                        color: Color(0xFF8B949E), fontSize: 11)),
            ],
          ),
        ],
      ),
      actions: [
        Container(
          margin: const EdgeInsets.only(right: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: isActive
                ? _kGreen.withValues(alpha: 0.15)
                : const Color(0xFF30363D),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isActive
                  ? _kGreen.withValues(alpha: 0.5)
                  : const Color(0xFF484F58),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6, height: 6,
                decoration: BoxDecoration(
                  color: isActive ? _kGreen : const Color(0xFF8B949E),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                isActive ? 'On Duty' : 'Off Duty',
                style: TextStyle(
                  color: isActive ? _kGreen : const Color(0xFF8B949E),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.logout,
              color: Color(0xFF8B949E), size: 20),
          tooltip: 'Logout',
          onPressed: _logout,
        ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(height: 1, color: const Color(0xFF30363D)),
      ),
    );
  }

  // ── Layouts ───────────────────────────────────────────────────────────────

  Widget _buildMobileLayout(
      String name, String location, bool isActive, String threatLevel) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          _buildProfileCard(name, location, isActive),
          const SizedBox(height: 12),
          _buildClockCard(),
          const SizedBox(height: 12),
          _buildStatsRow(isActive),
          const SizedBox(height: 12),
          _buildThreatCard(threatLevel),
          const SizedBox(height: 12),
          _buildQuickActions(),
          const SizedBox(height: 12),
          _buildRecentAlerts(location),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildWideLayout(
      String name, String location, bool isActive, String threatLevel) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 320,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                _buildProfileCard(name, location, isActive),
                const SizedBox(height: 12),
                _buildClockCard(),
                const SizedBox(height: 12),
                _buildStatsRow(isActive),
                const SizedBox(height: 12),
                _buildThreatCard(threatLevel),
                const SizedBox(height: 12),
                _buildQuickActions(),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
        Container(width: 1, color: const Color(0xFF30363D)),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                _buildRecentAlerts(location),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ── Profile card ──────────────────────────────────────────────────────────

  Widget _buildProfileCard(String name, String location, bool isActive) {
    final initials   = _initials(name, widget.user.email);
    final hasLocation = location.isNotEmpty;

    return _Card(
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 56, height: 56,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [_kBlue, _kBlue.withValues(alpha: 0.6)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Center(
                  child: Text(initials,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.isNotEmpty
                          ? name
                          : widget.user.email.split('@').first,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Text(widget.user.email,
                        style: const TextStyle(
                            color: Color(0xFF8B949E), fontSize: 12)),
                    const SizedBox(height: 6),
                    _Pill(label: 'Security Guard', color: _kBlue),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Location
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: hasLocation ? _kBlueDark : const Color(0xFF0D1117),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: hasLocation
                    ? _kBlue.withValues(alpha: 0.3)
                    : const Color(0xFF30363D),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  hasLocation
                      ? Icons.videocam_outlined
                      : Icons.location_off_outlined,
                  color: hasLocation ? _kBlue : const Color(0xFF484F58),
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Assigned Location',
                          style: TextStyle(
                              color: Color(0xFF8B949E),
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5)),
                      const SizedBox(height: 2),
                      Text(
                        hasLocation ? location : 'No location assigned',
                        style: TextStyle(
                          color: hasLocation
                              ? Colors.white
                              : const Color(0xFF484F58),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Duty toggle
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF0D1117),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF30363D)),
            ),
            child: Row(
              children: [
                Container(
                  width: 8, height: 8,
                  decoration: BoxDecoration(
                    color: isActive ? _kGreen : const Color(0xFF8B949E),
                    shape: BoxShape.circle,
                    boxShadow: isActive
                        ? [BoxShadow(
                            color: _kGreen.withValues(alpha: 0.5),
                            blurRadius: 6)]
                        : null,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  isActive ? 'On Duty' : 'Off Duty',
                  style: TextStyle(
                    color: isActive ? _kGreen : const Color(0xFF8B949E),
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const Spacer(),
                Transform.scale(
                  scale: 0.85,
                  child: Switch(
                    value: isActive,
                    onChanged: (_) =>
                        _toggleDuty(widget.user.uid, isActive),
                    activeThumbColor: _kGreen,
                    activeTrackColor: _kGreen.withValues(alpha: 0.25),
                    inactiveThumbColor: const Color(0xFF484F58),
                    inactiveTrackColor: const Color(0xFF30363D),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Clock card ────────────────────────────────────────────────────────────

  Widget _buildClockCard() {
    return _Card(
      child: Row(
        children: [
          const Icon(Icons.access_time_outlined, color: _kBlue, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _timeStr(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(_dateStr(),
                    style: const TextStyle(
                        color: Color(0xFF8B949E), fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Stats row ─────────────────────────────────────────────────────────────

  Widget _buildStatsRow(bool isActive) {
    final todayStart = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    ).millisecondsSinceEpoch;

    return StreamBuilder<QuerySnapshot>(
      stream: _firestore
          .collection('alerts')
          .where('timestampMillis', isGreaterThanOrEqualTo: todayStart)
          .snapshots(),
      builder: (ctx, snap) {
        final docs           = snap.data?.docs ?? [];
        final todayTotal     = docs.length;
        final todayUnresolved = docs
            .where((d) => (d.data() as Map)['resolved'] != true)
            .length;

        return Row(
          children: [
            _StatBox(
                label: "Today's\nAlerts",
                value: '$todayTotal',
                color: _kBlue,
                icon: Icons.notifications_outlined),
            const SizedBox(width: 8),
            _StatBox(
                label: 'Unresolved',
                value: '$todayUnresolved',
                color: todayUnresolved > 0 ? _kRed : _kGreen,
                icon: Icons.pending_outlined),
            const SizedBox(width: 8),
            _StatBox(
                label: 'Area\nStatus',
                value: isActive ? 'OK' : '--',
                color: isActive ? _kGreen : const Color(0xFF8B949E),
                icon: Icons.check_circle_outline),
          ],
        );
      },
    );
  }

  // ── Threat level card ─────────────────────────────────────────────────────

  Widget _buildThreatCard(String threatLevel) {
    final color  = _threatColor(threatLevel);
    final index  = _threatIndex(threatLevel);
    final levels = ['Low', 'Medium', 'High', 'Critical'];

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_outlined, color: color, size: 18),
              const SizedBox(width: 8),
              const Text('Threat Level',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withValues(alpha: 0.5)),
                ),
                child: Text(
                  threatLevel.toUpperCase(),
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: List.generate(levels.length, (i) {
              final active     = i <= index;
              final levelColor = _threatColor(levels[i]);
              return Expanded(
                child: Container(
                  margin: EdgeInsets.only(
                      right: i < levels.length - 1 ? 4 : 0),
                  child: Column(
                    children: [
                      Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: active
                              ? levelColor
                              : const Color(0xFF21262D),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        levels[i],
                        style: TextStyle(
                          color: active
                              ? levelColor
                              : const Color(0xFF484F58),
                          fontSize: 9,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color.withValues(alpha: 0.25)),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: color, size: 14),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _threatDescription(threatLevel),
                    style: TextStyle(
                        color: color.withValues(alpha: 0.9),
                        fontSize: 11,
                        height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Quick actions ─────────────────────────────────────────────────────────

  Widget _buildQuickActions() {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Quick Actions',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _ActionButton(
                  icon: Icons.report_problem_outlined,
                  label: 'Report\nIncident',
                  color: _kRed,
                  onTap: () => _showActionSnack(
                      'Incident reported to administrator', _kRed),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ActionButton(
                  icon: Icons.check_circle_outline,
                  label: 'Area\nClear',
                  color: _kGreen,
                  onTap: () => _showActionSnack(
                      'Area marked as clear', _kGreen),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ActionButton(
                  icon: Icons.sos_outlined,
                  label: 'Request\nBackup',
                  color: _kOrange,
                  onTap: () => _showActionSnack(
                      'Backup requested — stand by', _kOrange),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Recent alerts (REAL DATA) ─────────────────────────────────────────────

  Widget _buildRecentAlerts(String guardLocation) {
    return _Card(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                const Icon(Icons.notifications_outlined,
                    color: _kBlue, size: 18),
                const SizedBox(width: 8),
                const Text('Recent Alerts',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kBlueDark,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: _kBlue.withValues(alpha: 0.3)),
                  ),
                  child: const Text('Live',
                      style: TextStyle(
                          color: Color(0xFF82B1FF),
                          fontSize: 10,
                          fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
          const Divider(color: Color(0xFF30363D), height: 1),
          StreamBuilder<QuerySnapshot>(
            stream: _firestore
                .collection('alerts')
                .orderBy('timestampMillis', descending: true)
                .limit(10)
                .snapshots(),
            builder: (ctx, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(
                      child: CircularProgressIndicator(
                          color: _kBlue, strokeWidth: 2)),
                );
              }

              final docs = snap.data?.docs ?? [];
              if (docs.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: Column(
                      children: [
                        Container(
                          width: 48, height: 48,
                          decoration: BoxDecoration(
                            color: _kBlueDark,
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: _kBlue.withValues(alpha: 0.2)),
                          ),
                          child: const Icon(Icons.notifications_none,
                              color: Color(0xFF484F58), size: 24),
                        ),
                        const SizedBox(height: 12),
                        const Text('No alerts yet',
                            style: TextStyle(
                                color: Color(0xFF8B949E), fontSize: 13)),
                      ],
                    ),
                  ),
                );
              }

              return ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: docs.length,
                separatorBuilder: (context, x) => const Divider(
                    color: Color(0xFF21262D), height: 1),
                itemBuilder: (ctx, i) {
                  final d = docs[i].data() as Map<String, dynamic>;
                  return _RecentAlertTile(data: d);
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

// ── Full-screen Alert Popup ───────────────────────────────────────────────────

class _AlertPopup extends StatefulWidget {
  final Map<String, dynamic> data;
  const _AlertPopup({required this.data});

  @override
  State<_AlertPopup> createState() => _AlertPopupState();
}

class _AlertPopupState extends State<_AlertPopup>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseCtrl;
  late Animation<double> _pulseAnim;

  Color get _levelColor {
    switch ((widget.data['threatLevel'] as String? ?? '').toLowerCase()) {
      case 'medium':   return _kYellow;
      case 'high':     return _kOrange;
      case 'critical': return _kRed;
      default:         return _kGreen;
    }
  }

  IconData get _weaponIcon {
    switch ((widget.data['weaponType'] as String? ?? '').toLowerCase()) {
      case 'gun':      return Icons.crisis_alert;
      case 'knife':    return Icons.colorize;
      case 'scissors': return Icons.content_cut;
      default:         return Icons.warning_amber;
    }
  }

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.7, end: 1.0).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  String _fmt(String? iso) {
    if (iso == null) return '';
    try {
      final dt = DateTime.parse(iso).toLocal();
      final h = dt.hour.toString().padLeft(2, '0');
      final m = dt.minute.toString().padLeft(2, '0');
      final s = dt.second.toString().padLeft(2, '0');
      return '$h:$m:$s';
    } catch (_) {
      return iso;
    }
  }

  @override
  Widget build(BuildContext context) {
    final threat        = widget.data['threatLevel']       as String? ?? '';
    final weapon        = widget.data['weaponType']        as String? ?? '';
    final floor         = widget.data['floor']             as String? ?? '';
    final camera        = widget.data['camera']            as String? ?? '';
    final location      = widget.data['location']          as String? ?? '';
    final ts            = widget.data['timestamp']         as String? ?? '';
    final imageUrl      = widget.data['annotatedImageUrl'] as String? ?? '';
    final color         = _levelColor;
    final hasImage      = imageUrl.isNotEmpty;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 480),
        decoration: BoxDecoration(
          color: const Color(0xFF0D1117),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color, width: 2),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.4),
              blurRadius: 40,
              spreadRadius: 4,
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Header banner ────────────────────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(18)),
                  border: Border(
                      bottom: BorderSide(
                          color: color.withValues(alpha: 0.4))),
                ),
                child: Column(
                  children: [
                    Text(
                      'WEAPON DETECTED',
                      style: TextStyle(
                        color: color,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _fmt(ts),
                      style: const TextStyle(
                          color: Color(0xFF8B949E), fontSize: 11),
                    ),
                  ],
                ),
              ),

              // ── Annotated evidence image ──────────────────────────────
              if (hasImage)
                ClipRRect(
                  borderRadius: BorderRadius.zero,
                  child: Image.network(
                    imageUrl,
                    width: double.infinity,
                    height: 200,
                    fit: BoxFit.cover,
                    loadingBuilder: (_, child, progress) => progress == null
                        ? child
                        : Container(
                            height: 200,
                            color: const Color(0xFF0D1117),
                            child: const Center(
                              child: CircularProgressIndicator(
                                  color: _kRed, strokeWidth: 2),
                            ),
                          ),
                    errorBuilder: (_, e, s) => Container(
                      height: 80,
                      color: const Color(0xFF161B22),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: const [
                          Icon(Icons.broken_image_outlined,
                              color: Color(0xFF484F58), size: 20),
                          SizedBox(width: 8),
                          Text('Image unavailable',
                              style: TextStyle(
                                  color: Color(0xFF8B949E), fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
                ),

              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                child: Column(
                  children: [
                    // ── Pulsing weapon icon (only when no image) ─────────
                    if (!hasImage) ...[
                      AnimatedBuilder(
                        animation: _pulseAnim,
                        builder: (_, child) => Container(
                          width: 100,
                          height: 100,
                          decoration: BoxDecoration(
                            color: color.withValues(
                                alpha: 0.12 * _pulseAnim.value),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: color.withValues(
                                  alpha: 0.6 * _pulseAnim.value),
                              width: 2,
                            ),
                          ),
                          child: Icon(_weaponIcon,
                              color: color, size: 46),
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],

                    // ── Weapon type ──────────────────────────────────────
                    Text(
                      weapon.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2,
                      ),
                    ),
                    const SizedBox(height: 10),

                    // ── Threat level badge ───────────────────────────────
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 6),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(
                            color: color.withValues(alpha: 0.6)),
                      ),
                      child: Text(
                        '${threat.toUpperCase()} THREAT',
                        style: TextStyle(
                          color: color,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),

                    // ── Location details ─────────────────────────────────
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF161B22),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: const Color(0xFF30363D)),
                      ),
                      child: Column(
                        children: [
                          _PopupDetailRow(
                              icon: Icons.layers_outlined,
                              label: 'Floor',
                              value: floor),
                          const SizedBox(height: 10),
                          _PopupDetailRow(
                              icon: Icons.videocam_outlined,
                              label: 'Camera',
                              value: camera),
                          const SizedBox(height: 10),
                          _PopupDetailRow(
                              icon: Icons.location_on_outlined,
                              label: 'Location',
                              value: location),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // ── Acknowledge button ───────────────────────────────
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.check_circle_outline,
                            color: Colors.white, size: 20),
                        label: const Text(
                          'ACKNOWLEDGE',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: color,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                          elevation: 0,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Recent alert tile ─────────────────────────────────────────────────────────

class _RecentAlertTile extends StatelessWidget {
  final Map<String, dynamic> data;
  const _RecentAlertTile({required this.data});

  Color _levelColor(String level) {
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
      default:         return Icons.warning_amber;
    }
  }

  String _fmt(String? iso) {
    if (iso == null) return '';
    try {
      final dt = DateTime.parse(iso).toLocal();
      final h = dt.hour.toString().padLeft(2, '0');
      final m = dt.minute.toString().padLeft(2, '0');
      const months = [
        'Jan','Feb','Mar','Apr','May','Jun',
        'Jul','Aug','Sep','Oct','Nov','Dec',
      ];
      return '${months[dt.month - 1]} ${dt.day}  $h:$m';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final threat   = data['threatLevel'] as String? ?? '';
    final weapon   = data['weaponType']  as String? ?? '';
    final floor    = data['floor']       as String? ?? '';
    final camera   = data['camera']      as String? ?? '';
    final ts       = data['timestamp']   as String? ?? '';
    final resolved = data['resolved']    as bool?   ?? false;
    final color    = _levelColor(threat);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                  color: color.withValues(alpha: 0.35)),
            ),
            child: Icon(_weaponIcon(weapon), color: color, size: 18),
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
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(threat,
                          style: TextStyle(
                              color: color,
                              fontSize: 9,
                              fontWeight: FontWeight.w700)),
                    ),
                    if (resolved) ...[
                      const SizedBox(width: 5),
                      const Icon(Icons.check_circle,
                          color: _kGreen, size: 12),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '$floor  •  $camera',
                  style: const TextStyle(
                      color: Color(0xFF8B949E), fontSize: 11),
                ),
              ],
            ),
          ),
          Text(_fmt(ts),
              style: const TextStyle(
                  color: Color(0xFF484F58), fontSize: 10)),
        ],
      ),
    );
  }
}

// ── Popup detail row ──────────────────────────────────────────────────────────

class _PopupDetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _PopupDetailRow(
      {required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xFF8B949E), size: 16),
        const SizedBox(width: 10),
        Text('$label:',
            style: const TextStyle(
                color: Color(0xFF8B949E), fontSize: 12)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value.isNotEmpty ? value : '—',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

// ── Reusable widgets ──────────────────────────────────────────────────────────

class _Card extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  const _Card({required this.child, this.padding});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF30363D)),
      ),
      child: child,
    );
  }
}

class _StatBox extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final IconData icon;
  const _StatBox({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF161B22),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF30363D)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(height: 6),
            Text(value,
                style: TextStyle(
                    color: color,
                    fontSize: 20,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(label,
                style: const TextStyle(
                    color: Color(0xFF8B949E), fontSize: 9),
                textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(height: 6),
            Text(label,
                style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    height: 1.3),
                textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  const _Pill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(label,
          style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600)),
    );
  }
}
