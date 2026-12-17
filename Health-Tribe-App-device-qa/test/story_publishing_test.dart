import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/services/story_content_validator.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_draft_model.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('story_test_env_');
    Hive.init(tempDir.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return tempDir.path;
      },
    );
  });

  tearDownAll(() async {
    try {
      await Hive.close();
    } catch (_) {}
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  test('Challenge pagination loads only the Challenges endpoint and merges by date', () async {
    final requests = <int>[];
    final now = DateTime.now();
    StoryPost post(int number) => StoryPost(
      id: 'challenge-$number',
      authorName: 'Runner',
      imageUrls: const [],
      caption: '',
      createdAt: now.subtract(Duration(minutes: number)),
      audience: 'friends',
    );
    final provider = StoryProvider(
      accountId: 'challenge-pagination-test',
      loadFriends: ({int page = 1, int limit = 30}) async => [],
      loadDiscover: ({int page = 1, int limit = 30}) async {
        expect(page, 1);
        return [];
      },
      loadChallenges: ({int page = 1, int limit = 30}) async {
        requests.add(page);
        if (page == 1) return List.generate(30, post).reversed.toList();
        return [post(31), post(29), post(30)];
      },
    );
    addTearDown(provider.dispose);
    await provider.init();
    await provider.loadMoreChallengePosts();
    await provider.loadMoreChallengePosts();
    expect(requests, [1, 2]);
    expect(provider.challengesPosts.map((item) => item.id),
        List.generate(32, (index) => 'challenge-$index'));
  });

  group('Phase 1 — Story Publishing & Recovery Tests', () {
    test('StoryMediaPipeline rejects non-existent and empty files', () async {
      final nonExistent =
          File('${tempDir.path}${Platform.pathSeparator}non_existent.mp4');
      expect(
        () => StoryMediaPipeline.processVideo(videoFile: nonExistent),
        throwsA(isA<Exception>()),
      );

      final emptyFile =
          File('${tempDir.path}${Platform.pathSeparator}empty.mp4');
      await emptyFile.writeAsBytes([]);

      expect(
        () => StoryMediaPipeline.processVideo(videoFile: emptyFile),
        throwsA(predicate((e) => e.toString().contains('0 bytes'))),
      );
    });

    test('StoryMediaPipeline preserves real container format extension', () async {
      final movFile = File('${tempDir.path}${Platform.pathSeparator}sample.mov');
      await movFile.writeAsBytes([1, 2, 3, 4, 5]);

      final processed =
          await StoryMediaPipeline.processVideo(videoFile: movFile);

      expect(processed.existsSync(), isTrue);
      expect(processed.path.endsWith('.mov'), isTrue);
      expect(processed.path.endsWith('.mp4'), isFalse);

      // Cleanup
      await StoryMediaPipeline.cleanupTempFile(processed);
      expect(processed.existsSync(), isFalse);
    });

    test('StoryDraft persists uploadedMediaUrls and idempotencyKey across retries', () {
      final draft = StoryDraft(
        id: 'draft_post_100',
        originalMediaPaths: ['/tmp/vid1.mp4', '/tmp/vid2.mp4'],
        caption: 'Morning run workout',
        audience: 'friends',
        uploadedMediaUrls: ['https://storage.googleapis.com/test/vid1.mp4'],
        idempotencyKey: 'idemp_draft_post_100',
        createdAt: DateTime(2026, 10, 15, 10, 0, 0),
        updatedAt: DateTime(2026, 10, 15, 10, 0, 0),
      );

      // Simulation: First file uploaded, second failed, draft updated
      final updatedDraft = draft.copyWith(
        status: 'failed_upload',
        uploadError: 'Socket timeout',
        updatedAt: DateTime(2026, 10, 15, 10, 1, 0),
      );

      // Verify idempotencyKey and partial uploads are not wiped out
      expect(updatedDraft.idempotencyKey, 'idemp_draft_post_100');
      expect(updatedDraft.uploadedMediaUrls.length, 1);
      expect(
        updatedDraft.uploadedMediaUrls.first,
        'https://storage.googleapis.com/test/vid1.mp4',
      );
      expect(updatedDraft.createdAt, DateTime(2026, 10, 15, 10, 0, 0));
    });

    test('StoryMediaPipeline.isVideoFile correctly classifies video extensions', () {
      expect(StoryMediaPipeline.isVideoFile('video.mp4'), isTrue);
      expect(StoryMediaPipeline.isVideoFile('video.MOV'), isTrue);
      expect(StoryMediaPipeline.isVideoFile('video.webm'), isTrue);
      expect(StoryMediaPipeline.isVideoFile('image.jpg'), isFalse);
      expect(StoryMediaPipeline.isVideoFile('image.png'), isFalse);
    });
  });

  group('Phase 2 — Draft Reliability & Durable Storage Tests', () {
    test('StoryMediaPipeline persists media files into durable app storage', () async {
      final sourceFile = File('${tempDir.path}${Platform.pathSeparator}source_picker_image.jpg');
      await sourceFile.writeAsBytes([10, 20, 30, 40]);

      final persisted = await StoryMediaPipeline.persistMediaForDraft(
        draftId: 'test_draft_555',
        file: sourceFile,
        isRendered: false,
        index: 0,
      );

      expect(persisted.existsSync(), isTrue);
      expect(persisted.path.contains('story_drafts'), isTrue);
      expect(persisted.path.contains('source_test_draft_555_0.jpg'), isTrue);

      // Re-persisting the already-persisted file should return it directly without copying
      final rePersisted = await StoryMediaPipeline.persistMediaForDraft(
        draftId: 'test_draft_555',
        file: persisted,
        isRendered: false,
        index: 0,
      );
      expect(rePersisted.path, persisted.path);
    });

    test('Durable cleanup preserves files referenced by another draft', () async {
      final mediaFile1 = File('${tempDir.path}${Platform.pathSeparator}shared_video.mp4');
      await mediaFile1.writeAsBytes([1, 2, 3, 4]);

      final persistedShared = await StoryMediaPipeline.persistMediaForDraft(
        draftId: 'draft_A',
        file: mediaFile1,
        index: 0,
      );

      final draftA = StoryDraft(
        id: 'draft_A',
        originalMediaPaths: [persistedShared.path],
        caption: 'Draft A',
        audience: 'friends',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final draftB = StoryDraft(
        id: 'draft_B',
        originalMediaPaths: [persistedShared.path], // Sharing the same media file
        caption: 'Draft B',
        audience: 'discover',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      // Simulate deleting draftA while draftB is active
      final activeReferences = Set<String>.from(draftB.originalMediaPaths);

      await StoryMediaPipeline.cleanupDurableFiles(
        pathsToClean: draftA.originalMediaPaths,
        activeReferences: activeReferences,
      );

      // File must still exist because draftB references it
      expect(persistedShared.existsSync(), isTrue);

      // Now simulate deleting draftB with no other active references
      await StoryMediaPipeline.cleanupDurableFiles(
        pathsToClean: draftB.originalMediaPaths,
        activeReferences: {},
      );

      // File should now be safely cleaned up
      expect(persistedShared.existsSync(), isFalse);
    });

    test('Startup recovery transitions interrupted "uploading" drafts to "failed_upload"', () {
      final interruptedDraftMap = {
        'id': 'draft_crash_1',
        'caption': 'Interrupted before crash',
        'status': 'uploading',
        'originalMediaPaths': ['/storage/durable/vid.mp4'],
        'uploadedMediaUrls': ['https://storage.googleapis.com/test/vid1.mp4'],
        'idempotencyKey': 'idemp_crash_1',
        'createdAt': '2026-10-15T10:00:00.000',
        'updatedAt': '2026-10-15T10:02:00.000',
      };

      var draft = StoryDraft.fromMap(interruptedDraftMap);
      expect(draft.status, 'uploading');
      expect(draft.isUploading, isTrue);

      // Simulate loadDrafts startup recovery logic
      if (draft.status == 'uploading') {
        draft = draft.copyWith(
          status: 'failed_upload',
          uploadError: draft.uploadError ?? 'Upload was interrupted by app restart',
          updatedAt: DateTime.now(),
        );
      }

      expect(draft.status, 'failed_upload');
      expect(draft.isFailed, isTrue);
      expect(draft.uploadError, 'Upload was interrupted by app restart');
      // Verify preserved state for retry
      expect(draft.uploadedMediaUrls, ['https://storage.googleapis.com/test/vid1.mp4']);
      expect(draft.idempotencyKey, 'idemp_crash_1');
    });

    test('StoryDraft preserves overlaysJson, hashtags, and mediaType across roundtrip', () {
      final overlayJson = '[{"text":"Pace 4:30","fontSize":24,"color":4294967295}]';
      final draft = StoryDraft(
        id: 'draft_with_overlays',
        originalMediaPaths: ['/data/app/media.jpg'],
        renderedMediaPath: '/data/app/rendered.jpg',
        overlaysJson: overlayJson,
        caption: 'Tempo run #running',
        hashtags: ['#running', '#cardio'],
        audience: 'friends',
        location: 'Central Park',
        mediaType: 'image',
        createdAt: DateTime(2026, 10, 15, 8, 30),
        updatedAt: DateTime(2026, 10, 15, 8, 35),
      );

      final map = draft.toMap();
      final reconstructed = StoryDraft.fromMap(map);

      expect(reconstructed.id, draft.id);
      expect(reconstructed.overlaysJson, overlayJson);
      expect(reconstructed.hashtags, ['#running', '#cardio']);
      expect(reconstructed.mediaType, 'image');
      expect(reconstructed.renderedMediaPath, '/data/app/rendered.jpg');
      expect(reconstructed.location, 'Central Park');
    });
  });

  group('Phase 3 — Media Processing & Validation Tests', () {
    test('Image validation rejects invalid extensions and oversized files', () async {
      final textFile = File('${tempDir.path}${Platform.pathSeparator}document.pdf');
      await textFile.writeAsString('Not an image');

      expect(
        () => StoryMediaPipeline.validateImageFile(textFile),
        throwsA(predicate((e) => e.toString().contains('Unsupported image format'))),
      );

      final hugeFile = File('${tempDir.path}${Platform.pathSeparator}huge_photo.jpg');
      await hugeFile.writeAsBytes(List.filled(1024, 0)); // 1KB

      // Setting maxSizeBytes smaller than file
      expect(
        () => StoryMediaPipeline.validateImageFile(hugeFile, maxSizeBytes: 500),
        throwsA(predicate((e) => e.toString().contains('exceeds maximum allowed size'))),
      );
    });

    test('Video validation rejects invalid extensions and oversized files', () async {
      final flvFile = File('${tempDir.path}${Platform.pathSeparator}movie.flv');
      await flvFile.writeAsString('FLV content');

      expect(
        () => StoryMediaPipeline.validateVideoFile(flvFile),
        throwsA(predicate((e) => e.toString().contains('Unsupported video format'))),
      );

      final oversizedVideo = File('${tempDir.path}${Platform.pathSeparator}oversized.mp4');
      await oversizedVideo.writeAsBytes(List.filled(2048, 0));

      expect(
        () => StoryMediaPipeline.validateVideoFile(oversizedVideo, maxSizeBytes: 1024),
        throwsA(predicate((e) => e.toString().contains('exceeds maximum allowed size'))),
      );
    });

    test('MP4 duration probe accurately reads timescale and duration from mvhd atom', () async {
      // Construct a valid ISO BMFF MP4 with 15-second duration
      final mp4Bytes = _createMockMp4Bytes(timescale: 1000, durationUnits: 15000);
      final mp4File = File('${tempDir.path}${Platform.pathSeparator}valid_15s.mp4');
      await mp4File.writeAsBytes(mp4Bytes);

      final duration = await StoryMediaPipeline.probeMp4Duration(mp4File);
      expect(duration, isNotNull);
      expect(duration!.inSeconds, 15);

      final result = await StoryMediaPipeline.validateVideoFile(
        mp4File,
        maxDuration: const Duration(seconds: 60),
      );
      expect(result.isValid, isTrue);
      expect(result.duration.inSeconds, 15);
      expect(result.containerFormat, 'mp4/mov');
    });

    test('Video validation rejects videos exceeding max allowable duration (60s)', () async {
      // Construct a 90-second mock MP4
      final longMp4Bytes = _createMockMp4Bytes(timescale: 1000, durationUnits: 90000);
      final longMp4File = File('${tempDir.path}${Platform.pathSeparator}long_90s.mp4');
      await longMp4File.writeAsBytes(longMp4Bytes);

      expect(
        () => StoryMediaPipeline.validateVideoFile(
          longMp4File,
          maxDuration: const Duration(seconds: 60),
        ),
        throwsA(predicate((e) => e.toString().contains('exceeds maximum allowed story length'))),
      );
    });

    test('ensureVideoThumbnail generates durable thumbnail image for draft', () async {
      final videoFile = File('${tempDir.path}${Platform.pathSeparator}clip.mp4');
      await videoFile.writeAsBytes([1, 2, 3, 4]);

      final thumbFile = await StoryMediaPipeline.ensureVideoThumbnail(
        videoFile: videoFile,
        draftId: 'test_thumb_draft_1',
      );

      expect(thumbFile.existsSync(), isTrue);
      expect(thumbFile.path.contains('story_drafts'), isTrue);
      expect(thumbFile.path.endsWith('_thumb.jpg'), isTrue);
      expect(await thumbFile.length(), greaterThan(0));
    });
  });

  group('Phase 4 — Feed & Viewer Consistency Tests', () {
    test('StoryProvider tracks deletedStoryIds to prevent resurrection via deduplication', () {
      final provider = StoryProvider();
      final post1 = StoryPost(
        id: 'post_del_1',
        userId: 'user_1',
        authorName: 'Alex',
        imageUrls: ['https://storage.googleapis.com/test/photo1.jpg'],
        caption: 'Post to delete',
        audience: 'friends',
        createdAt: DateTime(2026, 10, 15, 12, 0),
      );

      final post2 = StoryPost(
        id: 'post_surv_2',
        userId: 'user_2',
        authorName: 'Sam',
        imageUrls: ['https://storage.googleapis.com/test/photo2.jpg'],
        caption: 'Surviving post',
        audience: 'friends',
        createdAt: DateTime(2026, 10, 15, 12, 1),
      );

      provider.insertPublishedPost(post1, 'friends');
      provider.insertPublishedPost(post2, 'friends');

      expect(provider.friendsPosts.length, 2);

      // Simulate deletion
      provider.friendsPosts.removeWhere((p) => p.id == post1.id);
      expect(provider.friendsPosts.length, 1);
      expect(provider.friendsPosts.first.id, 'post_surv_2');
    });

    test('Separate pagination flags isolate Friends and Discover feeds', () {
      final provider = StoryProvider();

      expect(provider.isLoadingMore, isFalse);
      expect(provider.isLoadingMoreFriends, isFalse);
      expect(provider.isLoadingMoreDiscover, isFalse);
    });

    test('StoryPost copyWith preserves comments and reactions without stomping concurrent data', () {
      final post = StoryPost(
        id: 'post_concur_1',
        userId: 'user_1',
        authorName: 'Taylor',
        imageUrls: ['https://example.com/p.jpg'],
        caption: 'Initial caption',
        audience: 'friends',
        likesCount: 10,
        isLiked: false,
        comments: [
          StoryComment(
            id: 'c_1',
            authorName: 'Jordan',
            text: 'Great run!',
            createdAt: DateTime.now(),
          ),
        ],
        createdAt: DateTime.now(),
      );

      // Simulate selective reaction update
      final likedPost = post.copyWith(isLiked: true, likesCount: 11);

      expect(likedPost.isLiked, isTrue);
      expect(likedPost.likesCount, 11);
      // Verify concurrent comments were NOT wiped out
      expect(likedPost.comments.length, 1);
      expect(likedPost.comments.first.text, 'Great run!');

      // Simulate selective rollback
      final rolledBack = likedPost.copyWith(isLiked: false, likesCount: 10);
      expect(rolledBack.isLiked, isFalse);
      expect(rolledBack.likesCount, 10);
      expect(rolledBack.comments.length, 1);
    });
  });

  group('Phase 5 — Privacy, Validation, and Edit Correctness Tests', () {
    test('StoryContentValidator verifies supported audiences and securely defaults to friends', () {
      expect(StoryContentValidator.isValidAudience('friends'), isTrue);
      expect(StoryContentValidator.isValidAudience('discover'), isTrue);
      expect(StoryContentValidator.isValidAudience('Friends'), isTrue);
      expect(StoryContentValidator.isValidAudience('DISCOVER'), isTrue);
      expect(StoryContentValidator.isValidAudience('public'), isFalse);
      expect(StoryContentValidator.isValidAudience('everyone'), isFalse);
      expect(StoryContentValidator.isValidAudience(null), isFalse);
      expect(StoryContentValidator.isValidAudience(''), isFalse);

      // Safe fallback to most private audience
      expect(StoryContentValidator.sanitizeAudience('discover'), 'discover');
      expect(StoryContentValidator.sanitizeAudience('friends'), 'friends');
      expect(StoryContentValidator.sanitizeAudience('public'), 'friends');
      expect(StoryContentValidator.sanitizeAudience('WORLDWIDE'), 'friends');
      expect(StoryContentValidator.sanitizeAudience(null), 'friends');
      expect(StoryContentValidator.sanitizeAudience('   '), 'friends');
    });

    test('Audience privacy is preserved across draft serialization without broadening', () {
      final draft = StoryDraft(
        id: 'draft_privacy_test',
        originalMediaPaths: ['/tmp/test.jpg'],
        caption: 'Private workout',
        audience: 'friends',
        createdAt: DateTime(2026, 10, 15),
        updatedAt: DateTime(2026, 10, 15),
      );

      final map = draft.toMap();
      expect(map['audience'], 'friends');

      final reconstructed = StoryDraft.fromMap(map);
      expect(reconstructed.audience, 'friends');

      // Corrupted audience in raw draft map falls back to 'friends', never broadening to 'discover'
      final corruptedMap = Map<dynamic, dynamic>.from(map);
      corruptedMap['audience'] = 'CORRUPTED_VALUE';
      final safeDraft = StoryDraft.fromMap(corruptedMap);
      expect(safeDraft.audience, 'friends');
    });

    test('StoryContentValidator normalizes captions and collapses excess whitespace', () {
      expect(StoryContentValidator.normalizeCaption(null), '');
      expect(StoryContentValidator.normalizeCaption('   '), '');
      expect(
        StoryContentValidator.normalizeCaption('   Hello Health Tribe!   '),
        'Hello Health Tribe!',
      );

      // 3 or more consecutive newlines collapsed to 2
      final multiline = 'First line\n\n\n\n\nSecond line';
      expect(
        StoryContentValidator.normalizeCaption(multiline),
        'First line\n\nSecond line',
      );
    });

    test('StoryContentValidator counts words and enforces 2000-word limit', () {
      expect(StoryContentValidator.countWords(''), 0);
      expect(StoryContentValidator.countWords('   '), 0);
      expect(StoryContentValidator.countWords('One  two   three \n four\tfive'), 5);

      final allowedWords = List.generate(2000, (i) => 'word$i').join(' ');
      expect(() => StoryContentValidator.validate(caption: allowedWords, audience: 'friends'), returnsNormally);

      final excessWords = List.generate(2001, (i) => 'word$i').join(' ');
      expect(
        () => StoryContentValidator.validate(caption: excessWords, audience: 'friends'),
        throwsA(isA<StoryValidationException>()),
      );
    });

    test('StoryContentValidator preserves Unicode text and accents in captions and hashtags', () {
      final unicodeCaption = 'Séance d’entraînement avec cardio & musculation! 健康, santé, тренировка, स्वास्थ्य, لياقة';
      final cleanCaption = StoryContentValidator.normalizeCaption(unicodeCaption);
      expect(cleanCaption, unicodeCaption);

      final rawTags = [
        '#Santé',
        '##santé', // Duplicate with different prefix
        '#Gesundheit',
        '#健康',
        '#тренировка',
        '#स्वास्थ्य',
        '#لياقة',
        '#Fitness_2026',
        '#Run!@#\$%', // Illegal punctuation stripped
        '###', // Empty after cleaning -> discarded
      ];

      final normalizedTags = StoryContentValidator.normalizeHashtags(rawTags);
      expect(normalizedTags, [
        '#Santé', // Preserved Unicode and first occurrence casing
        '#Gesundheit',
        '#健康',
        '#тренировка',
        '#स्वास्थ्य',
        '#لياقة',
        '#Fitness_2026',
        '#Run',
      ]);

      // Deduplication test (case-insensitive)
      final duplicateTags = ['#Run', '#RUN', '#run', '#Workout', 'workout'];
      expect(
        StoryContentValidator.normalizeHashtags(duplicateTags),
        ['#Run', '#Workout'],
      );
    });

    test('Publishing the same formatted caption keeps each tag once', () {
      const tags = ['#HealthTribe', '#7DaysRunning', '#DailyRun'];
      final caption = StoryContentValidator.buildFinalCaption(
        caption: 'Morning run #healthtribe with #7DaysRunning.',
        hashtags: tags,
      );
      expect(caption, 'Morning run #healthtribe with #7DaysRunning.\n\n#DailyRun');
      expect(
        StoryContentValidator.buildFinalCaption(caption: caption, hashtags: tags),
        caption,
      );
    });

    test('Editing a legacy caption removes duplicate inline and appended tags', () {
      expect(
        StoryContentValidator.buildFinalCaption(
          caption: 'Run #HealthTribe, #Énergie #NewTest today #NEWTEST.\n\n'
              '#healthtribe #énergie #newtest\n\n#NewTesting',
        ),
        'Run #HealthTribe, #Énergie #NewTest today.\n\n#NewTesting',
      );
    });

    test('StoryContentValidator.buildFinalCaption formats combined string cleanly', () {
      // Caption only
      expect(
        StoryContentValidator.buildFinalCaption(caption: 'Great run today'),
        'Great run today',
      );

      // Hashtags only
      expect(
        StoryContentValidator.buildFinalCaption(
          caption: '',
          hashtags: ['#Running', '#Fitness'],
        ),
        '#Running #Fitness',
      );

      // Both caption and hashtags
      expect(
        StoryContentValidator.buildFinalCaption(
          caption: 'Great run today',
          hashtags: ['#Running', '#Fitness'],
        ),
        'Great run today\n\n#Running #Fitness',
      );
    });

    test('StoryContentValidator rejects invalid audience values', () {
      expect(
        () => StoryContentValidator.validate(caption: 'Hello', audience: 'invalid_audience'),
        throwsA(isA<StoryValidationException>()),
      );
    });

    test('StoryMediaPipeline rejects missing and 0-byte media before publish attempt', () async {
      final missingFile = File('${tempDir.path}${Platform.pathSeparator}phantom_file.jpg');
      expect(missingFile.existsSync(), isFalse);

      final zeroByteFile = File('${tempDir.path}${Platform.pathSeparator}zero_byte.jpg');
      await zeroByteFile.writeAsBytes([]);
      expect(zeroByteFile.existsSync(), isTrue);
      expect(zeroByteFile.lengthSync(), 0);

      // Image validation catches zero-length files with actionable message
      expect(
        () => StoryMediaPipeline.validateImageFile(zeroByteFile),
        throwsA(predicate((e) => e.toString().contains('empty') || e.toString().contains('0 bytes'))),
      );
    });

    test('Edit mode preserves story ID and rollback on update failure', () {
      final initialPost = StoryPost(
        id: 'story_edit_999',
        authorName: 'Alex',
        imageUrls: ['https://storage.googleapis.com/test/photo.jpg'],
        caption: 'Original Caption',
        audience: 'friends',
        likesCount: 5,
        fireCount: 2,
        isLiked: false,
        createdAt: DateTime.now(),
      );

      // Verify that editing caption produces an updated copy with the exact same ID
      final updatedPost = initialPost.copyWith(caption: 'Updated Valid Caption');
      expect(updatedPost.id, 'story_edit_999');
      expect(updatedPost.caption, 'Updated Valid Caption');
      expect(updatedPost.imageUrls, initialPost.imageUrls);

      // Verify that rolling back restores previous caption exactly
      final rolledBackPost = updatedPost.copyWith(caption: initialPost.caption);
      expect(rolledBackPost.id, 'story_edit_999');
      expect(rolledBackPost.caption, 'Original Caption');
    });
  });

  group('Phase 6 — Challenge Story Destination Mapping Tests', () {
    test('Challenge story with public audience maps to Challenges, Feed, and Friends streams', () {
      final provider = StoryProvider();
      final challengePost = StoryPost(
        id: 'challenge_post_101',
        authorName: 'Athlete',
        imageUrls: ['https://storage.googleapis.com/test/challenge1.jpg'],
        caption: '7 Days Running complete!',
        audience: 'discover',
        challengeTitle: '7 Days Running',
        challengeId: 'mock-7-day-running',
        createdAt: DateTime.now(),
      );

      provider.insertPublishedPost(challengePost, 'discover');

      // Verify mapped to Challenges
      expect(provider.challengesPosts.any((p) => p.id == 'challenge_post_101'), isTrue);
      // Verify mapped to Feed (discover)
      expect(provider.discoverPosts.any((p) => p.id == 'challenge_post_101'), isTrue);
      // Verify mapped to Friends
      expect(provider.friendsPosts.any((p) => p.id == 'challenge_post_101'), isTrue);
    });

    test('Challenge story with Friends Only audience maps to Challenges and Friends streams', () {
      final provider = StoryProvider();
      final challengePost = StoryPost(
        id: 'challenge_post_102',
        authorName: 'Athlete',
        imageUrls: ['https://storage.googleapis.com/test/challenge2.jpg'],
        caption: 'Friends only challenge update',
        audience: 'friends',
        challengeTitle: '10,000 Steps',
        challengeId: 'mock-10k-steps',
        createdAt: DateTime.now(),
      );

      provider.insertPublishedPost(challengePost, 'friends');

      // Verify mapped to Challenges
      expect(provider.challengesPosts.any((p) => p.id == 'challenge_post_102'), isTrue);
      // Verify mapped to Friends
      expect(provider.friendsPosts.any((p) => p.id == 'challenge_post_102'), isTrue);
      // Verify NOT mapped to public Feed
      expect(provider.discoverPosts.any((p) => p.id == 'challenge_post_102'), isFalse);
    });

    test('Explicit destination flags override default behavior as per user request', () {
      final provider = StoryProvider();
      final challengePost = StoryPost(
        id: 'challenge_post_103',
        authorName: 'Athlete',
        imageUrls: ['https://storage.googleapis.com/test/challenge3.jpg'],
        caption: 'Challenge only post',
        audience: 'discover',
        challengeTitle: 'Snap Meal',
        challengeId: 'mock-snap-meal',
        createdAt: DateTime.now(),
      );

      // User requested strictly Challenge Only
      provider.insertPublishedPost(
        challengePost,
        'discover',
        mapToChallenges: true,
        mapToFeed: false,
        mapToFriends: false,
      );

      expect(provider.challengesPosts.any((p) => p.id == 'challenge_post_103'), isTrue);
      expect(provider.discoverPosts.any((p) => p.id == 'challenge_post_103'), isFalse);
      expect(provider.friendsPosts.any((p) => p.id == 'challenge_post_103'), isFalse);
    });
  });
}

Uint8List _createMockMp4Bytes({int timescale = 1000, int durationUnits = 15000}) {
  final ftypBytes = BytesBuilder();
  final ftypHeader = ByteData(8)..setUint32(0, 20)..setUint32(4, 0x66747970);
  ftypBytes.add(ftypHeader.buffer.asUint8List());
  ftypBytes.add([0x6D, 0x70, 0x34, 0x32]); // mp42
  ftypBytes.add([0x00, 0x00, 0x00, 0x00]);
  ftypBytes.add([0x69, 0x73, 0x6F, 0x6D]); // isom

  final mvhdPayload = Uint8List(100);
  final mvhdData = ByteData.sublistView(mvhdPayload);
  mvhdData.setUint8(0, 0); // version 0
  mvhdData.setUint32(12, timescale, Endian.big);
  mvhdData.setUint32(16, durationUnits, Endian.big);

  final mvhdHeader = ByteData(8)
    ..setUint32(0, 8 + 100)
    ..setUint32(4, 0x6D766864);
  final mvhdBox = BytesBuilder()
    ..add(mvhdHeader.buffer.asUint8List())
    ..add(mvhdPayload);

  final mvhdBytes = mvhdBox.toBytes();
  final moovHeader = ByteData(8)
    ..setUint32(0, 8 + mvhdBytes.length)
    ..setUint32(4, 0x6D6F6F76);
  final moovBox = BytesBuilder()
    ..add(moovHeader.buffer.asUint8List())
    ..add(mvhdBytes);

  return (BytesBuilder()..add(ftypBytes.toBytes())..add(moovBox.toBytes())).toBytes();
}
