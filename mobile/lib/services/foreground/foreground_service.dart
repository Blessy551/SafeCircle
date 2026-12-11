import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// The trip's one Android foreground service (type location). It runs no task of its own: it keeps
/// the process, and with it the main isolate and its location stream, alive while a trip runs.
/// Skipped on web, where the wake lock and the visible-page reminder take its place.
class ForegroundTripService {
  static bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static String notificationText(String destination) {
    final where = destination.trim();
    return where.isEmpty ? 'Sharing your location on the way' : 'Sharing your location on the way to $where';
  }

  static void init() {
    if (!_supported) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'safecircle_trip',
        channelName: 'SafeCircle live trip',
        channelDescription: 'Shown while a trip is sharing your location.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        allowWakeLock: true,
      ),
    );
  }

  /// Starts the service, or updates its text if it already runs. Tapping the notification opens
  /// the app. Must be called while the app is on screen and location is allowed (Android 14+).
  static Future<void> start(String destinationLabel) async {
    if (!_supported) return;
    const title = 'SafeCircle trip active';
    final text = notificationText(destinationLabel);
    final ServiceRequestResult result;
    if (await FlutterForegroundTask.isRunningService) {
      result = await FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text);
    } else {
      result = await FlutterForegroundTask.startService(notificationTitle: title, notificationText: text);
    }
    if (result is ServiceRequestFailure) {
      debugPrint('Trip foreground service did not start: ${result.error}');
    }
  }

  static Future<void> stop() async {
    if (!_supported) return;
    if (await FlutterForegroundTask.isRunningService) {
      final result = await FlutterForegroundTask.stopService();
      if (result is ServiceRequestFailure) debugPrint('Trip foreground service did not stop: ${result.error}');
    }
  }
}
