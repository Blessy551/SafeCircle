class WebBridge {
  static bool get motionPermissionRequired => false;

  static Future<bool> requestMotionPermission() async => true;

  static void onPageVisible(void Function() callback) {}

  /// Native apps have no hidden browser tab.
  static bool get pageVisible => true;

  static void playAlertTone() {}

  static void vibrate(int milliseconds) {}
}
