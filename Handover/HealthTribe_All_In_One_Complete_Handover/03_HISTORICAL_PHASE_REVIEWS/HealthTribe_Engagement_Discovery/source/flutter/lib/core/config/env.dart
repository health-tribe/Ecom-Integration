import 'package:health_tribe_app/core/constants/api_endpoints.dart';


class Env {
  static const flavor = String.fromEnvironment('FLAVOR', defaultValue: 'prod');
  static const _rawApiBaseUrl = String.fromEnvironment('API_BASE_URL');


  static const approvedProdHosts = <String>{'api.healthtribe.co.in'};


  static bool get isDev => flavor == 'dev' || flavor == 'development';
  static bool get isStaging => flavor == 'staging';
  static bool get isProd => flavor == 'prod';


  static String get apiBaseUrl {
    if (isStaging && _rawApiBaseUrl.isEmpty) {
      throw const FormatException(
        'Staging builds require an explicit API_B ASE_URL',
      );
    }
    final raw = _rawApiBaseUrl.isNotEmpty
        ? _rawApiBaseUrl
        : (isProd ? ApiConstants.apiBaseUrl : '');
    return validateApiBaseUrl(raw, flavorOverride: flavor);
  }


  static bool isLocalOrPrivateHost(String host) {
    final lower = host.toLowerCase();
    if (lower == 'localhost' ||
        lower == '::1' ||
        lower == '0.0.0.0' ||
        lower.endsWith('.local') ||
        lower.startsWith('127.') ||
        lower.startsWith('192.168.') ||
        lower.startsWith('10.')) {
      return true;
    }
    final rfc172 = RegExp(r'^172\.(\d{1,3})\.').firstMatch(lower);
    if (rfc172 != null) {
      final secondOctet = int.tryParse(rfc172.group(1)!);
      if (secondOctet != null && secondOctet >= 16 && secondOctet <= 31) {
        return true;
      }
    }
    return false;
  }


  static String validateApiBaseUrl(String value, {String? flavorOverride}) {
    final activeFlavor = flavorOverride ?? flavor;
    final devMode = activeFlavor == 'dev' || activeFlavor == 'development';
    final stagingMode = activeFlavor == 'staging';
    final prodMode = activeFlavor == 'prod';


    if (!devMode && !stagingMode && !prodMode) {
      throw FormatException('Unsupported FLAVOR: $activeFlavor');
    }


    if (value.isEmpty || value.trim() != value) {
      throw const FormatException(
        'API base URL cannot be empty or have whitespace',
      );
    }


    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasScheme ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw FormatException('Invalid API base URL: $value');
    }


    final isLocalOrPrivate = isLocalOrPrivateHost(uri.host);
    if (prodMode || stagingMode) {
      if (uri.scheme != 'https' || isLocalOrPrivate) {
        throw FormatException(
          'Production/staging API base URL must be a public HTTPS endpoint: $value',
        );
      }
      if (prodMode && !approvedProdHosts.contains(uri.host.toLowerCase())) {
        throw FormatException(
          'Production API base URL host is not approved: ${uri.host}',
        );
      }
    } else if (devMode) {
      final allowedInDev =
          uri.scheme == 'https' || (uri.scheme == 'http' && isLocalOrPrivate);
      if (!allowedInDev) {
        throw FormatException(
          'Development cleartext HTTP is restricted to approved local/LAN hosts: $value',
        );
      }
    }


    final portMatch = RegExp(r':(\d+)(?:/)?$').firstMatch(value);
    if (portMatch != null) {
      final port = int.tryParse(portMatch.group(1)!);
      if (port == null || port <= 0 || port > 65535) {
        throw FormatException('Invalid port: $value');
      }
    }
    if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) {
      throw FormatException('Invalid port: $value');
    }
    return value.replaceFirst(RegExp(r'/$'), '');
  }


  static void requireApiOrigin(Uri uri) {
    if (uri.hasScheme && uri.scheme.isNotEmpty && uri.host.isNotEmpty) {
      final origin = uri.origin;
      final expectedOrigin = Uri.parse(apiBaseUrl).origin;
      if (origin != expectedOrigin) {
        throw FormatException('Foreign origin rejected: $origin (expected $expectedOrigin)');
      }
    }
  }


  /// SHA-256 of the SubjectPublicKeyInfo. Two pins: current + backup.
  /// Rotate the backup BEFORE the current certificate expires.
  static const pinnedSpkiSha256 = <String>[
    'sha256/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
    'sha256/BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=',
  ];


  static const connectTimeout = Duration(seconds: 12);
  static const receiveTimeout = Duration(seconds: 25);
}
