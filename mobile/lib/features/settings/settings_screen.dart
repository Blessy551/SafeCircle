import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../services/web/web_bridge.dart';
import 'safe_pin_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _duressCtrl = TextEditingController();
  final _currentPinCtrl = TextEditingController();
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
    final api = ref.read(apiClientProvider);
    final pin = _duressCtrl.text.trim();
    final hasSafePin = (ref.read(authProvider).user?['hasSafePin'] as bool?) ?? false;
    final currentPin = _currentPinCtrl.text.trim();
    // Once a safe PIN exists, changing the duress PIN needs it.
    if (pin.isNotEmpty && hasSafePin && currentPin.isEmpty) {
      _showMessage('Enter your current safe PIN to change the duress PIN.');
      return;
    }
    setState(() => _saving = true);
    try {
      await api.request('PUT', '/me', body: {
        'shakeEnabled': _shakeEnabled,
        if (pin.isNotEmpty) 'duressPin': pin,
        if (pin.isNotEmpty && hasSafePin) 'currentPin': currentPin,
      });
      if (pin.isNotEmpty) {
        ref.read(duressPinProvider.notifier).state = pin;
        _duressCtrl.clear();
        _currentPinCtrl.clear();
      }
      await ref.read(authProvider.notifier).refreshMe();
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

  Future<void> _openSafePin() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const SafePinScreen()),
    );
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
  void dispose() {
    _duressCtrl.dispose();
    _currentPinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = ref.watch(highContrastProvider);
    final sensitivity = ref.watch(shakeSensitivityProvider);
    final motionAllowed = ref.watch(motionPermissionProvider);
    final hasSafePin = (ref.watch(authProvider).user?['hasSafePin'] as bool?) ?? false;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.symmetric(
            vertical: 16,
            horizontal: MediaQuery.sizeOf(context).width > 752 ? (MediaQuery.sizeOf(context).width - 720) / 2 : 16,
          ),
          children: [
            _Card(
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
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _openSafePin,
                    icon: const Icon(LucideIcons.keyRound),
                    label: Text(hasSafePin ? 'Change safe PIN' : 'Set safe PIN'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _duressCtrl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Duress PIN (4 to 6 digits)',
                    ),
                  ),
                  if (hasSafePin) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _currentPinCtrl,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Current safe PIN (needed to change the duress PIN)',
                      ),
                    ),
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
              onPressed: () => ref.read(authProvider.notifier).logout(),
              icon: const Icon(LucideIcons.logOut),
              label: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A settings card. The transparent Material lets list tiles show their ripple
/// on top of the card's white fill.
class _Card extends StatelessWidget {
  final EdgeInsetsGeometry padding;
  final Decoration decoration;
  final Widget child;

  const _Card({required this.padding, required this.decoration, required this.child});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: decoration,
      child: Material(type: MaterialType.transparency, child: Padding(padding: padding, child: child)),
    );
  }
}
