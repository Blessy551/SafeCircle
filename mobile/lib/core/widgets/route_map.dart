import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../config/app_config.dart';
import '../theme/app_theme.dart';

typedef RouteFix = ({LatLng point, DateTime? time, double accuracy});

/// A move shorter than this, or shorter than the fixes' own accuracy, is GPS noise, not travel.
const double minRouteStepMeters = 10;

bool _isJump(RouteFix prior, RouteFix fix) {
  final elapsed = fix.time != null && prior.time != null
      ? fix.time!.difference(prior.time!).inMilliseconds / 1000
      : null;
  final metres = const Distance().as(LengthUnit.Meter, prior.point, fix.point);
  return metres > 500 || (prior.point.longitude - fix.point.longitude).abs() > 180 ||
      (elapsed != null && (elapsed <= 0 || elapsed > 90 || metres > 80 + 65 * elapsed));
}

/// Split the drawing only. Never remove a fix from tracking, alerts or the last known position.
/// A fix joins the line only once it is farther from the line's last point than either fix's
/// accuracy, so a phone standing still does not scribble back and forth around itself.
List<List<LatLng>> routeSegments(Iterable<RouteFix> fixes) {
  final lines = <List<LatLng>>[];
  RouteFix? previous;
  RouteFix? anchor;
  List<LatLng>? line;
  for (final fix in fixes) {
    if (fix.accuracy > 100) {
      previous = null;
      anchor = null;
      line = null;
      continue;
    }
    final prior = previous;
    previous = fix;
    if (prior == null || anchor == null || _isJump(prior, fix)) {
      anchor = fix;
      line = null;
      continue;
    }
    final from = anchor;
    final noise = [minRouteStepMeters, from.accuracy, fix.accuracy].reduce((a, b) => a > b ? a : b);
    if (const Distance().as(LengthUnit.Meter, from.point, fix.point) < noise) continue;
    if (line == null) {
      line = [from.point];
      lines.add(line);
    }
    line.add(fix.point);
    anchor = fix;
  }
  return lines;
}

/// Direction of travel in degrees clockwise from north, or null when it is not known.
/// The phone's own heading is trusted only while moving: standing still it is noise, and
/// phones without one report 0 or less. Otherwise the end of the drawn route decides, unless
/// [me] has since jumped away from it.
double? travelBearing(List<List<LatLng>> lines, LatLng me, {double? heading, double? speed}) {
  if (heading != null && speed != null && heading > 0 && heading <= 360 && speed >= 1) return heading;
  if (lines.isEmpty) return null;
  final line = lines.last;
  // Fixes less accurate than 100 m never join the line, so a tracked position stays this close.
  if (const Distance().as(LengthUnit.Meter, line.last, me) > 100) return null;
  return (const Distance().bearing(line[line.length - 2], line.last) + 360) % 360;
}

/// A flag for the destination, or a little person for where someone is. With a [bearing], a
/// pointer on the rim turns to the direction of travel while the person stays upright.
class MapBadge extends StatelessWidget {
  /// Marker size for the person; the pointer needs room outside the disc.
  static const double personSize = 56;

  final bool destination;
  final bool sos;
  final double? bearing;
  const MapBadge({super.key, this.destination = false, this.sos = false, this.bearing});

  @override
  Widget build(BuildContext context) {
    // Markers turn with the map: right for the pointer, but the person should not tip over.
    final mapRotation = destination ? 0.0 : MapCamera.maybeOf(context)?.rotationRad ?? 0.0;
    return Semantics(
      label: destination ? 'Destination' : 'Last known location',
      child: destination
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: AppTokens.navy,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: const [BoxShadow(color: AppTokens.shadow, blurRadius: 6, offset: Offset(0, 2))],
              ),
              child: const Icon(LucideIcons.flag, size: 16, color: Colors.white),
            )
          : Stack(fit: StackFit.expand, children: [
              if (bearing case final degrees?)
                Transform.rotate(
                  key: const Key('travel-pointer'),
                  angle: degrees * math.pi / 180,
                  child: CustomPaint(painter: _PointerPainter(sos: sos)),
                ),
              Transform.rotate(angle: -mapRotation, child: CustomPaint(painter: _PersonPainter(sos: sos))),
            ]),
    );
  }
}

/// Points up (north) before it is rotated.
class _PointerPainter extends CustomPainter {
  final bool sos;
  const _PointerPainter({required this.sos});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 56);
    final tip = Path()
      ..moveTo(28, 0.5)
      ..lineTo(40, 12.5)
      ..lineTo(16, 12.5)
      ..close();
    canvas.drawPath(
      tip,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(tip, Paint()..color = sos ? AppTokens.sosRed : AppTokens.navy);
  }

  @override
  bool shouldRepaint(_PointerPainter old) => old.sos != sos;
}

/// A small waving person on a disc, drawn on a 56 by 56 grid. The disc is red only in an SOS.
class _PersonPainter extends CustomPainter {
  final bool sos;
  const _PersonPainter({required this.sos});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 56);
    Paint fill(Color color) => Paint()..color = color;
    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    const centre = Offset(28, 28);
    const shirt = AppTokens.navy;
    const skin = AppTokens.accentLight;
    const hair = AppTokens.coffee;

    canvas.drawCircle(centre.translate(0, 2), 21, Paint()
      ..color = AppTokens.shadow
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawCircle(centre, 21, fill(Colors.white));
    canvas.drawCircle(centre, 18.5, fill(sos ? AppTokens.sosRed : AppTokens.accent));

    // White edge around the whole figure first, so it reads on both disc colours.
    for (final edge in [true, false]) {
      final grow = edge ? 2.4 : 0.0;
      Color pick(Color color) => edge ? Colors.white : color;
      // Legs, then arms: one down, one waving.
      canvas.drawLine(const Offset(25.6, 38), const Offset(25.6, 42.5), stroke(pick(hair), 3.2 + grow));
      canvas.drawLine(const Offset(30.4, 38), const Offset(30.4, 42.5), stroke(pick(hair), 3.2 + grow));
      canvas.drawLine(const Offset(23.5, 32.5), const Offset(20.6, 36.5), stroke(pick(shirt), 3 + grow));
      canvas.drawLine(const Offset(32.5, 32.5), const Offset(37.6, 28.6), stroke(pick(shirt), 3 + grow));
      canvas.drawCircle(const Offset(38.6, 27.6), 1.8 + grow / 2, fill(pick(skin)));
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTRB(22.6, 29, 33.4, 39.5).inflate(grow / 2), const Radius.circular(4.5)),
        fill(pick(shirt)),
      );
      // Big round head, hair behind the face.
      canvas.drawCircle(const Offset(28, 21.5), 8.6 + grow / 2, fill(pick(hair)));
    }
    canvas.drawOval(const Rect.fromLTRB(21.4, 18.2, 34.6, 29.4), fill(skin));
    canvas.drawCircle(const Offset(25.3, 23.6), 1.05, fill(AppTokens.ink));
    canvas.drawCircle(const Offset(30.7, 23.6), 1.05, fill(AppTokens.ink));
    canvas.drawArc(const Rect.fromLTRB(26.2, 23.6, 29.8, 26.8), 0.3, math.pi - 0.6, false, stroke(AppTokens.ink, 0.9));
  }

  @override
  bool shouldRepaint(_PersonPainter old) => old.sos != sos;
}

/// Retry only on demand. Keep overlays and map gestures usable during a tile outage.
class StreetTiles extends StatefulWidget {
  const StreetTiles({super.key});
  @override
  State<StreetTiles> createState() => _StreetTilesState();
}

class _StreetTilesState extends State<StreetTiles> {
  int _attempt = 0;
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    final attempt = _attempt;
    return Stack(fit: StackFit.expand, children: [
      TileLayer(
        key: ValueKey(attempt),
        urlTemplate: AppConfig.osmTileUrl,
        userAgentPackageName: 'com.safecircle.app',
        errorTileCallback: (tile, error, trace) {
          if (_failed || !mounted || attempt != _attempt) return;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_failed && attempt == _attempt) setState(() => _failed = true);
          });
        },
      ),
      if (_failed)
        Align(
          alignment: Alignment.topCenter,
          child: SafeArea(
            child: TextButton.icon(
              style: TextButton.styleFrom(backgroundColor: AppTokens.surface, foregroundColor: AppTokens.navy),
              icon: const Icon(LucideIcons.refreshCw, size: 16),
              label: const Text('Map unavailable. Retry'),
              onPressed: () => setState(() { _failed = false; _attempt++; }),
            ),
          ),
        ),
    ]);
  }
}
