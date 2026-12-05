import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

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
      final api = ref.read(apiClientProvider);
      final res = await api.request('GET', '/circles');
      final list = List<Map<String, dynamic>>.from(res['circles'] as List);
      setState(() {
        _circles = list;
        if (list.isNotEmpty) {
          _selectedCircleId ??= list.first['_id'] as String;
        }
      });
      if (_selectedCircleId != null) {
        await _loadContacts(_selectedCircleId!);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadContacts(String circleId) async {
    final api = ref.read(apiClientProvider);
    final res = await api.request('GET', '/circles/$circleId/contacts');
    setState(() {
      _contacts = List<Map<String, dynamic>>.from(res['contacts'] as List);
    });
  }

  Future<void> _createCircleDialog() async {
    final ctrl = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New circle'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(labelText: 'Circle name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (created != null && created.isNotEmpty) {
      final api = ref.read(apiClientProvider);
      final res = await api.request('POST', '/circles', body: {'name': created});
      _selectedCircleId = (res['circle'] as Map<String, dynamic>)['_id'] as String;
      await _loadCircles();
    }
  }

  Future<void> _contactDialog({Map<String, dynamic>? existing}) async {
    if (_selectedCircleId == null) return;
    final nameCtrl = TextEditingController(text: existing?['name'] as String? ?? '');
    final relCtrl = TextEditingController(text: existing?['relationship'] as String? ?? '');
    final emailCtrl = TextEditingController(text: existing?['email'] as String? ?? '');
    final phoneCtrl = TextEditingController(text: existing?['phone'] as String? ?? '');
    String role = (existing?['role'] as String?) ?? 'watcher';

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add contact' : 'Edit contact'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: relCtrl,
                  decoration: const InputDecoration(labelText: 'Relationship'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: emailCtrl,
                  decoration: const InputDecoration(labelText: 'Email'),
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phoneCtrl,
                  decoration: const InputDecoration(labelText: 'Phone'),
                  keyboardType: TextInputType.phone,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: role,
                  decoration: const InputDecoration(labelText: 'Role'),
                  items: const [
                    DropdownMenuItem(value: 'watcher', child: Text('Watcher (map and alerts)')),
                    DropdownMenuItem(
                      value: 'responder',
                      child: Text('Responder (can tap I am on my way)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => role = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save contact'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      final api = ref.read(apiClientProvider);
      final body = {
        'name': nameCtrl.text.trim(),
        'relationship': relCtrl.text.trim(),
        'email': emailCtrl.text.trim(),
        'phone': phoneCtrl.text.trim(),
        'role': role,
      };
      if (existing == null) {
        await api.request('POST', '/circles/$_selectedCircleId/contacts', body: body);
      } else {
        await api.request('PUT', '/contacts/${existing['_id']}', body: body);
      }
      await _loadContacts(_selectedCircleId!);
    }
  }

  Future<void> _removeContact(String contactId) async {
    final api = ref.read(apiClientProvider);
    await api.request('DELETE', '/contacts/$contactId');
    if (_selectedCircleId != null) {
      await _loadContacts(_selectedCircleId!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = ref.watch(highContrastProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('My circle')),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _loadCircles,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _createCircleDialog,
                            icon: const Icon(LucideIcons.plus),
                            label: const Text('Create circle'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _selectedCircleId == null ? null : () => _contactDialog(),
                            icon: const Icon(LucideIcons.userPlus),
                            label: const Text('Add contact'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => context.push('/family'),
                      icon: const Icon(LucideIcons.house),
                      label: const Text('Family groups'),
                    ),
                    const SizedBox(height: 16),
                    if (_circles.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: AppTheme.cardDecoration(highContrast: highContrast),
                        child: const Text('No circles yet. Create a circle and add someone you trust.'),
                      )
                    else ...[
                      DropdownButtonFormField<String>(
                        value: _selectedCircleId,
                        decoration: const InputDecoration(labelText: 'Selected circle'),
                        items: _circles
                            .map((c) => DropdownMenuItem<String>(
                                  value: c['_id'] as String,
                                  child: Text(c['name'] as String),
                                ))
                            .toList(),
                        onChanged: (id) {
                          if (id != null) {
                            setState(() => _selectedCircleId = id);
                            _loadContacts(id);
                          }
                        },
                      ),
                      const SizedBox(height: 16),
                      if (_contacts.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: AppTheme.cardDecoration(highContrast: highContrast),
                          child: const Text('No contacts in this circle yet.'),
                        )
                      else
                        ..._contacts.map((contact) {
                          final roleLabel =
                              contact['role'] == 'responder' ? 'Responder' : 'Watcher';
                          final initials = (contact['name'] as String)
                              .trim()
                              .split(' ')
                              .where((p) => p.isNotEmpty)
                              .take(2)
                              .map((p) => p[0].toUpperCase())
                              .join();

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(16),
                            decoration: AppTheme.cardDecoration(highContrast: highContrast),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: AppTokens.accentSoft,
                                        border: Border.all(
                                          color: AppTokens.ink,
                                          width: 2,
                                        ),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        initials.isEmpty ? 'C' : initials,
                                        style: const TextStyle(fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            contact['name'] as String,
                                            style: Theme.of(context).textTheme.titleLarge,
                                          ),
                                          Text(
                                            '${contact['relationship']} | Role: $roleLabel',
                                            style: Theme.of(context).textTheme.bodyMedium,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Text('${contact['phone']} | ${contact['email']}'),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: () => _contactDialog(existing: contact),
                                        icon: const Icon(LucideIcons.pencil),
                                        label: const Text('Edit'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: () => _removeContact(contact['_id'] as String),
                                        icon: const Icon(LucideIcons.trash2),
                                        label: const Text('Remove'),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}
