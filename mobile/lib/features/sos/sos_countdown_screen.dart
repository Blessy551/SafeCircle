import 'dart:async';
import '../trip/trip_actions.dart';
import '../../core/navigation/go_home.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/pin_gate_dialog.dart';
import '../../services/haptics/haptics.dart';
import '../../services/sos/sms_fallback.dart';
import '../../services/sos/sos_sender.dart';

class SosCountdownScreen extends ConsumerStatefulWidget {
  final String? helpId;

  /// What started the countdown: 'button' or 'shake'.
  final String triggeredBy;

  const SosCountdownScreen({super.key, this.helpId, this.triggeredBy = 'button'});

  @override
  ConsumerState<SosCountdownScreen> createState() => _SosCountdownScreenState();
}

class _SosCountdownScreenState extends ConsumerState<SosCountdownScreen> {
  int _secondsLeft = 5;
  Timer? _timer;
  bool _sent = false;
  bool _cancelled = false;
  bool _sending = false;
  SosResult? _result;

  /// While the PIN dialog is open the countdown pauses, but only up to this long, so nobody
  /// can stall an SOS by leaving the dialog open.
  static const _pinEntryLimit = Duration(seconds: 30);
  Timer? _pinEntryTimer;
  bool _pinDialogOpen = false;

  late final ValueNotifier<bool> _inProgress = ref.read(sosInProgressProvider);

  @override
  void initState() {
    super.initState();
    _inProgress.value = true;
    if (widget.helpId == null) {
      _startCountdown();
    } else {
      _sending = true;
      unawaited(_dispatchSos());
    }
  }

  void _startCountdown({bool resume = false}) {
    if (!resume) Haptics.vibrate(400);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_secondsLeft <= 1) {
        t.cancel();
        _dispatchSos();
      } else {
        setState(() => _secondsLeft--);
        Haptics.vibrate(200);
      }
    });
  }

  /// Set once a PIN was entered to cancel. If the SOS still goes out (the cancel could not reach
  /// the server in time), it might be the duress PIN with someone watching: no SMS app opens.
  bool _cancelAttempted = false;

  Future<void> _dispatchSos() async {
    if (_sent || (_sending && widget.helpId == null)) return;
    if (!_sending) setState(() => _sending = true);
    final api = ref.read(apiClientProvider);
    final session = api.session;
    final helpId = widget.helpId;
    final result = helpId == null
        ? await sendSos(ref, triggeredBy: widget.triggeredBy)
        : await checkinHelpResult(ref, helpId);
    if (!mounted || session != api.session) return;
    switch (result.outcome) {
      case SosOutcome.delivered:
        Haptics.pattern(Haptics.sosConfirmed);
      case SosOutcome.failed:
      case SosOutcome.queued:
        Haptics.pattern(Haptics.sosQueued);
        await _openSmsFallback(result.location);
      case SosOutcome.noContacts:
        break;
    }
    if (mounted) {
      _inProgress.value = false;
      setState(() {
        _sending = false;
        _sent = true;
        _result = result;
      });
    }
  }

  /// No signal: open the SMS app with the message and numbers filled in; the user taps send.
  Future<void> _openSmsFallback(Map<String, dynamic>? loc) async {
    final phones = ref.read(sosRecipientsCacheProvider).phones;
    final uri = smsFallbackUri(
      outcome: SosOutcome.queued,
      silent: _cancelAttempted,
      phones: phones,
      name: ref.read(authProvider).user?['name'] as String? ?? '',
      location: loc,
    );
    if (uri == null) return;
    try {
      if (await canLaunchUrl(uri)) await launchUrl(uri);
    } catch (e) {
      debugPrint('Could not open the SMS app: $e');
    }
  }

  /// Without a profile (the app was opened without a signal) nobody knows, so ask for the PIN.
  bool get _hasSafePin {
    final user = ref.read(authProvider).user;
    return user == null || user['hasSafePin'] == true;
  }

  /// Same id on every try, so a retried duress cancel alerts the circle once.
  final _cancelId = const Uuid().v4();

  /// Cancelling needs the PIN, checked by the server. For the duress PIN the server sends the SOS
  /// itself and answers as if it was cancelled, so this screen never knows the difference.
  /// A user who never set a PIN can still cancel, since there is nothing to check against.
  Future<void> _handleCancel() async {
    if (_sending || _sent || _pinDialogOpen) return;
    if (!_hasSafePin) {
      _timer?.cancel();
      if (mounted) goHome(context);
      return;
    }

    _timer?.cancel();
    _pinDialogOpen = true;
    _pinEntryTimer = Timer(_pinEntryLimit, () {
      if (!mounted || !_pinDialogOpen) return;
      Navigator.of(context, rootNavigator: true).pop();
      _dispatchSos();
    });
    final api = ref.read(apiClientProvider);
    final location = quickLocation(ref);
    final result = await showPinGateDialog(
      context,
      title: 'Enter your PIN to cancel SOS',
      message: 'Enter your PIN to cancel. You can retry until the 30-second limit.',
      confirmLabel: 'Cancel SOS',
      backLabel: 'Keep SOS',
      submit: (pin) async {
        _cancelAttempted = true;
        final loc = await location;
        await api.request('POST', '/me/sos/cancel', timeout: const Duration(seconds: 8), body: {
          'sosId': _cancelId,
          'pin': pin,
          if (loc != null) 'location': loc,
        });
      },
    );
    _pinDialogOpen = false;
    _pinEntryTimer?.cancel();
    if (!mounted || _sending || _sent) return;

    if (result == null) {
      _startCountdown(resume: true);
      return;
    }
    _inProgress.value = false;
    setState(() => _cancelled = true);
  }

  void _blockBack() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Enter your PIN to cancel SOS')));
  }

  @override
  void dispose() {
    _inProgress.value = false;
    _timer?.cancel();
    _pinEntryTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);

    // Back does nothing while the countdown runs or the SOS is going out.
    // Once sent or cancelled, Back goes Home (there may be nothing to pop after context.go).
    final done = _sent || _cancelled;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (done) {
          goHome(context);
        } else {
          _blockBack();
        }
      },
      child: Scaffold(
        backgroundColor: (_sent || _cancelled) ? AppTokens.background : AppTokens.sosRed,
        appBar: AppBar(
          title: Text(
            'SOS',
            style: TextStyle(color: (_sent || _cancelled) ? AppTokens.ink : Colors.white),
          ),
          backgroundColor: (_sent || _cancelled) ? AppTokens.background : AppTokens.sosRed,
          iconTheme: IconThemeData(color: (_sent || _cancelled) ? AppTokens.ink : Colors.white),
          leading: done ? const BackHomeButton() : null,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: _cancelled
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: AppTheme.cardDecoration(color: AppTokens.mint),
                        child: const Text(
                          'SOS cancelled.',
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppTokens.navy),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: () => goHome(context),
                        child: const Text('Done'),
                      ),
                    ],
                  )
                : _sent
                    ? _SosResultView(result: _result!, onBack: () => goHome(context))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Spacer(),
                          Semantics(
                            liveRegion: true,
                            child: Column(
                              children: [
                                const Eyebrow('Emergency', color: AppTokens.accent),
                                const SizedBox(height: 8),
                                Text(
                                  _sending ? 'Sending now...' : 'Sending SOS to your circle',
                                  textAlign: TextAlign.center,
                                  style: AppFonts.display(const TextStyle(
                                    fontSize: 28,
                                    height: 1.12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  )),
                                ),
                                const SizedBox(height: 28),
                                SizedBox(
                                  width: 156,
                                  height: 156,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      SizedBox(
                                        width: 156,
                                        height: 156,
                                        child: CircularProgressIndicator(
                                          value: _sending ? null : _secondsLeft / 5,
                                          strokeWidth: 7,
                                          color: AppTokens.accent,
                                          backgroundColor: Colors.white.withValues(alpha: 0.16),
                                        ),
                                      ),
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _secondsLeft.toString(),
                                            style: AppFonts.display(const TextStyle(
                                              fontSize: 56,
                                              height: 1,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                            )),
                                          ),
                                          const SizedBox(height: 4),
                                          const Eyebrow('Seconds', color: Colors.white70),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 28),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                            ),
                            child: const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(LucideIcons.check, size: 16, color: AppTokens.accent),
                                    SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Live location shared with your circle',
                                        style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w500),
                                      ),
                                    ),
                                  ],
                                ),
                                SizedBox(height: 8),
                                Row(
                                  children: [
                                    Icon(LucideIcons.check, size: 16, color: AppTokens.accent),
                                    SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Email and SMS, even if you lose signal',
                                        style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w500),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                              backgroundColor: Colors.white,
                              foregroundColor: AppTokens.sosRed,
                            ),
                            onPressed: _sending
                                ? null
                                : () {
                                    _timer?.cancel();
                                    _dispatchSos();
                                  },
                            child: const Text('Send now', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                              backgroundColor: Colors.transparent,
                              foregroundColor: Colors.white,
                              side: BorderSide(color: Colors.white.withValues(alpha: 0.35), width: 1.5),
                            ),
                            onPressed: _sending ? null : _handleCancel,
                            icon: const Icon(LucideIcons.x, size: 18),
                            label: Text(
                              s.cancel,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (_hasSafePin) ...[
                            const SizedBox(height: 8),
                            const Text(
                              'Enter your PIN to cancel SOS',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white70),
                            ),
                          ],
                        ],
                      ),
          ),
        ),
      ),
    );
  }
}

/// Says plainly what happened: who was told, or that it is waiting for signal, or that
/// nobody could be told.
class _SosResultView extends ConsumerWidget {
  final SosResult result;
  final VoidCallback onBack;

  const _SosResultView({required this.result, required this.onBack});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final active = ref.watch(activeTripProvider);
    final emergency = active?['emergencySosId'] != null;
    final String headline;
    final Color bg;
    final Color fg;
    switch (result.outcome) {
      case SosOutcome.delivered:
        headline = s.sosSent;
        bg = AppTokens.sosRed;
        fg = Colors.white;
      case SosOutcome.queued:
        headline = s.offlineSos;
        bg = AppTokens.accentSoft;
        fg = AppTokens.ink;
      case SosOutcome.failed:
        headline = 'SOS could not be sent or saved. Try again or call 112.';
        bg = AppTokens.accentSoft;
        fg = AppTokens.ink;
      case SosOutcome.noContacts:
        headline = 'Nobody is in your circle or family yet, so this SOS could not reach anyone. Call 112 now.';
        bg = AppTokens.accentSoft;
        fg = AppTokens.ink;
    }
    return ListView(
      children: [
        Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: bg == AppTokens.sosRed ? AppTheme.heroDecoration(HeroTone.crimson) : AppTheme.cardDecoration(color: bg),
            child: Text(headline, style: AppFonts.display(TextStyle(fontSize: 24, height: 1.15, fontWeight: FontWeight.w600, color: fg))),
          ),
        ),
        const SizedBox(height: 16),
        if (result.outcome == SosOutcome.delivered && result.alerted.isNotEmpty) ...[
          const SectionLabel('SOS recipients'),
          const SizedBox(height: 8),
          for (final name in result.alerted)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ListRowCard(
                leading: InitialsAvatar(name: name, size: 36),
                title: name,
              ),
            ),
        ],
        if (result.location == null)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Your location could not be read yet. It will be shared as soon as GPS has a fix.'),
          ),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: AppTokens.sosRed),
          onPressed: () => launchUrl(Uri.parse('tel:112')),
          icon: const Icon(LucideIcons.phone),
          label: const Text('Call 112'),
        ),
        const SizedBox(height: 12),
        if (result.outcome == SosOutcome.delivered && active != null) ...[
          ElevatedButton(
            onPressed: () async {
              // On a normal trip the SOS stops and the trip goes on; an SOS-only trip ends.
              final done = emergency ? await markTripArrived(context, ref) : await stopSos(context, ref);
              if (done && context.mounted) onBack();
            },
            child: const Text("I'm safe"),
          ),
          const SizedBox(height: 8),
        ],
        OutlinedButton(
          onPressed: onBack,
          child: Text(emergency ? 'Home, keep SOS active' : 'Back'),
        ),
      ],
    );
  }
}
