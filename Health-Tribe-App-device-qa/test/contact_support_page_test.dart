import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/contact_support_page.dart';

void main() {
  testWidgets('ContactSupportPage renders all support channels and corporate details', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ContactSupportPage(),
      ),
    );

    // Verify app bar title
    expect(find.text('Contact Support'), findsWidgets);

    // Verify header card text
    expect(find.text('How can we help?'), findsOneWidget);
    expect(find.textContaining('wellness programs, billing'), findsOneWidget);

    // Verify contact card options exist
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('support@healthtribe.co.in'), findsOneWidget);

    expect(find.text('Phone'), findsOneWidget);
    expect(find.text('+91-9326645053'), findsOneWidget);

    expect(find.text('Address'), findsOneWidget);
    expect(find.text('Bhubaneswar, Odisha, India'), findsOneWidget);

    // Verify corporate identity section
    expect(find.text('Corporate Identity'), findsOneWidget);
    expect(find.text('Earthed Soul Private Limited'), findsOneWidget);
    expect(find.text('The Health Tribe'), findsOneWidget);
    expect(find.text('healthtribe.co.in'), findsOneWidget);

    // Verify CTA Section
    expect(find.text('Need an Expert Consultation?'), findsOneWidget);
    expect(find.text('Book a Consultation'), findsOneWidget);
  });
}
