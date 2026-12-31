import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../services/permissions/trip_permissions.dart';

/// Walks through the Android permissions a trip needs, each with our own explanation before the
/// system prompt. Returns true when the trip may start. Only location can stop a trip; refusing
/// notifications or the battery exemption is fine.
Future<bool> runTripPermissionFlow(BuildContext context, PermissionGateway gateway) async {
  var snap = await gateway.snapshot();
  while (true) {
    if (!context.mounted) return false;
    switch (nextPermissionStep(snap)) {
      case PermissionStep.done:
        return true;

      case PermissionStep.locationServiceOff:
        final open = await _show(context, _locationOff);
        if (open == true) await gateway.openLocationSettings();
        return false;

      case PermissionStep.locationDisclosure:
        if (await _show(context, _locationDisclosure) != true) return false;
        snap = snap.copyWith(location: await gateway.requestLocation(), locationAskedThisRun: true);

      case PermissionStep.locationBlocked:
        final open = await _show(context, _locationBlocked);
        if (open == true) await gateway.openAppSettings();
        return false;

      case PermissionStep.notificationDisclosure:
        final granted = await _show(context, _notifications) == true && await gateway.requestNotifications();
        await gateway.markNotificationsOffered();
        snap = snap.copyWith(notificationsGranted: granted, notificationsOffered: true);

      case PermissionStep.batteryDisclosure:
        if (await _show(context, _battery) == true) await gateway.openBatterySettings();
        await gateway.markBatteryOffered();
        snap = snap.copyWith(batteryOffered: true);
    }
  }
}

/// Offers notifications to someone the flow above never got to ask, for example because they
/// skipped location or only follow other people's trips. Shares the flow's flag, so nobody is asked
/// twice. [mayShow] is false while something more important is on screen; then it waits for next time.
Future<void> offerNotificationsOnce(
  BuildContext context,
  PermissionGateway gateway, {
  required bool Function() mayShow,
}) async {
  final snap = await gateway.snapshot();
  if (snap.notificationsGranted || snap.notificationsOffered) return;
  if (!context.mounted || !mayShow()) return;
  if (await _show(context, _circleNotifications) == true) await gateway.requestNotifications();
  await gateway.markNotificationsOffered();
}

Future<bool?> _show(BuildContext context, _Disclosure d) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _DisclosurePage(disclosure: d)),
  );
}

class _Disclosure {
  final IconData icon;
  final String title;
  final String body;
  final String primary;
  final String secondary;
  final bool makerSteps;

  const _Disclosure({
    required this.icon,
    required this.title,
    required this.body,
    required this.primary,
    required this.secondary,
    this.makerSteps = false,
  });
}

const _locationDisclosure = _Disclosure(
  icon: LucideIcons.mapPin,
  title: 'SafeCircle uses your location during a trip',
  body: 'While a trip is running, SafeCircle collects your precise location and shares it with the '
      'circles you picked, so they can follow you until you arrive. It keeps doing this while the '
      'screen is off or you use other apps, with a notification showing, and stops when the trip '
      'ends. If you press SOS, your location goes to everyone in your circles.\n\n'
      'On the next screen, choose "While using the app".',
  primary: 'Continue',
  secondary: 'Not now',
);

const _locationBlocked = _Disclosure(
  icon: LucideIcons.mapPinOff,
  title: 'Location is off for SafeCircle',
  body: 'A trip needs your location so your circle can follow you. Allow location for SafeCircle in '
      'app settings, then start the trip again.\n\nSOS still works without location.',
  primary: 'Open app settings',
  secondary: 'Close',
);

const _locationOff = _Disclosure(
  icon: LucideIcons.mapPinOff,
  title: 'Turn on location',
  body: "Your phone's location is switched off. Turn it on, then start the trip again.",
  primary: 'Open location settings',
  secondary: 'Close',
);

const _notifications = _Disclosure(
  icon: LucideIcons.bell,
  title: 'Allow trip notifications',
  body: 'SafeCircle shows a notification while a trip is running, so you always know your location is '
      'being shared. It also uses notifications for check-ins. Without them you may miss a check-in.',
  primary: 'Continue',
  secondary: 'Skip',
);

const _circleNotifications = _Disclosure(
  icon: LucideIcons.bell,
  title: 'Allow notifications',
  body: 'SafeCircle tells you when someone in your circle needs help, even when the app is closed.',
  primary: 'Continue',
  secondary: 'Skip',
);

const _battery = _Disclosure(
  icon: LucideIcons.batteryCharging,
  title: 'Keep your trip running',
  body: 'Some phones stop apps to save battery, which can stop your trip halfway. On the next screen, '
      'find SafeCircle and choose "Don\'t optimise" or "Unrestricted". You can skip this.',
  primary: 'Open battery settings',
  secondary: 'Skip',
  makerSteps: true,
);

/// Settings paths differ by maker and change between versions; these are the usual ones.
const makerBatterySteps = <(String, String)>[
  ('Samsung', 'Settings > Apps > SafeCircle > Battery > Unrestricted. Then Settings > Battery > '
      'Background usage limits: make sure SafeCircle is not under Sleeping or Deep sleeping apps.'),
  ('OnePlus', 'Settings > Apps > SafeCircle > Battery usage: turn on Allow background activity. '
      'In Recents, lock the SafeCircle card.'),
  ('Poco / Xiaomi', 'Settings > Apps > Manage apps > SafeCircle: turn on Autostart, and set Battery '
      'saver to No restrictions. In Recents, lock the SafeCircle card.'),
  ('Nothing', 'Settings > Apps > SafeCircle > Battery > Unrestricted.'),
];

class _DisclosurePage extends StatelessWidget {
  final _Disclosure disclosure;

  const _DisclosurePage({required this.disclosure});

  @override
  Widget build(BuildContext context) {
    final d = disclosure;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: d.secondary,
          icon: const Icon(LucideIcons.x),
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              children: [
                Icon(d.icon, size: 40, color: AppTokens.navy),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text(
                    d.title,
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppTokens.ink),
                  ),
                ),
                const SizedBox(height: 12),
                Text(d.body, style: const TextStyle(fontSize: 17, height: 1.45, color: AppTokens.ink)),
                if (d.makerSteps) ...[
                  const SizedBox(height: 16),
                  for (final (maker, steps) in makerBatterySteps)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(maker, style: const TextStyle(fontWeight: FontWeight.w700)),
                      childrenPadding: const EdgeInsets.only(bottom: 12),
                      expandedAlignment: Alignment.centerLeft,
                      children: [Text(steps, style: const TextStyle(fontSize: 16, color: AppTokens.inkMuted))],
                    ),
                ],
                const SizedBox(height: 28),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(d.primary),
                ),
                const SizedBox(height: 8),
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(d.secondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
