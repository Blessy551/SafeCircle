import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// One location fix that really gives up after [limit].
///
/// On the web, geolocator_web 4.1.4 hands `timeLimit` to the browser in the wrong unit
/// (microseconds where milliseconds are expected), so a 10 second limit becomes about
/// 2.8 hours, and it always asks for a brand-new fix (`maximumAge: 0`). Here the limit
/// is enforced in Dart, and on the web a fix the browser already has, up to [maxAge]
/// old, is accepted, which usually answers at once.
Future<Position> positionWithin(
  Duration limit, {
  LocationAccuracy accuracy = LocationAccuracy.medium,
  Duration maxAge = const Duration(minutes: 1),
}) {
  final settings = kIsWeb
      ? WebSettings(accuracy: accuracy, maximumAge: maxAge)
      : LocationSettings(accuracy: accuracy, timeLimit: limit);
  return Geolocator.getCurrentPosition(locationSettings: settings).timeout(limit);
}
