import '../../../features/auth/domain/auth_controller.dart';
import '../../../features/auth/domain/auth_state.dart';
import '../moderation/api_content_report_service.dart';
import '../moderation/api_user_block_service.dart';
import '../moderation/api_user_mute_service.dart';
import '../../network/api_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'terms_acceptance_service.dart';
import 'content_report_service.dart';
import 'user_block_service.dart';

/// Provider for Terms of Use acceptance service.
final termsAcceptanceServiceProvider = Provider<ITermsAcceptanceService>((ref) {
  return MockTermsAcceptanceService(currentTermsVersion: '1.0');
});

/// StateNotifier to track reactive terms acceptance status.
class TermsAcceptedNotifier extends StateNotifier<AsyncValue<bool>> {
  final ITermsAcceptanceService _service;

  TermsAcceptedNotifier(this._service) : super(const AsyncValue.loading()) {
    check();
  }

  Future<void> check() async {
    try {
      final accepted = await _service.hasAcceptedTerms();
      state = AsyncValue.data(accepted);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<TermsAcceptanceResult> recordAcceptance({
    String? userId,
    String source = 'onboarding_screen',
  }) async {
    final result = await _service.recordAcceptance(
      version: _service.currentTermsVersion,
      userId: userId,
      source: source,
    );
    if (result.success) {
      state = const AsyncValue.data(true);
    }
    return result;
  }
}

final termsAcceptedNotifierProvider =
    StateNotifierProvider<TermsAcceptedNotifier, AsyncValue<bool>>((ref) {
      final service = ref.watch(termsAcceptanceServiceProvider);
      return TermsAcceptedNotifier(service);
    });

/// Provider for user & content reporting service.
final contentReportServiceProvider = Provider<IContentReportService>((ref) {
  return ApiContentReportService(ref.watch(apiClientProvider));
});

/// Provider for user blocking and unblocking service.
final userBlockServiceProvider = Provider<IUserBlockService>((ref) {
  final account = ref.watch(moderationAccountProvider);
  var active = true;
  ref.onDispose(() => active = false);
  return ApiUserBlockService(
    isSessionCurrent: () =>
        active && account != null && ref.read(moderationAccountProvider) == account,
  );
});

/// Only an authenticated canonical identity may own moderation state.
final moderationAccountProvider = Provider<String?>((ref) {
  final auth = ref.watch(authControllerProvider);
  final id = switch (auth) {
    Authenticated(:final userId) => userId,
    Refreshing(:final userId) => userId,
    _ => null,
  };
  return canonicalModerationId(id);
});

String? canonicalModerationId(String? value) {
  final id = value?.trim().toLowerCase();
  return id != null &&
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
          ).hasMatch(id)
      ? id
      : null;
}

/// StateNotifier to hold the reactive list of blocked users.
class BlockedUsersNotifier extends StateNotifier<List<BlockedUser>> {
  final IUserBlockService _service;

  // Consumers request a load explicitly so network failures can be surfaced.
  BlockedUsersNotifier(this._service) : super([]);

  int _request = 0;
  Future<void> load() async {
    final request = ++_request;
    final list = await _service.getBlockedUsers();
    if (!mounted || request != _request) {
      throw StateError('Block-state request was superseded');
    }
    state = list;
  }

  Future<BlockUserResult> blockUser({
    required String userId,
    required String userName,
    String? avatarUrl,
    String? reason,
  }) async {
    ++_request;
    final result = await _service.blockUser(
      userId: userId,
      userName: userName,
      avatarUrl: avatarUrl,
      reason: reason,
    );
    if (!mounted) return BlockUserResult.failure('The authenticated account changed.');
    if (result.success && result.isServerConfirmed) {
      final user = result.blockedUser;
      if (user != null) {
        state = [...state.where((item) => item.userId != user.userId), user];
      }
      // Keep confirmed blocks and allow follow synchronization even if reloading fails.
      try {
        await load();
      } catch (_) {
        /* Confirmed state remains authoritative. */
      }
    }
    return result;
  }

  final Map<String, Future<UnblockUserResult>> _unblocking = {};
  Future<UnblockUserResult> unblockUser(String userId) =>
      _unblocking.putIfAbsent(userId, () async {
        try {
          return await _unblockUser(userId);
        } finally {
          _unblocking.remove(userId);
        }
      });

  Future<UnblockUserResult> _unblockUser(String userId) async {
    ++_request;
    final result = await _service.unblockUser(userId);
    if (!mounted) return UnblockUserResult.failure(userId, 'The authenticated account changed.');
    if (result.success && result.isServerConfirmed) {
      state = state
          .where(
            (user) =>
                canonicalModerationId(user.userId) !=
                canonicalModerationId(result.userId),
          )
          .toList();
      try {
        await load();
      } catch (_) {
        /* Preserve the confirmed removal if reload fails. */
      }
    }
    return result;
  }
}

final blockedUsersNotifierProvider =
    StateNotifierProvider<BlockedUsersNotifier, List<BlockedUser>>((ref) {
      ref.watch(moderationAccountProvider);
      final service = ref.watch(userBlockServiceProvider);
      return BlockedUsersNotifier(service);
    });

/// Server-authoritative mute service for authenticated staging sessions.
final userMuteServiceProvider = Provider<ApiUserMuteService>((ref) {
  final account = ref.watch(moderationAccountProvider);
  var active = true;
  ref.onDispose(() => active = false);
  return ApiUserMuteService(
    isSessionCurrent: () =>
        active && account != null && ref.read(moderationAccountProvider) == account,
  );
});
