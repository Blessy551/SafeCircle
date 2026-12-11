import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/services/trip_socket/trip_socket.dart';

void main() {
  test('socket connects to the origin, never to the /api path', () {
    expect(socketOrigin('https://safecircle-app.duckdns.org/api'), 'https://safecircle-app.duckdns.org');
    expect(socketOrigin('http://localhost:4000'), 'http://localhost:4000');
    expect(socketOrigin('http://10.0.2.2:4000'), 'http://10.0.2.2:4000');
  });
}
