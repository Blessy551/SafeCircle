import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/circle_widgets.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/pin_gate_dialog.dart';
import 'contact_form.dart';
import 'shared_circles_panel.dart';

class CircleScreen extends ConsumerStatefulWidget {
  const CircleScreen({super.key});

  @override
  ConsumerState<CircleScreen> createState() => _CircleScreenState();
}

class _CircleScreenState extends ConsumerState<CircleScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _circles = [];
  String? _selectedCircleId;
  List<Map<String, dynamic>> _contacts = [];
  Map<String, dynamic>? _editing;
  String? _removingId;

  /// Bumped after each add so the inline form starts empty again.
  int _formGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadCircles();
  }

  Future<void> _loadCircles() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/circles');
      final list = List<Map<String, dynamic>>.from(res['circles'] as List);
      if (!mounted) return;
      setState(() {
        _circles = list;
        if (list.isNotEmpty) _selectedCircleId ??= list.first['_id'] as String;
      });
      if (_selectedCircleId != null) await _loadContacts(_selectedCircleId!);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadContacts(String circleId) async {
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/circles/$circleId/contacts');
      if (mounted) setState(() => _contacts = List<Map<String, dynamic>>.from(res['contacts'] as List));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _createCircleDialog() async {
    final ctrl = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New circle'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Circle name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Create')),
        ],
      ),
    );
    ctrl.dispose();
    if (created == null || created.isEmpty) return;
    try {
      final res = await ref.read(apiClientProvider).request('POST', '/circles', body: {'name': created});
      _selectedCircleId = (res['circle'] as Map<String, dynamic>)['_id'] as String;
      await _loadCircles();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<List<Map<String, dynamic>>> _searchAccounts(String name) async {
    final res = await ref.read(apiClientProvider).request('GET', '/contacts/search?name=${Uri.encodeQueryComponent(name)}');
    return List<Map<String, dynamic>>.from(res['accounts'] as List);
  }

  /// Throws on failure so the inline form can show the server's message.
  Future<void> _saveContact(Map<String, dynamic> body) async {
    final api = ref.read(apiClientProvider);
    final editing = _editing;
    if (editing == null) {
      await api.request('POST', '/circles/$_selectedCircleId/contacts', body: body);
    } else {
      await api.request('PUT', '/contacts/${editing['_id']}', body: body);
    }
    await _loadContacts(_selectedCircleId!);
    if (!mounted) return;
    setState(() {
      _editing = null;
      _formGeneration++;
    });
    _toast(editing == null ? 'Added to your circle.' : 'Changes saved.');
  }

  /// Removing someone needs the safe PIN, so a person holding the phone cannot quietly cut
  /// the circle down.
  Future<void> _removeContact(Map<String, dynamic> contact) async {
    final gate = await showPinGateDialog(
      context,
      title: 'Remove ${contact['name']}?',
      message: 'Enter your safe PIN to remove ${contact['name']} from your circle.',
      confirmLabel: 'Remove',
      backLabel: 'Keep',
    );
    if (gate == null || !mounted) return;
    setState(() => _removingId = contact['_id'] as String);
    try {
      await ref.read(apiClientProvider).request('DELETE', '/contacts/${contact['_id']}', body: {'pin': gate.pin});
      if (_editing?['_id'] == contact['_id']) _editing = null;
      if (gate.duress) {
        // The server keeps the contact for a duress PIN. Hide them here so the screen
        // looks the same as a real removal.
        setState(() => _contacts = _contacts.where((c) => c['_id'] != contact['_id']).toList());
      } else {
        await _loadContacts(_selectedCircleId!);
      }
      _toast('${contact['name']} removed from your circle.');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _removingId = null);
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final highContrast = ref.watch(highContrastProvider);
    final mobile = context.isMobile;

    if (_loading) return const Center(child: CircularProgressIndicator());

    final peopleCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(highContrast: highContrast),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('People in this circle', style: t.titleLarge),
              WatchingBadge(count: _contacts.length),
            ],
          ),
          const SizedBox(height: 14),
          if (_circles.length > 1) ...[
            DropdownButtonFormField<String>(
              value: _selectedCircleId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Selected circle'),
              items: [
                for (final c in _circles)
                  DropdownMenuItem<String>(value: c['_id'] as String, child: Text(c['name'] as String)),
              ],
              onChanged: (id) {
                if (id == null) return;
                setState(() {
                  _selectedCircleId = id;
                  _editing = null;
                });
                _loadContacts(id);
              },
            ),
            const SizedBox(height: 14),
          ],
          if (_contacts.isEmpty)
            Text('No one in this circle yet. Add someone below.', style: t.bodyMedium)
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in _contacts)
                  ContactPill(
                    contact: c,
                    selected: _editing?['_id'] == c['_id'],
                    onEdit: () => setState(() => _editing = c),
                    onRemove: _removingId == null ? () => _removeContact(c) : null,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text('Tap a person to edit their details.', style: t.bodyMedium?.copyWith(fontSize: 14)),
          ],
        ],
      ),
    );

    final formCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(highContrast: highContrast),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_editing == null ? 'Add someone to your circle' : 'Edit ${_editing!['name']}', style: t.titleLarge),
          const SizedBox(height: 14),
          ContactForm(
            key: ValueKey(_editing?['_id'] ?? 'new-$_formGeneration'),
            existing: _editing,
            onSubmit: _saveContact,
            onSearch: _searchAccounts,
            onCancel: _editing == null ? null : () => setState(() => _editing = null),
          ),
        ],
      ),
    );

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(circleInvitesProvider);
        ref.invalidate(sharedCirclesProvider);
        await _loadCircles();
      },
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, mobile ? 24 : 120),
        children: [
          PageWidth(
            maxWidth: 1100,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: AppTheme.cardDecoration(color: AppTokens.accentSoft),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700)),
                          if (_circles.isEmpty) ...[
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: _loadCircles,
                              icon: const Icon(LucideIcons.rotateCcw),
                              label: const Text('Retry'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                const SharedCirclesPanel(),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _createCircleDialog,
                      icon: const Icon(LucideIcons.plus),
                      label: const Text('Create circle'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => context.push('/family'),
                      icon: const Icon(LucideIcons.house),
                      label: const Text('Family groups'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_circles.isEmpty)
                  EmptyState(
                    title: 'No circles yet',
                    body: 'Create a circle and add someone you trust.',
                    action: ElevatedButton.icon(
                      onPressed: _createCircleDialog,
                      icon: const Icon(LucideIcons.plus),
                      label: const Text('Create circle'),
                    ),
                  )
                else if (mobile) ...[
                  peopleCard,
                  const SizedBox(height: 16),
                  formCard,
                ] else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: peopleCard),
                      const SizedBox(width: 16),
                      Expanded(child: formCard),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
