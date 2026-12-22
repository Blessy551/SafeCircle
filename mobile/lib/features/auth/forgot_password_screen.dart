import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';

/// Emails a code, then takes it with a new password. The right code signs the user in, and the
/// router then leaves this screen.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  /// What was typed on the sign-in form, if anything.
  final String email;

  const ForgotPasswordScreen({super.key, required this.email});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  /// The server allows one code a minute.
  static const _resendGap = Duration(seconds: 60);

  late final _emailCtrl = TextEditingController(text: widget.email);
  final _codeCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  Timer? _timer;
  DateTime _resendAt = DateTime.now();

  /// The address a code was asked for. Null while the email is still being asked.
  String? _sentTo;
  bool _busy = false;
  String? _error;
  String? _info;
  String? _confirmError;
  String? _devCode;

  int get _secondsLeft => (_resendAt.difference(DateTime.now()).inMilliseconds / 1000).ceil();

  @override
  void dispose() {
    _timer?.cancel();
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _startCountdown() {
    _resendAt = DateTime.now().add(_resendGap);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_secondsLeft <= 0) t.cancel();
      setState(() {});
    });
  }

  Future<void> _run(Future<void> Function(AuthNotifier auth) action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await action(ref.read(authProvider.notifier));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() async {
    final resend = _sentTo != null;
    final email = _sentTo ?? _emailCtrl.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Enter your email address.');
      return;
    }
    await _run((auth) async {
      final devCode = await auth.forgotPassword(email);
      if (!mounted) return;
      _sentTo = email;
      _codeCtrl.text = devCode ?? '';
      _devCode = devCode;
      _startCountdown();
      if (resend) _info = 'New code sent. Older codes no longer work.';
    });
  }

  Future<void> _reset() async {
    final code = _codeCtrl.text;
    final password = _passCtrl.text;
    if (code.length != 6) {
      setState(() => _error = 'Enter the 6-digit code.');
      return;
    }
    if (password.length < 8) {
      setState(() => _error = 'Password must be at least 8 characters');
      return;
    }
    if (_confirmCtrl.text != password) {
      setState(() => _confirmError = 'The passwords do not match.');
      return;
    }
    await _run((auth) => auth.resetPassword(_sentTo!, code, password));
  }

  void _changeEmail() {
    _timer?.cancel();
    setState(() {
      _sentTo = null;
      _error = null;
      _info = null;
      _devCode = null;
      _codeCtrl.clear();
    });
  }

  /// Clears the mismatch message as soon as either password field changes.
  void _onPasswordChanged(String _) {
    if (_confirmError != null) setState(() => _confirmError = null);
  }

  Widget _notice(String text, Color color) {
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink)),
      ),
    );
  }

  Widget _link(String text, VoidCallback onPressed) {
    return TextButton(
      onPressed: _busy ? null : onPressed,
      child: Text(text, style: const TextStyle(color: AppTokens.navy, fontWeight: FontWeight.w700)),
    );
  }

  List<Widget> _emailStep() => [
        const HeroCard(
          tone: HeroTone.blue,
          eyebrow: 'Forgot password',
          title: 'Choose a new password.',
          body: 'Enter the email you signed up with. We will send it a 6-digit code.',
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _emailCtrl,
          enabled: !_busy,
          decoration: const InputDecoration(labelText: 'Email address'),
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _sendCode(),
        ),
        if (_error != null) _notice(_error!, AppTokens.accentSoft),
        const SizedBox(height: 18),
        ElevatedButton(
          onPressed: _busy ? null : _sendCode,
          child: Text(_busy ? 'Please wait...' : 'Send code'),
        ),
        const SizedBox(height: 6),
        _link('Back to sign in', () => Navigator.of(context).pop()),
      ];

  List<Widget> _codeStep() {
    final wait = _secondsLeft;
    return [
      HeroCard(
        tone: HeroTone.blue,
        eyebrow: 'Forgot password',
        title: 'Check your email.',
        // The server never says whether the address has an account, so neither does this.
        body: 'If $_sentTo has an account, we sent it a 6-digit code.',
      ),
      const SizedBox(height: 12),
      const NoteCard(
        title: 'Codes expire after 10 minutes',
        body: 'Check your spam folder too. Your PINs stay the same.',
      ),
      if (_devCode != null)
        _notice(
          'Test server: no email service is set up, so no email was sent. '
          'Your code is $_devCode and it is filled in below.',
          AppTokens.accentSoft,
        ),
      const SizedBox(height: 16),
      TextField(
        controller: _codeCtrl,
        autofocus: true,
        enabled: !_busy,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: 10),
        textAlign: TextAlign.center,
        decoration: const InputDecoration(labelText: '6-digit code'),
        textInputAction: TextInputAction.next,
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _passCtrl,
        enabled: !_busy,
        decoration: const InputDecoration(labelText: 'New password', helperText: 'At least 8 characters'),
        obscureText: true,
        autofillHints: const [AutofillHints.newPassword],
        textInputAction: TextInputAction.next,
        onChanged: _onPasswordChanged,
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _confirmCtrl,
        enabled: !_busy,
        decoration: InputDecoration(labelText: 'Confirm new password', errorText: _confirmError),
        obscureText: true,
        autofillHints: const [AutofillHints.newPassword],
        textInputAction: TextInputAction.done,
        onChanged: _onPasswordChanged,
        onSubmitted: (_) => _reset(),
      ),
      if (_error != null) _notice(_error!, AppTokens.accentSoft),
      if (_info != null) _notice(_info!, AppTokens.mint),
      const SizedBox(height: 18),
      ElevatedButton(
        onPressed: _busy ? null : _reset,
        child: Text(_busy ? 'Please wait...' : 'Save and sign in'),
      ),
      const SizedBox(height: 10),
      OutlinedButton(
        onPressed: _busy || wait > 0 ? null : _sendCode,
        child: Text(wait > 0 ? 'Send a new code in $wait s' : 'Send a new code'),
      ),
      const SizedBox(height: 6),
      _link('Wrong email? Go back', _changeEmail),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Container(
                decoration: ref.watch(highContrastProvider) ? AppTheme.cardDecoration(highContrast: true) : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _sentTo == null ? _emailStep() : _codeStep(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
