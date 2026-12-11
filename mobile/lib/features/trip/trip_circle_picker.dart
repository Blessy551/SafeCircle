import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_theme.dart';
import '../circle/circle_parts.dart' show memberCountText;

/// One person who will follow the trip: an account (`user`) or an email-only person.
typedef TripFollower = ({String id, String name, bool isAccount});

/// Everyone in the selected circles except me, each once. Email-only people come only from
/// circles I own, because the server lists them only to the owner.
List<TripFollower> tripFollowers(List<Map<String, dynamic>> circles, Set<String> selected) {
  final out = <String, TripFollower>{};
  for (final c in circles.where((c) => selected.contains(c['id']))) {
    for (final m in (c['members'] as List).cast<Map<String, dynamic>>()) {
      if (m['isYou'] == true) continue;
      out[m['userId'] as String] = (id: m['userId'] as String, name: m['name'] as String, isAccount: true);
    }
    for (final e in ((c['emailOnly'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      out[e['id'] as String] = (id: e['id'] as String, name: e['name'] as String, isAccount: false);
    }
  }
  final list = out.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  return list;
}

/// Why the trip cannot start with this selection, or null.
String? circleSelectionError(List<Map<String, dynamic>> circles, Set<String> selected) {
  if (selected.isEmpty) return 'Pick at least one circle.';
  if (tripFollowers(circles, selected).isEmpty) return 'These circles only have you in them. Invite someone first.';
  return null;
}

String _prefsKey(String userId) => 'tripCircles:$userId';

/// The circles of the last trip that still exist; all circles the first time.
Future<Set<String>> loadDefaultCircles(String? userId, List<String> available) async {
  if (userId != null) {
    final saved = (await SharedPreferences.getInstance()).getStringList(_prefsKey(userId)) ?? const [];
    final still = saved.where(available.contains).toSet();
    if (still.isNotEmpty) return still;
  }
  return available.toSet();
}

Future<void> saveTripCircles(String? userId, Set<String> ids) async {
  if (userId == null) return;
  await (await SharedPreferences.getInstance()).setStringList(_prefsKey(userId), ids.toList());
}

/// "Share this trip with": a chip per circle, who will follow, and an optional buddy.
class TripCirclePicker extends StatefulWidget {
  final List<Map<String, dynamic>> circles;
  final Set<String> selected;
  final String? buddyId;
  final bool showErrors;
  final ValueChanged<Set<String>> onSelectionChanged;
  final ValueChanged<String?> onBuddyChanged;
  final VoidCallback onOpenCircles;

  const TripCirclePicker({
    super.key,
    required this.circles,
    required this.selected,
    required this.buddyId,
    required this.showErrors,
    required this.onSelectionChanged,
    required this.onBuddyChanged,
    required this.onOpenCircles,
  });

  @override
  State<TripCirclePicker> createState() => _TripCirclePickerState();
}

class _TripCirclePickerState extends State<TripCirclePicker> {
  bool _showNames = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final followers = tripFollowers(widget.circles, widget.selected);
    final accounts = followers.where((f) => f.isAccount).toList();
    final error = widget.showErrors ? circleSelectionError(widget.circles, widget.selected) : null;
    final buddy = accounts.any((a) => a.id == widget.buddyId) ? widget.buddyId : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in widget.circles)
              FilterChip(
                label: Text(
                  '${c['name']}  ${(c['members'] as List).length}',
                  semanticsLabel: '${c['name']}, ${memberCountText((c['members'] as List).length)}',
                ),
                tooltip: '${c['name']}, ${memberCountText((c['members'] as List).length)}',
                selected: widget.selected.contains(c['id']),
                selectedColor: AppTokens.mint,
                checkmarkColor: AppTokens.navy,
                onSelected: (on) {
                  final next = {...widget.selected};
                  on ? next.add(c['id'] as String) : next.remove(c['id']);
                  widget.onSelectionChanged(next);
                },
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text('If you press SOS, everyone in all your circles is alerted.', style: t.bodyMedium?.copyWith(fontSize: 14)),
        if (followers.isNotEmpty) ...[
          const SizedBox(height: 10),
          InkWell(
            onTap: () => setState(() => _showNames = !_showNames),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  const Icon(LucideIcons.eye, size: 18, color: AppTokens.navy),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      followers.length == 1 ? '1 person will follow this trip' : '${followers.length} people will follow this trip',
                      style: const TextStyle(fontWeight: FontWeight.w800, color: AppTokens.navy),
                    ),
                  ),
                  Icon(_showNames ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 18, color: AppTokens.navy),
                ],
              ),
            ),
          ),
          if (_showNames)
            Text(
              followers.map((f) => f.isAccount ? f.name : '${f.name} (email only)').join(', '),
              style: t.bodyMedium,
            ),
        ],
        if (accounts.isNotEmpty) ...[
          const SizedBox(height: 14),
          DropdownButtonFormField<String?>(
            key: ValueKey('buddy-$buddy'),
            initialValue: buddy,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Buddy (optional, nudged first)'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('No buddy')),
              for (final a in accounts) DropdownMenuItem<String?>(value: a.id, child: Text(a.name)),
            ],
            onChanged: widget.onBuddyChanged,
          ),
        ],
        if (error != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(LucideIcons.circleAlert, size: 18, color: AppTokens.ink),
                  const SizedBox(width: 6),
                  Expanded(child: Text(error, style: const TextStyle(color: AppTokens.ink, fontWeight: FontWeight.w700, fontSize: 15))),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: widget.onOpenCircles,
              icon: const Icon(LucideIcons.userPlus),
              label: const Text('Go to Circles'),
            ),
          ),
        ],
      ],
    );
  }
}
