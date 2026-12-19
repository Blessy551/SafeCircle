import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the live map's top is on screen while Home is open in side mode, so the upright pill
/// can sit level with it. Null everywhere else.
final navPillDockProvider = Provider<ValueNotifier<double?>>((ref) {
  final dock = ValueNotifier<double?>(null);
  ref.onDispose(dock.dispose);
  return dock;
});

/// Where the upright navigation pill sits on screen, in global coordinates, with a little
/// breathing room beside it. Set by TripRuntime in side mode; empty across the bottom.
class NavPillZone extends InheritedWidget {
  /// The pill's zone for a given dock position (see [navPillDockProvider]); null while the
  /// pill is across the bottom.
  final Rect? Function(double? dockTop) zoneAt;

  /// Where the pill is docked, when it is.
  final ValueListenable<double?> dock;

  /// True when the pill is on the left edge, false on the right.
  final bool onLeft;

  const NavPillZone({
    super.key,
    required this.zoneAt,
    required this.dock,
    required this.onLeft,
    required super.child,
  });

  /// The upright pill's zone right now, or null when there is none.
  static ({Rect zone, bool onLeft, ValueListenable<double?> dock})? maybeOf(BuildContext context) {
    final w = context.dependOnInheritedWidgetOfExactType<NavPillZone>();
    if (w == null) return null;
    final zone = w.zoneAt(w.dock.value);
    return zone == null ? null : (zone: zone, onLeft: w.onLeft, dock: w.dock);
  }

  @override
  bool updateShouldNotify(NavPillZone oldWidget) =>
      oldWidget.zoneAt(null) != zoneAt(null) || oldWidget.onLeft != onLeft || oldWidget.dock != dock;
}

/// Wraps each item of a page's list so it can step aside for the upright pill.
List<Widget> roomForPill(List<Widget> children) => [for (final c in children) MakeRoomForPill(child: c)];

/// One item of a page's list. While it sits level with the upright pill it slides over to the
/// other side, just far enough to clear it, keeping its own shape and rounded corners; the
/// rest of the page stays exactly where it is. Across the bottom it does nothing.
class MakeRoomForPill extends StatefulWidget {
  final Widget child;

  const MakeRoomForPill({super.key, required this.child});

  @override
  State<MakeRoomForPill> createState() => _MakeRoomForPillState();
}

class _MakeRoomForPillState extends State<MakeRoomForPill> {
  ScrollPosition? _position;
  ValueListenable<double?>? _dock;
  bool _checkQueued = false;

  /// How far the item is moved in from the pill's edge; 0 when it is not level with the pill.
  double _shift = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pill = NavPillZone.maybeOf(context);
    final position = pill == null ? null : Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_queueCheck);
      _position = position?..addListener(_queueCheck);
    }
    // The pill can rise and fall on Home; check again whenever it moves.
    final dock = pill?.dock;
    if (dock != _dock) {
      _dock?.removeListener(_queueCheck);
      _dock = dock?..addListener(_queueCheck);
    }
    _queueCheck();
  }

  @override
  void dispose() {
    _position?.removeListener(_queueCheck);
    _dock?.removeListener(_queueCheck);
    super.dispose();
  }

  /// Positions are read after the frame is laid out, once per frame at most.
  void _queueCheck() {
    if (_checkQueued) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      if (mounted) _check();
    });
  }

  /// The item's height at full width, measured while it is not moved. Whether it is level with
  /// the pill is always judged from this, never from the taller height it may have while moved,
  /// so an item that would not touch the pill at full width never moves.
  double? _fullHeight;

  /// Items that would only graze the pill's top or bottom edge stay where they are.
  static const _minOverlap = 12.0;

  void _check() {
    final pill = NavPillZone.maybeOf(context);
    final box = context.findRenderObject();
    var shift = 0.0;
    if (pill != null && box is RenderBox && box.attached && box.hasSize) {
      // This box always spans the item's full width; only the padding inside it changes.
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (_shift == 0) _fullHeight = rect.height;
      final top = rect.top;
      final bottom = top + (_fullHeight ?? rect.height);
      final overlap = math.min(bottom, pill.zone.bottom) - math.max(top, pill.zone.top);
      if (overlap > _minOverlap) {
        shift = pill.onLeft
            ? math.max(0.0, pill.zone.right - rect.left)
            : math.max(0.0, rect.right - pill.zone.left);
      }
    }
    if ((shift - _shift).abs() > 0.5) setState(() => _shift = shift);
  }

  @override
  Widget build(BuildContext context) {
    final pill = NavPillZone.maybeOf(context);
    if (pill != null) _queueCheck();
    final onLeft = pill?.onLeft ?? true;
    return AnimatedPadding(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(left: onLeft ? _shift : 0, right: onLeft ? 0 : _shift),
      child: widget.child,
    );
  }
}

/// The live map on Home. In side mode it gives up just enough width for the upright pill and
/// takes the pill's height, and the pill docks level with it, so the two sit side by side as
/// one row while every other card keeps the full width. Across the bottom it is left as is.
class PillDock extends ConsumerStatefulWidget {
  /// Builds the card; [height] is set in side mode, null across the bottom.
  final Widget Function(BuildContext context, double? height) builder;

  const PillDock({super.key, required this.builder});

  @override
  ConsumerState<PillDock> createState() => _PillDockState();
}

class _PillDockState extends ConsumerState<PillDock> {
  late final ValueNotifier<double?> _dockTop = ref.read(navPillDockProvider);
  ScrollPosition? _position;
  bool _checkQueued = false;
  double _inset = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_queueCheck);
      _position = position?..addListener(_queueCheck);
    }
    _queueCheck();
  }

  @override
  void dispose() {
    _position?.removeListener(_queueCheck);
    // Leaving Home: the pill goes back to its resting place.
    _dockTop.value = null;
    super.dispose();
  }

  void _queueCheck() {
    if (_checkQueued) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      if (mounted) _check();
    });
  }

  void _check() {
    final pill = NavPillZone.maybeOf(context);
    final box = context.findRenderObject();
    if (pill == null || box is! RenderBox || !box.attached || !box.hasSize) {
      _dockTop.value = null;
      if (_inset != 0) setState(() => _inset = 0);
      return;
    }
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if ((_dockTop.value ?? double.nan) != rect.top) _dockTop.value = rect.top;
    final inset = pill.onLeft ? math.max(0.0, pill.zone.right - rect.left) : math.max(0.0, rect.right - pill.zone.left);
    if ((inset - _inset).abs() > 0.5) setState(() => _inset = inset);
  }

  @override
  Widget build(BuildContext context) {
    final pill = NavPillZone.maybeOf(context);
    _queueCheck();
    final onLeft = pill?.onLeft ?? true;
    final height = pill?.zone.height;
    return AnimatedPadding(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(left: onLeft ? _inset : 0, right: onLeft ? 0 : _inset),
      child: widget.builder(context, height),
    );
  }
}
