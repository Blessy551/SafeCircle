import 'dart:io' show Platform;

/// The real device OS, not the test's TargetPlatform, so widget tests keep using SharedPreferences.
bool get runningOnAndroid => Platform.isAndroid;
