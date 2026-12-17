import 'package:flutter/material.dart';

/// A deterministic mock video item for the Stories & Video Submission UI.
class MockChallengeVideo {
  final String id;
  final String title;
  final Duration duration;
  final String resolution;
  final String aspectRatio;
  final String fileSize;
  final String description;
  final Color themeColor;
  final IconData icon;
  final List<String> coverFrameLabels;

  const MockChallengeVideo({
    required this.id,
    required this.title,
    required this.duration,
    required this.resolution,
    required this.aspectRatio,
    required this.fileSize,
    required this.description,
    required this.themeColor,
    required this.icon,
    required this.coverFrameLabels,
  });

  String get formattedDuration {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

/// Local state draft representing the video being configured and reviewed.
class ChallengeVideoDraft {
  MockChallengeVideo? video;
  String caption;
  String? challengeId;
  String? challengeTitle;
  int? challengeDay;
  bool isChallengeTagged;
  double trimStartSeconds;
  double trimEndSeconds;
  String selectedAspectRatio;
  int selectedCoverFrameIndex;
  String audience;

  ChallengeVideoDraft({
    this.video,
    this.caption = '',
    this.challengeId,
    this.challengeTitle,
    this.challengeDay,
    this.isChallengeTagged = true,
    this.trimStartSeconds = 0.0,
    double? trimEndSeconds,
    this.selectedAspectRatio = '9:16',
    this.selectedCoverFrameIndex = 0,
    this.audience = 'Everyone',
  }) : trimEndSeconds = trimEndSeconds ?? (video?.duration.inSeconds.toDouble() ?? 30.0);

  static const int maxCaptionLength = 500;

  bool get isValid =>
      video != null &&
      caption.trim().isNotEmpty &&
      caption.trim().length <= maxCaptionLength &&
      (!isChallengeTagged || (challengeDay != null && challengeDay! >= 1 && challengeDay! <= 30));

  String? get validationError {
    if (video == null) return 'Please choose a video to continue.';
    if (caption.trim().isEmpty) return 'Caption cannot be empty.';
    if (caption.trim().length > maxCaptionLength) {
      return 'Caption exceeds maximum length of $maxCaptionLength characters.';
    }
    if (isChallengeTagged && (challengeDay == null || challengeDay! < 1 || challengeDay! > 30)) {
      return 'Please select a valid challenge day between 1 and 30.';
    }
    return null;
  }

  String get selectedCoverFrameLabel {
    if (video == null || video!.coverFrameLabels.isEmpty) return 'Default Frame';
    if (selectedCoverFrameIndex >= 0 &&
        selectedCoverFrameIndex < video!.coverFrameLabels.length) {
      return video!.coverFrameLabels[selectedCoverFrameIndex];
    }
    return video!.coverFrameLabels.first;
  }

  String get formattedTrimRange {
    final startMin = (trimStartSeconds / 60).floor();
    final startSec = (trimStartSeconds % 60).round();
    final endMin = (trimEndSeconds / 60).floor();
    final endSec = (trimEndSeconds % 60).round();

    final startStr = '$startMin:${startSec.toString().padLeft(2, '0')}';
    final endStr = '$endMin:${endSec.toString().padLeft(2, '0')}';
    final selectedDurationSec = (trimEndSeconds - trimStartSeconds).round();

    return '$startStr - $endStr (${selectedDurationSec}s)';
  }
}

/// Representation of a locally submitted mock story post.
class SubmittedChallengeStory {
  final String id;
  final MockChallengeVideo video;
  final String caption;
  final String? challengeId;
  final String? challengeTitle;
  final int? challengeDay;
  final bool isChallengeTagged;
  final String aspectRatio;
  final int coverFrameIndex;
  final String coverFrameLabel;
  final String trimRange;
  final DateTime submittedAt;

  const SubmittedChallengeStory({
    required this.id,
    required this.video,
    required this.caption,
    this.challengeId,
    this.challengeTitle,
    this.challengeDay,
    required this.isChallengeTagged,
    required this.aspectRatio,
    required this.coverFrameIndex,
    required this.coverFrameLabel,
    required this.trimRange,
    required this.submittedAt,
  });
}

/// Service providing deterministic mock media items and managing local story submissions.
/// Strictly frontend-only with zero network, backend, or cloud storage dependencies.
class ChallengeVideoMockService {
  ChallengeVideoMockService._();

  static final List<SubmittedChallengeStory> _submittedStories = [];

  /// Deterministic set of sample videos for the submission experience.
  static final List<MockChallengeVideo> mockVideos = [
    const MockChallengeVideo(
      id: 'mock_video_morning_walk',
      title: 'Morning 5km Power Walk Recap',
      duration: Duration(seconds: 45),
      resolution: '1080 × 1920',
      aspectRatio: '9:16 Portrait',
      fileSize: '14.2 MB',
      description: 'Outdoor brisk walk in the park with steady cadence and morning light.',
      themeColor: Color(0xFF0FA958),
      icon: Icons.directions_walk_rounded,
      coverFrameLabels: [
        '0:00 - Morning Start',
        '0:15 - Park Trail Pace',
        '0:30 - Halfway Checkpoint',
        '0:45 - 5km Stride Finish',
      ],
    ),
    const MockChallengeVideo(
      id: 'mock_video_heart_pace',
      title: 'Evening Stride & Heart Rate Check',
      duration: Duration(seconds: 30),
      resolution: '1080 × 1920',
      aspectRatio: '9:16 Portrait',
      fileSize: '9.8 MB',
      description: 'Sunset neighborhood walk with watch telemetry check and pacing review.',
      themeColor: Color(0xFF0284C7),
      icon: Icons.favorite_border_rounded,
      coverFrameLabels: [
        '0:00 - Sunset Launch',
        '0:10 - Heart Rate Zone 2',
        '0:20 - Golden Hour Stride',
        '0:30 - Evening Wrap-up',
      ],
    ),
    const MockChallengeVideo(
      id: 'mock_video_weekend_hike',
      title: 'Tribe Weekend Trail Hike',
      duration: Duration(seconds: 60),
      resolution: '1080 × 1920',
      aspectRatio: '9:16 Portrait',
      fileSize: '22.4 MB',
      description: 'Mountain trail elevation gain and high-cadence walking with friends.',
      themeColor: Color(0xFFEA580C),
      icon: Icons.landscape_rounded,
      coverFrameLabels: [
        '0:00 - Trailhead Welcome',
        '0:20 - Rocky Incline',
        '0:40 - Scenic Ridge View',
        '0:60 - Summit Celebration',
      ],
    ),
    const MockChallengeVideo(
      id: 'mock_video_milestone_dance',
      title: 'Daily 10k Milestone Celebration',
      duration: Duration(seconds: 15),
      resolution: '1080 × 1080',
      aspectRatio: '1:1 Square',
      fileSize: '5.1 MB',
      description: 'Quick celebration moment right after hitting the 10,000-step target.',
      themeColor: Color(0xFFF59E0B),
      icon: Icons.emoji_events_rounded,
      coverFrameLabels: [
        '0:00 - Pedometer Screen',
        '0:05 - Confetti Reaction',
        '0:10 - Tribe High Five',
        '0:15 - Day Done Cheer',
      ],
    ),
  ];

  /// Get list of available mock videos.
  static List<MockChallengeVideo> getMockVideos() => List.unmodifiable(mockVideos);

  /// Get list of submitted stories during this local session.
  static List<SubmittedChallengeStory> getSubmittedStories() =>
      List.unmodifiable(_submittedStories);

  /// Submits a mock story to local in-memory storage.
  /// IMPORTANT: Submitting a story DOES NOT mark challenge steps as verified or completed.
  static SubmittedChallengeStory submitMockStory(ChallengeVideoDraft draft) {
    final video = draft.video ?? mockVideos.first;
    final story = SubmittedChallengeStory(
      id: 'mock_story_${DateTime.now().millisecondsSinceEpoch}',
      video: video,
      caption: draft.caption.trim(),
      challengeId: draft.isChallengeTagged ? draft.challengeId : null,
      challengeTitle: draft.isChallengeTagged ? draft.challengeTitle : null,
      challengeDay: draft.isChallengeTagged ? draft.challengeDay : null,
      isChallengeTagged: draft.isChallengeTagged,
      aspectRatio: draft.selectedAspectRatio,
      coverFrameIndex: draft.selectedCoverFrameIndex,
      coverFrameLabel: draft.selectedCoverFrameLabel,
      trimRange: draft.formattedTrimRange,
      submittedAt: DateTime.now(),
    );

    _submittedStories.insert(0, story);
    return story;
  }

  /// Clears submitted stories (for test isolation).
  static void clearSubmittedStories() {
    _submittedStories.clear();
  }
}
