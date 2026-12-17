import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence_example/main.dart';

void main() {
  testWidgets('Example app renders and runs on-device analysis', (
    tester,
  ) async {
    await tester.pumpWidget(const CareIntelligenceExampleApp());
    expect(find.text('Analyze On-Device'), findsOneWidget);

    await tester.tap(find.text('Analyze On-Device'));
    await tester.pumpAndSettle();

    expect(
      find.text('Detected reference (unverified suggestion)'),
      findsOneWidget,
    );
    expect(find.text('How can we help right now?'), findsOneWidget);
  });
}
