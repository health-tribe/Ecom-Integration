import 'package:flutter/services.dart';

/// TextInputFormatter that strips country code (+91 / 91) and leading 0s
/// when an Indian mobile number is autofilled or pasted by the user,
/// ensuring only the 10-digit national number is placed into the TextField.
class IndianPhoneNumberAutofillFormatter extends TextInputFormatter {
  const IndianPhoneNumberAutofillFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // 1. Extract digits only from the input value
    String digits = newValue.text.replaceAll(RegExp(r'\D'), '');

    // 2. If autofilled or pasted with +91 or 91 country code (total > 10 digits)
    if (digits.length > 10 && digits.startsWith('91')) {
      digits = digits.substring(2);
    }
    // 3. If autofilled or pasted with a leading 0 (e.g., 09876543210 -> 11 digits)
    else if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }

    // 4. Cap at 10 digits max
    if (digits.length > 10) {
      digits = digits.substring(0, 10);
    }

    return TextEditingValue(
      text: digits,
      selection: TextSelection.collapsed(offset: digits.length),
    );
  }
}
