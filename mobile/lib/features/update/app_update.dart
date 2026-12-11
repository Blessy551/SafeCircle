import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/sos_button.dart';

/// The build number after "+" in pubspec.yaml, which is the Android versionCode. The Flutter
/// tool passes it in as FLUTTER_BUILD_NUMBER.
final int? installedVersionCode = int.tryParse(const String.fromEnvironment('FLUTTER_BUILD_NUMBER'));

const playStoreUrl = 'https://play.google.com/store/apps/details?id=dev.slipstream.safecircle';

/// Routes still open while an update is required: SOS must always work.
const updateAllowedPaths = {'/update', '/sos-countdown'};

bool updateRequired({required int? installed, required int minimum}) =>
    installed != null && minimum > 0 && installed < minimum;

/// True once the server says this Android build is too old. Never on the website.
final updateRequiredProvider = StateProvider<bool>((ref) => false);

/// Asks the server for the oldest build allowed. Any failure leaves the app usable: an outage
/// must not lock people out of SOS.
Future<void> checkForcedUpdate(ProviderContainer container) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    final res = await container
        .read(apiClientProvider)
        .request('GET', '/app/config', auth: false, timeout: const Duration(seconds: 5));
    final minimum = (res['minAndroidVersionCode'] as num?)?.toInt() ?? 0;
    container.read(updateRequiredProvider.notifier).state =
        updateRequired(installed: installedVersionCode, minimum: minimum);
  } catch (e) {
    debugPrint('Could not check for a required update: $e');
  }
}

class UpdateRequiredScreen extends StatelessWidget {
  const UpdateRequiredScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(24),
                children: [
                  const Icon(LucideIcons.download, size: 40, color: AppTokens.navy),
                  const SizedBox(height: 16),
                  const Text(
                    'Update SafeCircle',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: AppTokens.ink),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'This version no longer works with SafeCircle. Update the app to keep sharing trips '
                    'with your circle. SOS still works from this screen.',
                    style: TextStyle(fontSize: 17, height: 1.45, color: AppTokens.ink),
                  ),
                  const SizedBox(height: 24),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                    onPressed: () => launchUrl(Uri.parse(playStoreUrl), mode: LaunchMode.externalApplication),
                    icon: const Icon(LucideIcons.externalLink),
                    label: const Text('Open Play Store'),
                  ),
                  const SizedBox(height: 32),
                  Center(child: SosButton(onPressed: () => context.push('/sos-countdown'))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
