// Web stub — backend is started manually when running in a browser.
class BackendService {
  static Future<bool> isAlreadyRunning() async => false;

  static Future<void> start({
    required void Function(String message) onStatus,
  }) async {
    onStatus('Web mode: start the backend manually with start_backend.bat');
  }

  static Future<void> stopAll() async {}
}
