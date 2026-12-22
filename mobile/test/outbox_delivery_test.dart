import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/sos/sos_recipients_cache.dart';
import 'package:safecircle/services/outbox/outbox_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends ApiClient {
  final sent = <String>[];
  Completer<void>? wait;
  ApiException? failure;

  Future<void> login(String id) => saveTokens(
      'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': id})))}.sig', 'refresh');

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    expect(timeout, isNotNull);
    sent.add('$accountId:$path:${(body?['points'] as List?)?.length ?? 0}');
    await wait?.future;
    if (failure != null) throw failure!;
    return {'phones': ['123']};
  }
}

void main() {
  late Box<Map> box;
  late _Api api;
  late OutboxService queue;
  late Directory dir;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('safecircle-queue');
    Hive.init(dir.path);
    box = await Hive.openBox<Map>('queue');
    api = _Api();
    await api.login('first');
    queue = OutboxService(api, box: box);
  });
  tearDown(() async {
    queue.dispose();
    await box.close();
    await dir.delete(recursive: true);
  });

  Future<void> add(String id, String type, Map<String, dynamic> data) =>
      box.put(id, {...OutboxEntry(id: id, type: type, payload: data, createdAt: id).toMap(),
        'accountId': api.accountId});

  test('SMS fallback cannot use the previous account phone list', () async {
    final cache = SosRecipientsCache(api);
    await cache.refresh();
    expect(cache.phones, ['123']);
    await api.login('second');
    expect(cache.phones, isEmpty);
    expect(cache.isStale, isTrue);
  });

  test('legacy queue entries stay with the original stored session', () async {
    await box.put('old', OutboxEntry(id: 'old', type: 'sos', payload: {'triggeredBy': 'button'}, createdAt: '0').toMap());
    await queue.bindLegacyEntries();
    await api.login('second');
    await queue.bindLegacyEntries();
    await queue.flush();
    expect(api.sent, isEmpty);
    expect(box.get('old')!['accountId'], 'first');
  });

  test('a new login cannot send or erase the previous account SOS', () async {
    await add('s', 'sos', {'triggeredBy': 'button'});
    await api.login('second');
    expect(queue.hasPendingSos, isFalse);
    await queue.flush();
    await queue.clear();
    expect(api.sent, isEmpty);
    await api.login('first');
    await queue.flush();
    expect(api.sent, ['first:/me/sos:0']);
    expect(box.isEmpty, isTrue);
  });

  test('a failing request cannot recreate a cleared SOS', () async {
    await add('s', 'sos', {'triggeredBy': 'button'});
    api.wait = Completer<void>();
    api.failure = ApiException(408, 'TIMEOUT', 'Timeout');
    final pending = queue.flush();
    await queue.clear();
    api.wait!.complete();
    await pending;
    expect(box.isEmpty, isTrue);
  });

  test('weak network retains unconfirmed fixes and batches only the same trip on retry', () async {
    final receipts = <String>[];
    final sub = queue.locationDelivered.listen(receipts.add);
    addTearDown(sub.cancel);
    for (final id in ['1','2','3']) {
      await add(id, 'locations', {'tripId': id == '3' ? 'b' : 'a', 'points': [id]});
    }
    api.failure = ApiException(408, 'TIMEOUT', 'Timeout');
    await queue.flush();
    expect(queue.pendingCount, 3);
    expect(receipts, isEmpty);
    api.failure = null;
    await queue.flush();
    await Future<void>.delayed(Duration.zero);
    expect(api.sent, ['first:/trips/a/locations:2', 'first:/trips/a/locations:2', 'first:/trips/b/locations:1']);
    expect(receipts, ['a', 'b']);
    expect(queue.pendingCount, 0);
  });

  test('help takes priority and GPS batches respect the server limit', () async {
    await add('1', 'locations', {'tripId': 't', 'points': List.filled(201, 0)});
    await add('2', 'checkin', {'tripId': 't', 'answer': 'help'});
    expect(queue.hasPendingSos, isTrue);
    await queue.flush();
    expect(await queue.waitForHelp('2'), isTrue);
    expect(await queue.waitForHelp('never-sent'), isFalse);
    expect(api.sent, ['first:/trips/t/checkin:0', 'first:/trips/t/locations:200', 'first:/trips/t/locations:1']);
  });

  test('an unresponsive SOS does not starve the next independent help request', () async {
    await add('1', 'sos', {'triggeredBy': 'button'});
    await add('2', 'checkin', {'tripId': 't', 'answer': 'help'});
    api.failure = ApiException(408, 'TIMEOUT', 'Timeout');
    await queue.flush();
    expect(api.sent, ['first:/me/sos:0', 'first:/trips/t/checkin:0']);
    expect(queue.pendingCount, 2);
  });

  test('a refused "not yet" is reported, not dropped in silence', () async {
    final refused = <String>[];
    queue.extensionRefused.listen(refused.add);
    await add('1', 'checkin', {'tripId': 't', 'answer': 'not_yet'});
    api.failure = ApiException(409, 'MAX_EXTENSIONS_REACHED', 'Twice already');
    await queue.flush();
    await pumpEventQueue();
    expect(refused, ['t']);
    expect(queue.pendingCount, 0);
  });

  test('ended trip locations retire while an emergency stays queued', () async {
    await add('1', 'locations', {'tripId': 't', 'points': [1]});
    await add('2', 'sos', {'triggeredBy': 'button'});
    api.failure = ApiException(409, 'TRIP_ENDED', 'Ended');
    await queue.flush();
    expect(box.keys, ['2']);
    expect(box.get('2')!['attempts'], 1);
  });
}
