import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'push_service.dart';

/// The channels the server names in its pushes. Android keeps the first settings a channel gets.
const pushChannels = [
  AndroidNotificationChannel(
    'safecircle_alerts',
    'Emergency alerts',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  ),
  AndroidNotificationChannel('safecircle_updates', 'Circle and trip updates', importance: Importance.high),
];

class FirebasePushMessaging implements PushMessaging {
  final FlutterLocalNotificationsPlugin _notifications;

  FirebasePushMessaging(this._notifications);

  static PushEvent _event(RemoteMessage m) => (id: m.messageId, data: m.data);

  /// The Firebase project comes from android/app/google-services.json.
  @override
  Future<void> start() async {
    try {
      final android = _notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      for (final channel in pushChannels) {
        await android?.createNotificationChannel(channel);
      }
    } catch (e) {
      // Pushes still arrive without them, on Android's own default channel.
      debugPrint('Could not create the notification channels: ${e.runtimeType}');
    }
    await Firebase.initializeApp();
  }

  @override
  Future<String?> getToken() => FirebaseMessaging.instance.getToken();

  @override
  Future<void> deleteToken() => FirebaseMessaging.instance.deleteToken();

  @override
  Stream<String> get tokenRefresh => FirebaseMessaging.instance.onTokenRefresh;

  @override
  Stream<PushEvent> get received => FirebaseMessaging.onMessage.map(_event);

  @override
  Stream<PushEvent> get opened => FirebaseMessaging.onMessageOpenedApp.map(_event);

  @override
  Future<PushEvent?> initialTap() async {
    final message = await FirebaseMessaging.instance.getInitialMessage();
    return message == null ? null : _event(message);
  }
}
