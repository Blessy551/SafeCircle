import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final highContrast = ref.watch(highContrastProvider);
    final activeTrip = ref.watch(activeTripProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(s.appName),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: AppTheme.cardDecoration(highContrast: highContrast),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.homeSubtitle,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    if (activeTrip != null) ...[
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTokens.lightGreen,
                          foregroundColor: AppTokens.forest,
                        ),
                        onPressed: () => context.push('/live-trip'),
                        icon: const Icon(LucideIcons.navigation),
                        label: const Text('Return to active trip'),
                      ),
                      const SizedBox(height: 12),
                    ],
                    ElevatedButton.icon(
                      onPressed: () => context.push('/start-trip'),
                      icon: const Icon(LucideIcons.mapPin),
                      label: Text(s.startTrip),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => context.push('/fake-call'),
                icon: const Icon(LucideIcons.phoneCall),
                label: Text(s.fakeCall),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => context.go('/places'),
                icon: const Icon(LucideIcons.shieldCheck),
                label: Text(s.findSafePlaces),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => context.go('/circle'),
                icon: const Icon(LucideIcons.users),
                label: Text(s.myCircle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
