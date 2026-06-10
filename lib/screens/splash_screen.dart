import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../services/backend_service.dart';
import 'login_screen.dart';

const _kBlue  = Color(0xFF2979FF);
const _kGreen = Color(0xFF3FB950);
const _kRed   = Color(0xFFE53935);

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  final List<String> _logs    = [];
  bool   _error               = false;
  String _errorMessage        = '';
  bool   _done                = false;
  final  ScrollController _sc = ScrollController();

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  // ── Backend startup ────────────────────────────────────────────────────────

  Future<void> _start() async {
    // Web or Android: skip backend startup entirely
    if (kIsWeb) {
      _goToLogin();
      return;
    }

    _log('Checking if backend is already running…');

    try {
      final running = await BackendService.isAlreadyRunning();
      if (running) {
        _log('✓ Backend already running — connecting…');
        await Future.delayed(const Duration(milliseconds: 600));
        _goToLogin();
        return;
      }

      await BackendService.start(onStatus: _log);
      _goToLogin();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error        = true;
          _errorMessage = e.toString();
        });
      }
    }
  }

  void _log(String message) {
    if (!mounted) return;
    setState(() => _logs.add(message));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_sc.hasClients) {
        _sc.animateTo(
          _sc.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _goToLogin() {
    if (!mounted) return;
    setState(() => _done = true);
    Future.delayed(const Duration(milliseconds: 400), () {
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const LoginScreen()),
        );
      }
    });
  }

  Future<void> _retry() async {
    setState(() {
      _error   = false;
      _errorMessage = '';
      _logs.clear();
    });
    await _start();
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Spacer(),

              // ── Logo ───────────────────────────────────────────────────────
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: const Color(0xFF0D2137),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _kBlue, width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: _kBlue.withValues(alpha: 0.25),
                      blurRadius: 30,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: const Icon(Icons.security, size: 40, color: _kBlue),
              ),
              const SizedBox(height: 20),
              const Text(
                'WEAPON DETECTION',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 3,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Security Guard System',
                style: TextStyle(color: Color(0xFF8B949E), fontSize: 13),
              ),

              const Spacer(),

              // ── Status / Error ─────────────────────────────────────────────
              if (_error) ...[
                _buildErrorCard(),
              ] else ...[
                _buildLoadingCard(),
              ],

              const Spacer(),

              // ── Version tag ────────────────────────────────────────────────
              const Text(
                'Initialising backend services…',
                style: TextStyle(color: Color(0xFF484F58), fontSize: 11),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  // ── Loading card ───────────────────────────────────────────────────────────

  Widget _buildLoadingCard() {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 480),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF30363D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                if (_done)
                  const Icon(Icons.check_circle, color: _kGreen, size: 18)
                else
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        color: _kBlue, strokeWidth: 2),
                  ),
                const SizedBox(width: 10),
                Text(
                  _done ? 'Backend Ready' : 'Starting Backend…',
                  style: TextStyle(
                    color: _done ? _kGreen : Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),

          const Divider(color: Color(0xFF21262D), height: 1),

          // Log output
          SizedBox(
            height: 180,
            child: ListView.builder(
              controller: _sc,
              padding: const EdgeInsets.all(12),
              itemCount: _logs.length,
              itemBuilder: (_, i) {
                final line = _logs[i];
                Color color = const Color(0xFF8B949E);
                if (line.startsWith('✓')) color = _kGreen;
                if (line.startsWith('[') && line.contains('ERROR')) {
                  color = _kRed;
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    line,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontFamily: 'monospace',
                      height: 1.4,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ── Error card ─────────────────────────────────────────────────────────────

  Widget _buildErrorCard() {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 480),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kRed.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title
          const Row(
            children: [
              Icon(Icons.error_outline, color: _kRed, size: 20),
              SizedBox(width: 10),
              Text(
                'Backend Failed to Start',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Error message
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _kRed.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _kRed.withValues(alpha: 0.3)),
            ),
            child: Text(
              _errorMessage,
              style: const TextStyle(
                color: Color(0xFFFF6B6B),
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Buttons
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh,
                      color: Colors.white, size: 18),
                  label: const Text('Retry',
                      style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kBlue,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _goToLogin,
                  icon: const Icon(Icons.skip_next,
                      color: Color(0xFF8B949E), size: 18),
                  label: const Text('Skip',
                      style: TextStyle(color: Color(0xFF8B949E))),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF30363D)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Skip opens the app without the live camera feed.\n'
            'Run start_backend.bat manually and restart the app.',
            style: TextStyle(color: Color(0xFF484F58), fontSize: 11, height: 1.4),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
