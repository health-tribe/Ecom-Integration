import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/terms_conditions_page.dart';

void main() {
  testWidgets('TermsConditionsPage renders all section headings and core texts', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: TermsConditionsPage(),
      ),
    );

    // Verify Title
    expect(find.text('Terms & Conditions'), findsWidgets);

    // Verify sections render properly
    expect(find.text('1. Acceptance of Terms'), findsOneWidget);
    expect(find.text('2. Services'), findsOneWidget);
    expect(find.text('3. User Accounts'), findsOneWidget);
    expect(find.text('4. Health Disclaimer'), findsOneWidget);
    expect(find.text('5. Payment & Refunds'), findsOneWidget);
    expect(find.text('6. Intellectual Property'), findsOneWidget);
    expect(find.text('7. Limitation of Liability'), findsOneWidget);
    expect(find.text('8. Governing Law'), findsOneWidget);
    expect(find.text('9. Contact Support'), findsOneWidget);

    // Verify key contact detail inside contact block
    expect(find.text('support@healthtribe.co.in'), findsOneWidget);
  });
}
