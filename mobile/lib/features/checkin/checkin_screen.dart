import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../trip/trip_actions.dart';
import 'checkin_panel.dart';

/// Full-page check-in, opened from the demo screen. During a trip the same
/// panel also appears as a modal over any screen (see TripRuntime).
class CheckinScreen extends ConsumerWidget {
  const CheckinScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Safety check-in')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: CheckinPanel(
                onSafe: () => markTripArrived(context, ref),
                onAnswered: (answer) {
                  switch (answer) {
                    case 'safe':
                      context.go('/home');
                    case 'help':
                      context.go('/sos-countdown');
                    default:
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/home');
                      }
                  }
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
