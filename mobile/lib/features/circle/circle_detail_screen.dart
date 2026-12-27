import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/navigation/go_home.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/circle_widgets.dart';
import '../../core/widgets/pin_gate_dialog.dart';
import 'circle_dialogs.dart';
import 'circle_parts.dart';
import '../../core/widgets/nav_pill_room.dart';

/// One circle: who is in it, adding people, the code, and leaving or deleting it.
class CircleDetailScreen extends ConsumerStatefulWidget {
  final String circleId;

  const CircleDetailScreen({super.key, required this.circleId});

  @override
  ConsumerState<CircleDetailScreen> createState() => _CircleDetailScreenState();
}

class _CircleDetailScreenState extends ConsumerState<CircleDetailScreen> {
  bool _busy = false;
  String? _error;
  bool _adding = false;

  String get _id => widget.circleId;

  void _toast(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Asks for the safe PIN, then runs [action] with it. A duress PIN is sent too: the server
  /// changes nothing but answers as if it did, and [hideKey] hides the change on this screen.
  Future<bool> _withPin({required String title, required String message, required String confirm, required String hideKey, required Future<void> Function(String pin) action}) async {
    final gate = await showPinGateDialog(context, title: title, message: message, confirmLabel: confirm, backLabel: 'Keep');
    if (gate == null || !mounted) return false;
    var done = false;
    await _run(() async {
      await action(gate.pin);
      if (gate.duress) {
        ref.read(duressHiddenProvider.notifier).update((s) => {...s, hideKey});
      } else {
        refreshCircles(ref);
      }
      done = true;
    });
    return done;
  }

  Future<bool> _confirm(String title, String body, String confirm) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(confirm)),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _rotate(Map<String, dynamic> circle) async {
    if (!await _confirm('Make a new code?', 'The old code stops working. People already in the circle stay in it.', 'New code')) return;
    await _run(() async {
      await ref.read(apiClientProvider).request('POST', '/circles/$_id/code/rotate');
      refreshCircles(ref);
      _toast('New code made. The old one no longer works.');
    });
  }

  Future<void> _removeMember(Map<String, dynamic> m) async {
    final name = m['name'] as String;
    final ok = await _withPin(
      title: 'Remove $name?',
      message: 'Enter your safe PIN to remove $name. They stop seeing trips shared with this circle.',
      confirm: 'Remove',
      hideKey: 'member:$_id:${m['userId']}',
      action: (pin) => ref.read(apiClientProvider).request('DELETE', '/circles/$_id/members/${m['userId']}', body: {'pin': pin}),
    );
    if (ok) _toast('$name removed.');
  }

  Future<void> _removeEmailOnly(Map<String, dynamic> e) async {
    final name = e['name'] as String;
    final ok = await _withPin(
      title: 'Remove $name?',
      message: 'Enter your safe PIN. $name stops getting emails about your trips.',
      confirm: 'Remove',
      hideKey: 'emailOnly:$_id:${e['id']}',
      action: (pin) => ref.read(apiClientProvider).request('DELETE', '/circles/$_id/email-only/${e['id']}', body: {'pin': pin}),
    );
    if (ok) _toast('$name removed.');
  }

  Future<void> _leave(Map<String, dynamic> circle, List<Map<String, dynamic>> members) async {
    final others = members.where((m) => m['isYou'] != true).toList();
    final body = others.isEmpty
        ? 'You are the only one in it, so the circle will be deleted.'
        : circle['isOwner'] == true
            ? 'You stop seeing trips shared with it. ${others.first['name']} becomes the owner.'
            : 'You stop seeing trips shared with it, and its members stop seeing trips you share with it.';
    if (!await _confirm('Leave ${circle['name']}?', body, 'Leave')) return;
    void left() {
      _toast('You left ${circle['name']}.');
      context.go('/circle');
    }

    // Your email-only people stop getting your alerts, so it takes the PIN, like removing them.
    final cutsPeopleOff = circle['isOwner'] == true &&
        ((circle['emailOnly'] as List?) ?? const []).isNotEmpty &&
        ref.read(authProvider).user?['hasSafePin'] == true;
    if (cutsPeopleOff) {
      final ok = await _withPin(
        title: 'Leave ${circle['name']}?',
        message: 'Enter your safe PIN. Its email-only people stop getting your alerts.',
        confirm: 'Leave',
        hideKey: 'circle:$_id',
        action: (pin) => ref.read(apiClientProvider).request('POST', '/circles/$_id/leave', body: {'pin': pin}),
      );
      if (ok && mounted) left();
      return;
    }
    await _run(() async {
      await ref.read(apiClientProvider).request('POST', '/circles/$_id/leave');
      refreshCircles(ref);
      if (mounted) left();
    });
  }

  Future<void> _rename(String currentName) async {
    final renamed = await showRenameCircleDialog(context, ref, circleId: _id, currentName: currentName);
    if (renamed != null) _toast('Renamed to ${renamed['name']}.');
  }

  Future<void> _delete(Map<String, dynamic> circle) async {
    final ok = await _withPin(
      title: 'Delete ${circle['name']}?',
      message: 'Enter your safe PIN. Everyone in it stops seeing trips shared with it.',
      confirm: 'Delete',
      hideKey: 'circle:$_id',
      action: (pin) => ref.read(apiClientProvider).request('DELETE', '/circles/$_id', body: {'pin': pin}),
    );
    if (!ok || !mounted) return;
    _toast('${circle['name']} deleted.');
    context.go('/circle');
  }

  @override
  Widget build(BuildContext context) {
    final circles = ref.watch(circlesProvider);
    final hidden = ref.watch(duressHiddenProvider);
    return BackGoesHome(
      child: Scaffold(
        appBar: AppBar(leading: const BackHomeButton(), title: const Text('Circle')),
        body: circles.when(
          skipLoadingOnRefresh: true,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(16),
            child: ErrorNotice(text: 'Could not load this circle. $e', onRetry: () => ref.invalidate(circlesProvider)),
          ),
          data: (list) {
            final circle = list.where((c) => c['id'] == _id).firstOrNull;
            if (circle == null || hidden.contains('circle:$_id')) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: ErrorNotice(text: 'This circle no longer exists, or you are not in it.'),
              );
            }
            return _body(circle, hidden);
          },
        ),
      ),
    );
  }

  Widget _body(Map<String, dynamic> circle, Set<String> hidden) {
    final t = Theme.of(context).textTheme;
    final owner = circle['isOwner'] == true;
    final members = [
      for (final m in (circle['members'] as List).cast<Map<String, dynamic>>())
        if (!hidden.contains('member:$_id:${m['userId']}')) m,
    ];
    final emailOnly = [
      for (final e in ((circle['emailOnly'] as List?) ?? const []).cast<Map<String, dynamic>>())
        if (!hidden.contains('emailOnly:$_id:${e['id']}')) e,
    ];
    final code = circle['code'] as String? ?? '';
    final name = circle['name'] as String;
    final card = AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      children: [
        PageWidth(
          maxWidth: 760,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: roomForPill([
              HeroCard(
                tone: HeroTone.green,
                eyebrow: owner ? 'Circle · Owner' : 'Circle',
                title: name,
                body: memberCountText(members.length),
                child: owner
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: Colors.transparent,
                            side: const BorderSide(color: Color(0x66FFFFFF)),
                            minimumSize: const Size(48, 40),
                          ),
                          onPressed: _busy ? null : () => _rename(name),
                          icon: const Icon(LucideIcons.pencil, size: 16),
                          label: const Text('Rename'),
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 12),
              if (_error != null) ...[ErrorNotice(text: _error!), const SizedBox(height: 12)],
              Container(
                padding: const EdgeInsets.all(18),
                decoration: AppTheme.cardDecoration(color: AppTokens.skySoft),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Join code', style: t.titleMedium),
                    const SizedBox(height: 4),
                    Text('Anyone with this code joins at once, so share it only with people you trust.', style: t.bodyMedium),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SelectableText(code, style: AppFonts.display(const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 3, fontSize: 26, color: AppTokens.sky))),
                        TextButton.icon(onPressed: () => copyCode(context, code), icon: const Icon(LucideIcons.copy, size: 18), label: const Text('Copy')),
                        TextButton.icon(onPressed: () => shareCode(context, name, code), icon: const Icon(LucideIcons.share2, size: 18), label: const Text('Share')),
                        if (owner)
                          TextButton.icon(
                            onPressed: _busy ? null : () => _rotate(circle),
                            icon: const Icon(LucideIcons.refreshCw, size: 18),
                            label: const Text('Rotate code'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: card,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('Members', style: t.titleLarge)),
                        Text(memberCountText(members.length), style: t.bodyMedium),
                      ],
                    ),
                    if (owner && (circle['pendingInvites'] as num? ?? 0) > 0)
                      Text('${circle['pendingInvites']} invite(s) waiting for an answer.', style: t.bodyMedium),
                    const SizedBox(height: 8),
                    for (final m in members)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: InitialAvatar(name: m['name'] as String),
                        title: Text(m['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Wrap(spacing: 6, children: [
                          if (m['isYou'] == true) const Tag('You'),
                          if (m['isOwner'] == true) const Tag('Owner'),
                        ]),
                        trailing: owner && m['isYou'] != true
                            ? TextButton(
                                onPressed: _busy ? null : () => _removeMember(m),
                                child: Text('Remove', semanticsLabel: 'Remove ${m['name']}'),
                              )
                            : null,
                      ),
                    const SizedBox(height: 8),
                    if (_adding)
                      _AddPeople(circleId: _id, onDone: () => setState(() => _adding = false))
                    else
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _adding = true),
                        icon: const Icon(LucideIcons.userPlus),
                        label: const Text('Add people'),
                      ),
                  ],
                ),
              ),
              if (emailOnly.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: card,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Get email alerts only (no app)', style: t.titleLarge),
                      const SizedBox(height: 4),
                      Text(
                        'You added them before SafeCircle needed an account. They get emails about your own trips, never about anyone else in this circle.',
                        style: t.bodyMedium,
                      ),
                      const SizedBox(height: 8),
                      for (final e in emailOnly)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: InitialAvatar(name: e['name'] as String),
                          title: Text(e['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: (e['relationship'] as String? ?? '').isEmpty ? null : Text(e['relationship'] as String),
                          trailing: TextButton(
                            onPressed: _busy ? null : () => _removeEmailOnly(e),
                            child: Text('Remove', semanticsLabel: 'Remove ${e['name']}'),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _leave(circle, members),
                    icon: const Icon(LucideIcons.logOut),
                    label: const Text('Leave circle'),
                  ),
                  if (owner)
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _delete(circle),
                      icon: const Icon(LucideIcons.trash2),
                      label: const Text('Delete circle'),
                    ),
                ],
              ),
            ]),
          ),
        ),
      ],
    );
  }
}

/// Finds an account by name (whole words) and invites it. Nothing is shared until they accept.
class _AddPeople extends ConsumerStatefulWidget {
  final String circleId;
  final VoidCallback onDone;

  const _AddPeople({required this.circleId, required this.onDone});

  @override
  ConsumerState<_AddPeople> createState() => _AddPeopleState();
}

class _AddPeopleState extends ConsumerState<_AddPeople> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  int _seq = 0;
  bool _searching = false;
  String? _error;
  List<Map<String, dynamic>>? _results;
  bool _matchesYou = false;
  final Set<String> _invited = {};
  String? _invitingId;

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    final name = v.trim();
    if (name.length < 3) {
      setState(() {
        _results = null;
        _matchesYou = false;
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(name));
  }

  Future<void> _search(String name) async {
    final seq = ++_seq;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/contacts/search?name=${Uri.encodeQueryComponent(name)}');
      if (!mounted || seq != _seq) return;
      setState(() {
        _results = List<Map<String, dynamic>>.from(res['accounts'] as List);
        _matchesYou = res['matchesYou'] == true;
      });
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e.toString());
    } finally {
      if (mounted && seq == _seq) setState(() => _searching = false);
    }
  }

  Future<void> _invite(Map<String, dynamic> account) async {
    final id = account['userId'] as String;
    setState(() {
      _invitingId = id;
      _error = null;
    });
    try {
      await ref.read(apiClientProvider).request('POST', '/circles/${widget.circleId}/invites', body: {'userId': id});
      if (mounted) setState(() => _invited.add(id));
      ref.invalidate(circlesProvider);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _invitingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final results = _results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _ctrl,
          autofocus: true,
          onChanged: _onChanged,
          decoration: const InputDecoration(
            labelText: 'Their name',
            helperText: 'First name, last name or both. They must have verified their email.',
            helperMaxLines: 2,
            prefixIcon: Icon(LucideIcons.search),
          ),
        ),
        if (_searching) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: ErrorNotice(text: _error!)),
        if (results != null && results.isEmpty && !_searching)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _matchesYou
                  ? 'That is your own name. Search for the person you want to add.'
                  : 'No account with that name. Use whole words, ask them to finish verifying their email, or send them the join code.',
              style: t.bodyMedium,
            ),
          ),
        if (results != null)
          for (final a in results)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: InitialAvatar(name: a['name'] as String),
              title: Text(a['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(a['maskedEmail'] as String? ?? ''),
              trailing: _invited.contains(a['userId'])
                  ? const Tag('Invited')
                  : ElevatedButton(
                      onPressed: _invitingId == null ? () => _invite(a) : null,
                      child: _invitingId == a['userId']
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text('Invite', semanticsLabel: 'Invite ${a['name']}'),
                    ),
            ),
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: widget.onDone, child: const Text('Done'))),
      ],
    );
  }
}
