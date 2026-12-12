import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../services/api/api_client.dart';

/// Edits the name and phone number. Email is the sign-in and stays as it is.
/// Returns true once the change is saved.
Future<bool> showEditProfileDialog(BuildContext context) async {
  final saved = await showDialog<bool>(context: context, builder: (_) => const _EditProfileDialog());
  return saved ?? false;
}

/// Same limits as the server: a name of 1 to 100 characters, a phone of 6 to 20.
String? validateProfileName(String? v) {
  final t = (v ?? '').trim();
  if (t.isEmpty) return 'Enter your name.';
  if (t.length > 100) return 'Keep it under 100 characters.';
  return null;
}

String? validateProfilePhone(String? v) {
  final t = (v ?? '').trim();
  if (t.length < 6 || t.length > 20 || !RegExp(r'^\+?[0-9 ()-]+$').hasMatch(t)) {
    return 'Enter a phone number, like +91 98765 43210.';
  }
  return null;
}

class _EditProfileDialog extends ConsumerStatefulWidget {
  const _EditProfileDialog();

  @override
  ConsumerState<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends ConsumerState<_EditProfileDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authProvider).user;
    _name = TextEditingController(text: (user?['name'] as String?) ?? '');
    _phone = TextEditingController(text: (user?['phone'] as String?) ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).updateMe({'name': _name.text.trim(), 'phone': _phone.text.trim()});
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('Profile save failed: $e');
      if (mounted) setState(() => _error = 'Could not save. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit profile'),
      content: Form(
        key: _form,
        child: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Full name'),
                textInputAction: TextInputAction.next,
                textCapitalization: TextCapitalization.words,
                validator: validateProfileName,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                decoration: const InputDecoration(labelText: 'Phone number'),
                keyboardType: TextInputType.phone,
                validator: validateProfilePhone,
                onFieldSubmitted: (_) => _save(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700))),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save')),
      ],
    );
  }
}
