import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// First-launch welcome and guided tour: each shows once per device and can be replayed from Settings.
class OnboardingKeys {
  static const welcomeSeen = 'onboarding.welcomeSeen';
  static const tourSeen = 'onboarding.tourSeen';
}

/// True once the welcome pages were seen on this device. Starts true so that a device whose
/// storage cannot be read goes straight to sign-in; main() sets the stored value before the first frame.
final welcomeSeenProvider = StateProvider<bool>((ref) => true);

/// Reads the stored flag. A failure counts as seen, so nobody is held on the welcome pages.
Future<bool> readWelcomeSeen() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(OnboardingKeys.welcomeSeen) ?? false;
  } catch (e) {
    debugPrint('Could not read the welcome flag: $e');
    return true;
  }
}

Future<void> markWelcomeSeen(StateController<bool> seen) async {
  seen.state = true;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(OnboardingKeys.welcomeSeen, true);
  } catch (e) {
    debugPrint('Could not save the welcome flag: $e');
  }
}

/// The Android app opens on the welcome pages the first time, before sign-in. The website has
/// its landing page for that, so it never redirects there.
bool shouldShowWelcome({required bool isWeb, required bool authenticated, required bool welcomeSeen}) =>
    !isWeb && !authenticated && !welcomeSeen;

/// Whether the guided tour is running. The tour overlay (TourHost) decides which stops are
/// on screen and ends the tour itself.
class TourController extends StateNotifier<bool> {
  TourController() : super(false);

  /// Starts the tour the first time someone reaches Home on this device. It is marked seen
  /// as it starts, so closing the app halfway does not bring it back on every launch.
  Future<void> startIfNew() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(OnboardingKeys.tourSeen) == true) return;
      await prefs.setBool(OnboardingKeys.tourSeen, true);
    } catch (e) {
      debugPrint('Could not read the tour flag, skipping the tour: $e');
      return;
    }
    if (mounted) state = true;
  }

  /// Replay from Settings.
  void start() => state = true;

  void finish() => state = false;
}

final tourProvider = StateNotifierProvider<TourController, bool>((ref) => TourController());
