import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/pin_field.dart';

/// Sets a new safe PIN when the old one is forgotten: the account password first, then a code by
/// email. The server refuses this while a trip or an SOS is open.
class ForgotPinScreen extends ConsumerStatefulWidget {
  const ForgotPinScreen({super.key});

  @override
  ConsumerState<ForgotPinScreen> createState() => _ForgotPinScreenState();
}

class _ForgotPinScreenState extends ConsumerState<ForgotPinScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _devCode;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(AuthNotifier auth) action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(ref.read(authProvider.notifier));
    } catch (e) {
      if (mounted) setState(() => _error = pinSaveError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() async {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter your password.');
      return;
    }
    await _run((auth) async {
      final devCode = await auth.forgotPin(_password.text);
      _devCode = devCode;
      _code.text = devCode ?? '';
      _codeSent = true;
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    await _run((auth) async {
      await auth.resetPin(_password.text, _code.text, _pin.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your safe PIN was saved.')));
      Navigator.of(context).pop();
    });
  }

  List<Widget> _passwordStep() => [
        TextFormField(
          controller: _password,
          autofocus: true,
          enabled: !_busy,
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          decoration: const InputDecoration(labelText: 'Account password'),
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _sendCode(),
        ),
        if (_error != null) PinErrorNotice(_error!),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: _busy ? null : _sendCode,
          child: Text(_busy ? 'Please wait...' : 'Email me a code'),
        ),
      ];

  List<Widget> _codeStep() => [
        if (_devCode != null) ...[
          Text('Test server: no email was sent. Your code is $_devCode.'),
          const SizedBox(height: 12),
        ],
        TextFormField(
          controller: _code,
          autofocus: true,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          decoration: const InputDecoration(labelText: '6-digit code'),
          validator: (v) => v?.length == 6 ? null : 'Enter the 6-digit code.',
        ),
        const SizedBox(height: 12),
        PinField(controller: _pin, label: 'New safe PIN (4 to 6 digits)', enabled: !_busy),
        const SizedBox(height: 12),
        PinField(
          controller: _confirm,
          label: 'Type it again',
          enabled: !_busy,
          validator: (v) => v == _pin.text ? null : 'The PINs do not match.',
          onSubmitted: _save,
        ),
        if (_error != null) PinErrorNotice(_error!),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Please wait...' : 'Save safe PIN'),
        ),
        const SizedBox(height: 8),
        TextButton(onPressed: _busy ? null : _sendCode, child: const Text('Send a new code')),
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Forgot safe PIN')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              HeroCard(
                eyebrow: 'Your PINs',
                title: _codeSent ? 'Check your email' : 'Choose a new safe PIN',
                body: _codeSent
                    ? 'We sent you a 6-digit code. It works for 10 minutes. Check your spam folder too.'
                    : 'Enter your account password and we will email you a code. '
                        'This is not possible during a trip or an SOS.',
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _codeSent ? _codeStep() : _passwordStep(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
