import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/features/auth/login_screen.dart';

void main() {
  testWidgets('login screen offers sign-in only, with no demo logins or admin role', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(theme: AppTheme.light(), home: const LoginScreen()),
      ),
    );

    expect(find.text('Sign in'), findsOneWidget);
    expect(find.textContaining(RegExp('demo', caseSensitive: false)), findsNothing);
    expect(find.textContaining('Admin'), findsNothing);
    expect(find.textContaining('Hostel'), findsNothing);
  });
}
