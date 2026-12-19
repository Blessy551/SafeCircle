import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/circle_widgets.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/page_header.dart';
import 'circle_dialogs.dart';
import 'circle_parts.dart';
import '../../core/widgets/nav_pill_room.dart';

/// Circles | Contacts. Everyone in a circle sees the trips shared with it.
class CircleScreen extends StatelessWidget {
  const CircleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          PageWidth(
            maxWidth: 1100,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: AppTokens.mistSoft, borderRadius: BorderRadius.circular(12)),
                child: TabBar(
                  labelStyle: AppFonts.heading(const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  labelColor: Colors.white,
                  unselectedLabelColor: AppTokens.inkMuted,
                  indicatorSize: TabBarIndicatorSize.tab,
                  indicator: BoxDecoration(
                    color: AppTokens.navy,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  dividerColor: Colors.transparent,
                  tabs: const [Tab(text: 'Circles'), Tab(text: 'Contacts')],
                ),
              ),
            ),
          ),
          const Expanded(child: TabBarView(children: [CirclesTab(), ContactsTab()])),
        ],
      ),
    );
  }
}

Widget _page(BuildContext context, List<Widget> children) {
  return ListView(
    // Bottom room for the floating bar and SOS button.
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    children: [
      PageWidth(
        maxWidth: 1100,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: roomForPill(children)),
      ),
    ],
  );
}

class _CirclesHeader extends ConsumerWidget {
  const _CirclesHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      children: [
        Expanded(
          child: Text(
            'Your circles',
            style: AppFonts.display(const TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: AppTokens.ink)),
          ),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: const StadiumBorder(),
          ),
          onPressed: () async {
            final created = await showNewCircleDialog(context, ref);
            if (created != null && context.mounted) context.push('/circle/${created['id']}');
          },
          icon: const Icon(LucideIcons.plus, size: 16),
          label: const Text('New circle', style: TextStyle(fontSize: 13.5)),
        ),
      ],
    );
  }
}

class _CircleActions extends ConsumerWidget {
  const _CircleActions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      children: [
        Expanded(
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)),
            onPressed: () async {
              final created = await showNewCircleDialog(context, ref);
              if (created != null && context.mounted) context.push('/circle/${created['id']}');
            },
            icon: const Icon(LucideIcons.plus),
            label: const Text('New circle', overflow: TextOverflow.ellipsis),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)),
            onPressed: () => joinWithCode(context, ref),
            icon: const Icon(LucideIcons.keyRound),
            label: const Text('Join with code', overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
    );
  }
}

class _JoinCircleCard extends ConsumerWidget {
  const _JoinCircleCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      onPressed: () => joinWithCode(context, ref),
      icon: const Icon(LucideIcons.keyRound),
      label: const Text('Join a circle with code', overflow: TextOverflow.ellipsis),
    );
  }
}

class CirclesTab extends ConsumerWidget {
  const CirclesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(duressHiddenProvider);
    final circles = ref.watch(circlesProvider).whenData(
          (list) => list.where((c) => !hidden.contains('circle:${c['id']}')).toList(),
        );
    return RefreshIndicator(
      onRefresh: () async => refreshCircles(ref),
      child: _page(context, [
        const _CirclesHeader(),
        const SizedBox(height: 14),
        const _FollowingCard(),
        const SizedBox(height: 16),
        const _InvitesSection(),
        const Eyebrow('Circles you are in'),
        const SizedBox(height: 10),
        AsyncListSection(
          value: circles,
          onRetry: () => ref.invalidate(circlesProvider),
          errorText: 'Could not load your circles.',
          empty: const EmptyState(
            title: 'No circles yet',
            body: 'Make a circle for the people who should follow your trips, or join one with a code.',
          ),
          builder: (items) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final c in items) Padding(padding: const EdgeInsets.only(bottom: 12), child: _CircleCard(circle: c)),
            ],
          ),
        ),
        const SizedBox(height: 4),
        const _JoinCircleCard(),
      ]),
    );
  }
}

class _InvitesSection extends ConsumerStatefulWidget {
  const _InvitesSection();

  @override
  ConsumerState<_InvitesSection> createState() => _InvitesSectionState();
}

class _InvitesSectionState extends ConsumerState<_InvitesSection> {
  String? _busyId;
  String? _error;

  Future<void> _answer(Map<String, dynamic> invite, bool accept) async {
    setState(() {
      _busyId = invite['id'] as String;
      _error = null;
    });
    try {
      await ref.read(apiClientProvider).request('POST', '/circles/invites/${invite['id']}/${accept ? 'accept' : 'decline'}');
      if (accept && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('You joined ${invite['circleName']}.')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      // The invite may have been withdrawn meanwhile, so show the current list either way.
      refreshCircles(ref);
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final invites = ref.watch(circleInvitesProvider);
    final list = invites.valueOrNull ?? const [];
    if (invites.hasError) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: ErrorNotice(text: 'Could not load your invites. ${invites.error}', onRetry: () => ref.invalidate(circleInvitesProvider)),
      );
    }
    if (list.isEmpty && _error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[ErrorNotice(text: _error!), const SizedBox(height: 8)],
          for (final invite in list)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(16),
              decoration: AppTheme.cardDecoration(color: AppTokens.mint),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('${invite['inviterName']} invited you to ${invite['circleName']}', style: t.titleMedium?.copyWith(fontSize: 16)),
                  ElevatedButton(
                    onPressed: _busyId == null ? () => _answer(invite, true) : null,
                    child: _busyId == invite['id']
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Accept'),
                  ),
                  OutlinedButton(onPressed: _busyId == null ? () => _answer(invite, false) : null, child: const Text('Decline')),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CircleCard extends ConsumerWidget {
  final Map<String, dynamic> circle;

  const _CircleCard({required this.circle});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final hidden = ref.watch(duressHiddenProvider);
    final members = [
      for (final m in (circle['members'] as List).cast<Map<String, dynamic>>())
        if (!hidden.contains('member:${circle['id']}:${m['userId']}')) m,
    ];
    final code = circle['code'] as String? ?? '';
    final name = circle['name'] as String;
    return Material(
      color: AppTokens.surface,
      borderRadius: BorderRadius.circular(AppTokens.cardRadius),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTokens.cardRadius),
        onTap: () => context.push('/circle/${circle['id']}'),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(name, style: AppFonts.display(const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: AppTokens.ink)))),
                  if (circle['isOwner'] == true) const Tag('Owner'),
                  const SizedBox(width: 4),
                  const Icon(LucideIcons.chevronRight, color: AppTokens.inkMuted),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  AvatarStack(names: [for (final m in members) m['name'] as String]),
                  const SizedBox(width: 10),
                  Text(memberCountText(members.length), style: t.bodyMedium),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Code ', style: t.bodyMedium),
                  SelectableText(code, style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 2, fontSize: 18, color: AppTokens.navy)),
                  TextButton.icon(
                    onPressed: () => copyCode(context, code),
                    icon: const Icon(LucideIcons.copy, size: 18),
                    label: Text('Copy', semanticsLabel: 'Copy code for $name'),
                  ),
                  TextButton.icon(
                    onPressed: () => shareCode(context, name, code),
                    icon: const Icon(LucideIcons.share2, size: 18),
                    label: Text('Share', semanticsLabel: 'Share code for $name'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everyone you share at least one circle with, each once.
class ContactsTab extends ConsumerStatefulWidget {
  const ContactsTab({super.key});

  @override
  ConsumerState<ContactsTab> createState() => _ContactsTabState();
}

class _ContactsTabState extends ConsumerState<ContactsTab> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final contacts = ref.watch(contactsDirectoryProvider);
    final q = _query.trim().toLowerCase();
    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(contactsDirectoryProvider),
      child: _page(context, [
        AsyncListSection(
          value: contacts,
          onRetry: () => ref.invalidate(contactsDirectoryProvider),
          errorText: 'Could not load your contacts.',
          empty: const EmptyState(
            title: 'No contacts yet',
            body: 'People appear here when you share a circle with them.',
            action: _CircleActions(),
          ),
          builder: (items) {
            final shown = q.isEmpty ? items : items.where((c) => (c['name'] as String).toLowerCase().contains(q)).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  decoration: const InputDecoration(labelText: 'Search by name', prefixIcon: Icon(LucideIcons.search)),
                  onChanged: (v) => setState(() => _query = v),
                ),
                const SizedBox(height: 12),
                if (shown.isEmpty) Text('Nobody called "$_query".', style: t.bodyMedium),
                for (final c in shown) _ContactRow(contact: c),
              ],
            );
          },
        ),
      ]),
    );
  }
}

class _ContactRow extends StatelessWidget {
  final Map<String, dynamic> contact;

  const _ContactRow({required this.contact});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final name = contact['name'] as String;
    final phone = (contact['phone'] as String? ?? '').trim();
    final circles = (contact['circles'] as List).cast<Map<String, dynamic>>();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: AppTokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTokens.line),
      ),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/family/person/${contact['userId']}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              InitialAvatar(name: name, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: t.titleMedium),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: [for (final c in circles) Tag(c['name'] as String)]),
                  ],
                ),
              ),
              if (phone.isNotEmpty)
                TextButton.icon(
                  onPressed: () => launchUrl(Uri(scheme: 'tel', path: phone)),
                  icon: const Icon(LucideIcons.phone, size: 18),
                  label: Text('Call', semanticsLabel: 'Call $name'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Navy card that leads to Following: who is on a trip now, or that nobody is.
class _FollowingCard extends ConsumerWidget {
  const _FollowingCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(familyStatusProvider).valueOrNull ?? const <Map<String, dynamic>>[];
    final onTrip = [
      for (final p in list)
        if ((p['trip'] as Map?)?['open'] == true) p
    ];
    final first = onTrip.isEmpty ? null : onTrip.first;
    final name = ((first?['name'] as String?) ?? '').split(' ').first;
    final title = first == null
        ? 'Nobody is on a trip'
        : onTrip.length == 1
            ? '$name is on a trip'
            : '$name and ${onTrip.length - 1} more on trips';
    final body = first == null ? 'Trips your circles share with you show up here.' : personStatusText(first);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.heroDecoration(HeroTone.teal),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Eyebrow('Following now', color: AppTokens.accent),
          const SizedBox(height: 8),
          Row(
            children: [
              if (first != null) ...[
                InitialsAvatar(name: first['name'] as String? ?? '', size: 42),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppFonts.display(const TextStyle(fontSize: 21, fontWeight: FontWeight.w600, color: Colors.white)),
                    ),
                    const SizedBox(height: 2),
                    Text(body, style: const TextStyle(fontSize: 13.5, color: AppTokens.onNavyMuted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => context.go('/following'),
            style: FilledButton.styleFrom(
              backgroundColor: AppTokens.accent,
              foregroundColor: AppTokens.ink,
              minimumSize: const Size.fromHeight(46),
            ),
            child: Text(first != null ? 'See on map' : 'Open following'),
          ),
        ],
      ),
    );
  }
}
