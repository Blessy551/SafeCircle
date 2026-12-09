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

  /// Looks up accounts by full name. Null hides the search, so the form is manual only.
  final Future<List<Map<String, dynamic>>> Function(String name)? onSearch;

  const ContactForm({super.key, required this.onSubmit, this.existing, this.onCancel, this.onSearch});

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
  final _query = TextEditingController();
  bool _saving = false;
  bool _submitted = false;
  bool _searching = false;
  String? _error;
  String? _searchError;
  List<Map<String, dynamic>>? _results;

  /// An existing account chosen from the search. Its details come from the server.
  Map<String, dynamic>? _picked;

  @override
  void dispose() {
    _name.dispose();
    _relationship.dispose();
    _email.dispose();
    _phone.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.length < 3) {
      setState(() => _searchError = 'Type at least 3 letters of their full name.');
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final found = await widget.onSearch!(q);
      if (mounted) setState(() => _results = found);
    } catch (e) {
      if (mounted) setState(() => _searchError = e.toString());
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _submitted = true;
      _error = null;
    });
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final picked = _picked;
      await widget.onSubmit(picked != null
          ? {'userId': picked['userId'], 'relationship': _relationship.text.trim(), 'role': _role}
          : {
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

  Widget _pickedCard() {
    final p = _picked!;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTokens.mint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(LucideIcons.badgeCheck, color: AppTokens.navy),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800, color: AppTokens.ink)),
                Text('SafeCircle account, ${p['maskedEmail']}', style: const TextStyle(fontSize: 14)),
              ],
            ),
          ),
          TextButton(onPressed: _saving ? null : () => setState(() => _picked = null), child: const Text('Change')),
        ],
      ),
    );
  }

  List<Widget> _searchSection(BuildContext context) {
    return [
      const Text('Find them on SafeCircle', style: TextStyle(fontWeight: FontWeight.w800, color: AppTokens.ink)),
      const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              controller: _query,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: const InputDecoration(labelText: 'Their full name', prefixIcon: Icon(LucideIcons.search)),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 56,
            child: ElevatedButton(
              onPressed: _searching ? null : _search,
              child: _searching
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Search'),
            ),
          ),
        ],
      ),
      if (_searchError != null) ...[
        const SizedBox(height: 8),
        Semantics(liveRegion: true, child: Text(_searchError!, style: const TextStyle(fontWeight: FontWeight.w700))),
      ],
      if (_results != null) ...[
        const SizedBox(height: 8),
        if (_results!.isEmpty)
          Text(
            'No account with that name. Check the spelling, or enter their details below.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14),
          )
        else
          for (final r in _results!)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(LucideIcons.user, color: AppTokens.navy),
              title: Text(r['name'] as String),
              subtitle: Text(r['maskedEmail'] as String),
              trailing: OutlinedButton(
                onPressed: () => setState(() {
                  _picked = r;
                  _results = null;
                  _error = null;
                }),
                child: const Text('Select'),
              ),
            ),
      ],
      const SizedBox(height: 8),
      Text('Or enter their details by hand', style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14)),
      const SizedBox(height: 12),
    ];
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
              if (!editing && widget.onSearch != null && _picked == null) ..._searchSection(context),
              if (_picked != null) ...[
                _pickedCard(),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _relationship,
                  decoration: const InputDecoration(labelText: 'Relationship', prefixIcon: Icon(LucideIcons.heart)),
                  validator: validateRelationship,
                ),
              ] else ...[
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

              ],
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
