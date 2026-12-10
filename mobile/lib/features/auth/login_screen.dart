import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ui_kit.dart';
import '../../services/api/api_client.dart';
import 'verify_email_screen.dart';

class _Persona {
  final String id;
  final String title;
  final String name;
  final String line;
  final IconData icon;

  const _Persona(this.id, this.title, this.name, this.line, this.icon);
}

const _personas = [
  _Persona('student', 'Student', 'Ananya Rao', 'Start trips, check in, send SOS', LucideIcons.graduationCap),
  _Persona('parent', 'Parent', 'Meera Rao', "In Ananya's circle. Sees her trips", LucideIcons.heartHandshake),
  _Persona('brother', 'Brother', 'Rohan Rao', 'In the Rao family group', LucideIcons.house),
  _Persona('friend', 'Friend', 'Kiran Shah, responder', 'Live map link only, no app', LucideIcons.userCheck),
];

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  bool _isRegister = false;
  bool _busy = false;
  String? _busyPersona;
  String? _error;
  String? _confirmError;
  String? _info;

  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isRegister && _confirmCtrl.text != _passCtrl.text) {
      setState(() => _confirmError = 'The passwords do not match.');
      return;
    }
    final email = _emailCtrl.text.trim();
    final password = _passCtrl.text;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final notifier = ref.read(authProvider.notifier);
      if (_isRegister) {
        await notifier.register(
          _nameCtrl.text.trim(),
          email,
          _phoneCtrl.text.trim(),
          password,
        );
        _openVerify(email, password, codeJustSent: true);
      } else {
        await notifier.login(email, password);
      }
    } on ApiException catch (e) {
      if (e.code == 'EMAIL_NOT_VERIFIED') {
        _openVerify(email, password, codeJustSent: false);
      } else if (mounted) {
        setState(() => _error = e.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// This form stays underneath, still filled in, for "Wrong email? Go back".
  void _openVerify(String email, String password, {required bool codeJustSent}) {
    if (!mounted) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VerifyEmailScreen(email: email, password: password, codeJustSent: codeJustSent),
      ),
    );
  }

  /// Clears the mismatch message as soon as either password field changes.
  void _onPasswordChanged(String _) {
    if (_confirmError != null) setState(() => _confirmError = null);
  }

  Future<void> _demo(_Persona p) async {
    setState(() {
      _busy = true;
      _busyPersona = p.id;
      _error = null;
      _info = null;
    });
    try {
      final url = await ref.read(authProvider.notifier).demoLogin(p.id);
      if (url != null) {
        await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
          webOnlyWindowName: '_blank',
        );
        setState(() => _info = '${p.title} view opened in your browser.');
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyPersona = null;
        });
      }
    }
  }

  Widget _notice(String text, {required Color color}) {
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(top: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(16)),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = ref.watch(highContrastProvider);
    final t = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: const BoxDecoration(color: AppTokens.navy, shape: BoxShape.circle),
                        child: const Icon(LucideIcons.shield, color: AppTokens.accent, size: 22),
                      ),
                      const SizedBox(width: 10),
                      Text('SafeCircle', style: t.titleLarge),
                    ],
                  ),
                  const SizedBox(height: 24),
                  const AccentHeadline(lead: 'Your safety circle starts', accent: 'Now'),
                  const SizedBox(height: 8),
                  Text('Only the people you pick can see your trip.', style: t.bodyMedium),
                  const SizedBox(height: 20),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: AppTheme.heroDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Try a demo',
                          style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Sample accounts. Alerts go to the server console, nothing is really sent.',
                          style: TextStyle(color: Color(0xFFD6E0EC), fontSize: 14, height: 1.4),
                        ),
                        const SizedBox(height: 14),
                        for (final p in _personas) ...[
                          Material(
                            color: AppTokens.mint,
                            borderRadius: BorderRadius.circular(18),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(18),
                              onTap: _busy ? null : () => _demo(p),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: const BoxDecoration(
                                        color: AppTokens.surface,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(p.icon, color: AppTokens.navy, size: 22),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('${p.title}  |  ${p.name}', style: t.titleMedium?.copyWith(fontSize: 15)),
                                          Text(p.line, style: t.bodyMedium?.copyWith(fontSize: 13.5)),
                                        ],
                                      ),
                                    ),
                                    _busyPersona == p.id
                                        ? const SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTokens.navy),
                                          )
                                        : const Icon(LucideIcons.chevronRight, color: AppTokens.navy),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                    ),
                  ),
                  if (_error != null) _notice(_error!, color: AppTokens.accentSoft),
                  if (_info != null) _notice(_info!, color: AppTokens.mint),
                  const SectionTitle('Or use your account'),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: AppTheme.cardDecoration(highContrast: highContrast),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_isRegister) ...[
                          TextField(
                            controller: _nameCtrl,
                            decoration: const InputDecoration(labelText: 'Full name'),
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _phoneCtrl,
                            decoration: const InputDecoration(labelText: 'Phone number'),
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextField(
                          controller: _emailCtrl,
                          decoration: const InputDecoration(labelText: 'Email address'),
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passCtrl,
                          decoration: const InputDecoration(labelText: 'Password'),
                          obscureText: true,
                          textInputAction: _isRegister ? TextInputAction.next : TextInputAction.done,
                          onChanged: _onPasswordChanged,
                          onSubmitted: (_) => _busy || _isRegister ? null : _submit(),
                        ),
                        if (_isRegister) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _confirmCtrl,
                            decoration: InputDecoration(labelText: 'Confirm password', errorText: _confirmError),
                            obscureText: true,
                            textInputAction: TextInputAction.done,
                            onChanged: _onPasswordChanged,
                            onSubmitted: (_) => _busy ? null : _submit(),
                          ),
                        ],
                        const SizedBox(height: 18),
                        ElevatedButton(
                          onPressed: _busy ? null : _submit,
                          child: Text(_busy && _busyPersona == null
                              ? 'Please wait...'
                              : _isRegister
                                  ? 'Create account'
                                  : 'Sign in'),
                        ),
                        const SizedBox(height: 6),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                    _isRegister = !_isRegister;
                                    _error = null;
                                    _confirmError = null;
                                    _confirmCtrl.clear();
                                  }),
                          child: Text(
                            _isRegister
                                ? 'Already have an account? Sign in'
                                : 'Need an account? Register',
                            style: const TextStyle(color: AppTokens.navy, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
