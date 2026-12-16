import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'challenge_test_fixtures.dart';

/// Test-only [ChallengesRepository] that delegates all account-scoped
/// persistence, enrollments, evidence, and reward ledger operations to the
/// real [LocalChallengesRepository], while supplying an injectable catalog and
/// optional initial enrollments.
class SeededChallengesRepository implements ChallengesRepository {
  SeededChallengesRepository({
    List<UnifiedChallenge>? catalog,
    List<ChallengeEnrollment> initialEnrollments = const [],
    SharedPreferences? prefs,
    String? initialAccountId = 'current_user',
  })  : _catalog = List<UnifiedChallenge>.from(
          catalog ?? ChallengeTestFixtures.defaultCatalog(),
        ),
        _initialEnrollments = List<ChallengeEnrollment>.from(initialEnrollments),
        _delegate = LocalChallengesRepository(
          prefs: prefs,
          initialAccountId: initialAccountId,
        );

  final LocalChallengesRepository _delegate;
  final List<UnifiedChallenge> _catalog;
  final List<ChallengeEnrollment> _initialEnrollments;
  bool _seededInitialEnrollments = false;

  Future<void> _ensureSeeded() async {
    if (_seededInitialEnrollments || _initialEnrollments.isEmpty) return;
    _seededInitialEnrollments = true;
    final existing = await _delegate.getEnrollments();
    if (existing.isEmpty) {
      for (final enrollment in _initialEnrollments) {
        await _delegate.saveEnrollment(enrollment);
      }
    }
  }

  @override
  String? get currentAccountId => _delegate.currentAccountId;

  @override
  Future<void> setAccount(String? accountId) async {
    await _delegate.setAccount(accountId);
  }

  @override
  Future<List<UnifiedChallenge>> getCatalog({bool forceRefresh = false}) async {
    return List<UnifiedChallenge>.unmodifiable(_catalog);
  }

  @override
  Future<UnifiedChallenge?> getChallengeById(String challengeId) async {
    return _catalog.where((c) => c.id == challengeId).firstOrNull;
  }

  @override
  Future<List<ChallengeEnrollment>> getEnrollments() async {
    await _ensureSeeded();
    return _delegate.getEnrollments();
  }

  @override
  Future<ChallengeEnrollment?> getActiveEnrollment(String challengeId) async {
    await _ensureSeeded();
    return _delegate.getActiveEnrollment(challengeId);
  }

  @override
  Future<ChallengeEnrollment> saveEnrollment(
    ChallengeEnrollment enrollment,
  ) {
    if (_seededInitialEnrollments || _initialEnrollments.isEmpty) {
      return _delegate.saveEnrollment(enrollment);
    }
    return _ensureSeeded().then((_) => _delegate.saveEnrollment(enrollment));
  }

  @override
  Future<void> removeEnrollment(String challengeId) async {
    await _ensureSeeded();
    return _delegate.removeEnrollment(challengeId);
  }

  @override
  Future<void> saveEvidence(ChallengeEvidence evidence) =>
      _delegate.saveEvidence(evidence);

  @override
  Future<List<ChallengeEvidence>> getEvidenceForChallenge(String challengeId) =>
      _delegate.getEvidenceForChallenge(challengeId);

  @override
  Future<void> recordRewardTransaction(ChallengeRewardTransaction transaction) =>
      _delegate.recordRewardTransaction(transaction);

  @override
  Future<List<ChallengeRewardTransaction>> getRewardTransactions(
    String challengeId,
  ) =>
      _delegate.getRewardTransactions(challengeId);
}
