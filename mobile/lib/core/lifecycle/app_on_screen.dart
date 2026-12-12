import 'package:flutter/widgets.dart';

/// True while the app is in front of the user. Screen refresh timers skip their tick
/// otherwise: nobody sees the result, and it costs battery and data.
bool appOnScreen() {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}
