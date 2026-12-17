import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/providers/follow_provider.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';
import 'package:health_tribe_app/features/profile/widgets/profile_header_section.dart';

class _TestAuthProvider extends AuthProvider {
  @override
  bool get isLoggedIn => true;

  @override
  Map<String, dynamic>? get user => const {'id': 'viewer-1', 'name': 'Viewer'};

  @override
  Map<String, dynamic>? get profile =>
      const {'id': 'viewer-1', 'full_name': 'Viewer'};

  @override
  String get displayName => 'Viewer';
}

class _TestFollowNotifier extends FollowNotifier {
  @override
  Future<void> toggleFollow(
    String targetUserId, {
    bool isPrivate = false,
    String? currentUserId,
  }) async {
    final cleanId = targetUserId.trim();
    final isFollowing = state.followingIds.contains(cleanId);
    final isPending = state.pendingRequestIds.contains(cleanId);

    if (isFollowing || isPending) {
      state = state.copyWith(
        followingIds: {...state.followingIds}..remove(cleanId),
        pendingRequestIds: {...state.pendingRequestIds}..remove(cleanId),
      );
    } else if (isPrivate) {
      state = state.copyWith(
        pendingRequestIds: {...state.pendingRequestIds, cleanId},
      );
    } else {
      state = state.copyWith(
        followingIds: {...state.followingIds, cleanId},
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('user_profile_race_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets(
    'unfollowing a private profile while posts are loading locks UI, ignores stale response, and reloads when access is restored',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final firstPostsCompleter = Completer<ApiResponse>();
      final secondPostsCompleter = Completer<ApiResponse>();
      int postsCallCount = 0;

      final fakePostsPayload = [
        {
          'id': 'post-1',
          'user_id': 'target-1',
          'author_name': 'Private User',
          'caption': 'Private post 1',
          'media_urls': <String>[],
          'created_at': DateTime(2026, 1, 1).toIso8601String(),
        },
        {
          'id': 'post-2',
          'user_id': 'target-1',
          'author_name': 'Private User',
          'caption': 'Private post 2',
          'media_urls': <String>[],
          'created_at': DateTime(2026, 1, 2).toIso8601String(),
        },
      ];

      Future<ApiResponse> fakeAuthGet(String path) async {
        if (path == 'api/users/target-1') {
          return ApiResponse(
            success: true,
            statusCode: 200,
            data: {
              'id': 'target-1',
              'full_name': 'Private User',
              'bio': 'Private bio',
              'followers_count': 10,
              'following_count': 5,
              'is_following': true,
              'follow_status': 'ACCEPTED',
              'is_private': true,
            },
          );
        }
        if (path == 'api/stories/user/target-1') {
          postsCallCount++;
          if (postsCallCount == 1) {
            return firstPostsCompleter.future;
          }
          return secondPostsCompleter.future;
        }
        return ApiResponse(success: false, statusCode: 404, error: 'Not found');
      }

      late _TestFollowNotifier followNotifier;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((ref) => _TestAuthProvider()),
            followProvider.overrideWith((ref) {
              followNotifier = _TestFollowNotifier();
              return followNotifier;
            }),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(412, 915),
                textScaler: TextScaler.linear(0.85),
              ),
              child: UserProfilePage(
                userId: 'target-1',
                userName: 'Private User',
                initialIsFollowing: true,
                authGetOverride: fakeAuthGet,
              ),
            ),
          ),
        ),
      );

      // Let profile details resolve; first posts request is still held.
      await tester.pump();
      await tester.pump();

      expect(postsCallCount, 1);
      final followButtonFinder = find.widgetWithText(InkWell, 'Following');
      expect(followButtonFinder, findsOneWidget);
      expect(find.byType(TabBarView), findsOneWidget);
      expect(find.text('This Account is Private'), findsNothing);

      // Unfollow while the first posts response is still in flight.
      await tester.tap(followButtonFinder);
      await tester.pump();

      // Lock screen appears immediately, tabs are hidden, and Stories is 0.
      expect(find.text('This Account is Private'), findsOneWidget);
      expect(find.byType(TabBarView), findsNothing);
      final storiesStatLocked = tester.widget<ProfileStatItem>(
        find.widgetWithText(ProfileStatItem, 'Stories'),
      );
      expect(storiesStatLocked.value, '0');

      // Now let the stale first posts response finish.
      firstPostsCompleter.complete(
        ApiResponse(
          success: true,
          statusCode: 200,
          data: {'stories': fakePostsPayload},
        ),
      );
      await tester.pump();
      await tester.pump();

      // Lock screen must stay visible, tabs hidden, and Stories still 0.
      expect(find.text('This Account is Private'), findsOneWidget);
      expect(find.byType(TabBarView), findsNothing);
      final storiesStatAfterStale = tester.widget<ProfileStatItem>(
        find.widgetWithText(ProfileStatItem, 'Stories'),
      );
      expect(storiesStatAfterStale.value, '0');

      // Restore accepted access and verify a fresh posts request loads normally.
      followNotifier.setInitialUserStats(
        targetUserId: 'target-1',
        followersCount: 10,
        followingCount: 5,
        isFollowing: true,
        status: FollowStatus.accepted,
      );
      await tester.pump();

      expect(postsCallCount, 2);

      secondPostsCompleter.complete(
        ApiResponse(
          success: true,
          statusCode: 200,
          data: {'stories': fakePostsPayload},
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('This Account is Private'), findsNothing);
      expect(find.byType(TabBarView), findsOneWidget);
      final storiesStatRestored = tester.widget<ProfileStatItem>(
        find.widgetWithText(ProfileStatItem, 'Stories'),
      );
      expect(storiesStatRestored.value, '2');
    },
  );
}
