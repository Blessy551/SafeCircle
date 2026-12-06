import 'dart:async';
import 'package:flutter/material.dart';

/// Fades and slides [child] into place the first time it scrolls into view.
/// [from] is the starting offset in logical pixels. Shows instantly when the
/// platform asks for reduced motion.
class Reveal extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final Offset from;
  final Duration duration;

  const Reveal({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.from = const Offset(0, 20),
    this.duration = const Duration(milliseconds: 450),
  });

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  ScrollPosition? _position;
  Timer? _timer;
  bool _triggered = false;
  bool _firstPaintChecked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_triggered) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _show();
      return;
    }
    if (!_firstPaintChecked) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkFirstPaint());
    } else {
      _listenTo(Scrollable.maybeOf(context)?.position);
    }
  }

  /// Content already above the fold on first paint shows at once; only content
  /// further down waits for a scroll listener and animates in.
  void _checkFirstPaint() {
    if (_firstPaintChecked || _triggered || !mounted) return;
    final top = _top();
    if (top == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkFirstPaint());
      return;
    }
    _firstPaintChecked = true;
    if (_inView(top)) {
      _show();
    } else {
      _listenTo(Scrollable.maybeOf(context)?.position);
    }
  }

  void _listenTo(ScrollPosition? position) {
    if (position == _position) return;
    _position?.removeListener(_check);
    _position = position?..addListener(_check);
  }

  double? _top() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero).dy;
  }

  bool _inView(double top) => top <= MediaQuery.sizeOf(context).height * 0.92;

  void _show() {
    _triggered = true;
    _position?.removeListener(_check);
    _position = null;
    _c.value = 1;
  }

  void _check() {
    if (_triggered || !mounted) return;
    final top = _top();
    if (top == null || !_inView(top)) return;

    _triggered = true;
    _position?.removeListener(_check);
    _position = null;
    _timer = Timer(widget.delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _position?.removeListener(_check);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _t,
      child: AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (context, child) => Transform.translate(offset: widget.from * (1 - _t.value), child: child),
      ),
    );
  }
}

/// A slow, gentle up-down bob for decorative art.
class FloatBob extends StatefulWidget {
  final Widget child;
  final double amplitude;
  final Duration period;

  const FloatBob({
    super.key,
    required this.child,
    this.amplitude = 6,
    this.period = const Duration(milliseconds: 3200),
  });

  @override
  State<FloatBob> createState() => _FloatBobState();
}

class _FloatBobState extends State<FloatBob> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.period ~/ 2);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Curves.easeInOutSine);
  ScrollPosition? _position;
  bool _reducedMotion = false;
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_updateVisibility);
      _position = position?..addListener(_updateVisibility);
    }
    _sync();
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateVisibility());
  }

  /// Pauses the loop while the art is scrolled out of the viewport.
  void _updateVisibility() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final visible = top < MediaQuery.sizeOf(context).height && top + box.size.height > 0;
    if (visible == _visible) return;
    _visible = visible;
    _sync();
  }

  void _sync() {
    if (_reducedMotion) {
      _c.stop();
      _c.value = 0.5;
    } else if (!_visible) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _position?.removeListener(_updateVisibility);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, widget.amplitude * (1 - 2 * _t.value)),
        child: child,
      ),
    );
  }
}

/// Tracks mouse hover and rebuilds with the current state.
class Hoverable extends StatefulWidget {
  final Widget Function(BuildContext context, bool hovered) builder;

  const Hoverable({super.key, required this.builder});

  @override
  State<Hoverable> createState() => _HoverableState();
}

class _HoverableState extends State<Hoverable> {
  bool _hovered = false;

  void _set(bool v) {
    if (v != _hovered) setState(() => _hovered = v);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => _set(true),
      onExit: (_) => _set(false),
      child: widget.builder(context, _hovered),
    );
  }
}
