/// Canonical identity validator for the host engagement integration.
///
/// Health Tribe canonical identity is `public.profiles.id` (UUID), resolved
/// by the backend via `public.user_identity_links` and exposed on verified
/// session tokens (`AuthTokens.userId`). Raw emails, phone numbers, Cognito
/// aliases, or unverified `X-User-ID` values must never be used.
class EngagementIdentity {
  const EngagementIdentity._();

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final RegExp _phonePattern = RegExp(r'^\+?[0-9\-\s]{7,18}$');

  /// Returns a normalized canonical profile ID if valid, or `null` if [raw]
  /// looks like a non-canonical identifier (blank, email, phone, or Cognito alias).
  static String? normalizeCanonicalProfileId(
    String? raw, {
    bool requireUuid = false,
  }) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains('@')) return null; // Reject email addresses.
    if (_phonePattern.hasMatch(trimmed)) return null; // Reject phone numbers.
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('cognito:') ||
        lower.startsWith('sub:') ||
        lower.startsWith('phone:') ||
        lower.startsWith('email:')) {
      return null;
    }
    if (requireUuid && !_uuidPattern.hasMatch(trimmed)) {
      return null;
    }
    return trimmed;
  }

  /// Strictly validates UUID shape matching `public.profiles.id`.
  static bool isUuid(String? raw) =>
      raw != null && _uuidPattern.hasMatch(raw.trim());
}
