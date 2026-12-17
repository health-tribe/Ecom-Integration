import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/local_meal_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/presentation/commerce_routes.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/cart_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/order_screens.dart';
import 'package:health_tribe_app/features/commerce/presentation/widgets/commerce_ui.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/health_dashboard_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/rewards/screens/tribe_rewards_screen.dart';
import 'package:health_tribe_app/features/rewards/screens/wallet_activity_screen.dart';
import 'package:health_tribe_app/main.dart';

import 'engagement_identity.dart';

/// Builds a [HealthTribeNavigationAdapter] that strictly maps engagement routes
/// onto existing Health Tribe screens without creating new UI surfaces.
HealthTribeNavigationAdapter buildHostNavigationAdapter({
  required String? Function() currentAccount,
  NavigatorState? Function()? navigatorProvider,
  Future<bool> Function(
    HostDestination destination,
    String account,
    String? entityId,
  )? testOpenOverride,
}) {
  return HealthTribeNavigationAdapter(
    currentAccount: currentAccount,
    openVerified: (destination, account, entityId) async {
      final normalizedAccount =
          EngagementIdentity.normalizeCanonicalProfileId(account);
      final current =
          EngagementIdentity.normalizeCanonicalProfileId(currentAccount());
      if (normalizedAccount == null || current != normalizedAccount) {
        return false;
      }

      if (testOpenOverride != null) {
        return testOpenOverride(destination, normalizedAccount, entityId);
      }

      final nav = (navigatorProvider ?? () => navigatorKey.currentState)();
      if (nav == null || !nav.mounted) return false;

      switch (destination) {
        case HostDestination.onboardingGate:
        case HostDestination.home:
          nav.popUntil((route) => route.isFirst);
          return true;

        case HostDestination.nutrition:
          unawaited(
            nav.push(
              MaterialPageRoute<void>(
                builder: (_) => const FullCameraScreen(initToHealth: false),
              ),
            ),
          );
          return true;

        case HostDestination.healthDashboard:
          unawaited(
            nav.push(
              MaterialPageRoute<void>(
                builder: (_) => const HealthDashboardScreen(),
              ),
            ),
          );
          return true;

        case HostDestination.running:
          unawaited(
            nav.push(
              MaterialPageRoute<void>(
                builder: (_) => RunChallengePage(accountId: normalizedAccount),
              ),
            ),
          );
          return true;

        case HostDestination.walletActivity:
          unawaited(
            nav.push(
              MaterialPageRoute<void>(
                builder: (_) => const WalletActivityScreen(),
              ),
            ),
          );
          return true;

        case HostDestination.tribeRewards:
          unawaited(
            nav.push(
              MaterialPageRoute<void>(
                builder: (_) => const TribeRewardsScreen(),
              ),
            ),
          );
          return true;

        case HostDestination.commerceCart:
          final context = nav.context;
          if (!context.mounted) return false;
          final ref = ProviderScope.containerOf(context, listen: false);
          final repo = ref.read(commerceRepositoryProvider);
          unawaited(
            nav.push(
              MaterialPageRoute<void>(
                builder: (_) => HealthTribeCart(
                  onContinueShopping: () => openCommerceShop(context, replace: true),
                  onCheckoutSession: (session) {
                    nav.push(
                      MaterialPageRoute<void>(
                        builder: (_) => CheckoutScreen(
                          initial: session,
                          openHistory: () {
                            nav.pushReplacement(
                              MaterialPageRoute<void>(
                                builder: (_) => OrderHistoryScreen(
                                  repository: repo,
                                  shop: () =>
                                      openCommerceShop(context, replace: true),
                                ),
                              ),
                            );
                          },
                          openOrder: (order) => nav.push(
                            MaterialPageRoute<void>(
                              builder: (_) => OrderDetailScreen(
                                repository: repo,
                                id: order.id,
                                seed: order,
                              ),
                            ),
                          ),
                          shop: () => nav.popUntil((r) => r.isFirst),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          );
          return true;

        case HostDestination.checkoutReview:
        case HostDestination.paymentStatusReview:
          final context = nav.context;
          if (!context.mounted || entityId == null || entityId.isEmpty) {
            return false;
          }
          final container = ProviderScope.containerOf(context, listen: false);
          final repo = container.read(commerceRepositoryProvider);
          CheckoutSession session;
          try {
            session = await repo.checkoutStatus(entityId);
          } catch (_) {
            return false;
          }
          // Re-verify active canonical account after async fetch (fail closed).
          final postFetchAccount =
              EngagementIdentity.normalizeCanonicalProfileId(currentAccount());
          if (postFetchAccount != normalizedAccount || !nav.mounted) {
            return false;
          }
          if (destination == HostDestination.paymentStatusReview &&
              session.orderId != null &&
              session.orderId!.isNotEmpty) {
            unawaited(
              nav.push(
                MaterialPageRoute<void>(
                  builder: (_) => OrderDetailScreen(
                    repository: repo,
                    id: session.orderId!,
                  ),
                ),
              ),
            );
            return true;
          }
          if (!session.isOpen) {
            return false;
          }
          unawaited(
            shopPush(
              context,
              CheckoutScreen(
                initial: session,
                openHistory: () {
                  nav.pushReplacement(
                    MaterialPageRoute<void>(
                      builder: (_) => OrderHistoryScreen(
                        repository: repo,
                        shop: () => openCommerceShop(context, replace: true),
                      ),
                    ),
                  );
                },
                openOrder: (order) => nav.push(
                  MaterialPageRoute<void>(
                    builder: (_) => OrderDetailScreen(
                      repository: repo,
                      id: order.id,
                      seed: order,
                    ),
                  ),
                ),
                shop: () => nav.popUntil((r) => r.isFirst),
              ),
            ),
          );
          return true;

        case HostDestination.challengeHub:
          if (entityId == localRunChallengeCard.id) {
            unawaited(
              nav.push(
                MaterialPageRoute<void>(
                  builder: (_) => RunChallengePage(accountId: normalizedAccount),
                ),
              ),
            );
            return true;
          }
          if (entityId == localMealChallengeCard.id) {
            unawaited(
              nav.push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      LocalMealChallengePage(accountId: normalizedAccount),
                ),
              ),
            );
            return true;
          }
          final context = nav.context;
          if (context.mounted &&
              entityId != null &&
              OfficialChallengesService.isValidUuid(entityId)) {
            final container = ProviderScope.containerOf(context, listen: false);
            var challenge = container
                .read(discoverChallengesProvider)
                .allChallenges
                .where((c) => c.id == entityId)
                .firstOrNull;
            if (challenge == null) {
              final overview =
                  await OfficialChallengesService.instance.fetchOverview(entityId);
              final postAccount = EngagementIdentity.normalizeCanonicalProfileId(
                currentAccount(),
              );
              if (postAccount != normalizedAccount || !nav.mounted) return false;
              if (overview != null) {
                challenge = DiscoverChallenge(
                  id: entityId,
                  title: overview.title,
                  description: overview.description,
                  category: 'Challenge',
                  imageUrl: overview.cardImageUrl,
                  isSvg: overview.isSvg,
                  progressPromptText: overview.progressPromptText,
                  duration: overview.durationDays > 0
                      ? '${overview.durationDays} Days'
                      : '',
                  participantCount: overview.joinedCount,
                  isJoined: overview.isJoined ?? false,
                  overview: overview,
                );
              }
            }
            if (challenge != null && nav.mounted) {
              unawaited(
                nav.push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        buildChallengeExperience(challenge: challenge!),
                  ),
                ),
              );
              return true;
            }
          }
          unawaited(
            nav.push(
              MaterialPageRoute<void>(
                builder: (_) => const DiscoverPage(showBackButton: true),
              ),
            ),
          );
          return true;
      }
    },
  );
}
