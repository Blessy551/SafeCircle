import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../../core/theme/app_theme.dart';

/// Shows a ringing heads-up notification for a fake call that comes due while Cove is not
/// on screen. Tapping it opens the app, which is already on the ringing /fake-call screen.
/// No full-screen intent and no exact alarm: Play restricts both.
abstract class FakeCallNotifier {
  Future<void> showRinging(String caller);
  Future<void> cancel();
}

/// Text on the notification. Kept plain so it reads like any incoming call.
String fakeCallNotificationTitle(String caller) => caller.isEmpty ? 'Incoming call' : caller;
const fakeCallNotificationBody = 'Incoming call';

/// True when the user cannot see the app, so only a notification can reach them.
bool appInBackground() {
  final state = WidgetsBinding.instance.lifecycleState;
  return state != null && state != AppLifecycleState.resumed;
}

class LocalFakeCallNotifier implements FakeCallNotifier {
  static const _id = 7001;
  static const channelId = 'safecircle_fake_call';
  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;

  LocalFakeCallNotifier(this._plugin);

  Future<void> init() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(android: AndroidInitializationSettings('@drawable/ic_stat_safecircle')),
      );
      _ready = true;
    } catch (e) {
      debugPrint('Fake call notifications unavailable: $e');
    }
  }

  @override
  Future<void> showRinging(String caller) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: _id,
        title: fakeCallNotificationTitle(caller),
        body: fakeCallNotificationBody,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            'Fake calls',
            channelDescription: 'Rings when a fake call you scheduled comes due.',
            color: AppTokens.navy,
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.call,
            visibility: NotificationVisibility.public,
            playSound: true,
            enableVibration: true,
            vibrationPattern: Int64List.fromList([0, 1000, 1000, 1000, 1000, 1000]),
            ongoing: true,
            autoCancel: true,
            timeoutAfter: 45000,
          ),
        ),
      );
    } catch (e) {
      // Without the notification permission the call still rings once the app is opened.
      debugPrint('Could not show the fake call notification: $e');
    }
  }

  @override
  Future<void> cancel() async {
    if (!_ready) return;
    try {
      await _plugin.cancel(id: _id);
    } catch (e) {
      debugPrint('Could not clear the fake call notification: $e');
    }
  }
}
