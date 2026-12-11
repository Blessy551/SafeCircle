import 'sos_sender.dart';

/// The SMS the phone offers when an SOS could not reach the server. Returns the `sms:` link to
/// open, or null when no SMS app may open:
/// - the SOS reached the server, or nobody could be alerted anyway;
/// - [silent]: a PIN was entered to cancel. That may be the duress PIN under someone's eyes, so
///   nothing may show on screen. The outbox still delivers the SOS once there is signal;
/// - no phone numbers are cached.
/// Opening the SMS app is all the app does: the user taps send. No SEND_SMS permission.
Uri? smsFallbackUri({
  required SosOutcome outcome,
  required bool silent,
  required List<String> phones,
  required String name,
  Map<String, dynamic>? location,
}) {
  if (outcome != SosOutcome.queued || silent) return null;
  final to = phones.map((p) => p.trim()).where((p) => p.isNotEmpty).toSet().toList();
  if (to.isEmpty) return null;
  return Uri.parse('sms:${to.join(',')}?body=${Uri.encodeComponent(smsFallbackText(name, location))}');
}

String smsFallbackText(String name, Map<String, dynamic>? location) {
  final who = name.trim().isEmpty ? 'SOS from a SafeCircle user.' : 'SOS from ${name.trim()}.';
  final lat = location?['lat'];
  final lng = location?['lng'];
  final where = lat is num && lng is num
      ? ' My location: https://www.google.com/maps/search/?api=1&query=$lat,$lng.'
      : '';
  return '$who$where Sent from SafeCircle.';
}
