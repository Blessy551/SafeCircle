import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Every in-app Back goes Home. It never pops, so it works after a reload or a deep link too.
void goHome(BuildContext context) => context.go('/home');

/// AppBar leading arrow for pages that may have nothing under them to pop.
class BackHomeButton extends StatelessWidget {
  const BackHomeButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.arrow_back),
      tooltip: 'Back to Home',
      onPressed: () => goHome(context),
    );
  }
}

/// System back (Android) and browser back on a page go Home instead of popping.
class BackGoesHome extends StatelessWidget {
  final Widget child;

  const BackGoesHome({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) goHome(context);
      },
      child: child,
    );
  }
}
