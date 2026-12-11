import 'package:flutter/foundation.dart';
import 'package:vibration/vibration.dart';
import '../web/web_bridge.dart';

class Haptics {
  /// The server has the SOS: three long, strong pulses.
  static const sosConfirmed = [0, 600, 200, 600, 200, 600];

  /// The SOS is only queued until there is signal: two short pulses, so it feels different.
  static const sosQueued = [0, 150, 250, 150];

  static void vibrate(int milliseconds) {
    if (kIsWeb) {
      WebBridge.vibrate(milliseconds);
      return;
    }
    Vibration.vibrate(duration: milliseconds);
  }

  /// [pattern] alternates wait and vibrate times in ms, starting with a wait.
  static void pattern(List<int> pattern) {
    if (kIsWeb) {
      // The web bridge takes one duration; use the first pulse.
      if (pattern.length > 1) WebBridge.vibrate(pattern[1]);
      return;
    }
    Vibration.vibrate(
      pattern: pattern,
      intensities: [for (var i = 0; i < pattern.length; i++) i.isOdd ? 255 : 0],
    );
  }
}
