import 'dart:ui' show PathMetric;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import 'landing_motion.dart';

/// Landing palette, the same as the app: deep teal with mint tints on the pale page.
class _C {
  static const teal = AppTokens.navy;
  static const tealDeep = Color(0xFF1A2538);
  static const tealSoft = AppTokens.mint;
  static const tealLine = AppTokens.mintDeep;
  static const page = AppTokens.background;
  static const card = Colors.white;
  static const ink = AppTokens.ink;
  static const muted = AppTokens.inkMuted;
  static const line = AppTokens.line;
  static const shadow = AppTokens.shadow;
}

TextStyle _serif(double size, {Color color = _C.ink, double height = 1.1}) {
  return GoogleFonts.fraunces(fontSize: size, fontWeight: FontWeight.w600, color: color, height: height);
}

TextStyle _inter(double size,
    {FontWeight weight = FontWeight.w400, Color color = _C.ink, double height = 1.5, double spacing = 0}) {
  return GoogleFonts.inter(fontSize: size, fontWeight: weight, color: color, height: height, letterSpacing: spacing);
}

const _cardShadow = [BoxShadow(color: _C.shadow, offset: Offset(0, 6), blurRadius: 24)];
const _cardShadowRaised = [BoxShadow(color: Color(0x2425344F), offset: Offset(0, 14), blurRadius: 32)];
const _hoverDuration = Duration(milliseconds: 200);

Duration _stagger(int i) => Duration(milliseconds: 100 * i);

class _Feature {
  final IconData icon;
  final String title;
  final String body;
  final bool sos;
  const _Feature(this.icon, this.title, this.body, {this.sos = false});
}

const _steps = [
  _Feature(LucideIcons.navigation, 'Start a trip', 'Pick where you are going and when you expect to arrive.'),
  _Feature(
      LucideIcons.users, 'Share with your circle', 'Your trusted people follow your route live until you get there.'),
  _Feature(LucideIcons.circleCheck, 'Check in safely', 'Tap once when you arrive so everyone knows you made it.'),
];

const _features = [
  _Feature(LucideIcons.route, 'Trip sharing', 'Send a live map link of your journey to the people you choose.'),
  _Feature(LucideIcons.heartHandshake, 'Trusted circle',
      'Keep the family and friends who should hear from you first in one place.'),
  _Feature(LucideIcons.clipboardCheck, 'Safety check-in',
      'Confirm you are okay on arrival, with a gentle nudge if you forget.'),
  _Feature(LucideIcons.siren, 'SOS alert', 'Alert your whole circle with your live location in one action.', sos: true),
  _Feature(LucideIcons.mapPin, 'Nearby places', 'Find hospitals, police stations and pharmacies close to you.'),
  _Feature(
      LucideIcons.smartphone, 'Shake-to-SOS', 'Shake your phone to start an SOS when you cannot reach the screen.'),
];

class LandingScreen extends ConsumerStatefulWidget {
  const LandingScreen({super.key});

  @override
  ConsumerState<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends ConsumerState<LandingScreen> {
  final _howKey = GlobalKey();
  final _featuresKey = GlobalKey();

  bool get _signedIn => ref.read(authProvider).authenticated;

  void _startTrip() {
    if (_signedIn) {
      context.go(ref.read(activeTripProvider) != null ? '/live-trip' : '/start-trip');
    } else {
      context.go('/login');
    }
  }

  void _openApp() => context.go(_signedIn ? '/home' : '/login');

  void _scrollTo(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 500), curve: Curves.easeInOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(authProvider).authenticated;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 600;
    const navHeight = 72.0;
    final sectionMin = (size.height - navHeight).clamp(520.0, double.infinity);

    return Scaffold(
      backgroundColor: _C.page,
      body: SafeArea(
        child: Column(
          children: [
            _NavBar(
              height: navHeight,
              compact: compact,
              signedIn: signedIn,
              onHow: () => _scrollTo(_howKey),
              onFeatures: () => _scrollTo(_featuresKey),
              onOpenApp: _openApp,
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    _Section(
                      minHeight: sectionMin,
                      child: _Hero(screen: context.screenSize, onStart: _startTrip, onHow: () => _scrollTo(_howKey)),
                    ),
                    _Section(
                      key: _howKey,
                      minHeight: sectionMin,
                      color: _C.tealSoft.withValues(alpha: 0.45),
                      child: const _HowItWorks(),
                    ),
                    _Section(
                      key: _featuresKey,
                      minHeight: sectionMin,
                      child: _Features(onStart: _startTrip),
                    ),
                    _Footer(
                      signedIn: signedIn,
                      onStart: _startTrip,
                      onOpenApp: _openApp,
                      onHow: () => _scrollTo(_howKey),
                      onFeatures: () => _scrollTo(_featuresKey),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-width band, content centred and capped at 1160px.
class _Section extends StatelessWidget {
  final double minHeight;
  final Color? color;
  final Widget child;

  const _Section({super.key, required this.minHeight, required this.child, this.color});

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Container(
      width: double.infinity,
      color: color,
      constraints: BoxConstraints(minHeight: minHeight),
      alignment: Alignment.center,
      padding: EdgeInsets.symmetric(horizontal: compact ? 20 : 40, vertical: compact ? 48 : 72),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1160), child: child),
    );
  }
}

class _NavBar extends StatelessWidget {
  final double height;
  final bool compact;
  final bool signedIn;
  final VoidCallback onHow;
  final VoidCallback onFeatures;
  final VoidCallback onOpenApp;

  const _NavBar({
    required this.height,
    required this.compact,
    required this.signedIn,
    required this.onHow,
    required this.onFeatures,
    required this.onOpenApp,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: _C.page,
        border: Border(bottom: BorderSide(color: _C.line)),
      ),
      padding: EdgeInsets.symmetric(horizontal: compact ? 20 : 40),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1160),
          child: Row(
            children: [
              const Flexible(child: _BrandMark()),
              const SizedBox(width: 12),
              const Spacer(),
              if (!compact) ...[
                _NavLink(label: 'How it works', onTap: onHow),
                const SizedBox(width: 8),
                _NavLink(label: 'Features', onTap: onFeatures),
                const SizedBox(width: 16),
              ],
              OutlinedButton(
                onPressed: onOpenApp,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _C.teal,
                  backgroundColor: Colors.transparent,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  side: const BorderSide(color: _C.tealLine, width: 1.5),
                  textStyle: _inter(15, weight: FontWeight.w600),
                ),
                child: Text(signedIn ? 'Open app' : 'Sign in'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  final Color color;
  const _BrandMark({this.color = _C.ink});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const BrandMark(size: 34),
        const SizedBox(width: 10),
        Flexible(
          child: Text('Safe Circle',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _serif(20, color: color)),
        ),
      ],
    );
  }
}

class _NavLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final Color color;
  const _NavLink({required this.label, required this.onTap, this.color = _C.muted});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        textStyle: _inter(15, weight: FontWeight.w500),
      ),
      child: Text(label),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;
  final bool large;
  final bool amber;
  const _PrimaryButton({required this.label, required this.onPressed, this.large = false, this.amber = false});

  @override
  Widget build(BuildContext context) {
    return Hoverable(
      builder: (context, hovered) => AnimatedScale(
        scale: hovered ? 1.03 : 1,
        duration: _hoverDuration,
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: _hoverDuration,
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
            boxShadow: [
              BoxShadow(
                color: _C.teal.withValues(alpha: hovered ? 0.34 : 0.18),
                offset: Offset(0, hovered ? 10 : 4),
                blurRadius: hovered ? 24 : 12,
              ),
            ],
          ),
          child: _button(),
        ),
      ),
    );
  }

  Widget _button() {
    return ElevatedButton.icon(
      onPressed: onPressed,
      iconAlignment: IconAlignment.end,
      icon: const Icon(LucideIcons.arrowRight, size: 20),
      label: Text(label),
      style: ElevatedButton.styleFrom(
        backgroundColor: amber ? AppTokens.accent : _C.teal,
        foregroundColor: amber ? _C.ink : Colors.white,
        minimumSize: Size(48, large ? 54 : 50),
        padding: EdgeInsets.symmetric(horizontal: large ? 30 : 22),
        textStyle: _inter(large ? 17 : 16, weight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.fieldRadius)),
        elevation: 0,
      ).copyWith(
        overlayColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.12)),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  final ScreenSize screen;
  final VoidCallback onStart;
  final VoidCallback onHow;
  const _Hero({required this.screen, required this.onStart, required this.onHow});

  @override
  Widget build(BuildContext context) {
    final compact = screen == ScreenSize.mobile;
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Reveal(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(99)),
            child: Text('Safety companion for students',
                style: _inter(13, weight: FontWeight.w600, color: _C.tealDeep, height: 1.2)),
          ),
        ),
        const SizedBox(height: 20),
        Reveal(
          from: const Offset(-28, 0),
          delay: const Duration(milliseconds: 80),
          duration: const Duration(milliseconds: 500),
          child: Text(
            'Get there together.',
            style: _serif(
              switch (screen) { ScreenSize.mobile => 36, ScreenSize.tablet => 52, ScreenSize.desktop => 68 },
              height: 1.05,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Reveal(
          from: Offset.zero,
          delay: const Duration(milliseconds: 280),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Text(
              'Start a trip, keep your people in the loop, and have help close by when you need it.',
              style: _inter(compact ? 15 : 19, color: _C.ink.withValues(alpha: 0.75), height: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 32),
        Reveal(
          from: const Offset(0, 12),
          delay: const Duration(milliseconds: 460),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _PrimaryButton(label: 'Get started', onPressed: onStart, large: true, amber: true),
              _NavLink(label: 'See how it works', onTap: onHow, color: _C.teal),
            ],
          ),
        ),
      ],
    );

    final heroCopy = Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 20 : 36),
      decoration: AppTheme.heroDecoration(HeroTone.aqua),
      child: Stack(
        children: [
          const Positioned(top: 0, right: 0, child: KolamMotif(size: 48, color: AppTokens.navy)),
          copy,
        ],
      ),
    );

    const art = Reveal(
      from: Offset(0, 24),
      delay: Duration(milliseconds: 200),
      duration: Duration(milliseconds: 500),
      child: FloatBob(child: _HeroArt()),
    );

    // Side by side only on desktop; phones and tablets stack the art below.
    if (screen != ScreenSize.desktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heroCopy,
          SizedBox(height: compact ? 32 : 40),
          Center(child: SizedBox(width: compact ? 300 : 420, child: art)),
        ],
      );
    }
    return Row(
      children: [
        Expanded(flex: 11, child: heroCopy),
        const SizedBox(width: 48),
        const Expanded(flex: 9, child: art),
      ],
    );
  }
}

/// Rings for the circle, a dashed route through it, and members around the edge.
class _HeroArt extends StatelessWidget {
  const _HeroArt();

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: AspectRatio(
        aspectRatio: 1,
        child: Stack(
          children: [
            const Positioned.fill(child: CustomPaint(painter: _RingsPainter())),
            const Align(alignment: Alignment(-0.78, -0.62), child: _Member(icon: LucideIcons.heartHandshake)),
            const Align(alignment: Alignment(0.86, -0.12), child: _Member(icon: LucideIcons.house)),
            const Align(alignment: Alignment(-0.30, 0.90), child: _Member(icon: LucideIcons.userCheck)),
            Align(
              alignment: const Alignment(0.62, 0.66),
              child: _StatusChip(
                icon: LucideIcons.circleCheck,
                title: 'Arrived safely',
                subtitle: 'Shared with 3 people',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Member extends StatelessWidget {
  final IconData icon;
  const _Member({required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: _C.card,
        shape: BoxShape.circle,
        border: Border.all(color: _C.tealLine, width: 2),
        boxShadow: _cardShadow,
      ),
      child: Icon(icon, color: _C.teal, size: 22),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  const _StatusChip({required this.icon, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
      decoration: BoxDecoration(
        color: _C.card,
        borderRadius: BorderRadius.circular(16),
        boxShadow: _cardShadow,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(color: _C.tealSoft, shape: BoxShape.circle),
            child: Icon(icon, color: _C.teal, size: 18),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: _inter(14, weight: FontWeight.w700, height: 1.25)),
                Text(subtitle, style: _inter(12, color: _C.muted, height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RingsPainter extends CustomPainter {
  const _RingsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;

    canvas.drawCircle(c, r * 0.94, Paint()..color = _C.tealSoft.withValues(alpha: 0.55));
    canvas.drawCircle(c, r * 0.68, Paint()..color = _C.tealSoft);
    canvas.drawCircle(c, r * 0.40, Paint()..color = _C.tealLine.withValues(alpha: 0.7));
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = _C.tealLine;
    canvas.drawCircle(c, r * 0.94, ring);
    canvas.drawCircle(c, r * 0.68, ring);

    final start = Offset(size.width * 0.20, size.height * 0.78);
    final end = Offset(size.width * 0.74, size.height * 0.28);
    final route = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(size.width * 0.30, size.height * 0.40, size.width * 0.62, size.height * 0.66, end.dx, end.dy);

    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = _C.teal;
    for (final PathMetric m in route.computeMetrics()) {
      for (double d = 0; d < m.length; d += 16) {
        canvas.drawPath(m.extractPath(d, (d + 8).clamp(0, m.length)), dash);
      }
    }

    canvas.drawCircle(start, 10, Paint()..color = _C.card);
    canvas.drawCircle(
        start,
        10,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = _C.teal);

    canvas.drawCircle(end, 22, Paint()..color = _C.teal.withValues(alpha: 0.18));
    canvas.drawCircle(end, 13, Paint()..color = _C.teal);
    canvas.drawCircle(end, 5, Paint()..color = _C.card);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _SectionHeading extends StatelessWidget {
  final String eyebrow;
  final String title;
  final String body;
  const _SectionHeading({required this.eyebrow, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Reveal(
      child: Column(
        children: [
          Text(eyebrow.toUpperCase(),
              style: _inter(13, weight: FontWeight.w700, color: _C.teal, spacing: 1.4, height: 1.2)),
          const SizedBox(height: 12),
          Text(title,
              textAlign: TextAlign.center,
              style: _serif(compact ? 28 : 44, height: 1.1)),
          const SizedBox(height: 14),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Text(body, textAlign: TextAlign.center, style: _inter(compact ? 16 : 17, color: _C.muted)),
          ),
        ],
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  final IconData icon;
  final bool sos;
  const _IconBadge({required this.icon, this.sos = false});

  @override
  Widget build(BuildContext context) {
    final fg = sos ? AppTokens.sosRed : _C.teal;
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: sos ? AppTokens.sosRed.withValues(alpha: 0.08) : _C.tealSoft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Icon(icon, color: fg, size: 24),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 860;
    final cards = [
      for (var i = 0; i < _steps.length; i++)
        Reveal(delay: _stagger(i), child: _StepCard(index: i + 1, step: _steps[i])),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _SectionHeading(
          eyebrow: 'How it works',
          title: 'Three steps, every trip.',
          body: 'No setup screens to dig through. Tell us where you are headed and your circle takes it from there.',
        ),
        const SizedBox(height: 48),
        if (compact)
          Column(
            children: [
              for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 16), child: c),
            ],
          )
        else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) const SizedBox(width: 20),
                  Expanded(child: cards[i]),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _StepCard extends StatelessWidget {
  final int index;
  final _Feature step;
  const _StepCard({required this.index, required this.step});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: _C.card,
        borderRadius: BorderRadius.circular(24),
        boxShadow: _cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconBadge(icon: step.icon),
              const Spacer(),
              Text('0$index', style: _inter(28, weight: FontWeight.w800, color: _C.tealLine, height: 1)),
            ],
          ),
          const SizedBox(height: 24),
          Text(step.title, style: _inter(20, weight: FontWeight.w700, height: 1.3)),
          const SizedBox(height: 8),
          Text(step.body, style: _inter(16, color: _C.muted)),
        ],
      ),
    );
  }
}

class _Features extends StatelessWidget {
  final VoidCallback onStart;
  const _Features({required this.onStart});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth >= 960 ? 3 : (box.maxWidth >= 600 ? 2 : 1);
      const gap = 20.0;
      final cardWidth = (box.maxWidth - gap * (cols - 1)) / cols;

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _SectionHeading(
            eyebrow: 'Features',
            title: 'Everything your trip needs.',
            body: 'Quiet when things are fine, quick when they are not.',
          ),
          const SizedBox(height: 48),
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (var i = 0; i < _features.length; i++)
                SizedBox(
                  width: cardWidth,
                  child: Reveal(delay: _stagger(cols == 1 ? 0 : i), child: _FeatureCard(feature: _features[i])),
                ),
            ],
          ),
          const SizedBox(height: 48),
          Reveal(child: _PrimaryButton(label: 'Start a trip', onPressed: onStart)),
        ],
      );
    });
  }
}

class _FeatureCard extends StatelessWidget {
  final _Feature feature;
  const _FeatureCard({required this.feature});

  @override
  Widget build(BuildContext context) {
    return Hoverable(builder: (context, hovered) => _card(hovered));
  }

  Widget _card(bool hovered) {
    return AnimatedContainer(
      duration: _hoverDuration,
      curve: Curves.easeOut,
      transform: Matrix4.translationValues(0, hovered ? -4 : 0, 0),
      constraints: const BoxConstraints(minHeight: 200),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: _C.card,
        borderRadius: BorderRadius.circular(AppTokens.cardRadius),
        border: Border.all(color: hovered ? _C.tealLine : _C.line),
        boxShadow: hovered ? _cardShadowRaised : _cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IconBadge(icon: feature.icon, sos: feature.sos),
          const SizedBox(height: 20),
          Text(feature.title, style: _inter(18, weight: FontWeight.w700, height: 1.3)),
          const SizedBox(height: 6),
          Text(feature.body, style: _inter(16, color: _C.muted)),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final bool signedIn;
  final VoidCallback onStart;
  final VoidCallback onOpenApp;
  final VoidCallback onHow;
  final VoidCallback onFeatures;

  const _Footer({
    required this.signedIn,
    required this.onStart,
    required this.onOpenApp,
    required this.onHow,
    required this.onFeatures,
  });

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    const linkColor = AppTokens.onNavyMuted;

    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const _BrandMark(color: Colors.white),
        const SizedBox(height: 20),
        Text('Your circle. Your journey.',
            style:
                _inter(compact ? 20 : 32, weight: FontWeight.w800, color: Colors.white, height: 1.2, spacing: compact ? 0 : -0.8)),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            'SafeCircle is a safety companion for students. Share your trips with the people you trust and reach help fast if something feels wrong.',
            style: _inter(15, color: linkColor),
          ),
        ),
      ],
    );

    Widget linkColumn(String heading, List<(String, VoidCallback)> links) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(heading.toUpperCase(),
              style: _inter(12, weight: FontWeight.w700, color: Colors.white, spacing: 1.2, height: 1.2)),
          const SizedBox(height: 8),
          for (final (label, onTap) in links)
            Transform.translate(
                offset: const Offset(-12, 0), child: _NavLink(label: label, onTap: onTap, color: linkColor)),
        ],
      );
    }

    final links = Wrap(
      spacing: 56,
      runSpacing: 24,
      children: [
        linkColumn('Product', [('How it works', onHow), ('Features', onFeatures)]),
        linkColumn('Get started', [
          ('Start a trip', onStart),
          (signedIn ? 'Open app' : 'Sign in', onOpenApp),
        ]),
        linkColumn('Your data', [
          ('Privacy policy', () => context.go('/privacy')),
          ('Delete account', () => context.go('/delete-account')),
        ]),
      ],
    );

    return Container(
      width: double.infinity,
      color: _C.tealDeep,
      padding: EdgeInsets.fromLTRB(compact ? 20 : 40, compact ? 48 : 72, compact ? 20 : 40, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1160),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (compact) ...[about, const SizedBox(height: 40), links] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Expanded(child: about), const SizedBox(width: 48), links],
                ),
              const SizedBox(height: 48),
              Container(height: 1, color: Colors.white.withValues(alpha: 0.15)),
              const SizedBox(height: 20),
              Text('${DateTime.now().year} SafeCircle', style: _inter(13, color: linkColor)),
            ],
          ),
        ),
      ),
    );
  }
}
