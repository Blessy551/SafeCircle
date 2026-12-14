import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';

/// Asks for the code that was emailed after registering. The right code signs the user in, and
/// the router then leaves this screen.
///
/// Opened with a plain push, not a route: the password it needs must never be in a URL.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  final String email;
  final String password;

  /// True right after registering. False when signing in to an account that was never verified,
  /// where the last code may be long gone.
  final bool codeJustSent;

  /// Sent back only by a local development server with no email service, where nothing reaches
  /// the inbox. Shown on screen and filled in. A production server never sends it.
  final String? devCode;

  const VerifyEmailScreen({
    super.key,
    required this.email,
    required this.password,
    required this.codeJustSent,
    this.devCode,
  });

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  /// The server allows one code a minute.
  static const _resendGap = Duration(seconds: 60);

  final _codeCtrl = TextEditingController();
  Timer? _timer;
  DateTime _resendAt = DateTime.now();
  bool _busy = false;
  String? _error;
  String? _info;
  String? _devCode;

  int get _secondsLeft => (_resendAt.difference(DateTime.now()).inMilliseconds / 1000).ceil();

  @override
  void initState() {
    super.initState();
    if (widget.codeJustSent) _startCountdown();
    _showDevCode(widget.devCode);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _codeCtrl.dispose();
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

  Future<void> _verify() async {
    if (_busy) return;
    final code = _codeCtrl.text;
    if (code.length != 6) {
      setState(() => _error = 'Enter the 6-digit code.');
      return;
    }
    await _run((auth) => auth.verifyEmail(widget.email, widget.password, code));
  }

  void _showDevCode(String? code) {
    _devCode = code;
    if (code != null) _codeCtrl.text = code;
  }

  Future<void> _resend() => _run((auth) async {
        final devCode = await auth.resendCode(widget.email, widget.password);
        if (!mounted) return;
        _codeCtrl.clear();
        _showDevCode(devCode);
        _startCountdown();
        _info = 'New code sent. Older codes no longer work.';
      });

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

  @override
  Widget build(BuildContext context) {
    final wait = _secondsLeft;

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
                  children: [
                    HeroCard(
                      tone: HeroTone.blue,
                      eyebrow: 'Verify email',
                      title: 'Check your email.',
                      body: widget.codeJustSent
                          ? 'We sent a 6-digit code to ${widget.email}.'
                          : 'Your email is not verified yet. Enter the 6-digit code we sent to ${widget.email}.',
                    ),
                    const SizedBox(height: 12),
                    const NoteCard(
                      title: 'Codes expire after 10 minutes',
                      body: 'Check your spam folder too.',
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
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _verify(),
                    ),
                    if (_error != null) _notice(_error!, AppTokens.accentSoft),
                    if (_info != null) _notice(_info!, AppTokens.mint),
                    const SizedBox(height: 18),
                    ElevatedButton(
                      onPressed: _busy ? null : _verify,
                      child: Text(_busy ? 'Please wait...' : 'Verify email'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: _busy || wait > 0 ? null : _resend,
                      child: Text(wait > 0 ? 'Send a new code in $wait s' : 'Send a new code'),
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: _busy ? null : () => Navigator.of(context).pop(),
                      child: const Text(
                        'Wrong email? Go back',
                        style: TextStyle(color: AppTokens.navy, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
