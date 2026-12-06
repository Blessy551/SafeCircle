import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';

final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
final _phonePattern = RegExp(r'^\+?[0-9 ()-]{6,20}$');

/// Field rules, matching the server's contact schema.
String? validateContactName(String? v) {
  final t = v?.trim() ?? '';
  if (t.isEmpty) return 'Enter a name.';
  if (t.length > 100) return 'Keep the name under 100 characters.';
  return null;
}

String? validateRelationship(String? v) {
  final t = v?.trim() ?? '';
  if (t.isEmpty) return 'Say how you know them, like Mother or Roommate.';
  if (t.length > 60) return 'Keep this under 60 characters.';
  return null;
}

String? validateEmail(String? v) {
  final t = v?.trim() ?? '';
  if (t.isEmpty) return 'Enter an email so they get alerts.';
  if (!_emailPattern.hasMatch(t)) return 'This email does not look right. Check for typos.';
  return null;
}

String? validatePhone(String? v) {
  final t = v?.trim() ?? '';
  if (t.isEmpty) return 'Enter a phone number for SMS alerts.';
  if (!_phonePattern.hasMatch(t)) return 'Use digits only, with an optional + and country code.';
  return null;
}

/// Inline add or edit form for one circle contact.
class ContactForm extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final Future<void> Function(Map<String, dynamic> body) onSubmit;
  final VoidCallback? onCancel;

  const ContactForm({super.key, required this.onSubmit, this.existing, this.onCancel});

  @override
  State<ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends State<ContactForm> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?['name'] as String? ?? '');
  late final _relationship = TextEditingController(text: widget.existing?['relationship'] as String? ?? '');
  late final _email = TextEditingController(text: widget.existing?['email'] as String? ?? '');
  late final _phone = TextEditingController(text: widget.existing?['phone'] as String? ?? '');
  late String _role = (widget.existing?['role'] as String?) ?? 'watcher';
  bool _saving = false;
  bool _submitted = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _relationship.dispose();
    _email.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _submitted = true;
      _error = null;
    });
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSubmit({
        'name': _name.text.trim(),
        'relationship': _relationship.text.trim(),
        'email': _email.text.trim(),
        'phone': _phone.text.trim(),
        'role': _role,
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return Form(
      key: _formKey,
      autovalidateMode: _submitted ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled,
      child: LayoutBuilder(
        builder: (context, box) {
          final twoCol = box.maxWidth >= 520;
          Widget pair(Widget a, Widget b) => twoCol
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)],
                )
              : Column(children: [a, const SizedBox(height: 12), b]);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              pair(
                TextFormField(
                  controller: _name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Name', prefixIcon: Icon(LucideIcons.user)),
                  validator: validateContactName,
                ),
                TextFormField(
                  controller: _relationship,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Relationship', prefixIcon: Icon(LucideIcons.heart)),
                  validator: validateRelationship,
                ),
              ),
              const SizedBox(height: 12),
              pair(
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(LucideIcons.mail)),
                  validator: validateEmail,
                ),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone', prefixIcon: Icon(LucideIcons.phone)),
                  validator: validatePhone,
                ),
              ),
              const SizedBox(height: 14),
              const Text('Role', style: TextStyle(fontWeight: FontWeight.w800, color: AppTokens.ink)),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'watcher', label: Text('Watcher'), icon: Icon(LucideIcons.eye)),
                  ButtonSegment(value: 'responder', label: Text('Responder'), icon: Icon(LucideIcons.footprints)),
                ],
                selected: {_role},
                onSelectionChanged: (v) => setState(() => _role = v.first),
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: AppTokens.mint,
                  selectedForegroundColor: AppTokens.navy,
                  side: const BorderSide(color: AppTokens.line, width: 1.5),
                  minimumSize: const Size(48, 48),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _role == 'responder'
                    ? 'Sees the map and alerts, and can tap I am on my way.'
                    : 'Sees the map and gets alerts.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink)),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  if (widget.onCancel != null) ...[
                    Expanded(
                      child: OutlinedButton(onPressed: _saving ? null : widget.onCancel, child: const Text('Cancel')),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: Icon(editing ? LucideIcons.check : LucideIcons.userPlus),
                      label: Text(_saving ? 'Saving...' : (editing ? 'Save changes' : 'Add to circle')),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
