import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../services/haptics/haptics.dart';
import '../../services/sos/sos_sender.dart';

class SosCountdownScreen extends ConsumerStatefulWidget {
  const SosCountdownScreen({super.key});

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
  final _pinCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  void _startCountdown() {
    Haptics.vibrate(400);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_secondsLeft <= 1) {
        t.cancel();
        _dispatchSos(triggeredBy: 'button');
      } else {
        setState(() => _secondsLeft--);
        Haptics.vibrate(200);
      }
    });
  }

  Future<void> _dispatchSos({required String triggeredBy, bool silentUi = false}) async {
    if (!silentUi && mounted) setState(() => _sending = true);
    final result = await sendSos(ref, triggeredBy: triggeredBy);
    if (result.outcome == SosOutcome.queued && !silentUi) {
      await _openSmsFallback(ref.read(activeTripProvider), result.location);
    }
    if (mounted && !silentUi) {
      setState(() {
        _sending = false;
        _sent = true;
        _result = result;
      });
    }
  }

  Future<void> _openSmsFallback(Map<String, dynamic>? trip, Map<String, dynamic>? loc) async {
    final contacts = List<Map<String, dynamic>>.from((trip?['contacts'] as List?) ?? []);
    final phones = contacts.map((c) => c['phone'] as String).where((p) => p.isNotEmpty).join(',');
    if (phones.isEmpty) return;

    final coordText = loc != null
        ? 'https://www.openstreetmap.org/?mlat=${loc['lat']}&mlon=${loc['lng']}'
        : 'location unavailable';
    final body = Uri.encodeComponent('SafeCircle SOS: I need help. My location: $coordText');
    final uri = Uri.parse('sms:$phones?body=$body');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _handleCancel() async {
    final duressPin = ref.read(duressPinProvider);
    if (duressPin != null && duressPin.isNotEmpty) {
      final entered = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Enter PIN to cancel'),
          content: TextField(
            controller: _pinCtrl,
            obscureText: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'PIN'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Back')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, _pinCtrl.text.trim()),
              child: const Text('Confirm cancel'),
            ),
          ],
        ),
      );
      if (entered == null) return;
      _timer?.cancel();
      if (entered == duressPin) {
        // Duress PIN: show cancelled on screen, silently send SOS
        await _dispatchSos(triggeredBy: 'quiet', silentUi: true);
      }
      if (mounted) {
        setState(() => _cancelled = true);
      }
      return;
    }

    _timer?.cancel();
    if (mounted) context.pop();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('SOS')),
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
                      decoration: AppTheme.cardDecoration(color: AppTokens.mintDeep),
                      child: const Text(
                        'SOS cancelled.',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppTokens.navy),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: () => context.pop(),
                      child: const Text('Done'),
                    ),
                  ],
                )
              : _sent
                  ? _SosResultView(result: _result!, onBack: () => context.pop())
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Container(
                            padding: const EdgeInsets.all(28),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppTokens.sosRed,
                              border: Border.all(color: AppTokens.ink, width: 3),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '$_secondsLeft',
                              style: const TextStyle(
                                fontSize: 56,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          _sending ? 'Sending now...' : 'Sending SOS to your circle...',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 32),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(64),
                            backgroundColor: AppTokens.accent,
                          ),
                          onPressed: _handleCancel,
                          icon: const Icon(LucideIcons.x),
                          label: Text(s.cancel, style: const TextStyle(fontSize: 22)),
                        ),
                      ],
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
      case SosOutcome.noContacts:
        headline = 'Nobody is in your circle yet, so this SOS could not reach anyone. Call 112 now.';
        bg = AppTokens.accentSoft;
        fg = AppTokens.ink;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: AppTheme.cardDecoration(color: bg),
            child: Text(headline, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: fg)),
          ),
        ),
        const SizedBox(height: 16),
        if (result.outcome == SosOutcome.delivered && result.alerted.isNotEmpty) ...[
          Text('Alerted by email and SMS', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          for (final name in result.alerted)
            ListTile(
              leading: const Icon(LucideIcons.checkCircle, color: AppTokens.navy),
              title: Text(name),
            ),
        ],
        if (result.location == null)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Your location could not be read yet. It will be shared as soon as GPS has a fix.'),
          ),
        const Spacer(),
        ElevatedButton.icon(
          onPressed: () => launchUrl(Uri.parse('tel:112')),
          icon: const Icon(LucideIcons.phone),
          label: const Text('Call 112'),
        ),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: onBack, child: const Text('Back')),
      ],
    );
  }
}
