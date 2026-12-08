import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

/// Sets the safe PIN, or changes it when one exists (then the current PIN is asked).
/// Pops with `true` once the server has saved it.
class SafePinScreen extends ConsumerStatefulWidget {
  const SafePinScreen({super.key});

  @override
  ConsumerState<SafePinScreen> createState() => _SafePinScreenState();
}

class _SafePinScreenState extends ConsumerState<SafePinScreen> {
  final _formKey = GlobalKey<FormState>();
  final _currentCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  static final _pinPattern = RegExp(r'^\d{4,6}$');

  @override
  void dispose() {
    _currentCtrl.dispose();
    _pinCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  String? _validatePin(String? v) {
    if (v == null || !_pinPattern.hasMatch(v)) return 'Use 4 to 6 digits.';
    return null;
  }

  Future<void> _save(bool changing) async {
    setState(() => _error = null);
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await ref.read(apiClientProvider).request('PUT', '/me', body: {
        'safePin': _pinCtrl.text,
        if (changing) 'currentPin': _currentCtrl.text,
      });
      await ref.read(authProvider.notifier).refreshMe();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Safe PIN saved')),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _pinField(TextEditingController ctrl, String label, {String? Function(String?)? validator}) {
    return TextFormField(
      controller: ctrl,
      obscureText: true,
      enabled: !_saving,
      keyboardType: TextInputType.number,
      maxLength: 6,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(labelText: label, counterText: ''),
      validator: validator ?? _validatePin,
    );
  }

  @override
  Widget build(BuildContext context) {
    final changing = (ref.watch(authProvider).user?['hasSafePin'] as bool?) ?? false;
    final highContrast = ref.watch(highContrastProvider);
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(changing ? 'Change safe PIN' : 'Set your safe PIN')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: AppTheme.cardDecoration(highContrast: highContrast),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Your safe PIN cancels an SOS and confirms changes to your circle. '
                      'You need one before you start a trip.',
                      style: textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 16),
                    if (changing) ...[
                      _pinField(_currentCtrl, 'Current PIN'),
                      const SizedBox(height: 12),
                    ],
                    _pinField(_pinCtrl, changing ? 'New PIN (4 to 6 digits)' : 'PIN (4 to 6 digits)'),
                    const SizedBox(height: 12),
                    _pinField(
                      _confirmCtrl,
                      'Confirm PIN',
                      validator: (v) => v != _pinCtrl.text ? 'The PINs do not match.' : null,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: AppTheme.cardDecoration(color: AppTokens.accentSoft),
                          child: Row(
                            children: [
                              const Icon(LucideIcons.circleAlert, color: AppTokens.ink),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _saving ? null : () => _save(changing),
                      child: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTokens.ink),
                            )
                          : const Text('Save safe PIN'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
