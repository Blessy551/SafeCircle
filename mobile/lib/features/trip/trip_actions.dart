import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/widgets/pin_gate_dialog.dart';
import '../../services/foreground/foreground_service.dart';
import '../../services/sos/sos_sender.dart';
import '../settings/pin_setup_screen.dart';

/// Asks for the PIN and ends the active trip as arrived safe. Returns false when the user backs
/// out; the trip then stays open. Wrong PINs and network errors are shown in the dialog.
///
/// The server answers the safe and the duress PIN alike, so this code cannot tell them apart and
/// the screen looks the same for both. Keep it that way.
Future<bool> markTripArrived(BuildContext context, WidgetRef ref) async {
  final trip = ref.read(activeTripProvider);
  if (trip == null) return false;

  // Someone who pressed SOS before ever setting a PIN has a trip to end but no PIN yet.
  final hasPin = (ref.read(authProvider).user?['hasSafePin'] as bool?) ?? false;
  if (!hasPin && !await PinSetupScreen.open(context)) return false;
  if (!context.mounted) return false;

  final api = ref.read(apiClientProvider);
  final tracking = ref.read(locationBatchServiceProvider);
  final active = ref.read(activeTripProvider.notifier);
  final location = quickLocation(ref);
  final result = await showPinGateDialog(
    context,
    title: 'Enter your PIN to end the trip',
    message: 'This tells your circle that it was you.',
    confirmLabel: 'End trip',
    backLabel: 'Keep trip',
    failureText: 'Could not end the trip. Check your connection and try again.',
    submit: (pin) async {
      final loc = await location;
      await api.request('POST', '/trips/${trip['_id']}/arrive', body: {
        'pin': pin,
        if (loc != null) 'location': loc,
      });
    },
  );
  if (result == null) return false;

  tracking.stopTracking();
  await ForegroundTripService.stop();
  active.state = null;
  return true;
}
