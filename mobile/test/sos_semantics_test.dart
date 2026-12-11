import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/core/widgets/sos_button.dart';

const _sosLabel = 'Send SOS alert to your circle';

/// The two ways the app places the SOS button: the shell's floating action button, and the
/// trip runtime's overlay, which wraps the navigator in MaterialApp.builder (as in main.dart).
enum _Placement { scaffoldFab, tripOverlay }

Future<int Function()> _pump(WidgetTester tester, _Placement placement, {required VoidCallback onOther}) async {
  var sosTaps = 0;
  final sos = SosButton(onPressed: () => sosTaps++);
  final page = Center(child: ElevatedButton(onPressed: onOther, child: const Text('Other control')));
  await tester.pumpWidget(
    switch (placement) {
      _Placement.scaffoldFab => MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: page, floatingActionButton: sos),
        ),
      _Placement.tripOverlay => MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => Stack(
            children: [
              Positioned.fill(child: child!),
              Positioned(right: 20, bottom: 24, child: sos),
            ],
          ),
          home: Scaffold(body: page),
        ),
    },
  );
  return () => sosTaps;
}

/// A node's rectangle in logical pixels, like [WidgetTester.getRect]. The root node's transform
/// includes the device pixel ratio, so it is divided back out.
Rect _globalRect(WidgetTester tester, SemanticsNode node) {
  var rect = node.rect;
  SemanticsNode? n = node;
  while (n != null) {
    final t = n.transform;
    if (t != null) rect = MatrixUtils.transformRect(t, rect);
    n = n.parent;
  }
  final dpr = tester.view.devicePixelRatio;
  return Rect.fromLTRB(rect.left / dpr, rect.top / dpr, rect.right / dpr, rect.bottom / dpr);
}

bool _contains(SemanticsNode ancestor, SemanticsNode node) {
  for (SemanticsNode? n = node.parent; n != null; n = n.parent) {
    if (identical(n, ancestor)) return true;
  }
  return false;
}

void main() {
  for (final placement in _Placement.values) {
    group(placement.name, () {
      testWidgets('the SOS node covers only the button and holds no other control', (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, placement, onOther: () {});

        final sosNode = tester.getSemantics(find.bySemanticsLabel(_sosLabel));
        final buttonRect = tester.getRect(find.byType(SosButton));
        expect(_globalRect(tester, sosNode), buttonRect);

        final otherNode = tester.getSemantics(find.bySemanticsLabel('Other control'));
        expect(_contains(sosNode, otherNode), isFalse, reason: 'another control sits inside the SOS node');
        expect(otherNode.getSemanticsData().label, isNot(contains(_sosLabel)));
        handle.dispose();
      });

      testWidgets('tapping another control, by pointer or by screen reader, does not start SOS', (tester) async {
        final handle = tester.ensureSemantics();
        var otherTaps = 0;
        final sosTaps = await _pump(tester, placement, onOther: () => otherTaps++);

        await tester.tap(find.text('Other control'));
        await tester.pump();
        tester.semantics.tap(find.semantics.byLabel('Other control'));
        await tester.pump();

        expect(otherTaps, 2);
        expect(sosTaps(), 0);

        // The SOS button itself still works for both.
        await tester.tap(find.byType(SosButton));
        tester.semantics.tap(find.semantics.byLabel(_sosLabel));
        expect(sosTaps(), 2);
        handle.dispose();
      });
    });
  }
}
