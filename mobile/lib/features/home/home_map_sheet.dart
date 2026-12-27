import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/nav_pill_room.dart';

/// The phone Home: the map fills the top, and everything else sits on a sheet over it. The
/// sheet can be dragged, and also opened and closed with its button.
class HomeMapSheet extends StatefulWidget {
  final Widget map;

  /// Who can see the person right now, in words.
  final String sharingText;
  final bool sharing;
  final bool locating;
  final VoidCallback onCenter;

  /// Share of the height the closed sheet takes.
  final double peek;
  final List<Widget> children;

  const HomeMapSheet({
    super.key,
    required this.map,
    required this.sharingText,
    required this.sharing,
    required this.locating,
    required this.onCenter,
    required this.peek,
    required this.children,
  });

  @override
  State<HomeMapSheet> createState() => _HomeMapSheetState();
}

class _HomeMapSheetState extends State<HomeMapSheet> {
  static const _full = 1.0;

  final _sheet = DraggableScrollableController();
  bool _open = false;

  void _toggle() {
    final target = _open ? widget.peek : _full;
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheet.jumpTo(target);
    } else {
      _sheet.animateTo(target, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    }
  }

  bool _onSheetMoved(DraggableScrollableNotification n) {
    final open = n.extent > (widget.peek + _full) / 2;
    if (open != _open) setState(() => _open = open);
    return false;
  }

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => Stack(
        children: [
          // The map ends where the closed sheet starts, so its credit line stays readable.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: box.maxHeight * (1 - widget.peek),
            child: Semantics(label: 'Map of you and anyone on a trip in your circles', child: widget.map),
          ),
          Positioned(
            top: 8,
            left: 12,
            right: 12,
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _SharingChip(text: widget.sharingText, sharing: widget.sharing),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: widget.locating ? null : widget.onCenter,
                  style: TextButton.styleFrom(
                    backgroundColor: AppTokens.surface,
                    foregroundColor: AppTokens.navy,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    elevation: 2,
                    shadowColor: AppTokens.shadow,
                    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  icon: const Icon(LucideIcons.locateFixed, size: 18),
                  label: Text(widget.locating ? 'Finding you' : 'Center map'),
                ),
              ],
            ),
          ),
          NotificationListener<DraggableScrollableNotification>(
            onNotification: _onSheetMoved,
            child: DraggableScrollableSheet(
              controller: _sheet,
              initialChildSize: widget.peek,
              minChildSize: widget.peek,
              maxChildSize: _full,
              snap: true,
              builder: (context, scroll) => Container(
                clipBehavior: Clip.antiAlias,
                decoration: const BoxDecoration(
                  color: AppTokens.background,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(AppTokens.cardRadius)),
                  boxShadow: [BoxShadow(color: AppTokens.shadow, offset: Offset(0, -4), blurRadius: 16)],
                ),
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: [
                    _Handle(open: _open, onTap: _toggle),
                    for (final child in widget.children) MakeRoomForPill(child: child),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Handle extends StatelessWidget {
  final bool open;
  final VoidCallback onTap;

  const _Handle({required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: AppTokens.navy,
          minimumSize: const Size(160, 48),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        icon: Icon(open ? LucideIcons.chevronDown : LucideIcons.chevronUp, size: 18),
        label: Text(open ? 'Show map' : 'Show my circles'),
      ),
    );
  }
}

class _SharingChip extends StatelessWidget {
  final String text;
  final bool sharing;

  const _SharingChip({required this.text, required this.sharing});

  @override
  Widget build(BuildContext context) {
    final color = sharing ? Colors.white : AppTokens.ink;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: sharing ? AppTokens.navy : AppTokens.surface,
        borderRadius: BorderRadius.circular(99),
        boxShadow: const [BoxShadow(color: AppTokens.shadow, offset: Offset(0, 2), blurRadius: 8)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(sharing ? LucideIcons.radio : LucideIcons.eyeOff, size: 16, color: color),
          const SizedBox(width: 8),
          Flexible(child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color))),
        ],
      ),
    );
  }
}
