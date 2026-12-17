import 'package:flutter/widgets.dart';

class WebBridge {
  static bool get tripBannerAvailable => false;
  static bool get tripBannerEnabled => false;
  static Future<bool> toggleTripBanner() async => false;
  static void setTripStatus(String text) {}

  static bool get motionPermissionRequired => false;

  static Future<bool> requestMotionPermission() async => true;

  /// Native: the app came back to the front. The listener lives as long as the app.
  static void onPageVisible(void Function() callback) {
    AppLifecycleListener(onResume: callback);
  }

  /// Native apps have no hidden browser tab. The notifications poll keeps running in the
  /// background on purpose: a circle member's SOS still vibrates the phone.
  static bool get pageVisible => true;

  static void playAlertTone() {}

  static void vibrate(int milliseconds) {}

  /// No share sheet here; callers copy the text instead.
  static Future<bool> shareText(String text) async => false;
}
