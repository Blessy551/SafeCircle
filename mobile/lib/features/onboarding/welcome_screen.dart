import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/safe_circle_logo.dart';
import 'onboarding_state.dart';

class _Page {
  final String eyebrow;
  final String title;
  final String body;
  final Widget art;

  const _Page({required this.eyebrow, required this.title, required this.body, required this.art});
}

/// Three soft pages that say what Safe Circle is before someone signs in for the first
/// time. Skippable at every step; Settings can open them again.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  final _pager = PageController();
  int _page = 0;
  bool _leaving = false;

  static const _pages = [
    _Page(
      eyebrow: 'Welcome',
      title: 'Hi, this is Safe Circle',
      body: 'A calm companion for the journeys you make alone. The people you trust stay close, '
          'even when they are far away.',
      art: _LogoArt(),
    ),
    _Page(
      eyebrow: 'Trips',
      title: 'Your circle travels with you',
      body: 'Start a trip and the people you choose see your route live until you arrive. '
          'If you stop answering check-ins, they find out.',
      art: _IconArt(icon: LucideIcons.route, chips: [
        (LucideIcons.usersRound, 'Your circle'),
        (LucideIcons.clock, 'Check-ins'),
      ]),
    ),
    _Page(
      eyebrow: 'Help',
      title: 'Help is one tap away',
      body: 'Press SOS and your circle gets your location at once. A fake call helps you leave '
          'an awkward moment, and Places shows police and hospitals near you.',
      art: _SosArt(),
    ),
  ];

  bool get _last => _page == _pages.length - 1;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_leaving) return;
    _leaving = true;
    await markWelcomeSeen(ref.read(welcomeSeenProvider.notifier));
    if (!mounted) return;
    if (ref.read(authProvider).authenticated) {
      // Opened again from Settings.
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/home');
      }
    } else {
      context.go('/login');
    }
  }

  void _next() {
    if (_last) {
      _finish();
      return;
    }
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _pager.jumpToPage(_page + 1);
    } else {
      _pager.nextPage(duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.background,
      body: Stack(
        children: [
          Positioned.fill(child: _Haze(pager: _pager)),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
                      child: Row(
                        children: [
                          const BrandMark(),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Safe Circle',
                              style: AppFonts.display(
                                const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppTokens.ink),
                              ),
                            ),
                          ),
                          // Kept in place on the last page so the header does not jump.
                          Visibility(
                            visible: !_last,
                            maintainSize: true,
                            maintainAnimation: true,
                            maintainState: true,
                            child: TextButton(onPressed: _finish, child: const Text('Skip')),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: PageView.builder(
                        controller: _pager,
                        itemCount: _pages.length,
                        onPageChanged: (i) => setState(() => _page = i),
                        itemBuilder: (context, i) => _PageBody(page: _pages[i]),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Dots(index: _page, count: _pages.length),
                          const SizedBox(height: 18),
                          ElevatedButton(
                            onPressed: _next,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTokens.accent,
                              foregroundColor: AppTokens.ink,
                              minimumSize: const Size.fromHeight(54),
                            ),
                            child: Text(_last ? 'Get started' : 'Next'),
                          ),
                        ],
                      ),
                    ),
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

class _PageBody extends StatelessWidget {
  final _Page page;

  const _PageBody({required this.page});

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < 640;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: short ? 12 : 36),
          Center(child: SizedBox.square(dimension: short ? 170 : 220, child: page.art)),
          SizedBox(height: short ? 20 : 36),
          Text(
            page.eyebrow,
            style: const TextStyle(
              fontSize: 13,
              letterSpacing: 0.4,
              fontWeight: FontWeight.w700,
              color: AppTokens.accentDeep,
            ),
          ),
          const SizedBox(height: 8),
          Semantics(
            header: true,
            child: Text(
              page.title,
              style: AppFonts.display(TextStyle(
                fontSize: short ? 28 : 32,
                height: 1.15,
                fontWeight: FontWeight.w600,
                color: AppTokens.ink,
              )),
            ),
          ),
          const SizedBox(height: 12),
          Text(page.body, style: const TextStyle(fontSize: 16, height: 1.5, color: AppTokens.inkMuted)),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

/// Soft blurred shapes in the app's colours that drift a little as the pages turn.
class _Haze extends StatelessWidget {
  final PageController pager;

  const _Haze({required this.pager});

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppTokens.aquaLight, AppTokens.background, AppTokens.mistSoft],
          ),
        ),
        child: AnimatedBuilder(
          animation: pager,
          builder: (context, _) {
            final t = still || !pager.hasClients || !pager.position.haveDimensions ? 0.0 : (pager.page ?? 0);
            return ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 50, sigmaY: 50, tileMode: TileMode.decal),
              child: Stack(
                children: [
                  _blob(left: -80 - t * 30, top: 40, size: 300, color: AppTokens.accent.withValues(alpha: 0.55)),
                  _blob(right: -100 + t * 40, top: 220, size: 320, color: AppTokens.sky.withValues(alpha: 0.35)),
                  _blob(left: 40 + t * 20, bottom: -120, size: 340, color: AppTokens.navy.withValues(alpha: 0.16)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _blob({double? left, double? right, double? top, double? bottom, required double size, required Color color}) {
    return Positioned(
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      child: Container(width: size, height: size, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
    );
  }
}

/// A frosted circle that holds each page's picture.
class _Frost extends StatelessWidget {
  final Widget child;

  const _Frost({required this.child});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.45),
              border: Border.all(color: Colors.white.withValues(alpha: 0.7), width: 1.5),
            ),
            // Scales down rather than overflow with large text settings.
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: child)),
            ),
          ),
        ),
      ),
    );
  }
}

class _LogoArt extends StatelessWidget {
  const _LogoArt();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => _Frost(child: SafeCircleLogo(size: c.maxWidth * 0.52)),
    );
  }
}

class _IconArt extends StatelessWidget {
  final IconData icon;
  final List<(IconData, String)> chips;

  const _IconArt({required this.icon, required this.chips});

  @override
  Widget build(BuildContext context) {
    return _Frost(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(color: AppTokens.navy, shape: BoxShape.circle),
            child: Icon(icon, size: 34, color: AppTokens.accent),
          ),
          const SizedBox(height: 12),
          for (final (chipIcon, label) in chips)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _Chip(icon: chipIcon, label: label),
            ),
        ],
      ),
    );
  }
}

/// SOS is the one place dark red appears, here as in the app.
class _SosArt extends StatelessWidget {
  const _SosArt();

  @override
  Widget build(BuildContext context) {
    return _Frost(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 76,
            height: 76,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppTokens.sosRed,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
            ),
            child: const Text(
              'SOS',
              style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 0.6),
            ),
          ),
          const SizedBox(height: 12),
          const _Chip(icon: LucideIcons.phoneCall, label: 'Fake call'),
          const SizedBox(height: 6),
          const _Chip(icon: LucideIcons.shieldCheck, label: 'Safe places'),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _Chip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppTokens.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppTokens.navy),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTokens.ink)),
        ],
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  final int index;
  final int count;

  const _Dots({required this.index, required this.count});

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 240);
    return Semantics(
      label: 'Page ${index + 1} of $count',
      excludeSemantics: true,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: duration,
              width: i == index ? 24 : 8,
              height: 8,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: i == index ? AppTokens.navy : AppTokens.skyLight.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
        ],
      ),
    );
  }
}
