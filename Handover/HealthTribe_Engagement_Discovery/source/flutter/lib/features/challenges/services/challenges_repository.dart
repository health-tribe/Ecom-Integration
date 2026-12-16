import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';

/// Repository interface preparing for future FastAPI integration.
abstract class ChallengesRepository {
  Future<void> setAccount(String? accountId);
  String? get currentAccountId;
  Future<List<UnifiedChallenge>> getCatalog({bool forceRefresh = false});
  Future<UnifiedChallenge?> getChallengeById(String challengeId);
  Future<List<ChallengeEnrollment>> getEnrollments();
  Future<ChallengeEnrollment?> getActiveEnrollment(String challengeId);
  Future<ChallengeEnrollment> saveEnrollment(ChallengeEnrollment enrollment);
  Future<void> removeEnrollment(String challengeId);
  Future<void> saveEvidence(ChallengeEvidence evidence);
  Future<List<ChallengeEvidence>> getEvidenceForChallenge(String challengeId);
  Future<void> recordRewardTransaction(ChallengeRewardTransaction transaction);
  Future<List<ChallengeRewardTransaction>> getRewardTransactions(String challengeId);
}

/// In-memory repository implementing the canonical challenges catalog & local enrollments,
/// with automatic SharedPreferences persistence across app restarts.
class LocalChallengesRepository implements ChallengesRepository {
  static const String _legacyEnrollmentsKey = 'healthtribe_challenge_enrollments';
  static const String _legacyEvidenceKey = 'healthtribe_challenge_evidence';
  static const String _legacyTxKey = 'healthtribe_challenge_transactions';

  LocalChallengesRepository({
    SharedPreferences? prefs,
    String? initialAccountId = 'current_user',
  })  : _prefs = prefs,
        _currentAccountId = initialAccountId {
    _initCatalog();
    if (_currentAccountId != null && _currentAccountId!.isNotEmpty) {
      _initFuture = _loadAccount(_currentAccountId!);
    } else {
      _initFuture = Future.value();
    }
  }

  SharedPreferences? _prefs;
  String? _currentAccountId;
  int _accountEpoch = 0;
  late final Future<void> _initFuture;
  final List<UnifiedChallenge> _catalog = [];
  final Map<String, ChallengeEnrollment> _enrollments = {};
  final Map<String, List<ChallengeEvidence>> _evidence = {};
  final List<ChallengeRewardTransaction> _transactions = [];

  @override
  String? get currentAccountId => _currentAccountId;

  String _enrollmentKey(String accountId) => 'healthtribe_${accountId}_challenge_enrollments';
  String _evidenceKey(String accountId) => 'healthtribe_${accountId}_challenge_evidence';
  String _txKey(String accountId) => 'healthtribe_${accountId}_challenge_transactions';

  @override
  Future<void> setAccount(String? accountId) async {
    await _initFuture;
    final epoch = ++_accountEpoch;
    _currentAccountId = accountId;
    _enrollments.clear();
    _evidence.clear();
    _transactions.clear();

    if (accountId == null || accountId.isEmpty) {
      return;
    }

    await _loadAccount(accountId, epoch);
  }

  Future<void> _loadAccount(String accountId, [int? expectedEpoch]) async {
    final epoch = expectedEpoch ?? _accountEpoch;
    try {
      _prefs ??= await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || _currentAccountId != accountId) return;
      final jsonString = _prefs?.getString(_enrollmentKey(accountId));
      if (jsonString != null && jsonString.isNotEmpty) {
        final decoded = json.decode(jsonString) as Map<String, dynamic>;
        _enrollments.clear();
        for (final entry in decoded.entries) {
          _enrollments[entry.key] =
              ChallengeEnrollment.fromJson(entry.value as Map<String, dynamic>);
        }
      }

      final evidenceString = _prefs?.getString(_evidenceKey(accountId));
      if (evidenceString != null && evidenceString.isNotEmpty) {
        final decoded = json.decode(evidenceString) as Map<String, dynamic>;
        _evidence.clear();
        for (final entry in decoded.entries) {
          _evidence[entry.key] = (entry.value as List)
              .map((e) => ChallengeEvidence.fromJson(e as Map<String, dynamic>))
              .toList();
        }
      }

      final txString = _prefs?.getString(_txKey(accountId));
      if (txString != null && txString.isNotEmpty) {
        final decoded = json.decode(txString) as List;
        _transactions.clear();
        for (final item in decoded) {
          _transactions.add(ChallengeRewardTransaction.fromJson(item as Map<String, dynamic>));
        }
      }
    } catch (_) {}
  }

  void _initCatalog() {
    // Catalog is loaded dynamically from the backend API; no dummy seed items.
  }

  Future<void> _persist() async {
    final accountId = _currentAccountId;
    final epoch = _accountEpoch;
    if (accountId == null || accountId.isEmpty) return;
    try {
      final map = {for (final e in _enrollments.entries) e.key: e.value.toJson()};
      _prefs ??= await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || _currentAccountId != accountId) return;
      await _prefs?.setString(_enrollmentKey(accountId), json.encode(map));
    } catch (_) {}
  }

  Future<void> _persistEvidence() async {
    final accountId = _currentAccountId;
    final epoch = _accountEpoch;
    if (accountId == null || accountId.isEmpty) return;
    try {
      final map = {
        for (final entry in _evidence.entries)
          entry.key: entry.value.map((e) => e.toJson()).toList()
      };
      _prefs ??= await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || _currentAccountId != accountId) return;
      await _prefs?.setString(_evidenceKey(accountId), json.encode(map));
    } catch (_) {}
  }

  Future<void> _persistTransactions() async {
    final accountId = _currentAccountId;
    final epoch = _accountEpoch;
    if (accountId == null || accountId.isEmpty) return;
    try {
      final list = _transactions.map((t) => t.toJson()).toList();
      _prefs ??= await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || _currentAccountId != accountId) return;
      await _prefs?.setString(_txKey(accountId), json.encode(list));
    } catch (_) {}
  }

  @override
  Future<List<UnifiedChallenge>> getCatalog({bool forceRefresh = false}) async {
    await _initFuture;
    return List.unmodifiable(_catalog);
  }

  @override
  Future<UnifiedChallenge?> getChallengeById(String challengeId) async {
    await _initFuture;
    return _catalog.where((c) => c.id == challengeId).firstOrNull;
  }

  @override
  Future<List<ChallengeEnrollment>> getEnrollments() async {
    await _initFuture;
    if (_currentAccountId == null || _currentAccountId!.isEmpty) return const [];
    return _enrollments.values.toList();
  }

  @override
  Future<ChallengeEnrollment?> getActiveEnrollment(String challengeId) async {
    await _initFuture;
    if (_currentAccountId == null || _currentAccountId!.isEmpty) return null;
    final e = _enrollments[challengeId];
    if (e != null && e.isActive) return e;
    return null;
  }

  @override
  Future<ChallengeEnrollment> saveEnrollment(ChallengeEnrollment enrollment) async {
    await _initFuture;
    if (_currentAccountId == null || _currentAccountId!.isEmpty) {
      throw StateError('Cannot modify challenge data while logged out');
    }
    _enrollments[enrollment.challengeId] = enrollment;
    await _persist();
    return enrollment;
  }

  @override
  Future<void> removeEnrollment(String challengeId) async {
    await _initFuture;
    if (_currentAccountId == null || _currentAccountId!.isEmpty) {
      throw StateError('Cannot modify challenge data while logged out');
    }
    _enrollments.remove(challengeId);
    await _persist();
  }

  @override
  Future<void> saveEvidence(ChallengeEvidence evidence) async {
    await _initFuture;
    if (_currentAccountId == null || _currentAccountId!.isEmpty) {
      throw StateError('Cannot modify challenge data while logged out');
    }
    final list = _evidence.putIfAbsent(evidence.challengeId, () => []);
    list.removeWhere((e) => e.dayNumber == evidence.dayNumber);
    list.add(evidence);
    await _persistEvidence();
  }

  @override
  Future<List<ChallengeEvidence>> getEvidenceForChallenge(String challengeId) async {
    await _initFuture;
    if (_currentAccountId == null || _currentAccountId!.isEmpty) return const [];
    return List.unmodifiable(_evidence[challengeId] ?? const []);
  }

  @override
  Future<void> recordRewardTransaction(ChallengeRewardTransaction transaction) async {
    await _initFuture;
    if (_currentAccountId == null || _currentAccountId!.isEmpty) {
      throw StateError('Cannot modify challenge data while logged out');
    }
    _transactions.removeWhere((t) => t.idempotencyKey == transaction.idempotencyKey);
    _transactions.add(transaction);
    await _persistTransactions();
  }

  @override
  Future<List<ChallengeRewardTransaction>> getRewardTransactions(String challengeId) async {
    await _initFuture;
    if (_currentAccountId == null || _currentAccountId!.isEmpty) return const [];
    return List.unmodifiable(_transactions.where((t) => t.challengeId == challengeId));
  }
}

/// Production-grade remote repository interfacing with FastAPI endpoints.
/// Uses DioClient with token authorization, response caching, and local fallback on network failure.
class RemoteChallengesRepository implements ChallengesRepository {
  final ChallengesRepository _localFallback;
  final Dio? _dio;

  RemoteChallengesRepository({
    ChallengesRepository? localFallback,
    Dio? dio,
  })  : _localFallback = localFallback ?? LocalChallengesRepository(),
        _dio = dio;

  @override
  String? get currentAccountId => _localFallback.currentAccountId;

  @override
  Future<void> setAccount(String? accountId) => _localFallback.setAccount(accountId);

  int? _currentDioEpoch() {
    try {
      return DioClient.instance.sessionEpoch;
    } catch (_) {
      return null;
    }
  }

  ({String? accountId, int? dioEpoch}) _captureSession() {
    return (
      accountId: _localFallback.currentAccountId,
      dioEpoch: _currentDioEpoch(),
    );
  }

  bool _isSameSession(({String? accountId, int? dioEpoch}) captured) {
    if (_localFallback.currentAccountId != captured.accountId) return false;
    if (captured.dioEpoch != null && _currentDioEpoch() != captured.dioEpoch) {
      return false;
    }
    return true;
  }

  Dio? get _effectiveDio {
    if (_dio != null) return _dio;
    try {
      return DioClient.instance.dio;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<UnifiedChallenge>> getCatalog({bool forceRefresh = false}) async {
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        final res = await dio.get(
          '/api/v1/challenges',
          options: Options(extra: {'useCache': !forceRefresh}),
        );
        if (res.statusCode == 200 && res.data is List) {
          final list = (res.data as List)
              .map((item) => UnifiedChallenge.fromJson(item as Map<String, dynamic>))
              .toList();
          return list;
        }
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] getCatalog fallback to local: $e');
      }
    }
    return _localFallback.getCatalog(forceRefresh: forceRefresh);
  }

  @override
  Future<UnifiedChallenge?> getChallengeById(String challengeId) async {
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        final res = await dio.get('/api/v1/challenges/$challengeId');
        if (res.statusCode == 200 && res.data is Map<String, dynamic>) {
          return UnifiedChallenge.fromJson(res.data as Map<String, dynamic>);
        }
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] getChallengeById fallback to local: $e');
      }
    }
    return _localFallback.getChallengeById(challengeId);
  }

  @override
  Future<List<ChallengeEnrollment>> getEnrollments() async {
    final captured = _captureSession();
    if (captured.accountId == null || captured.accountId!.isEmpty) {
      return const [];
    }
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        final res = await dio.get('/api/v1/challenges/enrollments');
        if (!_isSameSession(captured)) return const [];
        if (res.statusCode == 200 && res.data is List) {
          final list = (res.data as List)
              .map((item) => ChallengeEnrollment.fromJson(item as Map<String, dynamic>))
              .toList();
          for (final e in list) {
            if (!_isSameSession(captured)) return const [];
            await _localFallback.saveEnrollment(e);
          }
          return list;
        }
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] getEnrollments fallback to local: $e');
      }
    }
    if (!_isSameSession(captured)) return const [];
    return _localFallback.getEnrollments();
  }

  @override
  Future<ChallengeEnrollment?> getActiveEnrollment(String challengeId) async {
    final captured = _captureSession();
    if (captured.accountId == null || captured.accountId!.isEmpty) {
      return null;
    }
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        final res = await dio.get('/api/v1/challenges/enrollments/$challengeId');
        if (!_isSameSession(captured)) return null;
        if (res.statusCode == 200 && res.data is Map<String, dynamic>) {
          final enrollment = ChallengeEnrollment.fromJson(res.data as Map<String, dynamic>);
          if (!_isSameSession(captured)) return null;
          await _localFallback.saveEnrollment(enrollment);
          return enrollment;
        }
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] getActiveEnrollment fallback to local: $e');
      }
    }
    if (!_isSameSession(captured)) return null;
    return _localFallback.getActiveEnrollment(challengeId);
  }

  @override
  Future<ChallengeEnrollment> saveEnrollment(ChallengeEnrollment enrollment) async {
    final captured = _captureSession();
    if (captured.accountId == null || captured.accountId!.isEmpty) {
      throw StateError('Cannot modify challenge data while logged out');
    }
    await _localFallback.saveEnrollment(enrollment);
    if (!_isSameSession(captured)) return enrollment;
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        await dio.post(
          '/api/v1/challenges/enrollments',
          data: enrollment.toJson(),
        );
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] saveEnrollment remote sync deferred: $e');
      }
    }
    return enrollment;
  }

  @override
  Future<void> removeEnrollment(String challengeId) async {
    final captured = _captureSession();
    if (captured.accountId == null || captured.accountId!.isEmpty) {
      throw StateError('Cannot modify challenge data while logged out');
    }
    await _localFallback.removeEnrollment(challengeId);
    if (!_isSameSession(captured)) return;
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        await dio.delete('/api/v1/challenges/enrollments/$challengeId');
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] removeEnrollment remote sync deferred: $e');
      }
    }
  }

  @override
  Future<void> saveEvidence(ChallengeEvidence evidence) async {
    final captured = _captureSession();
    if (captured.accountId == null || captured.accountId!.isEmpty) {
      throw StateError('Cannot modify challenge data while logged out');
    }
    await _localFallback.saveEvidence(evidence);
    if (!_isSameSession(captured)) return;
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        await dio.post(
          '/api/v1/challenges/evidence',
          data: evidence.toJson(),
        );
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] saveEvidence remote sync deferred: $e');
      }
    }
  }

  @override
  Future<List<ChallengeEvidence>> getEvidenceForChallenge(String challengeId) async {
    final captured = _captureSession();
    if (captured.accountId == null || captured.accountId!.isEmpty) {
      return const [];
    }
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        final res = await dio.get('/api/v1/challenges/$challengeId/evidence');
        if (!_isSameSession(captured)) return const [];
        if (res.statusCode == 200 && res.data is List) {
          final list = (res.data as List)
              .map((item) => ChallengeEvidence.fromJson(item as Map<String, dynamic>))
              .toList();
          return list;
        }
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] getEvidenceForChallenge fallback to local: $e');
      }
    }
    if (!_isSameSession(captured)) return const [];
    return _localFallback.getEvidenceForChallenge(challengeId);
  }

  @override
  Future<void> recordRewardTransaction(ChallengeRewardTransaction transaction) async {
    final captured = _captureSession();
    if (captured.accountId == null || captured.accountId!.isEmpty) {
      throw StateError('Cannot modify challenge data while logged out');
    }
    await _localFallback.recordRewardTransaction(transaction);
    if (!_isSameSession(captured)) return;
    final dio = _effectiveDio;
    if (dio != null) {
      try {
        await dio.post(
          '/api/v1/gamification/award',
          data: transaction.toJson(),
        );
      } catch (e) {
        debugPrint('[RemoteChallengesRepository] recordRewardTransaction remote sync deferred: $e');
      }
    }
  }

  @override
  Future<List<ChallengeRewardTransaction>> getRewardTransactions(String challengeId) async {
    final captured = _captureSession();
    if (captured.accountId == null || captured.accountId!.isEmpty) {
      return const [];
    }
    return _localFallback.getRewardTransactions(challengeId);
  }
}
