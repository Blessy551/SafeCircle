import 'package:flutter/foundation.dart';
import 'package:vibration/vibration.dart';
import '../web/web_bridge.dart';

class Haptics {
  static void vibrate(int milliseconds) {
    if (kIsWeb) {
      WebBridge.vibrate(milliseconds);
      return;
    }
    Vibration.vibrate(duration: milliseconds);
  }
}
