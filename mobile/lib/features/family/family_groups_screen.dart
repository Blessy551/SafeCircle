import 'package:flutter/material.dart';
import '../../core/navigation/go_home.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ui_kit.dart';

/// Family groups: everyone in a group sees everyone else's trips. All members are equal.
class FamilyGroupsScreen extends ConsumerStatefulWidget {
  const FamilyGroupsScreen({super.key});

  @override
  ConsumerState<FamilyGroupsScreen> createState() => _FamilyGroupsScreenState();
}

class _FamilyGroupsScreenState extends ConsumerState<FamilyGroupsScreen> {
  List<Map<String, dynamic>> _groups = [];
  bool _loading = true;
  bool _busy = false;
  String? _message;
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/family/groups');
      if (mounted) setState(() => _groups = List<Map<String, dynamic>>.from(res['groups'] as List));
    } catch (e) {
      if (mounted) setState(() => _message = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _act(Future<void> Function() action, String done) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
      await _load();
      ref.invalidate(familyStatusProvider);
      if (mounted) setState(() => _message = done);
    } catch (e) {
      if (mounted) setState(() => _message = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() => _act(() async {
        await ref.read(apiClientProvider).request('POST', '/family/groups', body: {'name': _nameCtrl.text.trim()});
        _nameCtrl.clear();
      }, 'Family created. Share the code so others can join.');

  Future<void> _join() => _act(() async {
        await ref.read(apiClientProvider).request('POST', '/family/groups/join', body: {'code': _codeCtrl.text.trim()});
        _codeCtrl.clear();
      }, 'You joined the family. You can now see each other\'s trips.');

  Future<void> _leave(Map<String, dynamic> g) => _act(
        () => ref.read(apiClientProvider).request('DELETE', '/family/groups/${g['id']}/members/me'),
        'You left ${g['name']}.',
      );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Family'), leading: const BackHomeButton()),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: AppTheme.heroDecoration(),
              child: const Row(
                children: [
                  Expanded(
                    child: Text(
                      'Everyone in a family sees each other\'s trips and gets a notice when someone starts one.',
                      style: TextStyle(color: Colors.white, fontSize: 16, height: 1.4, fontWeight: FontWeight.w700),
                    ),
                  ),
                  SizedBox(width: 14),
                  RingBadge(icon: LucideIcons.house, size: 64),
                ],
              ),
            ),
            if (_message != null)
              Semantics(
                liveRegion: true,
                child: Container(
                  margin: const EdgeInsets.only(top: 14),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: AppTokens.mint, borderRadius: BorderRadius.circular(16)),
                  child: Text(_message!, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            const SectionTitle('Your families'),
            if (_loading)
              const Center(child: CircularProgressIndicator(color: AppTokens.navy))
            else if (_groups.isEmpty)
              Text('You are not in a family yet. Create one or join with a code.', style: t.bodyMedium)
            else
              for (final g in _groups) ...[
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: AppTheme.cardDecoration(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(g['name'] as String, style: t.titleLarge),
                      const SizedBox(height: 6),
                      Text(
                        (g['members'] as List).map((m) => m['isYou'] == true ? 'You' : m['name']).join(', '),
                        style: t.bodyMedium,
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(color: AppTokens.accentSoft, borderRadius: BorderRadius.circular(14)),
                        child: Text(
                          'Family code: ${g['code']}',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 1),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: g['code'] as String));
                                setState(() => _message = 'Code copied. Send it to your family.');
                              },
                              icon: const Icon(LucideIcons.copy),
                              label: const Text('Copy code'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : () => _leave(g),
                              icon: const Icon(LucideIcons.logOut),
                              label: const Text('Leave'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
            const SectionTitle('Join a family'),
            TextField(
              controller: _codeCtrl,
              decoration: const InputDecoration(labelText: 'Family code'),
              textCapitalization: TextCapitalization.characters,
            ),
            const SizedBox(height: 10),
            ElevatedButton(onPressed: _busy ? null : _join, child: const Text('Join family')),
            const SectionTitle('Create a family'),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Family name'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: _busy ? null : _create, child: const Text('Create family')),
          ],
        ),
      ),
    );
  }
}
