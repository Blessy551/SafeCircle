import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/features/auth/login_screen.dart';

void main() {
  testWidgets('login screen shows the demo personas and no admin role', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(theme: AppTheme.light(), home: const LoginScreen()),
      ),
    );

    expect(find.text('Try a demo'), findsOneWidget);
    expect(find.textContaining('Student'), findsOneWidget);
    expect(find.textContaining('Parent'), findsOneWidget);
    expect(find.textContaining('Brother'), findsOneWidget);
    expect(find.textContaining('Friend'), findsOneWidget);
    expect(find.textContaining('Admin'), findsNothing);
    expect(find.textContaining('Hostel'), findsNothing);
  });
}
