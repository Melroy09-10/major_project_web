// Conditional export:
//   Web  → stub (no-op, browser cannot spawn local processes)
//   io   → full desktop implementation (Windows / macOS / Linux)
export 'backend_service_io.dart'
    if (dart.library.html) 'backend_service_stub.dart';
