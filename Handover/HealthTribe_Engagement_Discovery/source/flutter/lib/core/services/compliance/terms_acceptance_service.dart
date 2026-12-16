import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Model representing a recorded terms of use acceptance.
class TermsAcceptanceRecord {
  final String version;
  final DateTime acceptedAt;
  final bool isAccepted;
  final String? userId;
  final String source;

  const TermsAcceptanceRecord({
    required this.version,
    required this.acceptedAt,
    required this.isAccepted,
    this.userId,
    this.source = 'onboarding_screen',
  });

  Map<String, dynamic> toJson() => {
    'version': version,
    'acceptedAt': acceptedAt.toIso8601String(),
    'isAccepted': isAccepted,
    'userId': userId,
    'source': source,
  };

  factory TermsAcceptanceRecord.fromJson(Map<String, dynamic> json) =>
      TermsAcceptanceRecord(
        version: json['version'] as String? ?? '1.0',
        acceptedAt:
            DateTime.tryParse(json['acceptedAt'] as String? ?? '') ??
            DateTime.now(),
        isAccepted: json['isAccepted'] as bool? ?? false,
        userId: json['userId'] as String?,
        source: json['source'] as String? ?? 'onboarding_screen',
      );
}

class TermsAcceptanceResult {
  final bool success;
  final TermsAcceptanceRecord? record;
  final String? errorMessage;
  final bool isServerConfirmed;

  const TermsAcceptanceResult({
    required this.success,
    this.record,
    this.errorMessage,
    this.isServerConfirmed = false,
  });

  factory TermsAcceptanceResult.success(
    TermsAcceptanceRecord record, {
    bool isServerConfirmed = false,
  }) {
    return TermsAcceptanceResult(
      success: true,
      record: record,
      isServerConfirmed: isServerConfirmed,
    );
  }

  factory TermsAcceptanceResult.failure(String error) {
    return TermsAcceptanceResult(
      success: false,
      errorMessage: error,
      isServerConfirmed: false,
    );
  }
}

/// Abstract contract for recording Terms of Use and Privacy Policy acceptance.
abstract class ITermsAcceptanceService {
  String get currentTermsVersion;

  Future<bool> hasAcceptedTerms({String? version});

  Future<TermsAcceptanceRecord?> getAcceptanceRecord();

  Future<TermsAcceptanceResult> recordAcceptance({
    required String version,
    String? userId,
    String source = 'onboarding_screen',
  });

  Future<void> clearAcceptance();
}

/// Mock / Local client-side implementation of [ITermsAcceptanceService].
///
/// NOTE: This records acceptance locally in device SharedPreferences for Apple
/// App Store compliance while the dedicated backend acceptance endpoint is
/// finalized. It never claims server-side verification.
class MockTermsAcceptanceService implements ITermsAcceptanceService {
  static const String _prefKeyAccepted = 'compliance_terms_accepted_v1';
  static const String _prefKeyVersion = 'compliance_terms_version';
  static const String _prefKeyTimestamp = 'compliance_terms_timestamp';
  static const String _prefKeyUserId = 'compliance_terms_user_id';
  static const String _prefKeySource = 'compliance_terms_source';

  @override
  final String currentTermsVersion;

  MockTermsAcceptanceService({this.currentTermsVersion = '1.0'});

  @override
  Future<bool> hasAcceptedTerms({String? version}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final accepted = prefs.getBool(_prefKeyAccepted) ?? false;
      if (!accepted) return false;

      final targetVersion = version ?? currentTermsVersion;
      final storedVersion = prefs.getString(_prefKeyVersion);
      return storedVersion == targetVersion;
    } catch (e) {
      debugPrint('[TermsAcceptanceService] Error reading local acceptance: $e');
      return false;
    }
  }

  @override
  Future<TermsAcceptanceRecord?> getAcceptanceRecord() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final accepted = prefs.getBool(_prefKeyAccepted) ?? false;
      if (!accepted) return null;

      final version = prefs.getString(_prefKeyVersion) ?? currentTermsVersion;
      final tsStr = prefs.getString(_prefKeyTimestamp);
      final acceptedAt = tsStr != null
          ? DateTime.tryParse(tsStr) ?? DateTime.now()
          : DateTime.now();
      final userId = prefs.getString(_prefKeyUserId);
      final source = prefs.getString(_prefKeySource) ?? 'onboarding_screen';

      return TermsAcceptanceRecord(
        version: version,
        acceptedAt: acceptedAt,
        isAccepted: true,
        userId: userId,
        source: source,
      );
    } catch (e) {
      debugPrint('[TermsAcceptanceService] Error reading record: $e');
      return null;
    }
  }

  @override
  Future<TermsAcceptanceResult> recordAcceptance({
    required String version,
    String? userId,
    String source = 'onboarding_screen',
  }) async {
    try {
      final now = DateTime.now().toUtc();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKeyAccepted, true);
      await prefs.setString(_prefKeyVersion, version);
      await prefs.setString(_prefKeyTimestamp, now.toIso8601String());
      if (userId != null && userId.isNotEmpty) {
        await prefs.setString(_prefKeyUserId, userId);
      }
      await prefs.setString(_prefKeySource, source);

      final record = TermsAcceptanceRecord(
        version: version,
        acceptedAt: now,
        isAccepted: true,
        userId: userId,
        source: source,
      );

      debugPrint(
        '[TermsAcceptanceService] Client acceptance logged for v$version at $now (mock/local storage).',
      );

      return TermsAcceptanceResult.success(record, isServerConfirmed: false);
    } catch (e) {
      debugPrint('[TermsAcceptanceService] Failed to record acceptance: $e');
      return TermsAcceptanceResult.failure(
        'Unable to record terms acceptance locally: $e',
      );
    }
  }

  @override
  Future<void> clearAcceptance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefKeyAccepted);
      await prefs.remove(_prefKeyVersion);
      await prefs.remove(_prefKeyTimestamp);
      await prefs.remove(_prefKeyUserId);
      await prefs.remove(_prefKeySource);
    } catch (e) {
      debugPrint('[TermsAcceptanceService] Error clearing acceptance: $e');
    }
  }
}
