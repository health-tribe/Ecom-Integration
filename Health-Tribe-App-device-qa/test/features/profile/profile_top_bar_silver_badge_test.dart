import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/profile/domain/membership_state.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/health_tribe_club_page.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/health_tribe_club_perks_page.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/whey_reward_details_page.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/basic_membership_claim_sheet.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/silver_activation_sheet.dart';
import 'package:health_tribe_app/features/profile/providers/membership_provider.dart';
import 'package:health_tribe_app/features/profile/widgets/profile_header_section.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_transaction.dart';
import 'package:health_tribe_app/features/rewards/providers/silver_club_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/screens/wallet_activity_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilverClubRecordingApi extends ApiClient {
  _SilverClubRecordingApi() : super(Dio());

  String? postedPath;
  Object? postedBody;

  @override
  Future<T> post<T>(String path, {Object? body, bool skipAuth = false}) async {
    postedPath = path;
    postedBody = body;
    return <String, dynamic>{
      'badge_claimed': true,
      'credited_tasks': <String>['complete_profile'],
    } as T;
  }
}

void main() {
  Widget wrapWithApp(
    Widget child, {
    MembershipNotifier? membership,
    SyncSilverClub? syncClub,
  }) {
    return ProviderScope(
      overrides: [
        profileMembershipProvider.overrideWith(
          (ref) => membership ?? (MembershipNotifier(autoLoad: false)
            ..markSilverInviteSeen()),
        ),
        walletBalanceProvider.overrideWith(
          (ref) async => const WalletBalance(
            silver: 700,
            gold: 1100,
            hasSeparateBalances: true,
            lifetimeEarnedInr: 1290,
          ),
        ),
        walletAccountProvider.overrideWithValue('test-account'),
        walletGoldOffersProvider.overrideWith((ref) async => []),
        silverClubMilestonesProvider.overrideWith(
          (ref) async => const SilverClubMilestones(
            mealDays: 4,
            activeDays: 4,
            consistencyEarned: false,
            longestStreak: 4,
          ),
        ),
        for (final coin in WalletCoin.values)
          walletCoinActivityProvider((offset: 0, coin: coin)).overrideWith(
            (ref) async => const WalletActivityPage(items: [], total: 0, limit: 20, offset: 0),
          ),
        syncSilverClubProvider.overrideWithValue(
          syncClub ??
              (account, claimBadge) async => {
                'badge_claimed': claimBadge,
                'credited_tasks': <String>[],
              },
        ),
        walletActivityProvider(0).overrideWith(
          (ref) async => const WalletActivityPage(
            items: [],
            total: 0,
            limit: 20,
            offset: 0,
          ),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(body: child),
      ),
    );
  }

  group('ProfileTopBar & MembershipBadgeButton', () {
    testWidgets('ProfileTopBar places Wallet between the Silver badge and menu', (
      tester,
    ) async {
      var openedWallet = false;
      await tester.pumpWidget(
        wrapWithApp(ProfileTopBar(onWalletPressed: () => openedWallet = true)),
      );
      await tester.pumpAndSettle();

      final badgeFinder = find.byType(MembershipBadgeButton);
      expect(badgeFinder, findsOneWidget);
      expect(find.text('Claim Basic Membership'), findsOneWidget);
      expect(find.byType(ProfileAvatar), findsNothing);

      final svgIcons = find.descendant(
        of: find.byType(ProfileTopBar),
        matching: find.byType(SvgPicture),
      );
      expect(svgIcons, findsNWidgets(2));

      final leftRect = tester.getRect(svgIcons.at(0));
      final badgeRect = tester.getRect(badgeFinder);
      final rightRect = tester.getRect(svgIcons.at(1));

      expect(leftRect.right, lessThanOrEqualTo(badgeRect.left));
      final wallet = find.byTooltip('Wallet');
      final walletRect = tester.getRect(wallet);
      expect(badgeRect.right, lessThanOrEqualTo(walletRect.left));
      expect(walletRect.right, lessThanOrEqualTo(rightRect.left));

      await tester.tap(wallet);
      expect(openedWallet, isTrue);
    });

    testWidgets('tapping SilverBadgeButton triggers default snackbar when no callback is provided', (
      tester,
    ) async {
      await tester.pumpWidget(wrapWithApp(const ProfileTopBar()));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(MembershipBadgeButton));
      await tester.pump();

      expect(find.text('Claim button tapped'), findsOneWidget);
    });

    testWidgets('tapping SilverBadgeButton invokes custom callback when provided', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        wrapWithApp(
          ProfileTopBar(
            badgeLabel: 'Claim Badge',
            onClaimBadgePressed: () => tapped = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Claim Badge'), findsOneWidget);
      await tester.tap(find.byType(MembershipBadgeButton));
      await tester.pump();

      expect(tapped, isTrue);
    });

    testWidgets('ProfileQuickEditAvatar renders initials and quick-edit icon', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapWithApp(
          const ProfileQuickEditAvatar(
            displayName: 'Health Tribe',
            avatarUrl: '',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ProfileAvatar), findsOneWidget);
      expect(find.text('HT'), findsOneWidget);
      expect(find.byIcon(Icons.add), findsOneWidget);
    });

    testWidgets('MembershipProfileHeader renders Silver state with Basic Membership', (
      tester,
    ) async {
      var findFriendsTapped = false;
      var openedWallet = false;
      await tester.pumpWidget(
        wrapWithApp(
          MembershipProfileHeader(
            profile: const {
              'id': 'u1',
              'followers_count': 12,
              'following_count': 8,
            },
            displayName: 'Natasha Lon',
            avatarUrl: '',
            bio: 'Healthy living',
            style: MembershipStyle.forTier(ProfileMembershipTier.silver),
            badgeLabel: 'Basic Membership',
            userStoriesCount: 5,
            onFindFriends: () => findFriendsTapped = true,
            onWalletPressed: () => openedWallet = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Basic Membership'), findsOneWidget);
      expect(find.byType(MembershipBadgeButton), findsOneWidget);
      expect(find.text('Natasha Lon'), findsOneWidget);
      expect(find.text('Healthy living'), findsOneWidget);
      expect(find.text('Stories'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('Followers'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(find.text('Following'), findsOneWidget);
      expect(find.text('8'), findsOneWidget);
      expect(find.text('Edit Profile'), findsOneWidget);
      expect(find.text('Share Profile'), findsOneWidget);
      expect(find.byIcon(Icons.add), findsOneWidget);
      expect(find.byType(SvgPicture), findsNWidgets(2));
      expect(find.byIcon(Icons.person_search_outlined), findsOneWidget);

      await tester.tap(find.byIcon(Icons.person_search_outlined));
      await tester.pump();
      expect(findFriendsTapped, isTrue);

      final wallet = find.byTooltip('Wallet');
      final menu = find.byTooltip('Menu');
      expect(tester.getRect(wallet).right, lessThanOrEqualTo(tester.getRect(menu).left));
      await tester.tap(wallet);
      expect(openedWallet, isTrue);
    });

    testWidgets('MembershipProfileHeader renders Gold earned state keeping + and menu without back arrow', (
      tester,
    ) async {
      var badgeTapped = false;
      await tester.pumpWidget(
        wrapWithApp(
          MembershipProfileHeader(
            profile: const {
              'id': 'u1',
              'followers_count': 12,
              'following_count': 8,
            },
            displayName: 'Natasha Lon',
            avatarUrl: '',
            bio: 'Healthy living',
            style: MembershipStyle.forTier(ProfileMembershipTier.gold),
            badgeLabel: 'Earned',
            userStoriesCount: 5,
            onBadgePressed: () => badgeTapped = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MembershipBadgeButton), findsOneWidget);
      expect(find.text('Earned'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing);
      expect(find.byType(SvgPicture), findsNWidgets(2));

      await tester.tap(find.byType(MembershipBadgeButton));
      await tester.pump();
      expect(badgeTapped, isTrue);
    });

    testWidgets('RewardTaskCard renders active and completed states', (
      tester,
    ) async {
      var activeTapped = false;
      var completedTapped = false;
      await tester.pumpWidget(
        wrapWithApp(
          Column(
            children: [
              RewardTaskCard(
                title: 'Complete your profile',
                reward: '+100 Silver Coins',
                action: 'Update',
                icon: Icons.person_outline,
                onPressed: () => activeTapped = true,
              ),
              RewardTaskCard(
                dark: true,
                isCompleted: true,
                title: 'Log your first meal',
                reward: '+500 Silver Coins',
                action: 'Completed',
                icon: Icons.restaurant_outlined,
                onPressed: () => completedTapped = true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      await tester.tap(find.text('Update'));
      await tester.tap(find.text('Completed'));
      await tester.pump();

      expect(activeTapped, isTrue);
      expect(completedTapped, isFalse);
    });

    testWidgets('showSilverActivationSuccess renders gift SVGs/PNGs and returns true on Continue', (
      tester,
    ) async {
      bool? confirmed;
      await tester.pumpWidget(
        wrapWithApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                confirmed = await showSilverActivationSuccess(context);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(SilverActivationSheet), findsOneWidget);
      expect(find.text('Congratulations!'), findsOneWidget);
      expect(
        find.text('You’ve successfully activated\nyour Basic Membership.'),
        findsOneWidget,
      );
      expect(find.byType(SvgPicture), findsNWidgets(2));
      expect(find.byType(Image), findsNWidgets(2));

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(confirmed, isTrue);
    });

    testWidgets('HealthTribeClubPage opens WheyRewardDetailsPage and preserves scroll on return', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final membership = MembershipNotifier(autoLoad: false);
      await membership.claimSilverBadge();
      ClubMembershipTask? tappedTask;
      await tester.pumpWidget(
        wrapWithApp(
          HealthTribeClubPage(
            onTaskPressed: (task) => tappedTask = task,
          ),
          membership: membership,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'Profile'), findsOneWidget);
      expect(find.text('Silver'), findsOneWidget);
      expect(find.text('NEXT TIER · CONSISTENT'), findsOneWidget);
      final badges = find.text('Challenges & badges');
      await tester.ensureVisible(badges);
      await tester.tap(badges);
      await tester.pumpAndSettle();

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('Complete your profile'),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Complete your profile'));
      await tester.pump();
      expect(tappedTask, ClubMembershipTask.completeProfile);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('silver-whey-perk')),
        250,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();

      final scrollBefore =
          tester.state<ScrollableState>(scrollable).position.pixels;
      expect(scrollBefore, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('silver-whey-perk')));
      await tester.pumpAndSettle();

      expect(find.byType(WheyRewardDetailsPage), findsOneWidget);
      expect(find.text('Whey gift pack'), findsOneWidget);
      expect(find.text('Back to membership'), findsOneWidget);

      await tester.tap(find.text('Back to membership'));
      await tester.pumpAndSettle();

      expect(find.byType(HealthTribeClubPage), findsOneWidget);
      final scrollAfter =
          tester.state<ScrollableState>(scrollable).position.pixels;
      expect(scrollAfter, equals(scrollBefore));
    });

    testWidgets('HealthTribeClubPerksPage Continue navigates to HealthTribeClubPage', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapWithApp(const HealthTribeClubPerksPage()),
      );
      await tester.pumpAndSettle();

      expect(find.text('HEALTH TRIBE CLUB'), findsOneWidget);
      expect(find.text('Perks for people\nWho show up'), findsOneWidget);
      expect(find.text('PREMIUM'), findsOneWidget);
      expect(find.text('REWARD POINTS'), findsOneWidget);
      expect(find.text('CLUB TIERS'), findsOneWidget);
      expect(find.text('Basic'), findsOneWidget);
      expect(find.text('Consistent'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.byType(HealthTribeClubPage), findsOneWidget);
      expect(find.text('Basic Membership'), findsOneWidget);
      expect(find.text('0 of 4 complete'), findsNothing);
      expect(find.text('700'), findsOneWidget);
      expect(find.text('Silver Coins balance'), findsOneWidget);
      expect(find.text('Gold Coins balance'), findsOneWidget);

      for (final (label, expectedTitle) in const [
        ('Silver Coins balance', 'Silver Coins'),
        ('Gold Coins balance', 'Gold Coins Balance'),
      ]) {
        final row = find.text(label);
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.text(expectedTitle), findsOneWidget);
        expect(find.text('No wallet activity yet.'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    });
  });

  testWidgets('Silver unlocks the rewards checklist before any tasks', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final membership = MembershipNotifier(autoLoad: false);
    final confirmation = Completer<Map<String, dynamic>>();
    final claimAccounts = <String>[];
    await tester.pumpWidget(
      wrapWithApp(
        const HealthTribeClubPage(),
        membership: membership,
        syncClub: (account, claimBadge) async {
          if (!claimBadge) {
            return {'badge_claimed': false, 'credited_tasks': <String>[]};
          }
          claimAccounts.add(account);
          return confirmation.future;
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Unlock Basic Membership for free'), findsOneWidget);
    expect(find.text('0 of 4 complete'), findsNothing);
    await tester.tap(find.text('Claim Basic Membership for free').hitTestable());
    await tester.pumpAndSettle();

    expect(claimAccounts, ['test-account']);
    expect(membership.state.tier, ProfileMembershipTier.standard);
    expect(find.text('Congratulations!'), findsNothing);

    confirmation.complete({
      'badge_claimed': true,
      'credited_tasks': <String>[],
    });
    await tester.pumpAndSettle();
    expect(membership.state.tier, ProfileMembershipTier.silver);
    expect(find.text('Congratulations!'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(membership.state.tier, ProfileMembershipTier.silver);
    expect(find.text('ACTIVE'), findsOneWidget);
    expect(find.text('0 of 8 badges earned'), findsOneWidget);

    membership.syncContext(hasCompletedProfile: true);
    await tester.pumpAndSettle();
    expect(find.text('0 of 8 badges earned'), findsOneWidget);
    await tester.ensureVisible(find.text('Challenges & badges'));
    await tester.tap(find.text('Challenges & badges'));
    await tester.pumpAndSettle();
    expect(find.text('Claim'), findsOneWidget);
    expect(find.text('+100 Coins'), findsOneWidget);
  });

  testWidgets('Silver wallet opens separate histories and expands measured badges', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final membership = MembershipNotifier(autoLoad: false);
    await membership.claimSilverBadge();
    membership.syncContext(
      hasCompletedProfile: true,
      hasLoggedMeal: true,
      hasConnectedHealth: true,
      hasJoinedMealChallenge: true,
    );
    await tester.pumpWidget(wrapWithApp(const HealthTribeClubPage(), membership: membership));
    await tester.pumpAndSettle();

    expect(find.text('₹1,290'), findsOneWidget);
    expect(find.text('0 of 8 badges earned'), findsOneWidget);
    expect(find.text('7-day meal finisher'), findsNothing);

    for (final (label, title) in [
      ('SILVER COINS BALANCE', 'Silver Coins'),
      ('GOLD COINS BALANCE', 'Gold Coins Balance'),
    ]) {
      final row = find.text(label);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    final badges = find.text('Challenges & badges');
    await tester.ensureVisible(badges);
    await tester.tap(badges);
    await tester.pumpAndSettle();
    expect(find.text('4 of 7 days'), findsOneWidget);
    expect(find.text('First bite · First meal'), findsOneWidget);
    expect(find.text('Claim'), findsNWidgets(4));
    final showLess = find.text('Show less');
    await tester.ensureVisible(showLess);
    await tester.pumpAndSettle();
    await tester.tap(showLess);
    await tester.pumpAndSettle();
    expect(find.text('7-day meal finisher'), findsNothing);

    final target = find.text('View target');
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(find.text('4 of 8 active days'), findsOneWidget);
  });

  for (final requestFails in [false, true]) {
    final outcome = requestFails ? 'the request fails' : 'the backend declines';
    testWidgets('Silver activation stays hidden when $outcome', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final membership = MembershipNotifier(autoLoad: false);
      var claimAttempts = 0;

      await tester.pumpWidget(
        wrapWithApp(
          const HealthTribeClubPage(),
          membership: membership,
          syncClub: (account, claimBadge) async {
            if (claimBadge) {
              claimAttempts++;
              if (requestFails) throw StateError('offline');
            }
            return {'badge_claimed': false, 'credited_tasks': <String>[]};
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Claim Basic Membership for free').hitTestable());
      await tester.pumpAndSettle();

      expect(claimAttempts, 1);
      expect(membership.state.tier, ProfileMembershipTier.standard);
      expect(find.text('Congratulations!'), findsNothing);
      expect(
        find.text('Could not confirm your Basic Membership. Try again.'),
        findsOneWidget,
      );
    });
  }

  test('Silver Club sync keeps saved pending tasks out of the API body', () async {
    const account = '168e36f2-4ddc-4596-8cb6-caee120820a1';
    const pendingKey = 'silver_club_pending_v1_$account';
    SharedPreferences.setMockInitialValues({
      pendingKey: <String>['complete_profile'],
      '${pendingKey}_manual_v2': true,
    });

    final api = _SilverClubRecordingApi();
    final container = ProviderContainer(
      overrides: [apiClientProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);

    final rewards = SilverClubRewards(
      account: account,
      syncClub: container.read(syncSilverClubProvider),
      refreshWallet: () async => true,
    );
    addTearDown(rewards.dispose);

    expect(await rewards.sync(claimBadge: true), isTrue);
    expect(api.postedPath, '/api/wallet/silver-club/sync');
    expect(api.postedBody, <String, dynamic>{
      'expected_account': account,
      'claim_badge': true,
    });
    expect(rewards.state.credited, {'complete_profile'});
    expect(rewards.state.pending, isEmpty);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(pendingKey), isNull);
  });

  test('Silver rewards survive failed sync and clear after refreshing balance', () async {
    SharedPreferences.setMockInitialValues({});
    var online = false;
    var balanceAvailable = false;
    final sent = <String>[];
    final first = SilverClubRewards(
      account: 'test-user',
      syncClub: (account, claimBadge) async {
        sent.add(account);
        if (!online) throw StateError('offline');
        return {'badge_claimed': true, 'credited_tasks': ['complete_profile']};
      },
      refreshWallet: () async => balanceAvailable,
    );
    await first.sync(claimBadge: true, completed: {'complete_profile'});
    final saved = await SharedPreferences.getInstance();
    expect(saved.getStringList('silver_club_pending_v1_test-user'), ['complete_profile']);
    first.dispose();

    final retry = SilverClubRewards(
      account: 'test-user',
      syncClub: (account, claimBadge) async {
        sent.add(account);
        return {'badge_claimed': true, 'credited_tasks': ['complete_profile']};
      },
      refreshWallet: () async => balanceAvailable,
    );
    online = true;
    final prefs = await SharedPreferences.getInstance();
    const key = 'silver_club_pending_v1_test-user';
    await retry.sync(claimBadge: true);
    expect(prefs.getStringList(key), ['complete_profile']);
    expect(retry.state.credited, {'complete_profile'});
    expect(retry.state.pending, isEmpty);
    expect(retry.state.hasSyncError, isTrue);

    balanceAvailable = true;
    await retry.sync(claimBadge: true);
    expect(prefs.getStringList(key), isNull);
    expect(sent, ['test-user', 'test-user', 'test-user']);
    retry.dispose();
  });

  group('MembershipNotifier persistence and eligibility', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('persists claimed Silver tier across notifier recreation', () async {
      final first = MembershipNotifier(autoLoad: false);
      expect(first.state.tier, ProfileMembershipTier.standard);

      final claimed = await first.claimSilverBadge();
      expect(claimed, isTrue);
      expect(first.state.tier, ProfileMembershipTier.silver);

      final reopened = MembershipNotifier(autoLoad: false);
      await reopened.loadSavedTier();
      expect(reopened.state.tier, ProfileMembershipTier.silver);
    });

    test('failed Silver claim keeps standard tier', () async {
      final notifier = MembershipNotifier(
        autoLoad: false,
        claimSilverOverride: () async => false,
      );

      final claimed = await notifier.claimSilverBadge();
      expect(claimed, isFalse);
      expect(notifier.state.tier, ProfileMembershipTier.standard);
    });

    test('enforces Gold points threshold only after Silver is claimed', () async {
      final notifier = MembershipNotifier(autoLoad: false);

      // Standard tier must not auto-promote to Gold even with >= threshold points.
      notifier.syncContext(lifetimePoints: kGoldMembershipPointsThreshold);
      expect(notifier.state.tier, ProfileMembershipTier.standard);

      // Reset below threshold, claim Silver, and confirm sub-threshold points stay Silver.
      notifier.syncContext(lifetimePoints: 100);
      await notifier.claimSilverBadge();
      expect(notifier.state.tier, ProfileMembershipTier.silver);

      // Reaching the threshold upgrades Silver -> Gold.
      notifier.syncContext(lifetimePoints: kGoldMembershipPointsThreshold);
      expect(notifier.state.tier, ProfileMembershipTier.gold);
    });

    testWidgets('showBasicMembershipClaimSheet renders Basic Membership copy and returns choice', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showBasicMembershipClaimSheet(context);
                },
                child: const Text('Open Claim'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Claim'));
      await tester.pumpAndSettle();

      expect(find.text('Unlock Basic Membership for free'), findsOneWidget);
      expect(find.text('Claim Basic Membership for free'), findsOneWidget);
      expect(find.text('Maybe later'), findsOneWidget);

      await tester.tap(find.text('Maybe later'));
      await tester.pumpAndSettle();
      expect(result, isFalse);

      await tester.tap(find.text('Open Claim'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Claim Basic Membership for free'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    test('setTierForTesting switches and persists any tier directly', () async {
      final notifier = MembershipNotifier(autoLoad: false);

      await notifier.setTierForTesting(ProfileMembershipTier.gold);
      expect(notifier.state.tier, ProfileMembershipTier.gold);

      final reloaded = MembershipNotifier(autoLoad: false);
      await reloaded.loadSavedTier();
      expect(reloaded.state.tier, ProfileMembershipTier.gold);

      await notifier.setTierForTesting(ProfileMembershipTier.standard);
      expect(notifier.state.tier, ProfileMembershipTier.standard);
    });
  });
}
