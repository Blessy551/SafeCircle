import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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

/// A digits-only PIN entry for use inside a [Form], hidden until the eye button shows it.
class PinField extends StatefulWidget {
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
  State<PinField> createState() => _PinFieldState();
}

class _PinFieldState extends State<PinField> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final submit = widget.onSubmitted;
    return TextFormField(
      controller: widget.controller,
      obscureText: !_shown,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      keyboardType: TextInputType.number,
      maxLength: 6,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        labelText: widget.label,
        counterText: '',
        suffixIcon: PinVisibilityButton(shown: _shown, onPressed: () => setState(() => _shown = !_shown)),
      ),
      textInputAction: submit == null ? TextInputAction.next : TextInputAction.done,
      onFieldSubmitted: submit == null ? null : (_) => submit(),
      validator: widget.validator,
    );
  }
}

/// The eye button that shows or hides what was typed in a PIN field.
class PinVisibilityButton extends StatelessWidget {
  final bool shown;
  final VoidCallback onPressed;

  const PinVisibilityButton({super.key, required this.shown, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: shown ? 'Hide PIN' : 'Show PIN',
      onPressed: onPressed,
      icon: Icon(shown ? LucideIcons.eyeOff : LucideIcons.eye, color: AppTokens.inkMuted),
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
