import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:health_tribe_app/features/offers/presentation/screens/offer_delivery_address_page.dart';

void main() {
  testWidgets('location fills empty fields and preserves manual edits', (
    tester,
  ) async {
    var continued = false;
    await tester.pumpWidget(
      MaterialApp(
        home: OfferDeliveryAddressPage(
          onContinue: (_) async => continued = true,
          loadLocation: () async => Placemark(
            thoroughfare: 'Lake Road',
            locality: 'Bengaluru',
            administrativeArea: 'Karnataka',
            postalCode: '560038',
          ),
        ),
      ),
    );

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Flat 24');
    await tester.enterText(fields.at(1), 'My street');
    await tester.tap(find.text('Use current location'));
    await tester.pumpAndSettle();

    expect(find.text('My street'), findsOneWidget);
    expect(find.text('Lake Road'), findsNothing);
    expect(find.text('560038'), findsOneWidget);
    expect(find.text('Bengaluru'), findsOneWidget);

    final next = find.text('Continue to checkout');
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(continued, isTrue);
  });

  testWidgets('unavailable location leaves manual entry usable', (
    tester,
  ) async {
    var continued = false;
    await tester.pumpWidget(
      MaterialApp(
        home: OfferDeliveryAddressPage(
          onContinue: (_) async => continued = true,
          loadLocation: () async => null,
        ),
      ),
    );

    await tester.tap(find.text('Use current location'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Current location unavailable'), findsOneWidget);

    final next = find.text('Continue to checkout');
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(continued, isFalse);

    final fields = find.byType(TextFormField);
    final values = ['Flat 24', 'Lake Road', '560038', 'Bengaluru', 'Karnataka'];
    for (var i = 0; i < values.length; i++) {
      await tester.ensureVisible(fields.at(i));
      await tester.enterText(fields.at(i), values[i]);
    }
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(continued, isTrue);
  });
}
