import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Red double-ring SOS button. With [pulse] a soft ring expands from it;
/// the pulse is off when the platform asks for reduced motion.
class SosButton extends StatefulWidget {
  final VoidCallback onPressed;
  final bool pulse;

  const SosButton({super.key, required this.onPressed, this.pulse = false});

  @override
  State<SosButton> createState() => _SosButtonState();
}

class _SosButtonState extends State<SosButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(SosButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final animate = widget.pulse && !MediaQuery.disableAnimationsOf(context);
    if (animate && !_c.isAnimating) {
      _c.repeat();
    } else if (!animate && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final button = Container(
      width: 84,
      height: 84,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTokens.background,
        border: Border.all(color: AppTokens.sosRed, width: 3),
        boxShadow: const [
          BoxShadow(color: AppTokens.shadow, offset: Offset(0, 6), blurRadius: 16),
        ],
      ),
      child: Material(
        color: AppTokens.sosRed,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: widget.onPressed,
          child: const Center(
            child: Text(
              'SOS',
              style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 1),
            ),
          ),
        ),
      ),
    );

    // container: the button gets its own node. Without it, over the trip runtime's Stack (which
    // sits above the navigator) the label and tap action merged into the node for the whole
    // screen, so a screen reader announced every page as the SOS button.
    return Semantics(
      container: true,
      button: true,
      label: 'Send SOS alert to your circle',
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: SizedBox(
        width: 84,
        height: 84,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (widget.pulse)
              AnimatedBuilder(
                animation: _c,
                builder: (context, _) {
                  final t = Curves.easeOut.transform(_c.value);
                  return IgnorePointer(
                    child: Transform.scale(
                      scale: 1 + 0.45 * t,
                      child: Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTokens.sosRed.withValues(alpha: 0.28 * (1 - t)),
                        ),
                      ),
                    ),
                  );
                },
              ),
            button,
          ],
        ),
      ),
    );
  }
}
