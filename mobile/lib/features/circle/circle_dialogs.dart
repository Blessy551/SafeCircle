import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../services/web/web_bridge.dart';

const appUrl = 'https://safecircle-app.duckdns.org';

String joinInviteText(String circleName, String code) =>
    'Join my SafeCircle circle $circleName with code $code at $appUrl';

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

Future<void> copyCode(BuildContext context, String code) async {
  await Clipboard.setData(ClipboardData(text: code));
  if (context.mounted) _toast(context, 'Code $code copied.');
}

/// The phone's share sheet where there is one; otherwise the invite is copied.
Future<void> shareCode(BuildContext context, String circleName, String code) async {
  final text = joinInviteText(circleName, code);
  if (await WebBridge.shareText(text)) return;
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) _toast(context, 'Invite copied. Paste it in a message.');
}

/// Asks for a name and creates the circle. Returns the new circle, or null if cancelled.
Future<Map<String, dynamic>?> showNewCircleDialog(BuildContext context, WidgetRef ref) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _TextActionDialog(
      title: 'New circle',
      label: 'Circle name',
      hint: 'Family, Flatmates, Night shift',
      maxLength: 60,
      confirmLabel: 'Create',
      validate: (v) => v.isEmpty ? 'Give the circle a name.' : null,
      action: (name) async {
        final res = await ref.read(apiClientProvider).request('POST', '/circles', body: {'name': name});
        refreshCircles(ref);
        return res['circle'] as Map<String, dynamic>;
      },
    ),
  );
}

/// Asks for a new name and renames the circle (owners only). Returns the circle, or null if cancelled.
Future<Map<String, dynamic>?> showRenameCircleDialog(
  BuildContext context,
  WidgetRef ref, {
  required String circleId,
  required String currentName,
}) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _TextActionDialog(
      title: 'Rename circle',
      label: 'Circle name',
      initialValue: currentName,
      maxLength: 60,
      confirmLabel: 'Save',
      validate: (v) => v.isEmpty ? 'Give the circle a name.' : null,
      action: (name) async {
        final res = await ref.read(apiClientProvider).request('PATCH', '/circles/$circleId', body: {'name': name});
        refreshCircles(ref);
        return res['circle'] as Map<String, dynamic>;
      },
    ),
  );
}

/// Joins a circle by its code. [join] throws with the server's message, which the dialog shows.
Future<Map<String, dynamic>?> showJoinCodeDialog(
  BuildContext context, {
  required Future<Map<String, dynamic>> Function(String code) join,
}) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => JoinCodeDialog(join: join),
  );
}

/// The usual join: calls the server and refreshes everything that depends on circles.
Future<void> joinWithCode(BuildContext context, WidgetRef ref) async {
  final joined = await showJoinCodeDialog(
    context,
    join: (code) async {
      final res = await ref.read(apiClientProvider).request('POST', '/circles/join', body: {'code': code});
      return res['circle'] as Map<String, dynamic>;
    },
  );
  if (joined == null) return;
  refreshCircles(ref);
  if (context.mounted) _toast(context, 'You joined ${joined['name']}.');
}

class JoinCodeDialog extends StatelessWidget {
  final Future<Map<String, dynamic>> Function(String code) join;

  const JoinCodeDialog({super.key, required this.join});

  @override
  Widget build(BuildContext context) {
    return _TextActionDialog(
      title: 'Join with code',
      label: 'Circle code',
      hint: 'ABC123',
      maxLength: 6,
      upperCase: true,
      confirmLabel: 'Join',
      validate: (v) => RegExp(r'^[A-Z0-9]{6}$').hasMatch(v) ? null : 'The code has 6 letters and numbers.',
      action: join,
    );
  }
}

/// One text field and a confirm button that runs [action]. Errors from [action] stay in the
/// dialog, so the person can fix the text and try again.
class _TextActionDialog extends StatefulWidget {
  final String title;
  final String label;
  final String? hint;
  final int maxLength;
  final bool upperCase;
  final String? initialValue;
  final String confirmLabel;
  final String? Function(String value) validate;
  final Future<Map<String, dynamic>> Function(String value) action;

  const _TextActionDialog({
    required this.title,
    required this.label,
    required this.maxLength,
    required this.confirmLabel,
    required this.validate,
    required this.action,
    this.hint,
    this.upperCase = false,
    this.initialValue,
  });

  @override
  State<_TextActionDialog> createState() => _TextActionDialogState();
}

class _TextActionDialogState extends State<_TextActionDialog> {
  late final _ctrl = TextEditingController(text: widget.initialValue);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final value = widget.upperCase ? _ctrl.text.trim().toUpperCase() : _ctrl.text.trim();
    final invalid = widget.validate(value);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.action(value);
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLength: widget.maxLength,
        textCapitalization: widget.upperCase ? TextCapitalization.characters : TextCapitalization.sentences,
        inputFormatters: widget.upperCase ? [_UpperCase()] : null,
        onSubmitted: (_) => _busy ? null : _submit(),
        decoration: InputDecoration(labelText: widget.label, hintText: widget.hint, errorText: _error, errorMaxLines: 3),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _UpperCase extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}
