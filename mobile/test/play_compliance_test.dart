import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/features/account/delete_account_screen.dart';
import 'package:safecircle/features/legal/privacy_screen.dart';
import 'package:safecircle/features/update/app_update.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeApi extends ApiClient {
  final calls = <(String, Map<String, dynamic>?)>[];
  String? _token;

  @override
  String? get accessToken => _token;

  @override
  bool get isAuthenticated => _token != null;

  @override
  Future<void> saveTokens(String access, String refresh) async => _token = access;

  @override
  Future<void> clearTokens() async => _token = null;

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    calls.add(('$method $path', body));
    if (path == '/auth/login') {
      return {'accessToken': 'a', 'refreshToken': 'r', 'user': {'name': 'Riya', 'hasSafePin': true}};
    }
    if (method == 'DELETE' && path == '/me' && body?['pin'] == '0000') {
      throw ApiException(403, 'INVALID_PIN', 'Incorrect PIN. 4 tries left.');
    }
    return {};
  }
}

Future<_FakeApi> _open(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  await tester.binding.setSurfaceSize(const Size(800, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final api = _FakeApi();
  await tester.pumpWidget(ProviderScope(
    overrides: [apiClientProvider.overrideWithValue(api)],
    child: const MaterialApp(home: DeleteAccountScreen()),
  ));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  group('forced update', () {
    test('only an older build with a minimum set must update', () {
      expect(updateRequired(installed: 3, minimum: 5), isTrue);
      expect(updateRequired(installed: 5, minimum: 5), isFalse);
      expect(updateRequired(installed: 3, minimum: 0), isFalse);
      expect(updateRequired(installed: null, minimum: 5), isFalse);
    });

    test('SOS stays reachable while an update is required', () {
      expect(updateAllowedPaths, containsAll(['/update', '/sos-countdown']));
    });
  });

  group('delete account', () {
    testWidgets('signed out: signs in, deletes with password and PIN, then signs out', (tester) async {
      final api = await _open(tester);
      expect(find.text('Email'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'riya@example.com');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'password123');
      await tester.enterText(find.widgetWithText(TextFormField, 'Safe PIN'), '1357');
      await tester.tap(find.text('Delete my account'));
      await tester.pumpAndSettle();

      expect(api.calls.map((c) => c.$1), ['POST /auth/login', 'DELETE /me']);
      expect(api.calls.last.$2, {'password': 'password123', 'pin': '1357'});
      expect(find.text('Your account has been deleted.'), findsOneWidget);
      expect(api.isAuthenticated, isFalse);
    });

    testWidgets('a wrong PIN shows the server message and keeps the form', (tester) async {
      await _open(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'riya@example.com');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'password123');
      await tester.enterText(find.widgetWithText(TextFormField, 'Safe PIN'), '0000');
      await tester.tap(find.text('Delete my account'));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect PIN. 4 tries left.'), findsOneWidget);
      expect(find.text('Delete my account'), findsOneWidget);
    });

    testWidgets('nothing is sent without a password', (tester) async {
      final api = await _open(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'riya@example.com');
      await tester.tap(find.text('Delete my account'));
      await tester.pumpAndSettle();
      expect(find.text('Enter your password.'), findsOneWidget);
      expect(api.calls, isEmpty);
    });
  });

  group('privacy policy', () {
    test('the bundled copy matches PRIVACY.md at the repo root', () {
      final root = File('../PRIVACY.md').readAsStringSync().replaceAll('\r\n', '\n');
      final asset = File(privacyAsset).readAsStringSync().replaceAll('\r\n', '\n');
      expect(asset, root, reason: 'Copy PRIVACY.md to mobile/$privacyAsset after editing it.');
    });

    test('headings, bullets and paragraphs are read', () {
      final blocks = policyBlocks('# T\n\n## H\n### S\n- one\n  - two\nText here.\n');
      expect(blocks.map((b) => b.kind), [
        PolicyKind.title,
        PolicyKind.heading,
        PolicyKind.subheading,
        PolicyKind.bullet,
        PolicyKind.bullet,
        PolicyKind.paragraph,
      ]);
      expect(blocks[4].depth, 1);
      expect(blocks[4].text, 'two');
    });
  });
}
