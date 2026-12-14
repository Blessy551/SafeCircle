import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/pin_field.dart';

/// Changes the safe PIN or the duress PIN. Both need the current safe PIN.
class ChangePinScreen extends ConsumerStatefulWidget {
  final bool duress;

  const ChangePinScreen({super.key, required this.duress});

  @override
  ConsumerState<ChangePinScreen> createState() => _ChangePinScreenState();
}

class _ChangePinScreenState extends ConsumerState<ChangePinScreen> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  String? _error;

  String get _name => widget.duress ? 'duress PIN' : 'safe PIN';

  @override
  void dispose() {
    _current.dispose();
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).updateMe({
        widget.duress ? 'duressPin' : 'safePin': _pin.text,
        'currentPin': _current.text,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Your $_name was saved.')));
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = pinSaveError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Change $_name')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              HeroCard(
                eyebrow: 'Your PINs',
                title: 'Change $_name',
                body: widget.duress
                    ? 'Enter your safe PIN first, then the new duress PIN.'
                    : 'Enter your current safe PIN, then the new one.',
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PinField(controller: _current, label: 'Current safe PIN', enabled: !_saving, autofocus: true),
                    const SizedBox(height: 12),
                    PinField(
                      controller: _pin,
                      label: 'New $_name (4 to 6 digits)',
                      enabled: !_saving,
                      validator: (v) =>
                          validatePin(v) ??
                          (widget.duress && v == _current.text ? 'This must be different from your safe PIN.' : null),
                    ),
                    const SizedBox(height: 12),
                    PinField(
                      controller: _confirm,
                      label: 'Type it again',
                      enabled: !_saving,
                      validator: (v) => v == _pin.text ? null : 'The PINs do not match.',
                      onSubmitted: _save,
                    ),
                    if (_error != null) PinErrorNotice(_error!),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? 'Saving...' : 'Save $_name'),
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
