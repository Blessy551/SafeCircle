import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/api/api_client.dart';
import '../theme/app_theme.dart';

final _pinPattern = RegExp(r'^\d{4,6}$');

String? validatePin(String? v) => v != null && _pinPattern.hasMatch(v) ? null : 'Use 4 to 6 digits.';

/// Why saving a PIN failed, in words. Server messages are already written for people.
String pinSaveError(Object e) => switch (e) {
      ApiException(code: 'CURRENT_PIN_REQUIRED') => 'Incorrect PIN. Enter your current safe PIN.',
      ApiException(:final message) => message,
      _ => 'Could not save your PIN. Check your connection and try again.',
    };

/// A hidden, digits-only PIN entry for use inside a [Form].
class PinField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final bool enabled;
  final bool autofocus;
  final String? Function(String?) validator;
  final VoidCallback? onSubmitted;

  const PinField({
    super.key,
    required this.controller,
    required this.label,
    this.enabled = true,
    this.autofocus = false,
    this.validator = validatePin,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      obscureText: true,
      enabled: enabled,
      autofocus: autofocus,
      keyboardType: TextInputType.number,
      maxLength: 6,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(labelText: label, counterText: ''),
      textInputAction: onSubmitted == null ? TextInputAction.next : TextInputAction.done,
      onFieldSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
      validator: validator,
    );
  }
}

class PinErrorNotice extends StatelessWidget {
  final String text;

  const PinErrorNotice(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: AppTheme.cardDecoration(color: AppTokens.accentSoft),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink)),
      ),
    );
  }
}
