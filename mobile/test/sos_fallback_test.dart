import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/services/sos/sms_fallback.dart';
import 'package:safecircle/services/sos/sos_sender.dart';

void main() {
  const loc = {'lat': 17.385, 'lng': 78.4867};
  const phones = ['+919800000001', '+919800000002'];

  Uri? decide({
    SosOutcome outcome = SosOutcome.queued,
    bool silent = false,
    List<String> phones = phones,
    Map<String, dynamic>? location = loc,
  }) =>
      smsFallbackUri(outcome: outcome, silent: silent, phones: phones, name: 'Ananya', location: location);

  test('online: the server has the SOS, so no SMS app opens', () {
    expect(decide(outcome: SosOutcome.delivered), isNull);
  });

  test('offline: opens the SMS app to every cached number with the Maps link', () {
    final uri = decide()!;
    expect(uri.scheme, 'sms');
    expect(uri.path, '+919800000001,+919800000002');
    expect(
      Uri.decodeComponent(uri.query.substring('body='.length)),
      'SOS from Ananya. My location: https://www.google.com/maps/search/?api=1&query=17.385,78.4867. '
      'Sent from SafeCircle.',
    );
  });

  test('offline without a location leaves the link out', () {
    final body = Uri.decodeComponent(decide(location: null)!.query.substring('body='.length));
    expect(body, 'SOS from Ananya. Sent from SafeCircle.');
  });

  test('duress (a PIN was entered to cancel): never opens the SMS app', () {
    expect(decide(silent: true), isNull);
  });

  test('no recipients cached: nothing to open', () {
    expect(decide(phones: const []), isNull);
    expect(decide(phones: const ['  ']), isNull);
  });

  test('nobody in any circle: no SMS either', () {
    expect(decide(outcome: SosOutcome.noContacts), isNull);
  });

  test('the same number twice is sent once', () {
    expect(decide(phones: const ['+911', '+911'])!.path, '+911');
  });
}
