import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../services/web/web_bridge.dart';
import 'app_providers.dart';

/// Everyone who shares their trips with the user, with their current or latest trip.
final familyStatusProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  if (!ref.watch(authProvider).authenticated) return [];
  final res = await ref.read(apiClientProvider).request('GET', '/family/status', timeout: const Duration(seconds: 12));
  return List<Map<String, dynamic>>.from((res['people'] as List?) ?? []);
});

/// Trips of everyone the user follows (open ones and the last 48 hours), each with its events.
final tripActivityProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  if (!ref.watch(authProvider).authenticated) return [];
  final res = await ref.read(apiClientProvider).request('GET', '/family/activity');
  return List<Map<String, dynamic>>.from((res['trips'] as List?) ?? []);
});

class NotificationsState {
  final int unread;
  final List<Map<String, dynamic>> items;

  /// Unread notices that arrived since the last poll; drives the in-app banner.
  final List<Map<String, dynamic>> fresh;

  const NotificationsState({this.unread = 0, this.items = const [], this.fresh = const []});
}

/// Polls /notifications while signed in and the tab is visible. Trip starts, SOS, missed
/// check-ins and arrivals of family members show up here within about 15 seconds.
class NotificationsNotifier extends StateNotifier<NotificationsState> {
  final Ref _ref;
  Timer? _timer;
  final Set<String> _seen = {};
  bool _primed = false;
  int _generation = 0;
  int? _session;

  /// Trouble that is still going on. The server lists these only while the trip is in that state.
  static const _ongoing = {'sos', 'missed_checkin', 'buddy_nudge'};

  static const _interval = Duration(seconds: 15);

  NotificationsNotifier(this._ref) : super(const NotificationsState()) {
    _ref.listen<AuthState>(authProvider, (_, next) => _sync(next.authenticated), fireImmediately: true);
    // Catch up as soon as a hidden tab comes back.
    WebBridge.onPageVisible(() {
      if (mounted && _timer != null) unawaited(refresh());
    });
  }

  void _sync(bool authenticated) {
    // The auth state also changes when a profile or PIN is saved; only a new session starts over.
    final session = authenticated ? _ref.read(apiClientProvider).session : null;
    if (authenticated && session == _session) return;
    _session = session;
    _generation++;
    _timer?.cancel();
    _timer = null;
    _seen.clear();
    _primed = false;
    state = const NotificationsState();
    if (!authenticated) return;
    unawaited(refresh());
    _timer = Timer.periodic(_interval, (_) {
      if (WebBridge.pageVisible) unawaited(refresh());
    });
  }

  Future<void> refresh() async {
    if (!_ref.read(authProvider).authenticated) return;
    final generation = ++_generation;
    try {
      final res = await _ref.read(apiClientProvider).request('GET', '/notifications', timeout: const Duration(seconds: 12));
      if (!mounted || generation != _generation) return;
      final items = List<Map<String, dynamic>>.from((res['notifications'] as List?) ?? []);
      // The first load after sign-in is history, not news, except for trouble that is still going on.
      final fresh = items
          .where((n) => n['read'] != true && !_seen.contains(n['id']) && (_primed || _ongoing.contains(n['kind'])))
          .toList();
      _seen.addAll(items.map((n) => n['id'] as String));
      _primed = true;
      state = NotificationsState(unread: (res['unread'] as num?)?.toInt() ?? 0, items: items, fresh: fresh);
      if (fresh.isNotEmpty) {
        _ref.invalidate(familyStatusProvider);
        _ref.invalidate(tripActivityProvider);
        if (fresh.any((n) => (n['kind'] as String? ?? '').startsWith('circle_'))) {
          _ref.invalidate(circleInvitesProvider);
          _ref.invalidate(circlesProvider);
          _ref.invalidate(contactsDirectoryProvider);
          unawaited(_ref.read(sosRecipientsCacheProvider).refresh());
        }
      }
    } catch (e) {
      // Offline or a server error; the next tick tries again. A dead session signs out via ApiClient.
      debugPrint('Notifications poll failed: $e');
    }
  }

  Future<void> markAllRead() async {
    try {
      await _ref.read(apiClientProvider).request('POST', '/notifications/read');
    } catch (error) {
      debugPrint('Could not mark notices read: $error');
      return;
    }
    if (!mounted) return;
    _generation++;
    state = NotificationsState(
      items: [for (final n in state.items) {...n, 'read': true}],
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final notificationsProvider = StateNotifierProvider<NotificationsNotifier, NotificationsState>(
  (ref) => NotificationsNotifier(ref),
);

/// Opens what a notice is about: the circles, the user's own trip, or the person it came from.
void openNotice(GoRouter router, Map<String, dynamic> notice, String? myId) {
  if ((notice['kind'] as String? ?? '').startsWith('circle_')) {
    router.go('/circle');
  } else if (notice['fromUserId'] == myId) {
    router.go('/live-trip');
  } else {
    router.push('/family/person/${notice['fromUserId']}');
  }
}

/// Pages a tapped push must not replace: an SOS countdown, a check-in and a fake call.
const _keepOpenPaths = {'/sos-countdown', '/checkin', '/fake-call'};

/// Opens what a tapped push is about, the same place its banner would. The push stays in the
/// Alerts list, so nothing is lost when one of the pages above is open.
void openPush(GoRouter router, Map<String, dynamic> data, AuthState auth) {
  final config = router.routerDelegate.currentConfiguration;
  if (_keepOpenPaths.contains(config.lastOrNull?.matchedLocation ?? config.uri.path)) return;
  if (!auth.authenticated) {
    router.go('/login');
  } else if ((data['fromUserId'] as String? ?? '').isNotEmpty) {
    openNotice(router, data, auth.user?['id'] as String?);
  }
}

/// Followers always get a destination, because older apps need one. `hasDestination` is false
/// when it only stands in for a trip started without one.
bool tripHasDestination(Map<String, dynamic> trip) => trip['hasDestination'] != false;

/// "On trip to Library", "Arrived safe at Library", or only the status without a destination.
String tripStatusLine(Map<String, dynamic> trip) {
  final label = trip['statusLabel'] as String? ?? '';
  if (!tripHasDestination(trip)) return label;
  final dest = (trip['destination'] as Map?)?['label'] ?? '';
  return trip['open'] == true ? '$label to $dest' : '$label at $dest';
}

/// Short written status, never color alone.
String personStatusText(Map<String, dynamic> person) {
  final trip = person['trip'] as Map<String, dynamic>?;
  if (trip == null) return 'No trip shared with you';
  return tripStatusLine(trip);
}

String agoText(String? iso) {
  final t = iso == null ? null : DateTime.tryParse(iso);
  if (t == null) return '';
  final d = DateTime.now().difference(t.toLocal());
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

final circleInvitesProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.watch(apiClientProvider).request('GET', '/circles/invites');
  return List<Map<String, dynamic>>.from(res['invites'] as List);
});

/// Every circle the user is in. Owners also get `emailOnly` and `pendingInvites`.
final circlesProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  if (!ref.watch(authProvider).authenticated) return [];
  final res = await ref.read(apiClientProvider).request('GET', '/circles');
  return List<Map<String, dynamic>>.from(res['circles'] as List);
});

/// Everyone the user shares at least one circle with, each once, with the circles they share.
final contactsDirectoryProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  if (!ref.watch(authProvider).authenticated) return [];
  final res = await ref.read(apiClientProvider).request('GET', '/contacts');
  return List<Map<String, dynamic>>.from(res['contacts'] as List);
});

/// After joining, leaving or changing a circle: everything that depends on who is in which.
void refreshCircles(WidgetRef ref) {
  ref.invalidate(circlesProvider);
  ref.invalidate(circleInvitesProvider);
  ref.invalidate(contactsDirectoryProvider);
  ref.invalidate(familyStatusProvider);
  ref.invalidate(tripActivityProvider);
  // Who an SOS reaches changed; the offline SMS fallback needs the new numbers.
  unawaited(ref.read(sosRecipientsCacheProvider).refresh());
}
