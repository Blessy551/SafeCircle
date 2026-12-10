import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/services/outbox/outbox_service.dart';

void main() {
  test('a queued SOS says when it was pressed, however often it is retried', () {
    final entry = OutboxEntry(
      id: 's1',
      type: 'sos',
      payload: {'tripId': 't1', 'triggeredBy': 'button', 'location': {'lat': 12.9, 'lng': 77.5}},
      createdAt: '2026-12-10T10:00:00.000Z',
      attempts: 7,
    );
    expect(queuedSosBody(OutboxEntry.fromMap(entry.toMap())), {
      'sosId': 's1',
      'triggeredBy': 'button',
      'pressedAt': '2026-12-10T10:00:00.000Z',
      'location': {'lat': 12.9, 'lng': 77.5},
    });
  });
}
