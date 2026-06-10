import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Manages the Python detection backend processes on Windows/macOS/Linux desktop.
/// On Android/iOS this is a no-op — guards only need Firestore, not the local server.
class BackendService {
  static Process? _mainProcess;
  static Process? _videoProcess;
  static bool _started = false;

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Returns true if the backend is already answering on port 8765.
  static Future<bool> isAlreadyRunning() async {
    if (!_isDesktop) return false;
    try {
      await http
          .get(Uri.parse('http://127.0.0.1:8765/'))
          .timeout(const Duration(seconds: 1));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Start both backend services.
  /// [onStatus] is called with human-readable status lines.
  /// Throws a descriptive [Exception] if anything fails.
  static Future<void> start({
    required void Function(String message) onStatus,
  }) async {
    // Mobile or already started — skip
    if (!_isDesktop) {
      onStatus('Mobile mode: backend runs on the server PC.');
      return;
    }
    if (_started) {
      onStatus('Backend already running.');
      return;
    }

    // Locate detection_service/
    final serviceDir = _findServiceDir();
    if (serviceDir == null) {
      throw Exception(
        'Cannot find the detection_service folder.\n'
        'Make sure you are running from the project root.',
      );
    }
    onStatus('Backend folder: ${serviceDir.path}');

    // Locate Python
    final python = await _findPython(onStatus);
    if (python == null) {
      throw Exception(
        'Python not found.\n'
        'Install Python 3.10+ from https://python.org\n'
        'and tick "Add Python to PATH" during setup.',
      );
    }

    // ── Start video_detector.py (port 8766) ──────────────────────────────────
    onStatus('Starting Video Analysis Server…');
    _videoProcess = await Process.start(
      python,
      ['video_detector.py'],
      workingDirectory: serviceDir.path,
    );
    _forwardLogs(_videoProcess!, 'VideoDetector', onStatus);

    // ── Start main.py (port 8765) ─────────────────────────────────────────────
    onStatus('Starting Live Camera Detection…');
    _mainProcess = await Process.start(
      python,
      ['main.py'],
      workingDirectory: serviceDir.path,
    );
    _forwardLogs(_mainProcess!, 'LiveCamera', onStatus);

    // ── Wait for both ports ───────────────────────────────────────────────────
    onStatus('Loading AI models — first run may take 60 seconds…');
    await Future.wait([
      _waitForPort(8766, 'Video Analysis Server', onStatus),
      _waitForPort(8765, 'Live Camera Detection', onStatus),
    ]);

    _started = true;
  }

  /// Kill both Python processes cleanly.
  static Future<void> stopAll() async {
    if (!_isDesktop) return;
    try {
      _mainProcess?.kill(ProcessSignal.sigterm);
      _videoProcess?.kill(ProcessSignal.sigterm);
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 600));
    try {
      _mainProcess?.kill();
      _videoProcess?.kill();
    } catch (_) {}
    _mainProcess  = null;
    _videoProcess = null;
    _started      = false;
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  static bool get _isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// Walk up from the executable and current directory to find detection_service/.
  static Directory? _findServiceDir() {
    // Debug: current directory is the project root when using `flutter run`
    final fromCwd = Directory('detection_service');
    if (fromCwd.existsSync()) return fromCwd;

    // Release build: walk up from the exe location
    var dir = File(Platform.resolvedExecutable).parent;
    for (int i = 0; i < 8; i++) {
      final candidate = Directory(
          '${dir.path}${Platform.pathSeparator}detection_service');
      if (candidate.existsSync()) return candidate;
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    return null;
  }

  /// Try python / python3 / py until one responds.
  static Future<String?> _findPython(void Function(String) onStatus) async {
    for (final cmd in ['python', 'python3', 'py']) {
      try {
        final r = await Process.run(cmd, ['--version']);
        if (r.exitCode == 0) {
          final ver = '${r.stdout}${r.stderr}'.trim();
          onStatus('Python found: $ver  ($cmd)');
          return cmd;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Pipe stdout/stderr of a process to [onStatus].
  static void _forwardLogs(
      Process proc, String tag, void Function(String) onStatus) {
    for (final stream in [proc.stdout, proc.stderr]) {
      stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.trim().isNotEmpty) onStatus('[$tag] $line');
      });
    }
  }

  /// Poll [port] every 500 ms until it responds. Timeout 90 s.
  static Future<void> _waitForPort(
      int port, String name, void Function(String) onStatus) async {
    final uri = Uri.parse('http://127.0.0.1:$port/');
    for (int i = 0; i < 180; i++) {
      await Future.delayed(const Duration(milliseconds: 500));
      try {
        await http.get(uri).timeout(const Duration(seconds: 1));
        onStatus('✓ $name ready (port $port)');
        return;
      } catch (_) {}
    }
    throw Exception(
        '$name (port $port) did not respond within 90 seconds.\n'
        'Check the service window for error details.');
  }
}
