import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../services/web/web_bridge.dart';
import '../onboarding/onboarding_state.dart';
import '../trip/trip_actions.dart';
import 'change_pin_screen.dart';
import 'check_pins_screen.dart';
import 'edit_profile_dialog.dart';
import 'forgot_pin_screen.dart';
import 'nav_side_picker.dart';
import 'pin_setup_screen.dart';
import '../../core/widgets/nav_pill_room.dart';
import '../../core/widgets/pin_gate_dialog.dart';
import '../../services/api/api_client.dart';
import '../../services/permissions/trip_permissions.dart';
import '../../services/sos/sos_sender.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _saving = false;
  bool _shakeEnabled = true;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authProvider).user;
    _shakeEnabled = (user?['shakeEnabled'] as bool?) ?? true;
  }

  Future<void> _saveSettings() async {
    setState(() => _saving = true);
    try {
      await ref.read(authProvider.notifier).updateMe({'shakeEnabled': _shakeEnabled});
      _showMessage('Settings saved');
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// The tour runs on Home, and not during a trip, where it would cover the trip screens.
  void _replayTour() {
    if (ref.read(activeTripProvider) != null) {
      _showMessage('The app tour is available when no trip is running.');
      return;
    }
    context.go('/home');
    ref.read(tourProvider.notifier).start();
  }

  /// Without a safe PIN there is nothing to change yet, so both PINs are set up together.
  Future<void> _openPin({required bool duress}) async {
    final hasSafePin = (ref.read(authProvider).user?['hasSafePin'] as bool?) ?? false;
    if (hasSafePin) {
      await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ChangePinScreen(duress: duress)));
    } else if (await PinSetupScreen.open(context)) {
      _showMessage('PINs saved');
    }
  }

  Future<void> _requestMotionAccess() async {
    final granted = await WebBridge.requestMotionPermission();
    ref.read(motionPermissionProvider.notifier).state = granted;
    if (mounted && !granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Motion access was not allowed. Reload the page and tap the button again to allow it.',
          ),
        ),
      );
    }
  }

  /// Signing out drops anything unsent. An SOS still waiting for signal is the one thing worth
  /// stopping for, so the user confirms that first.
  Future<void> _signOut() async {
    if (ref.read(outboxServiceProvider).hasPendingSos) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Sign out?'),
          content: const Text('An SOS is still waiting to send. Signing out cancels it.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Stay signed in')),
            TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Sign out')),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    if (!await _endSession() || !mounted) return;
    await signOutAndClearDevice(ref);
  }

  /// Ends the session on the server too. While a trip is open or an SOS is waiting this needs the
  /// PIN, so it returns false when the user backs out. The server answers the safe and the duress
  /// PIN alike.
  Future<bool> _endSession() async {
    final api = ref.read(apiClientProvider);
    final hasPin = ref.read(authProvider).user?['hasSafePin'] == true;
    final needsPin = hasPin &&
        (ref.read(activeTripProvider) != null || ref.read(outboxServiceProvider).hasPendingSos);
    final sosId = const Uuid().v4();
    Future<void> send([String? pin, Map<String, dynamic>? location]) async {
      await api.request('POST', '/me/sign-out', timeout: const Duration(seconds: 8), body: {
        'sosId': sosId,
        if (api.refreshToken != null) 'refreshToken': api.refreshToken,
        if (pin != null) 'pin': pin,
        if (location != null) 'location': location,
      });
    }

    if (!needsPin) {
      try {
        await send();
        return true;
      } on ApiException catch (e) {
        // A trip this screen did not know about. Anything else, such as no signal, must not
        // keep someone without a trip signed in.
        if (e.code != 'PIN_REQUIRED') return true;
      } catch (e) {
        debugPrint('Could not end the session on the server: $e');
        return true;
      }
    }
    if (!mounted) return false;
    final location = quickLocation(ref);
    final result = await showPinGateDialog(
      context,
      title: 'Enter your PIN to sign out',
      message: 'A trip is open. Signing out stops sharing your location from this phone.',
      confirmLabel: 'Sign out',
      backLabel: 'Stay signed in',
      failureText: 'Could not sign out. Check your connection and try again.',
      submit: (pin) async => send(pin, await location),
    );
    return result != null;
  }


  @override
  Widget build(BuildContext context) {
    final highContrast = ref.watch(highContrastProvider);
    final sensitivity = ref.watch(shakeSensitivityProvider);
    final motionAllowed = ref.watch(motionPermissionProvider);
    final user = ref.watch(authProvider).user;
    final hasSafePin = (user?['hasSafePin'] as bool?) ?? false;
    final hasDuressPin = (user?['hasDuressPin'] as bool?) ?? false;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            MediaQuery.sizeOf(context).width > 752 ? (MediaQuery.sizeOf(context).width - 720) / 2 : 16,
            8,
            MediaQuery.sizeOf(context).width > 752 ? (MediaQuery.sizeOf(context).width - 720) / 2 : 16,
            24,
          ),
          children: roomForPill([
            const IntroCard(
              tone: HeroTone.amber,
              eyebrow: 'Your account',
              title: 'Settings',
              body: 'Safety controls, PINs, and your account data.',
            ),
            const SizedBox(height: 16),
            _ProfileCard(
              name: (user?['name'] as String?) ?? '',
              email: (user?['email'] as String?) ?? '',
              onEdit: () async {
                if (await showEditProfileDialog(context)) _showMessage('Profile saved.');
              },
            ),
            const SizedBox(height: 16),
            _Card(
              accent: AppTokens.sky,
              padding: const EdgeInsets.all(16),
              decoration: AppTheme.cardDecoration(highContrast: highContrast),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    title: const Text('Shake to trigger SOS'),
                    value: _shakeEnabled,
                    onChanged: (v) => setState(() => _shakeEnabled = v),
                  ),
                  const SizedBox(height: 8),
                  Text('Shake sensitivity (${sensitivity.toStringAsFixed(1)} g)'),
                  Slider(
                    value: sensitivity,
                    min: 1.8,
                    max: 4.0,
                    divisions: 11,
                    label: '${sensitivity.toStringAsFixed(1)} g',
                    onChanged: (v) => ref.read(shakeSensitivityProvider.notifier).state = v,
                  ),
                  if (kIsWeb) ...[
                    const SizedBox(height: 8),
                    Text(
                      motionAllowed
                          ? 'Motion access: allowed. Shake works while this page is open.'
                          : 'Motion access: not allowed yet. Shake needs it in this browser.',
                    ),
                    const Text('The SOS button on screen always works, with or without shake.'),
                    if (!motionAllowed) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _requestMotionAccess,
                        icon: const Icon(LucideIcons.smartphone),
                        label: const Text('Allow motion access for shake'),
                      ),
                    ],
                  ],
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: _saving ? null : _saveSettings,
                    child: Text(_saving ? 'Saving...' : 'Save safety settings'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _Card(
              accent: AppTokens.accent,
              padding: const EdgeInsets.all(16),
              decoration: AppTheme.cardDecoration(highContrast: highContrast),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Your PINs', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  _PinRow(
                    name: 'Safe PIN',
                    text: 'Ends a trip or cancels an SOS.',
                    isSet: hasSafePin,
                    onPressed: () => _openPin(duress: false),
                  ),
                  const Divider(height: 24, color: AppTokens.line),
                  _PinRow(
                    name: 'Duress PIN',
                    text: 'Looks the same, but silently alerts your circle.',
                    isSet: hasDuressPin,
                    onPressed: () => _openPin(duress: true),
                  ),
                  if (hasSafePin) ...[
                    const Divider(height: 24, color: AppTokens.line),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(builder: (_) => const CheckPinsScreen()),
                      ),
                      icon: const Icon(LucideIcons.keyRound),
                      label: const Text('Check my PINs'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(builder: (_) => const ForgotPinScreen()),
                      ),
                      child: const Text('Forgot your safe PIN?'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        if (await confirmSafety(context, ref)) _showMessage('Safety confirmed.');
                      },
                      icon: const Icon(LucideIcons.circleCheck),
                      label: const Text("Confirm I'm safe"),
                    ),
                  ],
                ],
              ),
            ),
            if (ref.watch(permissionGatewayProvider) case final gateway?) ...[
              const SizedBox(height: 16),
              _Card(
                accent: AppTokens.sky,
                padding: const EdgeInsets.all(16),
                decoration: AppTheme.cardDecoration(highContrast: highContrast),
                child: _NotificationsRow(gateway: gateway),
              ),
            ],
            const SizedBox(height: 16),
            _Card(
              accent: AppTokens.lilac,
              padding: const EdgeInsets.all(16),
              decoration: AppTheme.cardDecoration(highContrast: highContrast),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    title: const Text('High contrast mode'),
                    value: highContrast,
                    onChanged: (v) => ref.read(highContrastProvider.notifier).state = v,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _Card(
              accent: AppTokens.navy,
              padding: const EdgeInsets.all(16),
              decoration: AppTheme.cardDecoration(highContrast: highContrast),
              child: const NavSidePicker(),
            ),
            const SizedBox(height: 16),
            _Card(
              accent: AppTokens.sky,
              padding: const EdgeInsets.all(16),
              decoration: AppTheme.cardDecoration(highContrast: highContrast),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Getting started', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  const Text('See again what Cove does and where everything is.'),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _replayTour,
                    icon: const Icon(LucideIcons.mapPinned),
                    label: const Text('Take the app tour again'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => context.push('/welcome'),
                    icon: const Icon(LucideIcons.bookOpen),
                    label: const Text('See the welcome again'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),
            OutlinedButton.icon(
              onPressed: _signOut,
              icon: const Icon(LucideIcons.logOut),
              label: const Text('Sign out'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => context.go('/privacy'),
              icon: const Icon(LucideIcons.fileText),
              label: const Text('Privacy policy'),
            ),
            TextButton.icon(
              onPressed: () => showLicensePage(context: context, applicationName: 'Cove'),
              icon: const Icon(LucideIcons.scrollText),
              label: const Text('Licences'),
            ),
            TextButton.icon(
              onPressed: () => context.go('/delete-account'),
              icon: const Icon(LucideIcons.userX),
              label: const Text('Delete account'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Navy card with the person's initials, name and email, and the edit button.
class _ProfileCard extends StatelessWidget {
  final String name;
  final String email;
  final VoidCallback onEdit;

  const _ProfileCard({required this.name, required this.email, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.heroDecoration(),
      child: Row(
        children: [
          InitialsAvatar(name: name.isEmpty ? '?' : name, size: 56, ring: Colors.white),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Eyebrow('Your profile', color: AppTokens.onNavyMuted),
                const SizedBox(height: 2),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFonts.display(const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: Colors.white)),
                ),
                Text(
                  email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: AppTokens.onNavyMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onEdit,
            style: TextButton.styleFrom(
              backgroundColor: const Color(0x1FFFFFFF),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: const BorderSide(color: Color(0x33FFFFFF)),
              ),
              textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            child: const Text('Edit profile'),
          ),
        ],
      ),
    );
  }
}

/// Whether the phone lets Cove show notifications. Only the system settings can change that.
class _NotificationsRow extends StatefulWidget {
  final PermissionGateway gateway;

  const _NotificationsRow({required this.gateway});

  @override
  State<_NotificationsRow> createState() => _NotificationsRowState();
}

class _NotificationsRowState extends State<_NotificationsRow> {
  /// Null until the phone has answered.
  bool? _on;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from the system settings, the answer may have changed.
    _lifecycle = AppLifecycleListener(onResume: _read);
    _read();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    try {
      final on = await widget.gateway.notificationsAllowed();
      if (mounted) setState(() => _on = on);
    } catch (e) {
      debugPrint('Could not read the notification setting: $e');
    }
  }

  Future<void> _open() async {
    try {
      await widget.gateway.openNotificationSettings();
    } catch (e) {
      debugPrint('Could not open the notification settings: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: const Text('Notifications'),
      trailing: Text(
        switch (_on) { true => 'On', false => 'Off', null => '' },
        style: Theme.of(context).textTheme.titleMedium,
      ),
      onTap: _open,
    );
  }
}

class _PinRow extends StatelessWidget {
  final String name;
  final String text;
  final bool isSet;
  final VoidCallback onPressed;

  const _PinRow({required this.name, required this.text, required this.isSet, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final action = isSet ? 'Change' : 'Set';
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isSet ? name : '$name (not set)', style: t.titleMedium),
              Text(text, style: t.bodyMedium),
            ],
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton(
          // The theme's buttons fill the width; this one sits in a row.
          style: OutlinedButton.styleFrom(minimumSize: const Size(96, 48)),
          onPressed: onPressed,
          child: Text(action, semanticsLabel: '$action $name'),
        ),
      ],
    );
  }
}

/// A settings card. The transparent Material lets list tiles show their ripple
/// on top of the card's white fill.
class _Card extends StatelessWidget {
  final EdgeInsetsGeometry padding;
  final Decoration decoration;
  final Widget child;

  /// Colour of the thin strip down the left edge.
  final Color accent;

  const _Card({required this.padding, required this.decoration, required this.child, required this.accent});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: decoration,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTokens.cardRadius),
        child: Stack(
          children: [
            Material(
              type: MaterialType.transparency,
              child: Padding(padding: padding.add(const EdgeInsets.only(left: 4)), child: child),
            ),
            // A short coloured bar marks each section, as the design's section headings do.
            Positioned(left: 0, top: 18, height: 22, width: 4, child: ColoredBox(color: accent)),
          ],
        ),
      ),
    );
  }
}
