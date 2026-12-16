import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_draft_model.dart';

void main() {
  group('StoryDraft Model Tests', () {
    test('StoryDraft serializes and parses from Map correctly', () {
      final now = DateTime(2026, 9, 10, 14, 0, 0);
      final draft = StoryDraft(
        id: 'draft_12345',
        originalMediaPaths: ['/data/user/0/cache/image1.jpg', '/data/user/0/cache/image2.jpg'],
        renderedMediaPath: '/data/user/0/cache/rendered.jpg',
        overlaysJson: '[{"text":"Hello World","color":4294967295}]',
        caption: 'Drafting my first story',
        hashtags: ['#Health', '#Fitness'],
        audience: 'friends',
        location: 'New York, NY',
        status: 'draft',
        uploadedMediaUrls: ['https://storage.googleapis.com/health-tribe/media1.jpg'],
        idempotencyKey: 'idemp_draft_12345',
        createdAt: now,
        updatedAt: now,
      );

      final map = draft.toMap();
      expect(map['id'], 'draft_12345');
      expect(map['caption'], 'Drafting my first story');
      expect(map['audience'], 'friends');
      expect(map['status'], 'draft');
      expect(map['hashtags'], ['#Health', '#Fitness']);
      expect(map['originalMediaPaths'], ['/data/user/0/cache/image1.jpg', '/data/user/0/cache/image2.jpg']);
      expect(map['renderedMediaPath'], '/data/user/0/cache/rendered.jpg');
      expect(map['uploadedMediaUrls'], ['https://storage.googleapis.com/health-tribe/media1.jpg']);
      expect(map['idempotencyKey'], 'idemp_draft_12345');
      expect(map['mediaType'], 'image');

      final parsed = StoryDraft.fromMap(map);
      expect(parsed.id, draft.id);
      expect(parsed.caption, draft.caption);
      expect(parsed.audience, draft.audience);
      expect(parsed.status, draft.status);
      expect(parsed.hashtags, draft.hashtags);
      expect(parsed.originalMediaPaths, draft.originalMediaPaths);
      expect(parsed.renderedMediaPath, draft.renderedMediaPath);
      expect(parsed.location, 'New York, NY');
      expect(parsed.uploadedMediaUrls, ['https://storage.googleapis.com/health-tribe/media1.jpg']);
      expect(parsed.idempotencyKey, 'idemp_draft_12345');
      expect(parsed.mediaType, 'image');
      expect(parsed.isVideo, isFalse);
      expect(parsed.isUploading, isFalse);
      expect(parsed.isFailed, isFalse);
      expect(parsed.createdAt, now);
      expect(parsed.updatedAt, now);
    });

    test('Carousel renders and challenge destinations survive draft recovery', () {
      final draft = StoryDraft(
        id: 'carousel',
        originalMediaPaths: ['first.mp4', 'second.jpg'],
        renderedMediaByIndex: {1: 'second-render.jpg'},
        caption: 'Challenge update',
        audience: 'friends',
        challengeId: 'challenge-1',
        mapToChallenges: true,
        mapToFeed: false,
        mapToFriends: true,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );
      final restored = StoryDraft.fromJson(draft.toJson());
      expect(restored.challengeId, 'challenge-1');
      expect(restored.mapToChallenges, isTrue);
      expect(restored.mapToFeed, isFalse);
      expect(restored.mapToFriends, isTrue);
      expect(restored.renderedMediaByIndex, {1: 'second-render.jpg'});
      expect(restored.matchesMedia(['first.mp4', 'second.jpg'], {1: 'second-render.jpg'}, null), isTrue);
      expect(restored.matchesMedia(['trimmed.mp4', 'second.jpg'], {1: 'second-render.jpg'}, null), isFalse);
      expect(restored.matchesMedia(['first.mp4', 'second.jpg'], {0: 'second-render.jpg'}, null), isFalse);
    });

    test('StoryDraft handles missing optional fields and infers mediaType gracefully', () {
      final map = {
        'id': 'draft_minimal',
        'caption': 'Minimal draft',
        'originalMediaPaths': ['/storage/emulated/0/DCIM/workout.mp4'],
      };

      final draft = StoryDraft.fromMap(map);
      expect(draft.id, 'draft_minimal');
      expect(draft.caption, 'Minimal draft');
      expect(draft.audience, 'friends'); // Defaults securely to 'friends' to prevent broadening
      expect(draft.status, 'draft');
      expect(draft.hashtags, isEmpty);
      expect(draft.originalMediaPaths, ['/storage/emulated/0/DCIM/workout.mp4']);
      expect(draft.renderedMediaPath, isNull);
      expect(draft.uploadedMediaUrls, isEmpty);
      expect(draft.idempotencyKey, isNull);
      expect(draft.mediaType, 'video');
      expect(draft.isVideo, isTrue);
    });

    test('StoryDraft sanitizes invalid or corrupted audience values to friends', () {
      final invalidMap = {
        'id': 'draft_invalid_aud',
        'caption': 'Checking privacy',
        'audience': 'PUBLIC_WORLDWIDE_INVALID',
      };
      final draft = StoryDraft.fromMap(invalidMap);
      expect(draft.audience, 'friends');

      final discoverMap = {
        'id': 'draft_discover',
        'caption': 'Discover story',
        'audience': 'discover',
      };
      final discoverDraft = StoryDraft.fromMap(discoverMap);
      expect(discoverDraft.audience, 'discover');
    });

    test('StoryDraft copyWith creates accurate clones', () {
      final now = DateTime.now();
      final draft = StoryDraft(
        id: 'draft_orig',
        originalMediaPaths: ['/path/to/media.mp4'],
        caption: 'Original caption',
        audience: 'discover',
        uploadedMediaUrls: ['https://example.com/video.mp4'],
        idempotencyKey: 'idemp_orig',
        mediaType: 'video',
        createdAt: now,
        updatedAt: now,
      );

      final updated = draft.copyWith(
        caption: 'Updated caption',
        status: 'failed_upload',
        uploadError: 'Network timeout',
        uploadedMediaUrls: [
          'https://example.com/video.mp4',
          'https://example.com/extra.mp4',
        ],
      );

      expect(updated.id, 'draft_orig');
      expect(updated.caption, 'Updated caption');
      expect(updated.status, 'failed_upload');
      expect(updated.isFailed, isTrue);
      expect(updated.uploadError, 'Network timeout');
      expect(updated.originalMediaPaths, ['/path/to/media.mp4']);
      expect(updated.idempotencyKey, 'idemp_orig');
      expect(updated.mediaType, 'video');
      expect(updated.isVideo, isTrue);
      expect(updated.uploadedMediaUrls, [
        'https://example.com/video.mp4',
        'https://example.com/extra.mp4',
      ]);
    });
  });
}
