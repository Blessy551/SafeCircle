import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/widgets/pin_gate_dialog.dart';
import '../../services/sos/sos_sender.dart';
import '../settings/pin_setup_screen.dart';

/// Always available at home, including when no trip is visible.
Future<bool> confirmSafety(BuildContext context, WidgetRef ref) async {
  if (ref.read(authProvider).user?['hasSafePin'] != true) {
    if (!await PinSetupScreen.open(context) || !context.mounted) return false;
  }
  final api = ref.read(apiClientProvider);
  final result = await showPinGateDialog(
    context,
    title: 'Confirm you are safe',
    message: 'Enter your PIN to confirm you are safe.',
    confirmLabel: "I'm safe",
    backLabel: 'Back',
    failureText: 'Could not confirm. Check your connection and try again.',
    submit: (pin) async {
      await api.request('POST', '/me/sos/safe', timeout: const Duration(seconds: 10), body: {'pin': pin});
    },
  );
  return result != null;
}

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
  final emergency = trip['emergencySosId'] != null;
  final result = await showPinGateDialog(
    context,
    title: emergency ? 'Enter your PIN to end SOS' : 'Enter your PIN to end the trip',
    message: 'This tells your circle that it was you.',
    confirmLabel: emergency ? 'End SOS' : 'End trip',
    backLabel: emergency ? 'Keep SOS active' : 'Keep trip',
    failureText: 'Could not end the trip. Check your connection and try again.',
    submit: (pin) async {
      final loc = await location;
      await api.request('POST', '/trips/${trip['_id']}/arrive', timeout: const Duration(seconds: 10), body: {
        'pin': pin,
        if (loc != null) 'location': loc,
      });
    },
  );
  if (result == null) return false;

  // Clearing the trip stops GPS and the Android foreground service in TripRuntime.
  if (active.state?['_id'] == trip['_id']) {
    tracking.stopTracking();
    active.state = null;
  }
  return true;
}
