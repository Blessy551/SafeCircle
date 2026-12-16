import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/pin_field.dart';

/// Lets the person check which PIN is which. PINs are stored hashed, so they cannot be shown;
/// instead the person types one and is told whether it is their safe PIN, their duress PIN or
/// neither. The safe PIN is needed first.
///
/// If the duress PIN is entered in place of the safe PIN, someone may be watching: the screen
/// then reports that PIN as the safe PIN and every other PIN as not theirs, so it never gives
/// away which PIN raises the silent alert.
class CheckPinsScreen extends ConsumerStatefulWidget {
  const CheckPinsScreen({super.key});

  @override
  ConsumerState<CheckPinsScreen> createState() => _CheckPinsScreenState();
}

class _CheckPinsScreenState extends ConsumerState<CheckPinsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _safe = TextEditingController();
  final _candidate = TextEditingController();
  bool _unlocked = false;

  /// The PIN accepted in step 1 was the duress PIN.
  bool _decoy = false;
  String? _unlockedWith;
  bool _busy = false;
  String? _error;
  String? _result;

  @override
  void dispose() {
    _safe.dispose();
    _candidate.dispose();
    super.dispose();
  }

  /// `POST /auth/verify-pin`: 'safe', 'duress', or null with [_error] set.
  Future<String?> _verify(String pin, {required String wrongText}) async {
    final res = await ref.read(apiClientProvider).request('POST', '/auth/verify-pin', body: {'pin': pin});
    if (res['ok'] == true) return res['mode'] == 'duress' ? 'duress' : 'safe';
    final left = (res['attemptsLeft'] as num?)?.toInt();
    _error = res['lockedUntilMs'] != null
        ? 'Too many wrong PINs. Wait a few minutes, then try again.'
        : '$wrongText${left == null ? '' : ' $left ${left == 1 ? 'try' : 'tries'} left.'}';
    return null;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      await action();
    } catch (e) {
      _error = 'Could not check your PIN. Check your connection and try again.';
      debugPrint('PIN check failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlock() => _run(() async {
        final pin = _safe.text;
        final mode = await _verify(pin, wrongText: 'That is not your safe PIN.');
        if (mode == null) return;
        _unlocked = true;
        _decoy = mode == 'duress';
        _unlockedWith = pin;
      });

  Future<void> _check() => _run(() async {
        final pin = _candidate.text;
        if (_decoy) {
          _result = pin == _unlockedWith ? 'This is your safe PIN.' : 'This is not one of your PINs.';
          return;
        }
        final mode = await _verify(pin, wrongText: 'This is not one of your PINs.');
        if (mode == null) return;
        _result = mode == 'duress' ? 'This is your duress PIN.' : 'This is your safe PIN.';
      });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Check my PINs')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              HeroCard(
                eyebrow: 'Your PINs',
                title: 'Check my PINs',
                body: _unlocked
                    ? 'Type a PIN to find out whether it is your safe PIN, your duress PIN or neither.'
                    : 'Your PINs are stored so that nobody can read them, so they cannot be shown. '
                        'Enter your safe PIN, then type any PIN to check it.',
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_unlocked) ...[
                      PinField(
                        controller: _safe,
                        label: 'Your safe PIN',
                        enabled: !_busy,
                        autofocus: true,
                        onSubmitted: _unlock,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(onPressed: _busy ? null : _unlock, child: Text(_busy ? 'Checking...' : 'Continue')),
                    ] else ...[
                      PinField(
                        controller: _candidate,
                        label: 'PIN to check',
                        enabled: !_busy,
                        autofocus: true,
                        onSubmitted: _check,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(onPressed: _busy ? null : _check, child: Text(_busy ? 'Checking...' : 'Check PIN')),
                      if (_result != null) ...[
                        const SizedBox(height: 14),
                        Semantics(liveRegion: true, child: Text(_result!, style: t.titleMedium)),
                      ],
                    ],
                    if (_error != null) PinErrorNotice(_error!),
                    const SizedBox(height: 12),
                    Text(
                      'A PIN that is not yours counts as a wrong try. After five, PINs are locked for a few minutes, '
                      'including for ending a trip.',
                      style: t.bodySmall,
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
