import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/api/api_client.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import 'pin_field.dart';

/// A PIN the server accepted. [duress] is true when it was the duress PIN: the caller must
/// look like it did what was asked while quietly raising the alarm.
class PinGateResult {
  final String pin;
  final bool duress;

  const PinGateResult({required this.pin, required this.duress});
}

/// Asks for the safe PIN and checks it with `POST /auth/verify-pin`. Resolves to the accepted
/// PIN, or null when the user backs out. Wrong PINs, the lockout and network errors are all
/// shown inside the dialog, so callers only handle success.
///
/// With [submit], the PIN goes straight to the action that needs it and the server checks it
/// there. [submit] throws when the action failed, and the dialog stays open and says why. The
/// result then never says duress: the server does not tell.
///
/// Used to end a trip, to cancel SOS and to remove someone from the circle.
Future<PinGateResult?> showPinGateDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required String backLabel,
  Future<void> Function(String pin)? submit,
  String? failureText,
}) {
  return showDialog<PinGateResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PinGateDialog(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      backLabel: backLabel,
      submit: submit,
      failureText: failureText,
    ),
  );
}

class PinGateDialog extends ConsumerStatefulWidget {
  final String title;
  final String message;
  final String confirmLabel;
  final String backLabel;
  final Future<void> Function(String pin)? submit;
  final String? failureText;

  const PinGateDialog({
    super.key,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.backLabel,
    this.submit,
    this.failureText,
  });

  @override
  ConsumerState<PinGateDialog> createState() => _PinGateDialogState();
}

class _PinGateDialogState extends ConsumerState<PinGateDialog> {
  static final _pinFormat = RegExp(r'^\d{4,6}$');

  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  bool _checking = false;
  bool _shown = false;
  String? _error;
  DateTime? _lockedUntil;
  Timer? _lockTimer;

  bool get _locked => _lockedUntil != null && _lockedUntil!.isAfter(DateTime.now());

  @override
  void dispose() {
    _lockTimer?.cancel();
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _startLock(int lockedUntilMs) {
    _lockedUntil = DateTime.fromMillisecondsSinceEpoch(lockedUntilMs);
    _ctrl.clear();
    // Refresh the "try again in X min" text, and unlock when the time is up.
    _lockTimer?.cancel();
    _lockTimer = Timer.periodic(const Duration(seconds: 15), (t) {
      if (!mounted) return;
      if (!_locked) {
        t.cancel();
        _lockedUntil = null;
      }
      setState(() {});
    });
  }

  Future<void> _submit() async {
    if (_checking || _locked) return;
    final pin = _ctrl.text.trim();
    if (!_pinFormat.hasMatch(pin)) {
      setState(() => _error = 'Enter your 4 to 6 digit PIN.');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final failureText = widget.failureText ?? 'Could not check your PIN. Check your connection and try again.';
    try {
      final submit = widget.submit;
      if (submit != null) {
        await submit(pin);
        if (mounted) Navigator.of(context).pop(PinGateResult(pin: pin, duress: false));
        return;
      }
      final res = await ref.read(apiClientProvider).request('POST', '/auth/verify-pin', body: {'pin': pin});
      if (!mounted) return;
      if (res['ok'] == true) {
        Navigator.of(context).pop(PinGateResult(pin: pin, duress: res['mode'] == 'duress'));
        return;
      }
      final lockedUntilMs = (res['lockedUntilMs'] as num?)?.toInt();
      if (lockedUntilMs != null) {
        setState(() => _startLock(lockedUntilMs));
        return;
      }
      final left = (res['attemptsLeft'] as num?)?.toInt();
      _ctrl.clear();
      setState(() {
        _error = left == null
            ? 'That PIN is not right. Try again.'
            : 'That PIN is not right. $left ${left == 1 ? 'try' : 'tries'} left.';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'INVALID_PIN' || e.code == 'PIN_LOCKED') _ctrl.clear();
      if (e.code == 'INVALID_PIN') {
        _shown = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_locked) _focus.requestFocus();
        });
      }
      setState(() {
        _error = switch (e.code) {
          'INVALID_PIN' || 'PIN_LOCKED' => e.message,
          'PIN_NOT_SET' => 'You have not set a safe PIN yet. Set one in Settings first.',
          'VALIDATION_ERROR' => 'Enter your 4 to 6 digit PIN.',
          _ => failureText,
        };
      });
    } catch (_) {
      if (mounted) setState(() => _error = failureText);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  String _lockText() {
    final mins = (_lockedUntil!.difference(DateTime.now()).inSeconds / 60).ceil().clamp(1, 999);
    return 'Too many wrong PINs. Locked, try again in $mins ${mins == 1 ? 'minute' : 'minutes'}.';
  }

  @override
  Widget build(BuildContext context) {
    final locked = _locked;
    final notice = locked ? _lockText() : _error;

    return PopScope(
      canPop: !_checking,
      child: AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.message),
            const SizedBox(height: 14),
            TextField(
              controller: _ctrl,
              focusNode: _focus,
              autofocus: true,
              obscureText: !_shown,
              enabled: !locked && !_checking,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(
                labelText: 'Your PIN',
                suffixIcon: PinVisibilityButton(shown: _shown, onPressed: () => setState(() => _shown = !_shown)),
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (notice != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: AppTheme.cardDecoration(color: AppTokens.accentSoft),
                  child: Text(notice, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink)),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _checking ? null : () => Navigator.of(context).pop(),
            child: Text(widget.backLabel),
          ),
          ElevatedButton(
            onPressed: locked || _checking ? null : _submit,
            child: _checking
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTokens.ink),
                  )
                : Text(widget.confirmLabel),
          ),
        ],
      ),
    );
  }
}
