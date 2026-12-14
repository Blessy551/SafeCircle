import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';

/// A copy of PRIVACY.md at the repo root; test/privacy_asset_test.dart keeps them the same.
const privacyAsset = 'assets/legal/PRIVACY.md';

/// The privacy policy at /privacy, readable without signing in.
class PrivacyScreen extends ConsumerWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(authProvider).authenticated;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Privacy policy'),
        leading: IconButton(
          tooltip: 'Back',
          icon: const BackButtonIcon(),
          onPressed: () => context.go(signedIn ? '/home' : '/'),
        ),
      ),
      body: SafeArea(
        child: FutureBuilder<String>(
          future: rootBundle.loadString(privacyAsset),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(child: Text('Could not load the privacy policy.'));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [for (final block in policyBlocks(snap.data!)) _block(block)],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _block(PolicyBlock b) {
    const ink = AppTokens.ink;
    return switch (b.kind) {
      PolicyKind.title => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: HeroCard(eyebrow: 'Safe Circle', title: b.text),
        ),
      PolicyKind.heading => Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(b.text, style: AppFonts.display(const TextStyle(fontSize: 21, fontWeight: FontWeight.w600, color: ink))),
          ),
        ),
      PolicyKind.subheading => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(b.text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: ink)),
        ),
      PolicyKind.bullet => Padding(
          padding: EdgeInsets.only(left: 12.0 + 16 * b.depth, bottom: 6),
          child: Text('- ${b.text}', style: const TextStyle(fontSize: 16, height: 1.45, color: ink)),
        ),
      PolicyKind.paragraph => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(b.text, style: const TextStyle(fontSize: 16, height: 1.45, color: ink)),
        ),
    };
  }
}

enum PolicyKind { title, heading, subheading, bullet, paragraph }

class PolicyBlock {
  final PolicyKind kind;
  final String text;
  final int depth;

  const PolicyBlock(this.kind, this.text, [this.depth = 0]);
}

/// Just enough Markdown for the policy: #, ##, ### headings, "- " bullets (indented by two
/// spaces per level) and paragraphs.
List<PolicyBlock> policyBlocks(String md) {
  final blocks = <PolicyBlock>[];
  for (final raw in md.split(RegExp(r'\r?\n'))) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) continue;
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('### ')) {
      blocks.add(PolicyBlock(PolicyKind.subheading, trimmed.substring(4)));
    } else if (trimmed.startsWith('## ')) {
      blocks.add(PolicyBlock(PolicyKind.heading, trimmed.substring(3)));
    } else if (trimmed.startsWith('# ')) {
      blocks.add(PolicyBlock(PolicyKind.title, trimmed.substring(2)));
    } else if (trimmed.startsWith('- ')) {
      blocks.add(PolicyBlock(PolicyKind.bullet, trimmed.substring(2), (line.length - trimmed.length) ~/ 2));
    } else {
      blocks.add(PolicyBlock(PolicyKind.paragraph, trimmed));
    }
  }
  return blocks;
}
