import 'package:engagement_test_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'example sandbox initializes with fake scheduling and exercises comeback, cart, and restart controls',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: Console()));
      await tester.pumpAndSettle();

      expect(find.text('Health Tribe Engagement Sandbox v0.4'), findsOneWidget);
      expect(find.textContaining('Account: fixture-a'), findsOneWidget);
      expect(find.text('Simulate Process Restart'), findsOneWidget);

      // Trigger Cart Interaction and verify scheduled cart recovery appears in inspector.
      final cartButton = find.text('Cart Interaction');
      await tester.ensureVisible(cartButton);
      await tester.tap(cartButton);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining(':2 (cart)'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('cart_recovery:'), findsWidgets);

      // Switch account to fixture-b and verify cart recovery is cleared for new account.
      await tester.drag(find.byType(ListView), const Offset(0, 2000));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'fixture-b'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Account: fixture-b'), findsOneWidget);
      expect(
        find.textContaining(
          'Fake Driver Pending (0) • Scheduled in Profile (0)',
        ),
        findsOneWidget,
      );
      expect(find.textContaining(':2 (cart)'), findsNothing);

      // Exercise Comeback Success (3d) and verify reinforcement status.
      final comebackBtn = find.text('Simulate Comeback Success (3d)');
      await tester.ensureVisible(comebackBtn);
      await tester.tap(comebackBtn);
      await tester.pumpAndSettle();
      final statusWidget = tester.widget<Text>(find.textContaining('Status:'));
      expect(
        statusWidget.data,
        contains('Simulated 10d gap -> 3-day comeback success'),
      );
      expect(find.textContaining('comeback_reinforced:'), findsWidgets);

      // Verify native smoke-test toggle is off by default and reports honestly when unsupported.
      final nativeSwitch = find.text(
        'Enable Native Notification Smoke-Test Mode',
      );
      await tester.ensureVisible(nativeSwitch);
      await tester.tap(nativeSwitch);
      await tester.pumpAndSettle();
      final smokeBtn = find.text('Run Native Smoke Test (+5s)');
      await tester.ensureVisible(smokeBtn);
      await tester.tap(smokeBtn);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Native delivery NOT executed'),
        findsOneWidget,
      );

      // Simulate process restart and verify persistence restoration.
      final restartBtn = find.text('Simulate Process Restart');
      await tester.scrollUntilVisible(
        restartBtn,
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(restartBtn);
      await tester.tap(restartBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('Simulated process restart'), findsOneWidget);
    },
  );
}
