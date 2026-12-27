import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/providers/recent_destinations.dart';

Map<String, dynamic> _trip(String label, String at, {bool emergency = false, bool demo = false}) => {
      'createdAt': at,
      'isDemo': demo,
      if (emergency) 'emergencySosId': 'e',
      'destination': {'lat': 1.0, 'lng': 2.0, 'label': label},
    };

void main() {
  test('the two newest real places, each once', () {
    final places = recentDestinations([
      _trip('Home', '2026-01-01'),
      _trip('Library', '2026-01-04'),
      _trip('library', '2026-01-03'),
      _trip('SOS', '2026-01-06', emergency: true),
      _trip('Demo', '2026-01-05', demo: true),
      _trip('Station', '2026-01-02'),
    ]);
    expect([for (final p in places) p['label']], ['Library', 'Station']);
  });

  test('odd history gives nothing rather than breaking Home', () {
    expect(recentDestinations(['x', {'destination': null}, {}]), isEmpty);
  });
}
