enum DailyChallengeState {
  completedAndPosted,
  completedNotPosted,
  currentDay,
  upcoming,
}

class DailyChallengeDay {
  final int dayNumber;
  final bool isCompleted;
  final bool isPosted;
  final String? publishedPostId;
  final String? publishedThumbnailSource;
  final bool isInteractionEligible;
  final DailyChallengeState? explicitState;

  const DailyChallengeDay({
    required this.dayNumber,
    this.isCompleted = false,
    this.isPosted = false,
    this.publishedPostId,
    this.publishedThumbnailSource,
    this.isInteractionEligible = true,
    this.explicitState,
  });

  DailyChallengeState get state {
    if (explicitState != null) return explicitState!;
    if (isCompleted &&
        isPosted &&
        (publishedThumbnailSource?.isNotEmpty ?? false)) {
      return DailyChallengeState.completedAndPosted;
    }
    if (isCompleted) {
      return DailyChallengeState.completedNotPosted;
    }
    if (isInteractionEligible) {
      return DailyChallengeState.currentDay;
    }
    return DailyChallengeState.upcoming;
  }

  DailyChallengeDay copyWith({
    int? dayNumber,
    bool? isCompleted,
    bool? isPosted,
    String? publishedPostId,
    String? publishedThumbnailSource,
    bool? isInteractionEligible,
    DailyChallengeState? explicitState,
  }) {
    return DailyChallengeDay(
      dayNumber: dayNumber ?? this.dayNumber,
      isCompleted: isCompleted ?? this.isCompleted,
      isPosted: isPosted ?? this.isPosted,
      publishedPostId: publishedPostId ?? this.publishedPostId,
      publishedThumbnailSource:
          publishedThumbnailSource ?? this.publishedThumbnailSource,
      isInteractionEligible:
          isInteractionEligible ?? this.isInteractionEligible,
      explicitState: explicitState ?? this.explicitState,
    );
  }

  /// Deterministic mock 7-day challenge matching the designer reference screenshot.
  static List<DailyChallengeDay> defaultMock7Days({
    String? day1PostId,
    String? day1Thumbnail,
  }) {
    return [
      DailyChallengeDay(
        dayNumber: 1,
        isCompleted: true,
        isPosted: true,
        publishedPostId: day1PostId ?? 'mock-running-post-day-1',
        publishedThumbnailSource: day1Thumbnail ??
            'https://images.unsplash.com/photo-1544947950-fa07a98d237f?q=80&w=800',
        isInteractionEligible: true,
      ),
      const DailyChallengeDay(
        dayNumber: 2,
        isCompleted: true,
        isPosted: false,
        publishedPostId: null,
        publishedThumbnailSource: null,
        isInteractionEligible: true,
      ),
      const DailyChallengeDay(
        dayNumber: 3,
        isCompleted: false,
        isPosted: false,
        publishedPostId: null,
        publishedThumbnailSource: null,
        isInteractionEligible: true,
      ),
      const DailyChallengeDay(
        dayNumber: 4,
        isCompleted: false,
        isPosted: false,
        isInteractionEligible: false,
      ),
      const DailyChallengeDay(
        dayNumber: 5,
        isCompleted: false,
        isPosted: false,
        isInteractionEligible: false,
      ),
      const DailyChallengeDay(
        dayNumber: 6,
        isCompleted: false,
        isPosted: false,
        isInteractionEligible: false,
      ),
      const DailyChallengeDay(
        dayNumber: 7,
        isCompleted: false,
        isPosted: false,
        isInteractionEligible: false,
      ),
    ];
  }

  /// Dynamically build a list of challenge days from active challenge and user progress.
  static List<DailyChallengeDay> generateDynamicDays({
    required int totalDays,
    required int completedDaysCount,
    int? currentDayNumber,
    Map<int, String>? dayThumbnails,
    Map<int, String>? dayPostIds,
  }) {
    final effectiveCurrentDay =
        currentDayNumber ?? (completedDaysCount + 1).clamp(1, totalDays);
    final days = <DailyChallengeDay>[];

    for (int day = 1; day <= totalDays; day++) {
      if (day <= completedDaysCount) {
        final thumbnail = dayThumbnails?[day];
        final postId = dayPostIds?[day];
        final isPosted = thumbnail != null && thumbnail.isNotEmpty;
        days.add(DailyChallengeDay(
          dayNumber: day,
          isCompleted: true,
          isPosted: isPosted,
          publishedPostId: postId,
          publishedThumbnailSource: thumbnail,
          isInteractionEligible: true,
        ));
      } else if (day == effectiveCurrentDay) {
        days.add(DailyChallengeDay(
          dayNumber: day,
          isCompleted: false,
          isPosted: false,
          isInteractionEligible: true,
        ));
      } else {
        days.add(DailyChallengeDay(
          dayNumber: day,
          isCompleted: false,
          isPosted: false,
          isInteractionEligible: false,
        ));
      }
    }
    return days;
  }
}
