import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Distance _distance = Distance();

double metersBetween(LatLng a, LatLng b) => _distance.as(LengthUnit.Meter, a, b);

/// Copies [places] with distances measured from [origin], nearest first, so the list
/// stays correct as the person moves without asking the server again.
List<Map<String, dynamic>> withDistancesFrom(LatLng origin, List<Map<String, dynamic>> places) {
  final out = [
    for (final p in places)
      {
        ...p,
        'distanceMeters': metersBetween(
          origin,
          LatLng((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()),
        ).round(),
      },
  ];
  out.sort((a, b) => (a['distanceMeters'] as int).compareTo(b['distanceMeters'] as int));
  return out;
}

/// Tells moving from staying put. The person counts as still once every fix for
/// [stillFor] stayed within [stillRadiusMeters] of where they stopped.
class MotionTracker {
  MotionTracker({
    this.stillRadiusMeters = 100,
    this.stillFor = const Duration(minutes: 2),
  });

  final double stillRadiusMeters;
  final Duration stillFor;

  LatLng? _anchor;
  DateTime? _anchorSince;
  bool _still = false;

  bool get isStill => _still;

  /// Feeds a fix. Call it again with the last fix on a timer, because a still phone
  /// sends few or no new fixes. Returns true only on the update that turns still.
  bool update(LatLng position, DateTime now) {
    final anchor = _anchor;
    if (anchor == null || metersBetween(anchor, position) > stillRadiusMeters) {
      _anchor = position;
      _anchorSince = now;
      _still = false;
      return false;
    }
    if (!_still && now.difference(_anchorSince!) >= stillFor) {
      _still = true;
      return true;
    }
    return false;
  }
}

class CachedNearby {
  const CachedNearby({required this.origin, required this.savedAt, required this.places});

  final LatLng origin;
  final DateTime savedAt;
  final List<Map<String, dynamic>> places;
}

/// Nearby places by type. Every answer is kept for this session; an answer is saved on
/// the device only when the person has stayed in one place, so a walk does not fill
/// storage with lists for spots they only passed.
class NearbyPlacesCache {
  NearbyPlacesCache({
    this.reuseWithinMeters = 200,
    this.maxAge = const Duration(hours: 24),
    Future<SharedPreferences> Function()? prefs,
  }) : _prefs = prefs ?? SharedPreferences.getInstance;

  final double reuseWithinMeters;
  final Duration maxAge;
  final Future<SharedPreferences> Function() _prefs;
  final Map<String, CachedNearby> _session = {};

  static String _key(String type) => 'nearby_places_$type';

  void remember(String type, CachedNearby entry) => _session[type] = entry;

  /// The kept answer for [type], if it was fetched close to [position] and recently.
  Future<CachedNearby?> lookup(String type, LatLng position, DateTime now) async {
    final candidates = [_session[type], await _readSaved(type)];
    for (final c in candidates) {
      if (c != null &&
          now.difference(c.savedAt) <= maxAge &&
          metersBetween(c.origin, position) <= reuseWithinMeters) {
        return c;
      }
    }
    return null;
  }

  Future<void> save(String type, CachedNearby entry) async {
    _session[type] = entry;
    try {
      final prefs = await _prefs();
      await prefs.setString(
        _key(type),
        jsonEncode({
          'lat': entry.origin.latitude,
          'lng': entry.origin.longitude,
          'savedAt': entry.savedAt.toIso8601String(),
          'places': entry.places,
        }),
      );
    } catch (e) {
      debugPrint('Could not save nearby places on the device: $e');
    }
  }

  Future<CachedNearby?> _readSaved(String type) async {
    try {
      final raw = (await _prefs()).getString(_key(type));
      if (raw == null) return null;
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return CachedNearby(
        origin: LatLng((json['lat'] as num).toDouble(), (json['lng'] as num).toDouble()),
        savedAt: DateTime.parse(json['savedAt'] as String),
        places: List<Map<String, dynamic>>.from(json['places'] as List),
      );
    } catch (e) {
      debugPrint('Saved nearby places unreadable, ignoring them: $e');
      return null;
    }
  }
}

/// One cache for the whole app run, so reopening the Places screen is instant.
final nearbyPlacesCacheProvider = Provider<NearbyPlacesCache>((ref) => NearbyPlacesCache());
