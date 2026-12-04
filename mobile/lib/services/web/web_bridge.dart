// Browser-only helpers. Native builds get no-op stubs.
export 'web_bridge_stub.dart' if (dart.library.js_interop) 'web_bridge_web.dart';
