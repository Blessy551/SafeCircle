import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import 'onboarding_state.dart';
import 'tour_anchor.dart';

/// Draws the guided tour over the whole app, bottom bar included: the screen dims, a
/// spotlight sits on one part at a time and a card explains it.
///
/// Safety rules: SOS stays tappable through the dimmed layer at every step, the tour only
/// runs on Home with no trip open, and it ends at once if the page changes (an SOS
/// countdown, a fake call) or a trip starts.
class TourHost extends ConsumerStatefulWidget {
  final GoRouter router;
  final Widget child;

  const TourHost({super.key, required this.router, required this.child});

  @override
  ConsumerState<TourHost> createState() => _TourHostState();
}

class _TourHostState extends ConsumerState<TourHost> with WidgetsBindingObserver {
  final _stackKey = GlobalKey();
  final _focus = FocusNode(debugLabel: 'Guided tour');
  List<TourStop> _stops = const [];
  int _index = 0;
  Rect? _hole;
  Rect? _sos;
  bool _measureQueued = false;
  bool _starting = false;

  bool get _showing => _stops.isNotEmpty;

  String get _path {
    final config = widget.router.routerDelegate.currentConfiguration;
    return config.lastOrNull?.matchedLocation ?? config.uri.path;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.router.routerDelegate.addListener(_onRoute);
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRoute);
    WidgetsBinding.instance.removeObserver(this);
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    if (_showing) _queueMeasure();
  }

  void _onRoute() {
    if (!ref.read(tourProvider)) return;
    if (_showing && _path != '/home') {
      _finish();
    } else if (!_showing) {
      _begin();
    }
  }

  /// Waits for Home to be on screen, then collects the stops that are drawn there. A stop
  /// that is not on this layout (the Alerts bell on a wide screen) is left out.
  Future<void> _begin() async {
    if (_starting || _showing) return;
    if (ref.read(activeTripProvider) != null) return _finish();
    if (_path != '/home') return;
    _starting = true;
    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        await _nextFrame();
        if (!mounted || !ref.read(tourProvider)) return;
        if (_path != '/home') return;
        final ancestor = _stackKey.currentContext?.findRenderObject();
        if (ancestor is! RenderBox) continue;
        final stops = [for (final s in TourStop.values) if (TourAnchor.rectOf(s, ancestor) != null) s];
        if (stops.isNotEmpty) {
          setState(() {
            _stops = stops;
            _index = 0;
          });
          _queueMeasure();
          // Keyboard users can move through the tour with the arrow keys and Escape.
          _focus.requestFocus();
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      _finish();
    } finally {
      _starting = false;
    }
  }

  Future<void> _nextFrame() {
    final done = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) => done.complete());
    WidgetsBinding.instance.scheduleFrame();
    return done.future;
  }

  void _finish() {
    if (ref.read(tourProvider)) ref.read(tourProvider.notifier).finish();
    if (!mounted) return;
    setState(() {
      _stops = const [];
      _hole = null;
      _sos = null;
    });
  }

  void _go(int delta) {
    final next = _index + delta;
    if (next < 0) return;
    if (next >= _stops.length) return _finish();
    setState(() => _index = next);
    _queueMeasure();
  }

  /// Positions are read after layout, so the spotlight follows rotation, resizing and the
  /// bottom bar settling in.
  void _queueMeasure() {
    if (_measureQueued) return;
    _measureQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureQueued = false;
      if (!mounted || !_showing) return;
      final ancestor = _stackKey.currentContext?.findRenderObject();
      if (ancestor is! RenderBox) return;
      final hole = TourAnchor.rectOf(_stops[_index], ancestor);
      final sos = TourAnchor.rectOf(TourStop.sos, ancestor);
      if (hole == null) {
        // The part went away (layout changed); move on rather than spotlight nothing.
        _go(1);
        return;
      }
      if (hole == _hole && sos == _sos) return;
      setState(() {
        _hole = hole;
        _sos = sos;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(tourProvider, (_, active) {
      if (active) {
        scheduleMicrotask(_begin);
      } else if (_showing) {
        _finish();
      }
    });
    ref.listen<Map<String, dynamic>?>(activeTripProvider, (_, trip) {
      if (trip != null && ref.read(tourProvider)) scheduleMicrotask(_finish);
    });

    final hole = _hole;
    return Stack(
      key: _stackKey,
      children: [
        Positioned.fill(child: widget.child),
        if (_showing && hole != null)
          Positioned.fill(
            child: _TourLayer(
              hole: hole,
              sos: _sos,
              focus: _focus,
              stop: _stops[_index],
              index: _index,
              count: _stops.length,
              onNext: () => _go(1),
              onBack: () => _go(-1),
              onSkip: _finish,
            ),
          ),
      ],
    );
  }
}

class _TourLayer extends StatelessWidget {
  final FocusNode focus;
  final Rect hole;
  final Rect? sos;
  final TourStop stop;
  final int index;
  final int count;
  final VoidCallback onNext;
  final VoidCallback onBack;
  final VoidCallback onSkip;

  const _TourLayer({
    required this.focus,
    required this.hole,
    required this.sos,
    required this.stop,
    required this.index,
    required this.count,
    required this.onNext,
    required this.onBack,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion ? Duration.zero : const Duration(milliseconds: 320);
    return LayoutBuilder(builder: (context, constraints) {
      final height = constraints.maxHeight;
      // Kept inside the screen so the ring is whole around a tab at the very edge.
      final screen = (Offset.zero & constraints.biggest).deflate(2);
      final spot = hole.inflate(8).intersect(screen);
      final cardBelow = spot.center.dy < height / 2;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): onSkip,
          const SingleActivator(LogicalKeyboardKey.arrowRight): onNext,
          const SingleActivator(LogicalKeyboardKey.arrowLeft): onBack,
        },
        child: Focus(
          focusNode: focus,
          child: Stack(
            children: [
              Positioned.fill(
                child: TweenAnimationBuilder<Rect?>(
                  tween: RectTween(end: spot),
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  builder: (context, rect, _) => CustomPaint(
                    painter: _ScrimPainter(hole: rect ?? spot, sos: sos, round: stop == TourStop.sos),
                  ),
                ),
              ),
              AnimatedPositioned(
                duration: duration,
                curve: Curves.easeOutCubic,
                left: 16,
                right: 16,
                top: cardBelow ? spot.bottom + 14 : null,
                bottom: cardBelow ? null : height - spot.top + 14,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: _TourCard(
                      stop: stop,
                      index: index,
                      count: count,
                      onNext: onNext,
                      onBack: onBack,
                      onSkip: onSkip,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

class _TourCard extends StatelessWidget {
  final TourStop stop;
  final int index;
  final int count;
  final VoidCallback onNext;
  final VoidCallback onBack;
  final VoidCallback onSkip;

  const _TourCard({
    required this.stop,
    required this.index,
    required this.count,
    required this.onNext,
    required this.onBack,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final copy = tourCopy[stop]!;
    final last = index == count - 1;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: AppTokens.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.cardRadius)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 10, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _Progress(index: index, count: count),
                  const Spacer(),
                  TextButton(onPressed: onSkip, child: const Text('Skip tour')),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      copy.title,
                      style: AppFonts.display(const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w600,
                        color: AppTokens.ink,
                        height: 1.2,
                      )),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      copy.body,
                      style: const TextStyle(fontSize: 15, height: 1.45, color: AppTokens.inkMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (index > 0) TextButton(onPressed: onBack, child: const Text('Back')),
                  const Spacer(),
                  ElevatedButton(
                    onPressed: onNext,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTokens.accent,
                      foregroundColor: AppTokens.ink,
                    ),
                    child: Text(last ? 'Done' : 'Next'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "2 of 7" with a short bar of dots, so progress is in words as well as shape.
class _Progress extends StatelessWidget {
  final int index;
  final int count;

  const _Progress({required this.index, required this.count});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < count; i++)
          Container(
            width: i == index ? 16 : 6,
            height: 6,
            margin: const EdgeInsets.only(right: 4),
            decoration: BoxDecoration(
              color: i <= index ? AppTokens.accentDeep : AppTokens.line,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        const SizedBox(width: 6),
        Text(
          '${index + 1} of $count',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTokens.inkMuted),
        ),
      ],
    );
  }
}

/// A soft Space Cadet veil with a rounded opening over the part being shown. Taps on the veil
/// do nothing, except over SOS, which is left clear: there they fall through to the real button.
class _ScrimPainter extends CustomPainter {
  final Rect hole;

  /// The SOS button exactly. The veil is cut to its edge, so no undimmed ring shows around it.
  final Rect? sos;

  /// A little wider than SOS, so a tap at its edge still reaches the button.
  final Rect? passThrough;

  /// For the SOS stop: a round opening cut to the button, with the ring just outside it, so
  /// none of the page above the bar shows through.
  final bool round;

  _ScrimPainter({required this.hole, required this.sos, required this.round}) : passThrough = sos?.inflate(6);

  @override
  void paint(Canvas canvas, Size size) {
    final opening = RRect.fromRectAndRadius(hole, const Radius.circular(18));
    var clear = round ? (Path()..addOval(hole.deflate(8))) : (Path()..addRRect(opening));
    // SOS is never dimmed, so it always looks as available as it is.
    final sos = this.sos;
    if (sos != null) clear = Path.combine(PathOperation.union, clear, Path()..addOval(sos));
    final veil = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), clear);
    canvas.drawPath(veil, Paint()..color = AppTokens.navy.withValues(alpha: 0.74));
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = AppTokens.accent;
    if (round) {
      canvas.drawOval(hole.deflate(4), ring);
    } else {
      canvas.drawRRect(opening, ring);
    }
  }

  @override
  bool hitTest(Offset position) => !(passThrough?.contains(position) ?? false);

  @override
  bool shouldRepaint(_ScrimPainter old) => old.hole != hole || old.sos != sos || old.round != round;
}
