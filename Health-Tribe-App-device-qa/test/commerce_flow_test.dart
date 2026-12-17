import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/data/models/delivery_address.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/demo_commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/cart_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/delivery_address_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/widgets/checkout_address_picker.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';

void main() {
  late Directory hiveDir;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    hiveDir = Directory.systemTemp.createTempSync('ht_commerce_test_');
    Hive.init(hiveDir.path);
    await Hive.openBox<dynamic>('commerce_address_v1');
  });

  tearDownAll(() {
    try {
      if (hiveDir.existsSync()) {
        hiveDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  testWidgets('cart renders member card, line items, and address prompt', (
    tester,
  ) async {
    final repo = DemoCommerceRepository(seedFullCart: true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [commerceRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          home: HealthTribeCart(
            onContinueShopping: () {},
            onCheckoutSession: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Select delivery address'), findsOneWidget);
    expect(find.text('Add or choose delivery address'), findsOneWidget);
    expect(find.text('BLACK'), findsOneWidget);
    expect(find.text('PREMIUM MEMBER'), findsOneWidget);
    expect(find.text('Everyday sipper'), findsWidgets);
  });

  testWidgets('checkout address picker adds, saves, and selects address', (
    tester,
  ) async {
    final addressRepo = MemoryDeliveryAddressRepository();
    DeliveryAddress? selectedAddress;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => CheckoutAddressTile(
              repository: addressRepo,
              selected: selectedAddress,
              onSelected: (addr) => setState(() => selectedAddress = addr),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Select delivery address'));
    await tester.pumpAndSettle();
    expect(find.text('Select Delivery Location'), findsOneWidget);

    await tester.tap(find.text('Add New'));
    await tester.pumpAndSettle();
    expect(find.text('Add address'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Full name *'),
      'Aarav Sharma',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Mobile number *'),
      '9876543210',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'PIN code *'),
      '560038',
    );
    await tester.enterText(
      find.widgetWithText(
        TextFormField,
        'Flat / house number, building and street *',
      ),
      '42 Palm Grove, 12th Main',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Locality / town *'),
      'Indiranagar',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'City / district *'),
      'Bengaluru',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'State *'),
      'Karnataka',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save address'));
    await tester.pumpAndSettle();

    expect(find.text('Aarav Sharma, 560038'), findsOneWidget);
    await tester.tap(find.text('Deliver Here'));
    await tester.pumpAndSettle();

    expect(selectedAddress, isNotNull);
    expect(selectedAddress!.fullName, 'Aarav Sharma');
    expect(selectedAddress!.place.pinCode, '560038');
    expect(find.text('Deliver to Aarav Sharma · 560038'), findsOneWidget);
  });

  testWidgets('checkout address picker deletes saved address with undo', (
    tester,
  ) async {
    final addressRepo = MemoryDeliveryAddressRepository();
    await addressRepo.save(
      const DeliveryAddress(
        fullName: 'Aarav Sharma',
        mobile: '9876543210',
        addressLine: '42 Palm Grove',
        place: DeliveryPlace(
          pinCode: '560038',
          locality: 'Indiranagar',
          city: 'Bengaluru',
          state: 'Karnataka',
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CheckoutAddressTile(
            repository: addressRepo,
            onSelected: (_) {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('Select delivery address'));
    await tester.pumpAndSettle();
    expect(find.text('Aarav Sharma, 560038'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Aarav Sharma, 560038'), findsNothing);
    expect(find.text('Add your first delivery address.'), findsOneWidget);
  });

  testWidgets('address form auto-fills profile mobile and city/state by PIN', (
    tester,
  ) async {
    final addressRepo = MemoryDeliveryAddressRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: DeliveryAddressForm(
          repository: addressRepo,
          locations: DeliveryLocationOptions(
            defaultFullName: 'Priya Nair',
            defaultMobile: '+919876543210',
            lookupPin: (pin) async => const DeliveryPinResult(
              serviceable: true,
              city: 'Bengaluru',
              state: 'Karnataka',
              locality: 'Indiranagar',
            ),
          ),
        ),
      ),
    );

    expect(find.text('Priya Nair'), findsOneWidget);
    expect(find.text('9876543210'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'PIN code *'),
      '560038',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(find.text('Indiranagar'), findsOneWidget);
    expect(find.text('Bengaluru'), findsOneWidget);
    expect(find.text('Karnataka'), findsOneWidget);
  });

  testWidgets('delivery address screen fills from GPS and saves to Riverpod', (
    tester,
  ) async {
    DeliveryAddress? saved;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: CommerceDeliveryAddressScreen(
            loadLocation: () async => const Placemark(
              thoroughfare: '12th Main',
              subLocality: 'Indiranagar',
              postalCode: '560038',
              locality: 'Bengaluru',
              administrativeArea: 'Karnataka',
            ),
            onAddressSaved: (_, address) async {
              saved = address;
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Use GPS'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'House / flat number, building'),
      '42, Palm Grove',
    );
    await tester.ensureVisible(find.text('Continue to checkout'));
    await tester.tap(find.text('Continue to checkout'));
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 0; i < 20 && saved == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    await tester.pump();

    expect(saved, isNotNull);
    expect(saved!.house, '42, Palm Grove');
    expect(saved!.street, '12th Main, Indiranagar');
    expect(saved!.pinCode, '560038');
    expect(saved!.city, 'Bengaluru');
    expect(saved!.state, 'Karnataka');
  });

  test('demo repository attaches delivery address to placed order', () async {
    final repo = DemoCommerceRepository(seedFullCart: true);
    final quote = await repo.cart();
    const address = DeliveryAddress(
      house: '42, Palm Grove',
      street: '12th Main, Indiranagar',
      pinCode: '560038',
      city: 'Bengaluru',
      state: 'Karnataka',
    );
    final session = await repo.startCheckout(quote, deliveryAddress: address);
    repo.finishDemoPayment(session.id, CheckoutStatus.confirmed);
    final updatedSession = await repo.checkoutStatus(session.id);
    final details = await repo.order(updatedSession.orderId!);

    expect(details.deliveryAddress, address.formattedDisplay);
  });
}
