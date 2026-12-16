import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app_providers.dart';
import '../services/compliance/compliance_providers.dart';

/// A refresh signal, not a second relationship cache. Existing list owners reload.
final moderationRelationshipRevisionProvider = StateProvider<int>((ref) {
  ref.watch(moderationAccountProvider);
  return 0;
});

final moderationFeedRefreshProvider = Provider<Future<void> Function()>((ref) {
  final account = ref.watch(moderationAccountProvider);
  var active = true;
  ref.onDispose(() => active = false);
  return () async {
    if (!active || account == null || ref.read(moderationAccountProvider) != account) return;
    await ref.read(storyProvider).init();
  };
});

final moderationRelationshipRefreshProvider =
    Provider<Future<void> Function(String)>((ref) {
      final account = ref.watch(moderationAccountProvider);
      var active = true;
      ref.onDispose(() => active = false);
      return (target) async {
        if (!active || account == null || ref.read(moderationAccountProvider) != account) return;
        try {
          await ref
              .read(followProvider.notifier)
              .refreshAfterModeration(account, target, isCurrent: () => active && ref.read(moderationAccountProvider) == account);
        } finally {
          if (active && ref.read(moderationAccountProvider) == account)
            ref.read(moderationRelationshipRevisionProvider.notifier).state++;
        }
      };
    });
