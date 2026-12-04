import 'dart:async';
import 'dart:math';
import 'package:sensors_plus/sensors_plus.dart';

class ShakeService {
  StreamSubscription<AccelerometerEvent>? _sub;
  final List<DateTime> _shakeTimestamps = [];
  DateTime? _lastTrigger;

  void start({
    required double thresholdG,
    required void Function() onShakeDetected,
  }) {
    stop();
    final thresholdMs2 = thresholdG * 9.81;

    _sub = accelerometerEventStream().listen((event) {
      final mag = sqrt(event.x * event.x + event.y * event.y + event.z * event.z);
      if (mag < thresholdMs2) return;

      final now = DateTime.now();
      if (_lastTrigger != null && now.difference(_lastTrigger!).inSeconds < 6) {
        return;
      }

      _shakeTimestamps.add(now);
      _shakeTimestamps.removeWhere((t) => now.difference(t).inMilliseconds > 1500);

      if (_shakeTimestamps.length >= 3) {
        _shakeTimestamps.clear();
        _lastTrigger = now;
        onShakeDetected();
      }
    });
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _shakeTimestamps.clear();
  }
}
