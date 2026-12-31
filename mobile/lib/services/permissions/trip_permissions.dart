import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The steps of the Android permission flow at trip start. Each ask has our own explanation
/// first, because Play requires a prominent disclosure before the system location prompt.
enum PermissionStep {
  /// Location is switched off for the whole phone.
  locationServiceOff,

  /// Explain why we need location, then ask for while-in-use location.
  locationDisclosure,

  /// Location was refused. The trip cannot start; offer app settings.
  locationBlocked,

  /// Explain trip notifications, then ask (Android 13+ only; granted below that).
  notificationDisclosure,

  /// Explain the battery exemption and the maker-specific steps. Never blocks the trip.
  batteryDisclosure,

  /// Everything the trip needs is in place.
  done,
}

enum LocationAccess { granted, notAsked, denied, deniedForever }

/// What the phone and this app know right now.
class PermissionSnapshot {
  final bool locationServiceOn;
  final LocationAccess location;

  /// The system location prompt was shown in this run of the flow.
  final bool locationAskedThisRun;
  final bool notificationsGranted;

  /// Notifications and the battery screen are offered once, at the first trip start.
  final bool notificationsOffered;
  final bool batteryExempt;
  final bool batteryOffered;

  const PermissionSnapshot({
    required this.locationServiceOn,
    required this.location,
    this.locationAskedThisRun = false,
    required this.notificationsGranted,
    required this.notificationsOffered,
    required this.batteryExempt,
    required this.batteryOffered,
  });

  PermissionSnapshot copyWith({
    bool? locationServiceOn,
    LocationAccess? location,
    bool? locationAskedThisRun,
    bool? notificationsGranted,
    bool? notificationsOffered,
    bool? batteryExempt,
    bool? batteryOffered,
  }) {
    return PermissionSnapshot(
      locationServiceOn: locationServiceOn ?? this.locationServiceOn,
      location: location ?? this.location,
      locationAskedThisRun: locationAskedThisRun ?? this.locationAskedThisRun,
      notificationsGranted: notificationsGranted ?? this.notificationsGranted,
      notificationsOffered: notificationsOffered ?? this.notificationsOffered,
      batteryExempt: batteryExempt ?? this.batteryExempt,
      batteryOffered: batteryOffered ?? this.batteryOffered,
    );
  }
}

/// The next step to show. Location comes first and is the only step that can block a trip.
PermissionStep nextPermissionStep(PermissionSnapshot s) {
  if (!s.locationServiceOn) return PermissionStep.locationServiceOff;
  switch (s.location) {
    case LocationAccess.granted:
      break;
    case LocationAccess.deniedForever:
      return PermissionStep.locationBlocked;
    case LocationAccess.notAsked:
    case LocationAccess.denied:
      return s.locationAskedThisRun ? PermissionStep.locationBlocked : PermissionStep.locationDisclosure;
  }
  if (!s.notificationsGranted && !s.notificationsOffered) return PermissionStep.notificationDisclosure;
  if (!s.batteryExempt && !s.batteryOffered) return PermissionStep.batteryDisclosure;
  return PermissionStep.done;
}

/// The phone's side of the flow, behind an interface so the flow can be tested without a device.
abstract class PermissionGateway {
  Future<PermissionSnapshot> snapshot();
  Future<LocationAccess> requestLocation();
  Future<bool> requestNotifications();
  Future<bool> notificationsAllowed();
  Future<void> openNotificationSettings();
  Future<void> openBatterySettings();
  Future<void> openAppSettings();
  Future<void> openLocationSettings();
  Future<void> markNotificationsOffered();
  Future<void> markBatteryOffered();
}

class AndroidPermissionGateway implements PermissionGateway {
  static const _notificationsKey = 'perm.notificationsOffered';
  static const _batteryKey = 'perm.batteryOffered';

  static LocationAccess _access(LocationPermission p) => switch (p) {
        LocationPermission.always || LocationPermission.whileInUse => LocationAccess.granted,
        LocationPermission.deniedForever => LocationAccess.deniedForever,
        LocationPermission.denied => LocationAccess.denied,
        LocationPermission.unableToDetermine => LocationAccess.notAsked,
      };

  @override
  Future<PermissionSnapshot> snapshot() async {
    final prefs = await SharedPreferences.getInstance();
    return PermissionSnapshot(
      locationServiceOn: await Geolocator.isLocationServiceEnabled(),
      location: _access(await Geolocator.checkPermission()),
      notificationsGranted: await notificationsAllowed(),
      notificationsOffered: prefs.getBool(_notificationsKey) ?? false,
      batteryExempt: await FlutterForegroundTask.isIgnoringBatteryOptimizations,
      batteryOffered: prefs.getBool(_batteryKey) ?? false,
    );
  }

  @override
  Future<LocationAccess> requestLocation() async => _access(await Geolocator.requestPermission());

  @override
  Future<bool> requestNotifications() async =>
      await FlutterForegroundTask.requestNotificationPermission() == NotificationPermission.granted;

  @override
  Future<bool> notificationsAllowed() async =>
      await FlutterForegroundTask.checkNotificationPermission() == NotificationPermission.granted;

  @override
  Future<void> openNotificationSettings() async {
    await FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.openAppNotificationSettings();
  }

  /// Opens the system list of apps that may ignore battery optimisation. This needs no
  /// permission, unlike the direct prompt, which Play restricts.
  @override
  Future<void> openBatterySettings() => FlutterForegroundTask.openIgnoreBatteryOptimizationSettings();

  @override
  Future<void> openAppSettings() => Geolocator.openAppSettings();

  @override
  Future<void> openLocationSettings() => Geolocator.openLocationSettings();

  @override
  Future<void> markNotificationsOffered() async =>
      (await SharedPreferences.getInstance()).setBool(_notificationsKey, true);

  @override
  Future<void> markBatteryOffered() async => (await SharedPreferences.getInstance()).setBool(_batteryKey, true);
}

/// The Android permission flow runs only in the Android app; the browser asks on its own.
final permissionGatewayProvider = Provider<PermissionGateway?>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? AndroidPermissionGateway() : null,
);
