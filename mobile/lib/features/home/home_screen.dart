import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/ui_kit.dart';
import '../trip/trip_actions.dart';
import '../trip/trip_status_card.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    // Family status changes often during a trip; keep the cards fresh while Home is open.
    _refresh = Timer.periodic(const Duration(seconds: 15), (_) => ref.invalidate(familyStatusProvider));
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final activeTrip = ref.watch(activeTripProvider);
    final user = ref.watch(authProvider).user;
    final firstName = ((user?['name'] as String?) ?? '').split(' ').first;
    final isDemo = ((user?['email'] as String?) ?? '').endsWith('@demo.safecircle.local');
    final size = context.screenSize;

    final greeting = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (firstName.isNotEmpty) Text('Hi $firstName', style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 4),
              const AccentHeadline(lead: 'Your safe trip starts', accent: 'Now'),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _AlertsButton(unread: ref.watch(notificationsProvider).unread),
      ],
    );

    final hero = Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.heroDecoration(),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  activeTrip != null ? 'Trip in progress' : s.startTrip,
                  style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text(
                  activeTrip != null ? 'Your circle can see where you are.' : s.homeSubtitle,
                  style: const TextStyle(color: Color(0xFFD6E0EC), fontSize: 16, height: 1.4),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: () => context.go(activeTrip != null ? '/live-trip' : '/start-trip'),
                  child: Text(activeTrip != null ? 'Return to active trip' : s.startTrip),
                ),
              ],
            ),
          ),
          if (size != ScreenSize.mobile || MediaQuery.sizeOf(context).width >= 360) ...[
            const SizedBox(width: 16),
            RingBadge(
              icon: activeTrip != null ? LucideIcons.navigation : LucideIcons.shieldCheck,
              size: size == ScreenSize.mobile ? 60 : 76,
            ),
          ],
        ],
      ),
    );

    final tripArea = activeTrip != null
        ? TripStatusCard(
            trip: activeTrip,
            arrivedLabel: s.markArrivedSafe,
            onArrived: () => markTripArrived(context, ref),
            onOpen: () => context.go('/live-trip'),
          )
        : EmptyState(title: s.noActiveTrip, body: 'Your trip status and arrival countdown will show here.');

    final quickActions = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Quick actions'),
        Row(
          children: [
            Expanded(
              child: FeatureTile(
                title: s.fakeCall,
                subtitle: 'A call to step away',
                icon: LucideIcons.phoneCall,
                onTap: () => context.push('/fake-call'),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: FeatureTile(
                title: s.findSafePlaces,
                subtitle: 'Open places near you',
                icon: LucideIcons.shieldCheck,
                onTap: () => context.go('/places'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: FeatureTile(
                title: s.myCircle,
                subtitle: 'Who follows your trips',
                icon: LucideIcons.users,
                height: 150,
                onTap: () => context.go('/circle'),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: isDemo
                  ? FeatureTile(
                      title: 'Test scenarios',
                      subtitle: 'Try SOS, check-ins',
                      icon: LucideIcons.flaskConical,
                      color: AppTokens.accentSoft,
                      height: 150,
                      onTap: () => context.push('/demo'),
                    )
                  : FeatureTile(
                      title: s.navSettings,
                      subtitle: 'Shake, PIN, language',
                      icon: LucideIcons.settings,
                      height: 150,
                      onTap: () => context.go('/settings'),
                    ),
            ),
          ],
        ),
      ],
    );

    final family = _FamilySection(
      people: ref.watch(familyStatusProvider),
      onRetry: () => ref.invalidate(familyStatusProvider),
    );

    final Widget content;
    if (size == ScreenSize.desktop) {
      content = PageWidth(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [greeting, const SizedBox(height: 20), hero, const SizedBox(height: 16), tripArea],
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [family, quickActions]),
            ),
          ],
        ),
      );
    } else {
      content = PageWidth(
        maxWidth: 720,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            greeting,
            const SizedBox(height: 20),
            hero,
            const SizedBox(height: 16),
            tripArea,
            family,
            quickActions,
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        size == ScreenSize.mobile ? 16 : 24,
        20,
        size == ScreenSize.mobile ? 16 : 24,
        size == ScreenSize.mobile ? 24 : 120,
      ),
      child: content,
    );
  }
}


class _AlertsButton extends StatelessWidget {
  final int unread;

  const _AlertsButton({required this.unread});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: unread > 0 ? '$unread new notifications' : 'Notifications',
      child: Material(
        color: unread > 0 ? AppTokens.accent : AppTokens.surface,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => context.push('/notifications'),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(LucideIcons.bell, color: AppTokens.navy, size: 20),
                const SizedBox(width: 6),
                Text(
                  unread > 0 ? '$unread new' : 'Alerts',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppTokens.ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Live status of everyone who shares their trips with this user.
class _FamilySection extends StatelessWidget {
  final AsyncValue<List<Map<String, dynamic>>> people;
  final VoidCallback onRetry;

  const _FamilySection({required this.people, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final list = people.valueOrNull ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: SectionTitle('Family')),
            TextButton(
              onPressed: () => context.go('/following'),
              child: const Text(
                'Following',
                style: TextStyle(color: AppTokens.navy, fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ),
            TextButton(
              onPressed: () => context.push('/family'),
              child: const Text(
                'Manage',
                style: TextStyle(color: AppTokens.navy, fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ),
          ],
        ),
        if (people.hasError && list.isEmpty)
          Material(
            color: AppTokens.surface,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Could not load your family\'s trips. ${people.error}', style: t.bodyMedium),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(LucideIcons.rotateCcw),
                    label: const Text('Try again'),
                  ),
                ],
              ),
            ),
          )
        else if (list.isEmpty)
          Material(
            color: AppTokens.surface,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => context.push('/family'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  people.isLoading
                      ? 'Loading family...'
                      : 'Nobody shares trips with you yet. Create a family or join one with a code.',
                  style: t.bodyMedium,
                ),
              ),
            ),
          )
        else
          for (final p in list) ...[
            _PersonCard(person: p),
            const SizedBox(height: 10),
          ],
      ],
    );
  }
}

class _PersonCard extends StatelessWidget {
  final Map<String, dynamic> person;

  const _PersonCard({required this.person});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final trip = person['trip'] as Map<String, dynamic>?;
    final status = trip?['status'] as String?;
    final sos = status == 'sos';
    final needsHelp = sos || status == 'alert';
    final open = trip?['open'] == true;
    final name = person['name'] as String? ?? '';
    final initials = name.split(' ').where((w) => w.isNotEmpty).take(2).map((w) => w[0]).join();
    final last = trip?['lastLocation'] as Map?;

    final Color bg = sos ? AppTokens.sosRed : needsHelp ? AppTokens.navy : open ? AppTokens.mint : AppTokens.surface;
    final Color fg = needsHelp ? Colors.white : AppTokens.ink;

    return Semantics(
      button: true,
      label: '$name. ${personStatusText(person)}',
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => context.push('/family/person/${person['userId']}'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppTokens.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: open ? AppTokens.accent : AppTokens.line, width: 3),
                  ),
                  child: Text(initials, style: const TextStyle(fontWeight: FontWeight.w800, color: AppTokens.navy)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: t.titleMedium?.copyWith(color: fg)),
                      Text(
                        personStatusText(person),
                        style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      if (open && last != null)
                        Text(
                          'Updated ${agoText(last['ts'] as String?)}',
                          style: TextStyle(color: needsHelp ? Colors.white70 : AppTokens.inkMuted, fontSize: 13),
                        ),
                    ],
                  ),
                ),
                Icon(LucideIcons.chevronRight, color: needsHelp ? Colors.white : AppTokens.navy),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
