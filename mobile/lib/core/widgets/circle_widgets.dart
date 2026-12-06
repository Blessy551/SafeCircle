import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../theme/app_theme.dart';

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).take(2);
  final out = parts.map((p) => p[0].toUpperCase()).join();
  return out.isEmpty ? '?' : out;
}

String roleLabel(Map<String, dynamic> contact) => contact['role'] == 'responder' ? 'Responder' : 'Watcher';

/// Ringed initials avatar, the circle motif from the UI spec.
class InitialAvatar extends StatelessWidget {
  final String name;
  final double size;

  const InitialAvatar({super.key, required this.name, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTokens.accentSoft,
        border: Border.all(color: AppTokens.navy, width: 2),
      ),
      child: Text(
        initialsOf(name),
        style: TextStyle(fontSize: size * 0.36, fontWeight: FontWeight.w800, color: AppTokens.navy),
      ),
    );
  }
}

/// A contact as a pill: avatar, name, role in words, and a labeled Remove.
/// Tapping the pill itself edits the contact when [onEdit] is given.
class ContactPill extends StatelessWidget {
  final Map<String, dynamic> contact;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;
  final bool selected;

  const ContactPill({super.key, required this.contact, this.onEdit, this.onRemove, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final name = (contact['name'] as String?) ?? '';
    return Semantics(
      container: true,
      label: '$name, ${roleLabel(contact)}',
      child: Material(
        color: selected ? AppTokens.mint : AppTokens.surface,
        shape: StadiumBorder(
          side: BorderSide(color: selected ? AppTokens.navy : AppTokens.line, width: 1.5),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onEdit,
          child: Padding(
            padding: EdgeInsets.fromLTRB(6, 6, onRemove == null ? 16 : 6, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InitialAvatar(name: name),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppTokens.ink),
                      ),
                      Text(
                        roleLabel(contact),
                        style: const TextStyle(fontSize: 13, color: AppTokens.inkMuted, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                if (onRemove != null) ...[
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: onRemove,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTokens.inkMuted,
                      minimumSize: const Size(48, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: const StadiumBorder(),
                      textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    icon: const Icon(LucideIcons.x, size: 16),
                    label: Text('Remove', semanticsLabel: 'Remove $name'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String watchingText(int count) => switch (count) {
      0 => 'No one watching yet',
      1 => '1 person watching',
      _ => '$count people watching',
    };

/// "3 people watching" with an eye icon.
class WatchingBadge extends StatelessWidget {
  final int count;

  const WatchingBadge({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: count == 0 ? AppTokens.accentSoft : AppTokens.mint,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(count == 0 ? LucideIcons.eyeOff : LucideIcons.eye, size: 16, color: AppTokens.navy),
          const SizedBox(width: 6),
          Text(
            watchingText(count),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppTokens.navy),
          ),
        ],
      ),
    );
  }
}
