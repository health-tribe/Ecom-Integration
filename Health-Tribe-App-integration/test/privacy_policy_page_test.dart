import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/privacy_policy_page.dart';

void main() {
  testWidgets('PrivacyPolicyPage renders all section headings and core texts', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PrivacyPolicyPage(),
      ),
    );

    // Verify Title
    expect(find.text('Privacy Policy'), findsWidgets);

    // Verify sections render properly
    expect(find.text('1. Information We Collect'), findsOneWidget);
    expect(find.text('2. How We Use Your Information'), findsOneWidget);
    expect(find.text('3. Data Sharing'), findsOneWidget);
    expect(find.text('4. Data Security'), findsOneWidget);
    expect(find.text('5. Your Rights'), findsOneWidget);
    expect(find.text('6. Contact Us'), findsOneWidget);

    // Verify RichText bullet lists and details
    expect(
      find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText().contains('Account Information'),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText().contains('Health Data'),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText().contains('Usage Data'),
      ),
      findsOneWidget,
    );

    // Verify key contact detail inside contact block
    expect(find.text('support@healthtribe.co.in'), findsOneWidget);
  });
}
