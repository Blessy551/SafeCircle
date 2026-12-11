import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/providers/family_providers.dart';
import 'package:safecircle/core/time/ist.dart';

void main() {
  final at = DateTime.utc(2026, 12, 11, 16, 12);

  test('formats IST whatever the device zone is', () {
    expect(formatIstTime(at), '9:42 PM IST');
    expect(formatIstDateTime(at), '9:42 PM IST, 11 Dec');
    expect(formatIstTime(DateTime.utc(2026, 12, 11, 18, 30)), '12:00 AM IST');
    expect(formatIstTime(DateTime.utc(2026, 12, 11, 6, 30)), '12:00 PM IST');
  });

  test('adds the date only when it is not today in IST', () {
    expect(formatIst(at, now: at), '9:42 PM IST');
    expect(formatIst(at, now: DateTime.utc(2026, 12, 12, 3)), '9:42 PM IST, 11 Dec');
  });

  test('ago text switches to days after 24 hours', () {
    final iso = DateTime.now().toUtc().subtract(const Duration(hours: 50)).toIso8601String();
    expect(agoText(iso), '2 d ago');
  });
}
