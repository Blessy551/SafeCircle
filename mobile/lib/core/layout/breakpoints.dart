import 'package:flutter/widgets.dart';

/// App-wide breakpoints: mobile below 600, tablet 600 to 1024, desktop above.
enum ScreenSize { mobile, tablet, desktop }

ScreenSize screenSizeFor(double width) {
  if (width < 600) return ScreenSize.mobile;
  if (width <= 1024) return ScreenSize.tablet;
  return ScreenSize.desktop;
}

extension ScreenSizeContext on BuildContext {
  ScreenSize get screenSize => screenSizeFor(MediaQuery.sizeOf(this).width);
  bool get isMobile => screenSize == ScreenSize.mobile;
  bool get isDesktop => screenSize == ScreenSize.desktop;
}

/// Centres page content and caps its width so wide screens do not stretch it.
class PageWidth extends StatelessWidget {
  final double maxWidth;
  final Widget child;

  const PageWidth({super.key, required this.child, this.maxWidth = 1200});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
    );
  }
}
