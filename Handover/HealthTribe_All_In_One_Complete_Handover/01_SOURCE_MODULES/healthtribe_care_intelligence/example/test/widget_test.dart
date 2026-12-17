import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence_example/main.dart';

void main() {
  testWidgets(
    'Example app supports CTA actions, dismissal, and second Analyze tap',
    (tester) async {
      await tester.pumpWidget(const CareIntelligenceExampleApp());
      expect(find.text('Analyze On-Device'), findsOneWidget);
      expect(find.byIcon(Icons.mic), findsOneWidget);
      expect(find.byIcon(Icons.close), findsOneWidget);

      // Tapping mic in VM widget test (no native channel) degrades gracefully
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pumpAndSettle();

      // First tap: runs analysis and shows detected entities + intent CTAs
      await tester.tap(find.text('Analyze On-Device'));
      await tester.pumpAndSettle();

      expect(
        find.text('Detected reference (unverified suggestion)'),
        findsOneWidget,
      );
      expect(find.text('How can we help right now?'), findsOneWidget);

      // Tap the first suggested action button
      final ctaButton = find.byType(OutlinedButton).first;
      await tester.ensureVisible(ctaButton);
      await tester.tap(ctaButton);
      await tester.pumpAndSettle();
      expect(find.textContaining('Selected Action:'), findsOneWidget);

      // Dismiss suggestions via "Continue without smart suggestions"
      final dismissBtn = find.text('Continue without smart suggestions');
      await tester.ensureVisible(dismissBtn);
      await tester.tap(dismissBtn);
      await tester.pumpAndSettle();
      expect(find.text('How can we help right now?'), findsNothing);
      expect(find.text('Re-enable'), findsOneWidget);

      // Second tap on Analyze On-Device re-enables and analyzes again
      final analyzeBtn = find.text('Analyze On-Device');
      await tester.ensureVisible(analyzeBtn);
      await tester.tap(analyzeBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('Run #2:'), findsOneWidget);
      expect(find.text('How can we help right now?'), findsOneWidget);
    },
  );
}
