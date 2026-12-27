import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/outbox/outbox_service.dart';

class _Api extends ApiClient {
  final sent = <String>[];
  @override
  String? get accountId => 'me';
  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    sent.add(path);
    return {};
  }
}

OutboxEntry _sos(String id) => OutboxEntry(
    id: id, type: 'sos', payload: {'triggeredBy': 'button'}, createdAt: '2026-01-01T10:00:00.000Z');

void main() {
  late Directory dir;
  late Box<Map> box;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('outbox');
    Hive.init(dir.path);
    box = await Hive.openBox<Map>('audit');
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('a held SOS is not sent twice, and survives the app being closed', () async {
    final api = _Api();
    final outbox = OutboxService(api, box: box);
    await outbox.hold(_sos('a'), 'me', outbox.generation);
    await outbox.flush();
    expect(api.sent, isEmpty);

    // A new start of the app has no holds, so it sends what was saved.
    await OutboxService(api, box: box).flush();
    expect(api.sent, ['/me/sos']);
    expect(box.isEmpty, isTrue);
  });

  test('a released SOS goes out, a discarded one does not', () async {
    final api = _Api();
    final outbox = OutboxService(api, box: box);
    await outbox.hold(_sos('a'), 'me', outbox.generation);
    await outbox.discard('a');
    await outbox.hold(_sos('b'), 'me', outbox.generation);
    outbox.release('b');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(api.sent, ['/me/sos']);
    expect(box.isEmpty, isTrue);
  });

  test('a queued check-in answer says where, when and how long it waited', () {
    final body = queuedCheckinBody(
      OutboxEntry(
        id: 'c',
        type: 'checkin',
        payload: {'tripId': 't', 'answer': 'help', 'location': {'lat': 1.0, 'lng': 2.0}},
        createdAt: '2026-01-01T10:00:00.000Z',
      ),
      DateTime.utc(2026, 1, 1, 10, 0, 30),
    );
    expect(body['queuedForMs'], 30000);
    expect(body['pressedAt'], '2026-01-01T10:00:00.000Z');
    expect(body['location'], {'lat': 1.0, 'lng': 2.0});
  });
}
