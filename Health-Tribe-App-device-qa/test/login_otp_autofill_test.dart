import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/utils/phone_number_formatter.dart';
import 'package:health_tribe_app/features/auth/screens/phone_login_page.dart';
import 'package:health_tribe_app/features/auth/screens/otp_page.dart';
import 'package:pinput/pinput.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PhoneLoginPage Phone Picker and Dismissal Tests', () {
    testWidgets('PhoneLoginPage renders phone field and allows manual entry without reopening picker', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: PhoneLoginPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Find the TextField
      final textFieldFinder = find.byType(TextField);
      expect(textFieldFinder, findsOneWidget);

      // Verify that the "Use saved number" button is completely removed
      expect(find.text('Use saved number'), findsNothing);

      // Verify tapping the field focuses it and does not trigger picker on empty text
      await tester.tap(textFieldFinder);
      await tester.pumpAndSettle();

      // Enter manual text
      await tester.enterText(textFieldFinder, '9876543210');
      await tester.pumpAndSettle();

      expect(find.text('9876543210'), findsOneWidget);
    });

    test('IndianPhoneNumberAutofillFormatter strips +91 and 0 prefix', () {
      const formatter = IndianPhoneNumberAutofillFormatter();

      final resWith91 = formatter.formatEditUpdate(
        TextEditingValue.empty,
        const TextEditingValue(text: '+919876543210'),
      );
      expect(resWith91.text, '9876543210');

      final resWith0 = formatter.formatEditUpdate(
        TextEditingValue.empty,
        const TextEditingValue(text: '09876543210'),
      );
      expect(resWith0.text, '9876543210');

      final resNormal = formatter.formatEditUpdate(
        TextEditingValue.empty,
        const TextEditingValue(text: '9876543210'),
      );
      expect(resNormal.text, '9876543210');
    });
  });

  group('OtpPage Autofill Structure and Callback Tests', () {
    testWidgets('OtpPage wraps Pinput in an AutofillGroup and sets oneTimeCode hint', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: OtpPage(mobile: '919876543210'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Verify AutofillGroup exists
      final autofillGroupFinder = find.byType(AutofillGroup);
      expect(autofillGroupFinder, findsOneWidget);

      // Verify Pinput exists inside AutofillGroup
      final pinputFinder = find.descendant(
        of: autofillGroupFinder,
        matching: find.byType(Pinput),
      );
      expect(pinputFinder, findsOneWidget);

      final pinput = tester.widget<Pinput>(pinputFinder);
      expect(pinput.autofillHints, contains(AutofillHints.oneTimeCode));
      expect(pinput.length, 6);
    });

    testWidgets('OtpPage automatically populates Pinput when native onOtp callback fires', (tester) async {
      const channel = MethodChannel('health_tribe_app/otp_autofill');

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: OtpPage(mobile: '919876543210'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Simulate native callback delivering OTP 654321
      final messenger = tester.binding.defaultBinaryMessenger;
      final byteData = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onOtp', '654321'),
      );
      await messenger.handlePlatformMessage('health_tribe_app/otp_autofill', byteData, (_) {});
      await tester.pump();

      // Verify Pinput received the 6 digits automatically
      expect(find.text('654321'), findsOneWidget);
    });
  });
}
