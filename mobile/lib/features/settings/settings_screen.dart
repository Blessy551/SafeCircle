import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../services/web/web_bridge.dart';
import 'change_pin_screen.dart';
import 'edit_profile_dialog.dart';
import 'pin_setup_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _saving = false;
  bool _shakeEnabled = true;
  List<Map<String, dynamic>> _routes = [];
  bool _loadingRoutes = false;
  String? _routesError;
  bool _deletingRoutes = false;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authProvider).user;
    _shakeEnabled = (user?['shakeEnabled'] as bool?) ?? true;
    _loadRoutes();
  }

  Future<void> _loadRoutes() async {
    setState(() {
      _loadingRoutes = true;
      _routesError = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      final res = await api.request('GET', '/me/routes');
      if (mounted) {
        setState(() => _routes = List<Map<String, dynamic>>.from(res['routes'] as List));
      }
    } catch (_) {
      if (mounted) setState(() => _routesError = 'Could not load learned routes. Check your connection, then tap Retry.');
    } finally {
      if (mounted) setState(() => _loadingRoutes = false);
    }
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
    await signOutAndClearDevice(ref);
  }

  Future<void> _deleteRoutes() async {
    setState(() {
      _deletingRoutes = true;
      _routesError = null;
    });
    try {
      await ref.read(apiClientProvider).request('DELETE', '/me/routes');
      await _loadRoutes();
    } catch (_) {
      if (mounted) setState(() => _routesError = 'Could not delete learned routes. Please try again.');
    } finally {
      if (mounted) setState(() => _deletingRoutes = false);
    }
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
          children: [
            const IntroCard(
              tone: HeroTone.amber,
              eyebrow: 'Your account',
              title: 'Settings',
              body: 'Safety controls, PINs, learned routes, and your account data.',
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
                ],
              ),
            ),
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
              accent: AppTokens.skyDeep,
              padding: const EdgeInsets.all(16),
              decoration: AppTheme.cardDecoration(highContrast: highContrast),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Learned routes', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  if (_loadingRoutes)
                    const Row(
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTokens.navy),
                        ),
                        SizedBox(width: 10),
                        Text('Loading learned routes...'),
                      ],
                    )
                  else if (_routesError != null) ...[
                    Semantics(liveRegion: true, child: Text(_routesError!)),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _loadRoutes,
                      icon: const Icon(LucideIcons.rotateCcw),
                      label: const Text('Retry'),
                    ),
                  ] else if (_routes.isEmpty)
                    const Text('No learned routes yet.')
                  else
                    ..._routes.map((r) => ListTile(
                          title: Text('${r['originCell']} to ${r['destCell']}'),
                          subtitle: Text('Trips completed: ${r['tripCount']}'),
                        )),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _routes.isEmpty || _deletingRoutes ? null : _deleteRoutes,
                    icon: _deletingRoutes
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTokens.navy),
                          )
                        : const Icon(LucideIcons.trash2),
                    label: Text(_deletingRoutes ? 'Deleting...' : 'Delete learned routes'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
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
              onPressed: () => context.go('/delete-account'),
              icon: const Icon(LucideIcons.userX),
              label: const Text('Delete account'),
            ),
          ],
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
