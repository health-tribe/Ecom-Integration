import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import '../domain/models/official_challenge_models.dart';
import 'challenges_provider.dart';
import 'official_challenges_provider.dart';

/// Challenge-day photo references are in-app data. Only day numbers reach the widget.
final stepPhotosProvider = Provider.autoDispose.family<Map<int, String>, String>((
  ref,
  id,
) {
  final progress = ref.watch(
    officialChallengesProvider.select((s) => s.progressFor(id)),
  );
  final local = ref.watch(challengeEnrollmentProvider(id));
  final posts = ref.watch(storyProvider).challengesPosts;
  final account = DioClient.instance.activeAccountId;
  final photos = <int, String>{};
  if (progress == null || account == null) return photos;
  tz.Location? location;
  try {
    location = tz.getLocation(progress.timezone);
  } on tz.LocationNotFoundException {
    // The server day record remains usable before timezone data is initialized.
  }
  final daysByDate = {
    for (final day in progress.days) day.date.split('T').first: day.day,
  };
  if (location != null) {
    for (final post in posts) {
      if (post.challengeId != id ||
          post.userId != account ||
          post.imageUrls.isEmpty)
        continue;
      final date = tz.TZDateTime.from(
        post.createdAt,
        location,
      ).toIso8601String().split('T').first;
      final number = daysByDate[date];
      if (number != null)
        photos.putIfAbsent(number, () => post.imageUrls.first);
    }
  }
  for (final record in local?.dailyRecords ?? []) {
    final thumbnail = record.publishedThumbnailUrl;
    if (record.publishedPostId?.isNotEmpty == true &&
        thumbnail is String &&
        thumbnail.isNotEmpty) {
      final date = record.date.toIso8601String().split('T').first;
      if (daysByDate[date] == record.dayNumber)
        photos[record.dayNumber] = thumbnail;
    }
  }
  for (final day in progress.days) {
    if (day.publishedThumbnailUrl != null)
      photos[day.day] = day.publishedThumbnailUrl!;
  }
  return photos;
});

extension StepDayState on OfficialChallengeDayProgress {
  OfficialChallengeActivityProgress? get stepActivity => activities
      .where(
        (a) =>
            a.sourceType == 'STEP_COUNT' ||
            a.targetUnit.toLowerCase() == 'steps',
      )
      .firstOrNull;

  bool stepAndPostComplete(Map<int, String> photos) {
    final step = stepActivity;
    final posted =
        photos.containsKey(day) ||
        activities.any((a) => a.sourceType == 'STORY' && a.isCompleted);
    return step != null &&
        step.targetValue > 0 &&
        step.currentValue >= step.targetValue &&
        posted;
  }
}
