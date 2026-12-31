import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import '../../core/theme/app_theme.dart';

/// The trip's one Android foreground service (type location). It runs no task of its own: it keeps
/// the process, and with it the main isolate and its location stream, alive while a trip runs.
/// Skipped on web, where the wake lock and the visible-page reminder take its place.
class ForegroundTripService {
  static bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static String notificationText(String destination) {
    final where = destination.trim();
    return where.isEmpty ? 'Sharing your location on the way' : 'Sharing your location on the way to $where';
  }

  // Only use the status shown to the traveller.
  static String statusText(String destination, String? status) => switch (status) {
        'checkin_due' => 'Check-in due. Open Cove to respond.',
        'alert' => 'Check-in missed. Open Cove to say you are safe.',
        'sos' => 'SOS active. Your circle can follow your location.',
        _ => notificationText(destination),
      };

  static Future<void> update(String destination, String status) async {
    if (!_supported || !await FlutterForegroundTask.isRunningService) return;
    final result = await FlutterForegroundTask.updateService(
      notificationTitle: 'Cove trip active',
      notificationText: statusText(destination, status),
    );
    if (result is ServiceRequestFailure) debugPrint('Trip notification update failed: ${result.error}');
  }

  static void init() {
    if (!_supported) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'safecircle_trip',
        channelName: 'Cove live trip',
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
  static Future<void> start(String destinationLabel, {String? status}) async {
    if (!_supported) return;
    const title = 'Cove trip active';
    final text = statusText(destinationLabel, status);
    final ServiceRequestResult result;
    if (await FlutterForegroundTask.isRunningService) {
      result = await FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text);
    } else {
      result = await FlutterForegroundTask.startService(
        notificationTitle: title,
        notificationText: text,
        // The white Cove mark on navy, like the app icon; the launcher icon itself would show as a white square.
        notificationIcon: const NotificationIcon(
          metaDataName: 'com.safecircle.TRIP_NOTIFICATION_ICON',
          backgroundColor: AppTokens.navy,
        ),
      );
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
