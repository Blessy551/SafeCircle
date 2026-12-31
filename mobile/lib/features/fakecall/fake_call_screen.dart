import 'dart:async';
import '../../core/navigation/go_home.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../services/haptics/haptics.dart';
import '../../services/sos/sos_sender.dart';
import 'fake_call_scheduler.dart';

/// Waiting for a scheduled call is not a phase here: the scheduler owns it, so it survives
/// leaving this screen.
enum _Phase { setup, ringing, inCall }

/// Replies loop from this line, so the caller does not greet the user again mid-call.
const _repeatFrom = 3;

class FakeCallScreen extends ConsumerStatefulWidget {
  const FakeCallScreen({super.key});

  @override
  ConsumerState<FakeCallScreen> createState() => _FakeCallScreenState();
}

class _FakeCallScreenState extends ConsumerState<FakeCallScreen> {
  final _callerCtrl = TextEditingController(text: 'Mom');
  final _ring = AudioPlayer();
  final _voice = AudioPlayer();
  Duration _delay = Duration.zero;
  _Phase _phase = _Phase.setup;
  Duration _talkTime = Duration.zero;
  bool _muted = false;
  bool _speaker = false;
  String? _quietStatus;
  Timer? _tick;
  Timer? _vibrate;

  /// Redraws the "rings in" countdown while a call is scheduled.
  Timer? _countdownTick;
  int _callId = 0;

  String get _caller => _callerCtrl.text.trim().isEmpty ? 'Unknown' : _callerCtrl.text.trim();

  String get _initials {
    final parts = _caller.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }

  @override
  void initState() {
    super.initState();
    _ring.setReleaseMode(ReleaseMode.loop);
    _countdownTick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(fakeCallProvider).dueAt != null) setState(() {});
    });
    // Opened because a scheduled call came due: ring straight away.
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeRing());
  }

  void _takeRing() {
    if (!mounted) return;
    final caller = ref.read(fakeCallProvider.notifier).takeRing();
    if (caller == null) return;
    _stopAll();
    _callerCtrl.text = caller;
    _ringNow();
  }

  void _start() {
    _stopAll();
    if (_delay == Duration.zero) {
      _ringNow();
      return;
    }
    ref.read(fakeCallProvider.notifier).schedule(_delay, _callerCtrl.text.trim());
  }

  void _cancelScheduled() => ref.read(fakeCallProvider.notifier).cancel();

  Future<void> _ringNow() async {
    if (!mounted) return;
    setState(() => _phase = _Phase.ringing);
    Haptics.vibrate(800);
    _vibrate = Timer.periodic(const Duration(seconds: 3), (_) => Haptics.vibrate(800));
    try {
      await _ring.play(AssetSource('sounds/ringtone.wav'), volume: 1.0);
    } catch (_) {
      // Sound blocked (silent mode or browser policy): the screen still rings visually.
    }
  }

  Future<void> _answer() async {
    ref.read(fakeCallProvider.notifier).clearNotification();
    _vibrate?.cancel();
    await _ring.stop();
    final id = ++_callId;
    setState(() {
      _phase = _Phase.inCall;
      _talkTime = Duration.zero;
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _talkTime += const Duration(seconds: 1));
    });
    await Future.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    final clips = ref.read(fakeCallVoiceProvider).clips;
    for (var i = 0; id == _callId && mounted; i = i + 1 < clips.length ? i + 1 : _repeatFrom) {
      if (!_muted) await _say(clips[i]);
      // Pause so it sounds like a conversation, not a recording.
      await Future.delayed(Duration(seconds: 4 + (i % 3)));
    }
  }

  /// Plays one line and returns when it ends or is cut off by mute or hang-up.
  Future<void> _say(String clip) async {
    final done = _voice.onPlayerStateChanged.firstWhere(
      (s) => s == PlayerState.completed || s == PlayerState.stopped,
      orElse: () => PlayerState.stopped,
    );
    try {
      await _voice.play(AssetSource(clip));
      await done.timeout(const Duration(seconds: 15));
    } catch (e) {
      // The call screen carries on in silence, which still gives the user a reason to leave.
      debugPrint('Fake call clip $clip did not play: $e');
    }
  }

  void _stopAll() {
    _callId++;
    _tick?.cancel();
    _vibrate?.cancel();
    _ring.stop();
    _voice.stop();
  }

  void _hangUp() {
    ref.read(fakeCallProvider.notifier).clearNotification();
    _stopAll();
    setState(() => _phase = _Phase.setup);
  }

  Future<void> _quietSos() async {
    setState(() => _quietStatus = 'Sending quiet SOS...');
    final r = await sendSos(ref, triggeredBy: 'quiet');
    if (!mounted) return;
    setState(() {
      _quietStatus = switch (r.outcome) {
        SosOutcome.delivered => r.alerted.isEmpty ? 'Quiet SOS sent.' : 'Quiet SOS sent to ${r.alerted.join(', ')}.',
        SosOutcome.queued => 'No signal. Quiet SOS will send as soon as you are back online.',
        SosOutcome.failed => 'Quiet SOS could not be sent or saved.',
        SosOutcome.noContacts => 'Nobody is in your circles yet. Call 112 if you are in danger.',
      };
    });
  }

  @override
  void dispose() {
    _stopAll();
    _countdownTick?.cancel();
    _ring.dispose();
    _voice.dispose();
    _callerCtrl.dispose();
    super.dispose();
  }

  String get _clock {
    final m = _talkTime.inMinutes.toString().padLeft(2, '0');
    final s = (_talkTime.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _roundButton({
    required IconData icon,
    required String label,
    required Color color,
    required Color iconColor,
    required VoidCallback onTap,
    double size = 72,
  }) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: color,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(width: size, height: size, child: Icon(icon, color: iconColor, size: size * 0.4)),
            ),
          ),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 14)),
        ],
      ),
    );
  }

  Widget _callScreen() {
    final ringing = _phase == _Phase.ringing;
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppTokens.navyLight, AppTokens.navy, Color(0xFF061E26)],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 32),
            child: Column(
              children: [
                Text(
                  ringing ? 'Incoming call' : _clock,
                  style: const TextStyle(color: AppTokens.onNavyMuted, fontSize: 16, letterSpacing: 0.5),
                ),
                const SizedBox(height: 28),
                CircleAvatar(
                  radius: 52,
                  backgroundColor: AppTokens.accent,
                  child: Text(
                    _initials,
                    style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700, color: AppTokens.navy),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  _caller,
                  textAlign: TextAlign.center,
                  style: AppFonts.display(const TextStyle(fontSize: 40, fontWeight: FontWeight.w600, color: Colors.white)),
                ),
                const SizedBox(height: 6),
                const Text('Mobile', style: TextStyle(fontSize: 17, color: AppTokens.onNavyMuted)),
                const Spacer(),
                if (!ringing)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 36),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _roundButton(
                          icon: _muted ? LucideIcons.micOff : LucideIcons.mic,
                          label: _muted ? 'Unmute' : 'Mute',
                          color: _muted ? Colors.white : const Color(0x33FFFFFF),
                          iconColor: _muted ? AppTokens.navy : Colors.white,
                          size: 64,
                          onTap: () {
                            setState(() => _muted = !_muted);
                            if (_muted) _voice.stop();
                          },
                        ),
                        _roundButton(
                          icon: LucideIcons.grid3x3,
                          label: 'Keypad',
                          color: const Color(0x33FFFFFF),
                          iconColor: Colors.white,
                          size: 64,
                          onTap: () {},
                        ),
                        _roundButton(
                          icon: LucideIcons.volume2,
                          label: 'Speaker',
                          color: _speaker ? Colors.white : const Color(0x33FFFFFF),
                          iconColor: _speaker ? AppTokens.navy : Colors.white,
                          size: 64,
                          onTap: () => setState(() => _speaker = !_speaker),
                        ),
                      ],
                    ),
                  ),
                Row(
                  mainAxisAlignment: ringing ? MainAxisAlignment.spaceAround : MainAxisAlignment.center,
                  children: [
                    _roundButton(
                      icon: LucideIcons.phoneOff,
                      label: ringing ? 'Decline' : 'End',
                      color: AppTokens.sosRed,
                      iconColor: Colors.white,
                      onTap: _hangUp,
                    ),
                    if (ringing)
                      _roundButton(
                        icon: LucideIcons.phone,
                        label: 'Accept',
                        color: AppTokens.safeGreen,
                        iconColor: Colors.white,
                        onTap: _answer,
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                TextButton(
                  onPressed: _quietStatus == null ? _quietSos : null,
                  child: Text(
                    _quietStatus ?? ref.read(stringsProvider).quietSos,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppTokens.onNavyMuted, fontSize: 14),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<FakeCallState>(fakeCallProvider, (prev, next) {
      if (next.ringPending && next.ringCount != prev?.ringCount) _takeRing();
    });
    if (_phase == _Phase.ringing || _phase == _Phase.inCall) return _callScreen();
    final s = ref.watch(stringsProvider);
    final dueAt = ref.watch(fakeCallProvider).dueAt;
    final waiting = dueAt != null;
    final voice = ref.watch(fakeCallVoiceProvider);
    final tripRunning = ref.watch(activeTripProvider) != null;

    return Scaffold(
      appBar: AppBar(toolbarHeight: 44, leading: const BackHomeButton()),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            HeroCard(
              tone: HeroTone.amber,
              eyebrow: s.fakeCall,
              title: 'Get a call to leave.',
              body: 'Your phone rings with the name you choose. Nobody else is told.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _callerCtrl,
              enabled: !waiting,
              decoration: const InputDecoration(labelText: 'Caller name'),
            ),
            const SizedBox(height: 16),
            const Text('Voice', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in FakeCallVoice.values)
                  ChoiceChip(
                    label: Text(v.label),
                    selected: voice == v,
                    showCheckmark: false,
                    onSelected: waiting ? null : (_) => ref.read(fakeCallVoiceProvider.notifier).state = v,
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Ring after', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (delay, label) in fakeCallDelays)
                  ChoiceChip(
                    label: Text(label),
                    selected: _delay == delay,
                    showCheckmark: false,
                    onSelected: waiting ? null : (_) => setState(() => _delay = delay),
                  ),
              ],
            ),
            if (_delay > Duration.zero && !tripRunning) ...[
              const SizedBox(height: 12),
              const Text(
                'Keep Cove open, or start a trip, so the call can ring.',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppTokens.ink),
              ),
            ],
            const SizedBox(height: 24),
            if (waiting) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  'Your phone will ring in ${fakeCallCountdownText(dueAt.difference(DateTime.now()))}.',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _cancelScheduled, child: const Text('Cancel call')),
            ] else
              ElevatedButton.icon(
                onPressed: _start,
                icon: const Icon(LucideIcons.phone),
                label: const Text('Start'),
              ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _quietStatus == null ? _quietSos : null,
              icon: const Icon(LucideIcons.shieldAlert),
              label: Text(_quietStatus ?? s.quietSos),
            ),
            const SizedBox(height: 24),
            TextButton(
              onPressed: () => goHome(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }
}
