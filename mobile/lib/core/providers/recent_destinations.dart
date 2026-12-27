import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app_providers.dart';

/// The last two places the traveller went to, newest first, from their own trip history.
List<Map<String, dynamic>> recentDestinations(List<dynamic> trips) {
  final sorted = [for (final t in trips) if (t is Map) t]
    ..sort((a, b) => '${b['createdAt']}'.compareTo('${a['createdAt']}'));
  final seen = <String>{};
  final places = <Map<String, dynamic>>[];
  for (final trip in sorted) {
    // An SOS without a trip has no real destination, and demo trips are made up.
    if (trip['emergencySosId'] != null || trip['isDemo'] == true) continue;
    final dest = trip['destination'];
    if (dest is! Map || dest['lat'] is! num || dest['lng'] is! num) continue;
    final label = '${dest['label'] ?? ''}'.trim();
    if (label.isEmpty || !seen.add(label.toLowerCase())) continue;
    places.add({'label': label, 'lat': dest['lat'], 'lng': dest['lng']});
    if (places.length == 2) break;
  }
  return places;
}

/// Empty when the history cannot be read: the shortcuts are a convenience, search still works.
final recentDestinationsProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  // Another account must not see these.
  ref.watch(authProvider.select((a) => a.user?['id']));
  try {
    final res = await ref.watch(apiClientProvider).request('GET', '/trips');
    return recentDestinations((res['trips'] as List?) ?? const []);
  } catch (error) {
    debugPrint('Could not load recent destinations: ${error.runtimeType}');
    return const [];
  }
});
