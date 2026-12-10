import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/app_config.dart';

/// How the user is travelling. The router only knows walking and driving, so two-wheelers and
/// buses use the car route. [timeFactor] allows for traffic and stops.
enum TravelMode {
  walk('walk', 'Walk', 'on foot', LucideIcons.footprints, profile: 'foot', timeFactor: TravelTimeFactors.walk),
  twoWheeler('two_wheeler', 'Two-wheeler', 'by two-wheeler', LucideIcons.bike,
      profile: 'car', timeFactor: TravelTimeFactors.twoWheeler),
  car('car', 'Car/Cab', 'by car', LucideIcons.car, profile: 'car', timeFactor: TravelTimeFactors.car),
  bus('bus', 'Bus', 'by bus', LucideIcons.bus, profile: 'car', timeFactor: TravelTimeFactors.bus);

  /// The value the server stores.
  final String id;
  final String label;
  final String phrase;
  final IconData icon;
  final String profile;
  final double timeFactor;

  const TravelMode(this.id, this.label, this.phrase, this.icon,
      {required this.profile, required this.timeFactor});

  /// Travel time, given the router's time for [profile].
  int minutesFor(int routeMinutes) => (routeMinutes * timeFactor).round();
}

/// The mode for someone who never picked one: walk under 2 km, otherwise car.
TravelMode defaultTravelMode(int walkingMeters) => walkingMeters < 2000 ? TravelMode.walk : TravelMode.car;

/// For example "12.5 km · approx. 35 min by two-wheeler". Only a walking time does not depend on traffic.
String estimateText(TravelMode mode, {required int meters, required int routeMinutes}) {
  final distance = meters >= 1000 ? '${(meters / 1000).toStringAsFixed(1)} km' : '$meters m';
  final minutes = mode.minutesFor(routeMinutes);
  final (h, m) = (minutes ~/ 60, minutes % 60);
  final time = [if (h > 0) '$h h', if (m > 0 || h == 0) '$m min'].join(' ');
  return '$distance · ${mode == TravelMode.walk ? 'about' : 'approx.'} $time ${mode.phrase}';
}

/// Expected arrival for a trip of [minutes]: 10 minutes to spare, rounded up to 5 minutes.
DateTime defaultArrival(DateTime now, int minutes) {
  const step = 5 * 60 * 1000;
  final at = now.add(Duration(minutes: minutes + 10)).millisecondsSinceEpoch;
  return DateTime.fromMillisecondsSinceEpoch((at / step).ceil() * step);
}

/// The last mode each user picked, kept on this device.
class TravelModeStore {
  static String _key(String userId) => 'travelMode.$userId';

  static Future<TravelMode?> load(String userId) async {
    try {
      final id = (await SharedPreferences.getInstance()).getString(_key(userId));
      return TravelMode.values.where((m) => m.id == id).firstOrNull;
    } catch (e) {
      debugPrint('Could not read the last travel mode: $e');
      return null;
    }
  }

  static Future<void> save(String userId, TravelMode mode) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key(userId), mode.id);
    } catch (e) {
      debugPrint('Could not save the travel mode: $e');
    }
  }
}
