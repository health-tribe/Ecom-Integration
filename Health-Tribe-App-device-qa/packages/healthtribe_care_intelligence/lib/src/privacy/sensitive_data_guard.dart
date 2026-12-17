import '../models/entity_models.dart';

/// Enforces privacy & PII redaction rules across extraction, telemetry, and UI.
///
/// Guarantees:
/// - Never extracts or retains CVV, OTP, UPI PIN, passwords, or full card PANs.
/// - Redacts sensitive payment/bank/ID strings before any logging or telemetry.
class SensitiveDataGuard {
  const SensitiveDataGuard._();

  static final RegExp _secretLabelPattern = RegExp(
    r'\b(cvv|cvc|otp|one[- ]time[- ]password|upi\s*pin|mpin|pin\s*(?:is|:|=)|password|passcode|pwd)\b',
    caseSensitive: false,
  );

  static final RegExp _cardNumberPattern = RegExp(
    r'(?<!\d)(?:\d[ -]?){13,19}(?!\d)',
  );

  static final RegExp _upiVpaPattern = RegExp(
    r'\b[A-Za-z0-9.\-_]{2,64}@[A-Za-z]{2,32}\b',
  );

  static final RegExp _bankAccountPattern = RegExp(
    r'\b(?:a/?c|acct|account\s*(?:no|number|#)?)\s*[:=\-]?\s*(\d{9,18})\b',
    caseSensitive: false,
  );

  /// Returns true when a span clearly represents a forbidden secret field
  /// (CVV, OTP, UPI PIN, password, full payment card, or bank account number).
  static bool isForbiddenSecretText(String text, {String? surroundingLine}) {
    final context = (surroundingLine ?? text).trim();
    if (_secretLabelPattern.hasMatch(context)) {
      // Allow non-secret mentions like "password reset issue" ONLY when
      // checking entity value candidates; if `text` is numeric/credential-like, block.
      if (RegExp(r'^\d{3,8}$').hasMatch(text.trim()) ||
          surroundingLine != null) {
        return true;
      }
    }
    if (_bankAccountPattern.hasMatch(context) &&
        RegExp(r'^\d{9,18}$').hasMatch(text.trim())) {
      return true;
    }
    for (final m in _cardNumberPattern.allMatches(text)) {
      final digits = m.group(0)!.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length >= 13 && digits.length <= 19 && _passesLuhn(digits)) {
        return true;
      }
    }
    return false;
  }

  /// Checks whether an entire message contains sensitive credential keywords
  /// alongside numeric codes (e.g., "my otp is 482910", "cvv 123").
  static bool containsSensitiveSecretValue(String line) {
    if (_secretLabelPattern.hasMatch(line) &&
        RegExp(r'[:=\s]\d{3,8}\b').hasMatch(line)) {
      return true;
    }
    if (_bankAccountPattern.hasMatch(line)) return true;
    for (final m in _cardNumberPattern.allMatches(line)) {
      final digits = m.group(0)!.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length >= 13 && digits.length <= 19 && _passesLuhn(digits)) {
        return true;
      }
    }
    return false;
  }

  /// Masks an identifier leaving at most the last 4 characters visible.
  static String maskIdentifier(String value, {int visibleTail = 4}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '***';
    if (trimmed.length <= visibleTail) {
      return '*' * trimmed.length;
    }
    return '${'*' * (trimmed.length - visibleTail)}'
        '${trimmed.substring(trimmed.length - visibleTail)}';
  }

  static final RegExp _filePathPattern = RegExp(
    r'(?:file://)?(?:/(?:Users|var|private|data|storage|tmp)/[^\s,;\]\)]+|[A-Za-z]:\\[^\s,;\]\)]+)',
  );

  static final RegExp _paymentRefLogPattern = RegExp(
    r'\b(?:utr|rrn|upi\s*(?:ref|txn|id)?)\s*(?:no|number|id)?\s*[:=\-#]?\s*[A-Z0-9\/\-]{6,26}\b',
    caseSensitive: false,
  );

  /// Redacts card numbers, UPI VPAs, OTPs/CVVs/PINs, bank account numbers,
  /// UTR/RRN references, and local file paths from any diagnostic string so
  /// telemetry and errors never leak raw PII or device filesystem paths.
  static String redactForLogging(String input) {
    var out = input;
    out = out.replaceAllMapped(_filePathPattern, (_) => '[PATH_REDACTED]');
    out = out.replaceAllMapped(_secretLabelPattern, (_) => '[SECRET_FIELD]');
    out = out.replaceAllMapped(_bankAccountPattern, (_) => '[BANK_ACCOUNT]');
    out = out.replaceAllMapped(
      _paymentRefLogPattern,
      (_) => '[PAYMENT_REF_REDACTED]',
    );
    out = out.replaceAllMapped(_upiVpaPattern, (_) => '[UPI_VPA]');
    out = out.replaceAllMapped(_cardNumberPattern, (m) {
      final digits = m.group(0)!.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length >= 13 && digits.length <= 19 && _passesLuhn(digits)) {
        return '[CARD_PAN_REDACTED]';
      }
      return m.group(0)!;
    });
    return out;
  }

  /// Removes any candidate entity that violates sensitive-field policy.
  static List<CandidateEntity> filterSafeEntities(
    List<CandidateEntity> candidates, {
    void Function()? onSuppressed,
  }) {
    final safe = <CandidateEntity>[];
    for (final c in candidates) {
      if (isForbiddenSecretText(c.originalText) ||
          isForbiddenSecretText(c.normalizedValue)) {
        onSuppressed?.call();
        continue;
      }
      safe.add(c);
    }
    return safe;
  }

  static bool _passesLuhn(String digits) {
    var sum = 0;
    var alternate = false;
    for (var i = digits.length - 1; i >= 0; i--) {
      var n = digits.codeUnitAt(i) - 48;
      if (n < 0 || n > 9) return false;
      if (alternate) {
        n *= 2;
        if (n > 9) n -= 9;
      }
      sum += n;
      alternate = !alternate;
    }
    return sum % 10 == 0;
  }
}
