import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/services/trip_socket/trip_socket.dart';

void main() {
  test('an answer says what the person said, not always "on the way"', () {
    String text(String? kind) => TripAck.fromMap({'contactId': '1', 'contactName': 'Mom', 'kind': kind}).text;
    expect(text('on_my_way'), 'Mom is on the way.');
    expect(text('checking'), 'Mom is checking on you.');
    expect(text('reached'), 'Mom has reached you.');
    // Servers from before the other answers sent no kind.
    expect(text(null), 'Mom is on the way.');
  });
}
