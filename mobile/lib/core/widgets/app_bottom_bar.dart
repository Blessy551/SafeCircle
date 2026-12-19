import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../features/onboarding/tour_anchor.dart';
import '../providers/app_providers.dart' show NavSide;
import '../theme/app_theme.dart';

enum BarTab { home, trip, circles, places }

/// Which tab a path belongs to, or null for pages outside the four tabs.
BarTab? barTabFor(String path) {
  if (path == '/home' || path == '/fake-call') return BarTab.home;
  if (path.startsWith('/start-trip') || path.startsWith('/live-trip') || path == '/checkin') return BarTab.trip;
  if (path.startsWith('/following') ||
      path.startsWith('/circle') ||
      path.startsWith('/family') ||
      path == '/notifications') {
    return BarTab.circles;
  }
  if (path.startsWith('/places')) return BarTab.places;
  return null;
}

/// Sizes of the floating pill. TripRuntime reads [pageInsets] so the page makes room for the
/// pill and nothing is ever drawn under it.
abstract final class NavPill {
  /// Height of the pill across the bottom.
  static const double barHeight = 68;

  /// Width of the upright pill on the left or right.
  static const double railWidth = 68;

  /// Widest the bottom pill gets, so it stays a pill on wide phones.
  static const double maxBarWidth = 460;

  /// From the pill to the screen edge.
  static const double edge = 10;

  /// From the pill to the page.
  static const double gap = 6;

  /// One tab in the upright pill.
  static const double railSlot = 58;

  static const double _railPad = 6;
  static const double _railDivider = 14;
  static const double _sos = 56;

  /// Full height of the upright pill: four tabs, a divider, then SOS at the foot.
  static const double railHeight = _railPad * 2 + railSlot * 4 + _railDivider + _sos + 2;

  /// The bottom pill sits just above the system gesture area.
  static double bottomOffset(double safeBottom) => safeBottom + edge;

  /// The upright pill sits a little higher, in the thumb's reach.
  static double sideOffset(double safeBottom) => safeBottom + 18;

  /// The room the page leaves for the pill. Across the bottom the page ends above it. Upright,
  /// the page keeps its full width and layout; only the items level with the pill step aside
  /// (see MakeRoomForPill), clearing [sideZone].
  static EdgeInsets pageInsets(NavSide side, double safeBottom) => switch (side) {
        NavSide.bottom => EdgeInsets.only(bottom: barHeight + bottomOffset(safeBottom) + gap),
        NavSide.left || NavSide.right => EdgeInsets.zero,
      };

  /// Highest the upright pill goes: just under the phone header.
  static double minSideTop(EdgeInsets padding) => padding.top + 76;

  /// Where the top of the upright pill sits. Its resting place is low on the right or left
  /// edge; on Home it rises to sit level with the live map ([dockTop]), never above the header
  /// or below its resting place.
  static double sideTop(Size screen, EdgeInsets padding, double? dockTop) {
    final rest = math.max(padding.top + edge, screen.height - sideOffset(padding.bottom) - railHeight);
    if (dockTop == null) return rest;
    return dockTop.clamp(math.min(minSideTop(padding), rest), rest);
  }

  /// The upright pill on a screen of [screen] size, with breathing room beside it, in global
  /// coordinates. Null across the bottom.
  static Rect? sideZone(NavSide side, Size screen, EdgeInsets padding, {double? dockTop}) {
    if (side == NavSide.bottom) return null;
    // Room beside the pill only: above and below it, items are judged against its real edges.
    const room = 8.0;
    final top = sideTop(screen, padding, dockTop);
    final bottom = top + railHeight;
    return side == NavSide.left
        ? Rect.fromLTRB(0, top, edge + railWidth + room, bottom)
        : Rect.fromLTRB(screen.width - edge - railWidth - room, top, screen.width, bottom);
  }
}

/// The floating Space Cadet pill on every phone screen. Across the bottom: Home and Trip,
/// a Caput Mortuum SOS circle (or white Call 112 when SOS cannot be sent), then Circles and
/// Places. Upright on the left or right: the four tabs, with SOS at the foot.
///
/// A tan-lit highlight glides to the open tab. Sliding a finger along the pill drags the
/// highlight; letting go opens that tab. Sliding never sends an SOS: only a tap on it does.
///
/// It fills the area it is given and positions the pill itself; taps anywhere else fall
/// through to the page under it.
class AppBottomBar extends StatelessWidget {
  final String path;
  final bool signedIn;
  final bool tripActive;
  final GoRouter router;
  final NavSide side;

  /// On Home, where the live map's top is on screen, so the upright pill can sit level with it.
  final ValueListenable<double?>? dock;

  const AppBottomBar({
    super.key,
    required this.path,
    required this.signedIn,
    required this.tripActive,
    required this.router,
    this.side = NavSide.bottom,
    this.dock,
  });

  /// On the SOS screen the tabs act like Back, so only the PIN cancels a countdown.
  bool get _locked => path == '/sos-countdown';

  bool get _showsSos => signedIn && path != '/sos-countdown' && path != '/update';


  void _go(BarTab tab) {
    if (_locked) {
      // The SOS screen decides, as it does for Back: blocked while the countdown runs,
      // Home once the SOS is sent or cancelled.
      router.routerDelegate.navigatorKey.currentState?.maybePop();
      return;
    }
    router.go(switch (tab) {
      BarTab.home => '/home',
      BarTab.trip => tripActive ? '/live-trip' : '/start-trip',
      BarTab.circles => '/circle',
      BarTab.places => '/places',
    });
  }

  Widget _emergencyCircle() {
    return _showsSos
        ? _CenterCircle(
            label: 'SOS',
            semantics: 'Send SOS alert to your circle',
            fill: AppTokens.sosRed,
            foreground: Colors.white,
            border: Colors.white,
            anchor: TourStop.sos,
            onTap: () => router.push('/sos-countdown'),
          )
        : _CenterCircle(
            label: 'Call\n112',
            semantics: 'Call 112, the emergency number',
            fill: Colors.white,
            foreground: AppTokens.sosRed,
            border: AppTokens.sosRed,
            compactText: true,
            onTap: () => launchUrl(Uri.parse('tel:112')),
          );
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final pill = _Pill(
      key: ValueKey(side),
      upright: side != NavSide.bottom,
      current: barTabFor(path),
      onSelect: _go,
      emergency: _emergencyCircle(),
    );

    final placed = switch (side) {
      NavSide.bottom => Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(NavPill.edge, 0, NavPill.edge, NavPill.bottomOffset(safeBottom)),
            child: pill,
          ),
        ),
      NavSide.left || NavSide.right => _SidePlacement(onLeft: side == NavSide.left, dock: dock, child: pill),
    };

    // Changing sides in Settings: the old pill fades away as the new one settles in.
    return AnimatedSwitcher(
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(animation), child: child),
      ),
      child: KeyedSubtree(key: ValueKey(side), child: placed),
    );
  }
}

/// Places the upright pill: resting low on its edge, or level with the live map on Home,
/// following it as the page scrolls until it reaches the header. Moving between the two
/// (opening or leaving Home) glides; following the scroll is immediate.
class _SidePlacement extends StatefulWidget {
  final bool onLeft;
  final ValueListenable<double?>? dock;
  final Widget child;

  const _SidePlacement({required this.onLeft, required this.dock, required this.child});

  @override
  State<_SidePlacement> createState() => _SidePlacementState();
}

class _SidePlacementState extends State<_SidePlacement> {
  static final _undocked = ValueNotifier<double?>(null);
  bool? _wasDocked;
  bool _gliding = false;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final screen = MediaQuery.sizeOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final dock = widget.dock ?? _undocked;
    return ValueListenableBuilder<double?>(
      valueListenable: dock,
      builder: (context, dockTop, _) {
        final docked = dockTop != null;
        if (_wasDocked != null && _wasDocked != docked) _gliding = true;
        _wasDocked = docked;
        final top = NavPill.sideTop(screen, padding, dockTop);
        final maxHeight = screen.height - padding.top - NavPill.edge - NavPill.sideOffset(padding.bottom);
        return Stack(
          children: [
            AnimatedPositioned(
              duration: _gliding && !reduceMotion ? const Duration(milliseconds: 340) : Duration.zero,
              curve: Curves.easeOutCubic,
              onEnd: () => _gliding = false,
              top: top,
              left: widget.onLeft ? NavPill.edge : null,
              right: widget.onLeft ? null : NavPill.edge,
              // On a very short screen the upright pill shrinks rather than running off the top.
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: math.max(0, maxHeight)),
                child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.topCenter, child: widget.child),
              ),
            ),
          ],
        );
      },
    );
  }
}

const _tabs = [
  (BarTab.home, 'Home', LucideIcons.house, TourStop.home),
  (BarTab.trip, 'Trip', LucideIcons.navigation, TourStop.trip),
  (BarTab.circles, 'Circles', LucideIcons.usersRound, TourStop.circles),
  (BarTab.places, 'Places', LucideIcons.mapPin, TourStop.places),
];

/// The pill itself, laid out across ([upright] false) or upright. The highlight's place is
/// kept as a tab index that can sit between tabs while it glides or follows a finger.
class _Pill extends StatefulWidget {
  final bool upright;
  final BarTab? current;
  final void Function(BarTab tab) onSelect;
  final Widget emergency;

  const _Pill({
    super.key,
    required this.upright,
    required this.current,
    required this.onSelect,
    required this.emergency,
  });

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> with SingleTickerProviderStateMixin {
  /// Slightly springy: the highlight overshoots a hair and settles, so it feels like it flows.
  static final _spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 420, ratio: 0.8);

  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: (widget.current?.index ?? 0).toDouble(),
  );

  /// While a finger slides along the pill: the tab under it, which lights up and opens on release.
  int? _hover;

  /// Tab centres along the pill's main axis, filled in by the layout.
  List<double> _centres = const [];

  bool get _reduceMotion => MediaQuery.disableAnimationsOf(context);

  @override
  void didUpdateWidget(_Pill old) {
    super.didUpdateWidget(old);
    final tab = widget.current;
    if (tab != old.current && tab != null && _hover == null) _glideTo(tab.index);
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  void _glideTo(int index, {double velocity = 0}) {
    if (_reduceMotion) {
      _pos.value = index.toDouble();
      return;
    }
    _pos.animateWith(SpringSimulation(_spring, _pos.value, index.toDouble(), velocity == 0 ? _pos.velocity : velocity));
  }

  /// Where along the pill a tab index (whole or between tabs) is drawn.
  double _pixelFor(double index) {
    if (_centres.isEmpty) return 0;
    final i = index.clamp(0.0, _centres.length - 1.0);
    final lo = i.floor();
    final hi = math.min(lo + 1, _centres.length - 1);
    return _centres[lo] + (_centres[hi] - _centres[lo]) * (i - lo);
  }

  /// The tab index under a point along the pill, between tabs included.
  double _indexFor(double pixel) {
    if (_centres.isEmpty) return 0;
    if (pixel <= _centres.first) return 0;
    for (var i = 0; i < _centres.length - 1; i++) {
      final a = _centres[i];
      final b = _centres[i + 1];
      if (pixel <= b) return i + (pixel - a) / (b - a);
    }
    return _centres.length - 1.0;
  }

  void _follow(Offset local) {
    final index = _indexFor(widget.upright ? local.dy : local.dx);
    _pos.value = index;
    final hover = index.round();
    if (hover != _hover) {
      // A light tick each time the finger crosses onto another tab.
      if (_hover != null) HapticFeedback.selectionClick();
      setState(() => _hover = hover);
    }
  }

  void _dragStart(DragStartDetails d) {
    _pos.stop();
    _follow(d.localPosition);
  }

  void _dragEnd(DragEndDetails d) {
    final hover = _hover;
    if (hover == null) return;
    setState(() => _hover = null);
    final step = _centres.length > 1 ? (_centres[1] - _centres[0]).abs() : 1.0;
    final speed = (widget.upright ? d.velocity.pixelsPerSecond.dy : d.velocity.pixelsPerSecond.dx) / step;
    _glideTo(hover, velocity: speed);
    final tab = BarTab.values[hover];
    if (tab != widget.current) widget.onSelect(tab);
  }

  void _dragCancel() {
    if (_hover == null) return;
    setState(() => _hover = null);
    final current = widget.current;
    if (current != null) _glideTo(current.index);
  }

  @override
  Widget build(BuildContext context) {
    return widget.upright ? _buildUpright() : _buildAcross();
  }

  BoxDecoration get _shell => BoxDecoration(
        color: AppTokens.navy,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTokens.navyLight),
        boxShadow: [
          BoxShadow(color: AppTokens.navy.withValues(alpha: 0.28), offset: const Offset(0, 8), blurRadius: 24),
        ],
      );

  Widget _gestures(Widget child) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: widget.upright ? null : _dragStart,
      onHorizontalDragUpdate: widget.upright ? null : (d) => _follow(d.localPosition),
      onHorizontalDragEnd: widget.upright ? null : _dragEnd,
      onHorizontalDragCancel: widget.upright ? null : _dragCancel,
      onVerticalDragStart: widget.upright ? _dragStart : null,
      onVerticalDragUpdate: widget.upright ? (d) => _follow(d.localPosition) : null,
      onVerticalDragEnd: widget.upright ? _dragEnd : null,
      onVerticalDragCancel: widget.upright ? _dragCancel : null,
      child: child,
    );
  }

  /// The highlight, stretched along the way it is moving and a little narrower across,
  /// like a drop of ink, then round again when it settles.
  Widget _highlight({required double mainSize, required double crossSize, required double crossStart}) {
    return AnimatedBuilder(
      animation: _pos,
      builder: (context, _) {
        final velocity = _hover != null || _reduceMotion ? 0.0 : _pos.velocity.abs();
        final stretch = (velocity / 30).clamp(0.0, 0.32);
        final length = mainSize * (1 + stretch);
        final thickness = crossSize * (1 - stretch * 0.22);
        final centre = _pixelFor(_pos.value);
        final visible = widget.current != null || _hover != null;
        final offsetCross = crossStart + (crossSize - thickness) / 2;
        final box = AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: _reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppTokens.navyLight,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AppTokens.accent.withValues(alpha: 0.35)),
            ),
          ),
        );
        return widget.upright
            ? Positioned(left: offsetCross, width: thickness, top: centre - length / 2, height: length, child: box)
            : Positioned(top: offsetCross, height: thickness, left: centre - length / 2, width: length, child: box);
      },
    );
  }

  Widget _tab(int i, {required double width, required double height}) {
    final (tab, label, icon, stop) = _tabs[i];
    final lit = _hover != null ? _hover == i : widget.current == tab;
    return SizedBox(
      width: width,
      height: height,
      child: TourAnchor(
        stop: stop,
        child: _Item(label: label, icon: icon, selected: lit, onTap: () => widget.onSelect(tab)),
      ),
    );
  }

  Widget _buildAcross() {
    return LayoutBuilder(builder: (context, constraints) {
      final width = math.min(constraints.maxWidth, NavPill.maxBarWidth);
      const pad = 6.0;
      const sosSlot = 76.0;
      final tabWidth = (width - pad * 2 - sosSlot) / 4;
      _centres = [for (var i = 0; i < 4; i++) pad + tabWidth * (i + 0.5) + (i >= 2 ? sosSlot : 0)];
      const inner = NavPill.barHeight - pad * 2;

      return _gestures(Container(
        width: width,
        height: NavPill.barHeight,
        decoration: _shell,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              _highlight(mainSize: tabWidth - 4, crossSize: inner, crossStart: pad),
              for (var i = 0; i < 4; i++)
                Positioned(
                  left: _centres[i] - tabWidth / 2,
                  top: pad,
                  child: _tab(i, width: tabWidth, height: inner),
                ),
              Positioned(
                left: pad + tabWidth * 2,
                width: sosSlot,
                top: 0,
                bottom: 0,
                child: Center(child: widget.emergency),
              ),
            ],
          ),
        ),
      ));
    });
  }

  Widget _buildUpright() {
    const pad = NavPill._railPad;
    const slot = NavPill.railSlot;
    const inner = NavPill.railWidth - pad * 2;
    _centres = [for (var i = 0; i < 4; i++) pad + slot * (i + 0.5)];

    return _gestures(Container(
      width: NavPill.railWidth,
      height: NavPill.railHeight,
      decoration: _shell,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            _highlight(mainSize: slot - 4, crossSize: inner, crossStart: pad),
            for (var i = 0; i < 4; i++)
              Positioned(
                top: _centres[i] - slot / 2,
                left: pad,
                child: _tab(i, width: inner, height: slot),
              ),
            Positioned(
              top: pad + slot * 4 + NavPill._railDivider / 2,
              left: (NavPill.railWidth - 30) / 2,
              child: Container(width: 28, height: 1, color: AppTokens.navyLight),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: pad,
              child: Center(child: widget.emergency),
            ),
          ],
        ),
      ),
    ));
  }
}

class _Item extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _Item({required this.label, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        splashColor: AppTokens.accent.withValues(alpha: 0.14),
        highlightColor: Colors.transparent,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: selected ? 1.12 : 1.0,
              duration: duration,
              curve: Curves.easeOutBack,
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: selected ? AppTokens.accent : AppTokens.onNavyFaint),
                duration: duration,
                builder: (context, color, _) => Icon(icon, size: 19, color: color),
              ),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: duration,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : AppTokens.onNavyFaint,
              ),
              child: Text(label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
            ),
          ],
        ),
      ),
    );
  }
}

class _CenterCircle extends StatelessWidget {
  final String label;
  final String semantics;
  final Color fill;
  final Color foreground;
  final Color border;
  final bool compactText;
  final VoidCallback onTap;

  /// Set on the SOS circle so the guided tour can point at it and let taps through to it.
  final TourStop? anchor;

  const _CenterCircle({
    required this.label,
    required this.semantics,
    required this.fill,
    required this.foreground,
    required this.border,
    this.compactText = false,
    required this.onTap,
    this.anchor,
  });

  Widget _anchored(Widget circle) {
    final stop = anchor;
    return stop == null ? circle : TourAnchor(stop: stop, child: circle);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: _anchored(Container(
        width: NavPill._sos,
        height: NavPill._sos,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: fill,
          border: Border.all(color: border, width: 2.5),
          boxShadow: const [
            BoxShadow(color: AppTokens.shadow, offset: Offset(0, 4), blurRadius: 10),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Center(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: foreground,
                  fontSize: compactText ? 11 : 15,
                  height: compactText ? 1.05 : 1.0,
                  fontWeight: FontWeight.w800,
                  letterSpacing: compactText ? 0 : 0.6,
                ),
              ),
            ),
          ),
        ),
      )),
    );
  }
}
