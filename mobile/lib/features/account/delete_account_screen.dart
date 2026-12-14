import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../services/api/api_client.dart';

/// What deleting an account removes. Shown before anything is asked.
const deletedItems = [
  'Your account: name, email address, phone number, password and PINs.',
  'All your trips, with their locations, check-ins, SOS events and alerts.',
  'Live trip links and responses you gave on other people\'s trips.',
  'Notifications to and from you, learned routes and circle invites.',
  'Your place in every circle. A circle you own passes to its longest-standing member, and a '
      'circle with nobody left is deleted. A trip still running is ended first.',
];

/// Settings > Delete account in the app, and /delete-account on the website for people without
/// the app (Play needs a link that works on its own). Signed out, it signs in first.
///
/// The server answers the duress PIN like the safe PIN, without deleting anything, so this screen
/// looks the same either way.
class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  ConsumerState<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _pin = TextEditingController();
  bool _busy = false;
  bool _done = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = ref.read(authProvider.notifier);
    try {
      if (!ref.read(authProvider).authenticated) await auth.login(_email.text.trim(), _password.text);
      final pin = _pin.text.trim();
      await ref.read(apiClientProvider).request('DELETE', '/me', body: {
        'password': _password.text,
        if (pin.isNotEmpty) 'pin': pin,
      });
      await signOutAndClearDevice(ref);
      if (mounted) setState(() => _done = true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not delete the account. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(authProvider).authenticated;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Delete account'),
        leading: IconButton(
          tooltip: 'Back',
          icon: const BackButtonIcon(),
          onPressed: () => context.go(signedIn ? '/home' : '/'),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: _done ? _deleted(context) : _form(signedIn),
          ),
        ),
      ),
    );
  }

  Widget _deleted(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Semantics(
          liveRegion: true,
          child: const Text(
            'Your account has been deleted.',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppTokens.ink),
          ),
        ),
        const SizedBox(height: 24),
        ElevatedButton(onPressed: () => context.go('/'), child: const Text('Done')),
      ],
    );
  }

  Widget _form(bool signedIn) {
    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          const HeroCard(
            tone: HeroTone.blue,
            eyebrow: 'Account',
            title: 'Delete your account',
            body: 'Your data is removed and cannot be brought back.',
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: AppTokens.accentSoft, borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Deleting your account removes:',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppTokens.ink),
                ),
                const SizedBox(height: 8),
                for (final item in deletedItems)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('- $item', style: const TextStyle(fontSize: 14, height: 1.4, color: AppTokens.ink)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'This cannot be undone. Your circle will no longer be able to follow you or get your SOS.',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTokens.ink),
          ),
          const SizedBox(height: 20),
          if (!signedIn) ...[
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Email'),
              validator: (v) => (v ?? '').trim().contains('@') ? null : 'Enter your email address.',
            ),
            const SizedBox(height: 12),
          ],
          TextFormField(
            controller: _password,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: const InputDecoration(labelText: 'Password'),
            validator: (v) => (v ?? '').isEmpty ? 'Enter your password.' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _pin,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(
              labelText: 'Safe PIN',
              helperText: 'Leave empty only if you never set a PIN.',
            ),
            validator: (v) {
              final pin = (v ?? '').trim();
              return pin.isEmpty || RegExp(r'^\d{4,6}$').hasMatch(pin) ? null : 'Enter your 4 to 6 digit PIN.';
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(_error!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTokens.ink)),
            ),
          ],
          const SizedBox(height: 20),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
              foregroundColor: AppTokens.ink,
              side: const BorderSide(color: AppTokens.ink, width: 2),
            ),
            onPressed: _busy ? null : _delete,
            child: Text(_busy ? 'Deleting...' : 'Delete my account'),
          ),
        ],
      ),
    );
  }
}
