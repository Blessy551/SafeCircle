import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../services/foreground/foreground_service.dart';

/// Ends the active trip as arrived safe and stops tracking. Throws if the
/// server call fails so the caller can show the error; the trip stays open.
Future<void> markTripArrived(WidgetRef ref) async {
  final trip = ref.read(activeTripProvider);
  if (trip == null) return;
  await ref.read(apiClientProvider).request('POST', '/trips/${trip['_id']}/arrive');
  ref.read(locationBatchServiceProvider).stopTracking();
  await ForegroundTripService.stop();
  ref.read(activeTripProvider.notifier).state = null;
}
