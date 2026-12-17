import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../rewards/providers/wallet_provider.dart';
import '../../domain/models/discover_challenge_model.dart';
import 'challenge_hub_page.dart';
import 'local_meal_challenge_page.dart';
import 'run_challenge_page.dart';

Widget buildChallengeExperience({
  required DiscoverChallenge challenge,
  bool openCurrentDay = false,
}) {
  final promotion = challenge.localPromotion;
  if (promotion == null) {
    return ChallengeHubPage(
      challenge: challenge,
      openCurrentDay: openCurrentDay,
    );
  }
  return Consumer(builder: (context, ref, child) {
    final account = ref.watch(walletAccountProvider);
    if (account == null) return const SizedBox.shrink();
    return switch (promotion) {
      LocalChallengePromotion.meal => LocalMealChallengePage(key: ValueKey(account), accountId: account),
      LocalChallengePromotion.running => RunChallengePage(key: ValueKey(account), accountId: account),
    };
  });
}
