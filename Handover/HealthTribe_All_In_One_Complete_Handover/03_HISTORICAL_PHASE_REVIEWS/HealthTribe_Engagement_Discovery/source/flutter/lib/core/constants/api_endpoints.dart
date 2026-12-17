class ApiConstants {
  ApiConstants._();

  // Temporary read-only compatibility for legacy media paths.
  // Remove after backend responses always return absolute media URLs.
  static const String legacyStorageOrigin =
      'https://xsxxbefvxhihtmufgsop.supabase.co';

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://192.168.1.13:8000',
    
  );

  static const String baseUrl = apiBaseUrl;
  static const String tribeBaseUrl = apiBaseUrl;
  static const String oneSignalAppId = String.fromEnvironment(
    'ONESIGNAL_APP_ID',
    defaultValue: '2cfdbac0-505a-4535-afda-b77c77fa322a',
  );

  static const String apiKey = '';

  static const String login = '$apiBaseUrl/api/auth/login';
  static const String masterclasses = 'masterclasses';
  static const String modules = 'modules';
  static const String userMasterclassAccess = 'user_masterclass_access';
  static const String userProgress = 'user_progress';
  static const String usersTable = 'users';
  static const String healthMetricsTable = 'health_metrics';
  static const String workoutsTable = 'workouts';
  static const String userRoles = 'user_roles';
  static const String profiles = 'profiles';
  static const String mediaBucket = 'media';
  static const String certificates = 'certificates';
  static const String notifications = 'notifications';
  static const String reminderPreferences = 'reminder_preferences';
  static const String baseApiPath = '/api';

  /// Admin-driven Discover offer endpoint.
  static const String activeOffer = '/api/offers/active';
  static const String userId = 'user_id';
  static const String masterclassId = 'masterclass_id';
  static const String moduleId = 'module_id';
  static const String isPublished = 'is_published';
  static const String createdAt = 'created_at';

  static String buildLegacyStoragePublicUrl(String storagePath) {
    final trimmed = storagePath.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return normalizeMediaUrl(trimmed);
    }

    final normalizedPath = trimmed.replaceFirst(RegExp(r'^/+'), '');
    return '$legacyStorageOrigin/storage/v1/object/public/$normalizedPath';
  }

  /// Upgrades matching-host HTTP URLs to HTTPS when [apiBaseUrl] uses HTTPS,
  /// and resolves relative media paths.
  static String normalizeMediaUrl(String? url) {
    if (url == null || url.trim().isEmpty) return '';
    final trimmed = url.trim();
    if (trimmed.startsWith('/')) {
      return '$apiBaseUrl$trimmed';
    }
    final parsed = Uri.tryParse(trimmed);
    final baseUri = Uri.tryParse(apiBaseUrl);
    if (parsed != null &&
        baseUri != null &&
        parsed.scheme == 'http' &&
        baseUri.scheme == 'https' &&
        parsed.host == baseUri.host &&
        ((!parsed.hasPort && !baseUri.hasPort) || parsed.port == baseUri.port)) {
      return parsed.replace(scheme: 'https').toString();
    }
    return trimmed;
  }
}
