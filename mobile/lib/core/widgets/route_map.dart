import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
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

class MapBadge extends StatelessWidget {
  final bool destination;
  final bool sos;
  const MapBadge({super.key, this.destination = false, this.sos = false});

  @override
  Widget build(BuildContext context) => Semantics(
    label: destination ? 'Destination' : 'Last known location',
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: destination ? AppTokens.navy : sos ? AppTokens.sosRed : AppTokens.accent,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: const [BoxShadow(color: AppTokens.shadow, blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Icon(destination ? LucideIcons.flag : LucideIcons.navigation,
          size: 16, color: destination || sos ? Colors.white : AppTokens.navy),
    ),
  );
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
