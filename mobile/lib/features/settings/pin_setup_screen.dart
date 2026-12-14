import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/pin_field.dart';

enum _Step { explain, safe, duress }

/// First-time PIN setup: what the two PINs are for, then the safe PIN, then the duress PIN.
/// Only shown to someone without a safe PIN. Pops with `true` once both are saved.
class PinSetupScreen extends ConsumerStatefulWidget {
  const PinSetupScreen({super.key});

  /// Opens the setup. True once the PINs were saved.
  static Future<bool> open(BuildContext context) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const PinSetupScreen()));
    return saved == true;
  }

  @override
  ConsumerState<PinSetupScreen> createState() => _PinSetupScreenState();
}

class _PinSetupScreenState extends ConsumerState<PinSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _safe = TextEditingController();
  final _safeConfirm = TextEditingController();
  final _duress = TextEditingController();
  final _duressConfirm = TextEditingController();
  _Step _step = _Step.explain;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _safe.dispose();
    _safeConfirm.dispose();
    _duress.dispose();
    _duressConfirm.dispose();
    super.dispose();
  }

  void _goTo(_Step step) => setState(() {
        _step = step;
        _error = null;
      });

  Future<void> _next() async {
    if (_saving) return;
    if (_step == _Step.explain) return _goTo(_Step.safe);
    if (!_formKey.currentState!.validate()) return;
    if (_step == _Step.safe) return _goTo(_Step.duress);

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).updateMe({'safePin': _safe.text, 'duressPin': _duress.text});
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = pinSaveError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<Widget> _explain() => const [
        HeroCard(
          eyebrow: 'Security setup',
          title: 'Your two PINs.',
          body: 'Before your first trip, choose two PINs. You only do this once.',
        ),
        SizedBox(height: 16),
        _PinCard(
          icon: LucideIcons.shieldCheck,
          title: 'Safe PIN',
          text: 'Only you can start and end a trip or cancel an SOS. Your circle can trust that it was you.',
        ),
        SizedBox(height: 12),
        _PinCard(
          icon: LucideIcons.bellRing,
          title: 'Duress PIN',
          text: 'If someone forces you to end a trip or cancel an SOS, enter this instead. '
              'It will look normal, but your circle gets a silent alert.',
        ),
      ];

  List<Widget> _pinStep({
    required String intro,
    required String name,
    required TextEditingController pin,
    required TextEditingController confirm,
    String? Function(String?) validator = validatePin,
  }) =>
      [
        HeroCard(
          tone: name == 'Safe PIN' ? HeroTone.green : HeroTone.teal,
          eyebrow: name == 'Safe PIN' ? 'Security setup 1 of 2' : 'Security setup 2 of 2',
          title: name == 'Safe PIN' ? 'Choose your safe PIN.' : 'Choose your duress PIN.',
          body: intro,
        ),
        const SizedBox(height: 16),
        PinField(
          key: ValueKey('$name-pin'),
          controller: pin,
          label: '$name (4 to 6 digits)',
          enabled: !_saving,
          autofocus: true,
          validator: validator,
        ),
        const SizedBox(height: 12),
        PinField(
          key: ValueKey('$name-confirm'),
          controller: confirm,
          label: 'Type it again',
          enabled: !_saving,
          validator: (v) => v == pin.text ? null : 'The PINs do not match.',
          onSubmitted: _next,
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final (title, body, button) = switch (_step) {
      _Step.explain => ('Your two PINs', _explain(), 'Choose my PINs'),
      _Step.safe => (
          'Step 1 of 2: Safe PIN',
          _pinStep(
            intro: 'Choose a PIN only you know. You will enter it to end a trip or cancel an SOS.',
            name: 'Safe PIN',
            pin: _safe,
            confirm: _safeConfirm,
          ),
          'Continue',
        ),
      _Step.duress => (
          'Step 2 of 2: Duress PIN',
          _pinStep(
            intro: 'Choose a different PIN, for when someone is forcing you. Pick one you will remember under stress.',
            name: 'Duress PIN',
            pin: _duress,
            confirm: _duressConfirm,
            validator: (v) =>
                validatePin(v) ?? (v == _safe.text ? 'This must be different from your safe PIN.' : null),
          ),
          'Save my PINs',
        ),
    };

    return PopScope(
      canPop: _step == _Step.explain,
      // Back goes one step back, not out of the setup.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _goTo(_Step.values[_step.index - 1]);
      },
      child: Scaffold(
        appBar: AppBar(toolbarHeight: 44, title: Text(title, style: const TextStyle(fontSize: 14))),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    ...body,
                    if (_error != null) PinErrorNotice(_error!),
                    const SizedBox(height: 20),
                    ElevatedButton(
                      onPressed: _saving ? null : _next,
                      child: Text(_saving ? 'Saving...' : button),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PinCard extends ConsumerWidget {
  final IconData icon;
  final String title;
  final String text;

  const _PinCard({required this.icon, required this.title, required this.text});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: AppTokens.mint, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: AppTokens.navy, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.titleMedium),
                const SizedBox(height: 4),
                Text(text, style: t.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
