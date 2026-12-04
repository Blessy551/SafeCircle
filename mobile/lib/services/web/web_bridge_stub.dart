class WebBridge {
  static bool get motionPermissionRequired => false;

  static Future<bool> requestMotionPermission() async => true;

  static void onPageVisible(void Function() callback) {}

  static void playAlertTone() {}

  static void vibrate(int milliseconds) {}
}
