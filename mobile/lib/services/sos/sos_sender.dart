import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/providers/app_providers.dart';
import '../api/api_client.dart';
import '../outbox/outbox_service.dart';
import '../location/position_within.dart';

enum SosOutcome { delivered, queued, noContacts, failed }

class SosResult {
  final SosOutcome outcome;

  /// Names of the people the server alerted, for the "who was told" list.
  final List<String> alerted;
  final Map<String, dynamic>? location;

  const SosResult(this.outcome, {this.alerted = const [], this.location});
}

/// Best location we can get without making the SOS wait: the live trip fix if recent,
/// otherwise one quick, medium-accuracy reading capped at 3 seconds.
Future<Map<String, dynamic>?> quickLocation(WidgetRef ref) async {
  final pos = ref.read(locationBatchServiceProvider).state.position;
  if (pos != null && DateTime.now().difference(pos.timestamp).inMinutes < 2) {
    return {'lat': pos.latitude, 'lng': pos.longitude};
  }
  try {
    final p = await positionWithin(const Duration(seconds: 3), maxAge: const Duration(seconds: 30));
    return {'lat': p.latitude, 'lng': p.longitude};
  } catch (_) {
    return null;
  }
}

Future<SosResult> checkinHelpResult(WidgetRef ref, String id) async {
  final outbox = ref.read(outboxServiceProvider);
  final location = quickLocation(ref);
  final delivered = await outbox.waitForHelp(id);
  return SosResult(delivered ? SosOutcome.delivered : SosOutcome.queued, location: await location);
}

/// Sends an SOS right away, with or without a trip running.
///
/// The server call is tried first so the user gets a real answer. If it fails, the same
/// sosId goes into the offline outbox, which retries every few seconds; the server
/// dedupes by sosId, so the circle is alerted exactly once.
Future<SosResult> sendSos(WidgetRef ref, {required String triggeredBy}) async {
  final api = ref.read(apiClientProvider);
  final session = api.session;
  final outbox = ref.read(outboxServiceProvider);
  final owner = api.accountId;
  final generation = outbox.generation;
  final sosId = const Uuid().v4();
  final pressedAt = DateTime.now().toUtc().toIso8601String();
  final tripId = ref.read(activeTripProvider)?['_id'] as String?;

  OutboxEntry entry(Map<String, dynamic>? loc) => OutboxEntry(
        id: sosId,
        type: 'sos',
        payload: {
          'tripId': tripId,
          'triggeredBy': triggeredBy,
          if (loc != null) 'location': loc,
        },
        createdAt: pressedAt,
      );
  // Saved before anything slow, so closing the app now cannot lose the SOS.
  var saved = false;
  Future<void> save(Map<String, dynamic>? loc) async {
    try {
      await outbox.hold(entry(loc), owner, generation);
      saved = true;
    } catch (error) {
      debugPrint('Could not save SOS: ${error.runtimeType}');
    }
  }

  await save(null);
  final loc = await quickLocation(ref);
  if (loc != null) await save(loc);
  final body = {
    'sosId': sosId,
    'triggeredBy': triggeredBy,
    'pressedAt': pressedAt,
    if (loc != null) 'location': loc,
  };

  try {
    if (api.session != session) throw StateError('Session changed');
    final res = await api
        .request('POST', tripId != null ? '/trips/$tripId/sos' : '/me/sos', body: body)
        .timeout(const Duration(seconds: 8));
    await outbox.discard(sosId);
    final serverTrip = res['trip'] as Map<String, dynamic>?;
    // No trip was running, or the one here had already ended on the server.
    final openedTrip = serverTrip != null && serverTrip['_id'] != tripId;
    if (openedTrip) {
      // The server opened an emergency trip; follow it so GPS tracking starts now.
      ref.read(activeTripProvider.notifier).state = {
        ...serverTrip,
        'shareLinks': <Map<String, dynamic>>[],
        'contacts': <Map<String, dynamic>>[],
      };
    }
    final id = serverTrip?['_id'] as String? ?? tripId;
    final links = await _shareLinks(api, id);
    final active = ref.read(activeTripProvider);
    if (openedTrip && links.isNotEmpty && active != null && active['_id'] == id) {
      ref.read(activeTripProvider.notifier).state = {...active, 'shareLinks': links};
    }
    final alerted = links.map((l) => '${l['contactName']} (${l['role']})').toList();
    return SosResult(SosOutcome.delivered, alerted: alerted, location: loc);
  } on ApiException catch (e) {
    if (e.code == 'NO_CONTACTS') {
      await outbox.discard(sosId);
      return SosResult(SosOutcome.noContacts, location: loc);
    }
  } catch (_) {
    // Offline or slow network: fall through to the outbox.
  }

  // The queue takes over. If saving failed earlier, this is one more try.
  if (!saved) await save(loc);
  if (!saved) return SosResult(SosOutcome.failed, location: loc);
  outbox.release(sosId);
  return SosResult(SosOutcome.queued, location: loc);
}

/// The trip's live share links, or an empty list if they cannot be fetched in time.
Future<List<Map<String, dynamic>>> _shareLinks(ApiClient api, String? tripId) async {
  if (tripId == null) return [];
  try {
    final res = await api.request('GET', '/trips/$tripId/share-links').timeout(const Duration(seconds: 4));
    return List<Map<String, dynamic>>.from((res['shareLinks'] as List?) ?? []);
  } catch (_) {
    return [];
  }
}
