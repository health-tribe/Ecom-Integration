import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/wellness/reset/map_inner_state_screen.dart';

void main() {
  testWidgets('MapInnerStateScreen displays title, emotion labels and triggers taps',
      (WidgetTester tester) async {
    String? selectedEmotion;

    await tester.pumpWidget(
      MaterialApp(
        home: MapInnerStateScreen(
          onEmotionSelected: (slug) {
            selectedEmotion = slug;
          },
        ),
      ),
    );

    // Initial render
    expect(find.text('Map Your Inner State'), findsOneWidget);

    // Verify all emotion text labels
    expect(find.text('I am'), findsOneWidget);
    expect(find.text('Overwhelmed'), findsOneWidget);

    expect(find.text('It’s a'), findsOneWidget);
    expect(find.text('SAD '), findsOneWidget);
    expect(find.text('day'), findsOneWidget);

    expect(find.text('Really'), findsNWidgets(2)); // Green and Yellow both have 'Really'
    expect(find.text('Anxious'), findsOneWidget);
    expect(find.text('Annoyed'), findsOneWidget);

    expect(find.text('Burnout'), findsOneWidget);
    expect(find.text('is killing me !'), findsOneWidget);

    // Tap on Overwhelmed
    await tester.tap(find.text('Overwhelmed'));
    await tester.pump();
    expect(selectedEmotion, 'anxiety');

    // Tap on SAD
    await tester.tap(find.text('SAD '));
    await tester.pump();
    expect(selectedEmotion, 'sad');

    // Tap on Annoyed
    await tester.tap(find.text('Annoyed'));
    await tester.pump();
    expect(selectedEmotion, 'frustration');

    // Tap on Burnout
    await tester.tap(find.text('Burnout'));
    await tester.pump();
    expect(selectedEmotion, 'burnout');
  });
}
