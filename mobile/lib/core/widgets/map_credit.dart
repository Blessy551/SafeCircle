import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/app_theme.dart';

/// The credit OpenStreetMap requires on every map. Add it as the last child of a `FlutterMap`,
/// and keep buttons at the bottom of the map [clearance] above the edge.
class MapCredit extends StatelessWidget {
  static const double clearance = 32;

  const MapCredit({super.key});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomRight,
      child: Semantics(
        link: true,
        child: Material(
          color: AppTokens.surface.withValues(alpha: 0.85),
          child: InkWell(
            onTap: () => launchUrl(Uri.parse('https://www.openstreetmap.org/copyright')),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text('\u00A9 OpenStreetMap contributors', style: TextStyle(fontSize: 12, color: AppTokens.ink)),
            ),
          ),
        ),
      ),
    );
  }
}
