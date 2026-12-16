import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'compliance_providers.dart';
import '../moderation/api_user_mute_service.dart';

class MutedUsersState {
  const MutedUsersState({
    this.users = const [],
    this.loaded = false,
    this.loading = false,
    this.busy = const {},
    this.error,
  });
  final List<MutedUser> users;
  final bool loaded;
  final bool loading;
  final Set<String> busy;
  final String? error;
  bool contains(String id) =>
      users.any((u) => u.userId == canonicalModerationId(id));
}

class MutedUsersNotifier extends StateNotifier<MutedUsersState> {
  MutedUsersNotifier(this._service) : super(const MutedUsersState());
  final ApiUserMuteService _service;
  Future<void>? _loading;
  int _generation = 0;

  Future<void> load() {
    if (state.busy.isNotEmpty)
      return Future.error(StateError('Mute update in progress'));
    return _loading ??= _load();
  }

  Future<void> _load() async {
    final generation = _generation;
    state = MutedUsersState(
      users: state.users,
      loaded: state.loaded,
      loading: true,
      busy: state.busy,
    );
    try {
      final users = await _service.getMutedUsers();
      if (!mounted || generation != _generation) {
        throw StateError('Mute request belongs to an expired state');
      }
      state = MutedUsersState(users: users, loaded: true, busy: state.busy);
    } catch (_) {
      if (mounted && generation == _generation) {
        state = MutedUsersState(
          users: state.users,
          loaded: state.loaded,
          busy: state.busy,
          error: 'Unable to load muted accounts. Try again.',
        );
      }
      rethrow;
    } finally {
      _loading = null;
    }
  }

  Future<void> setMuted(
    String userId,
    bool muted, {
    String displayName = 'User',
    String? avatarUrl,
  }) async {
    final id = canonicalModerationId(userId);
    if (id == null) throw ArgumentError('A canonical user UUID is required');
    if (!state.loaded || state.loading)
      throw StateError('Load mute status first');
    if (state.busy.contains(id))
      throw StateError('Mute update already in progress');
    ++_generation;
    state = MutedUsersState(
      users: state.users,
      loaded: true,
      busy: {...state.busy, id},
    );
    try {
      await _service.setMuted(id, muted);
      if (!mounted) throw StateError('The authenticated account changed');
      final users = state.users.where((u) => u.userId != id).toList();
      if (muted)
        users.add(
          MutedUser(userId: id, displayName: displayName, avatarUrl: avatarUrl),
        );
      state = MutedUsersState(users: users, loaded: true, busy: state.busy);
    } finally {
      if (mounted)
        state = MutedUsersState(
          users: state.users,
          loaded: state.loaded,
          busy: {...state.busy}..remove(id),
        );
    }
  }
}

final mutedUsersNotifierProvider =
    StateNotifierProvider<MutedUsersNotifier, MutedUsersState>((ref) {
      ref.watch(moderationAccountProvider);
      return MutedUsersNotifier(ref.watch(userMuteServiceProvider));
    });
