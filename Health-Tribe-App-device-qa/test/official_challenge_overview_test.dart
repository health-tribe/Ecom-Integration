import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';

void main() {
  group('OfficialChallengeOverview Model Tests', () {
    test('parses full overview payload from GET /api/challenges-v2/official/{challenge_id}/overview', () {
      final json = {
        'title': '7-Day Hydration Challenge',
        'description': 'Drink at least 3 liters of water daily.',
        'card_image_url': 'https://api.healthtribe.com/api/v1/media/admin-uploads/water.png',
        'is_svg': false,
        'progress_prompt_text': 'Did you log your 3L water today?',
        'duration_days': 7,
        'joined_count': 1420,
      };

      final overview = OfficialChallengeOverview.fromJson(json);

      expect(overview.title, '7-Day Hydration Challenge');
      expect(overview.description, 'Drink at least 3 liters of water daily.');
      expect(overview.cardImageUrl, 'https://api.healthtribe.com/api/v1/media/admin-uploads/water.png');
      expect(overview.isSvg, isFalse);
      expect(overview.progressPromptText, 'Did you log your 3L water today?');
      expect(overview.durationDays, 7);
      expect(overview.joinedCount, 1420);
      expect(overview.displayJoinedCount, '1.4K Joined');
    });

    test('parses is_svg from payload and .svg URL and round-trips through toJson', () {
      final json = {
        'title': 'test date 25',
        'description': 'tesing for the logic work',
        'card_image_url': 'https://api.healthtribe.com/api/v1/media/admin-uploads/meal.svg',
        'is_svg': true,
        'progress_prompt_text': 'snap progrss',
        'duration_days': 8,
        'joined_count': 0,
      };

      final overview = OfficialChallengeOverview.fromJson(json);
      expect(overview.isSvg, isTrue);
      expect(overview.toJson()['is_svg'], isTrue);

      final inferredSvg = OfficialChallengeOverview.fromJson({
        'title': 'test date 25',
        'description': 'desc',
        'card_image_url': 'https://api.healthtribe.com/api/v1/media/admin-uploads/meal.svg',
        'duration_days': 8,
        'joined_count': 0,
      });
      expect(inferredSvg.isSvg, isTrue);
    });

    test('handles null card_image_url, progress_prompt_text, and string numbers gracefully', () {
      final json = {
        'title': 'Morning Walk',
        'description': 'Walk 5000 steps every morning.',
        'card_image_url': null,
        'progress_prompt_text': '   ',
        'duration_days': '14',
        'joined_count': '85',
      };

      final overview = OfficialChallengeOverview.fromJson(json);

      expect(overview.title, 'Morning Walk');
      expect(overview.cardImageUrl, isNull);
      expect(overview.progressPromptText, isNull); // Empty whitespace trimmed to null
      expect(overview.durationDays, 14);
      expect(overview.joinedCount, 85);
      expect(overview.displayJoinedCount, '85 Joined');
    });
  });

  group('OfficialChallengesService UUID Validation Tests', () {
    test('isValidUuid accepts standard UUID v4 strings', () {
      expect(OfficialChallengesService.isValidUuid('c0a8010e-7f1b-4d32-9c44-554400000000'), isTrue);
      expect(OfficialChallengesService.isValidUuid('6ba7b810-9dad-11d1-80b4-00c04fd430c8'), isTrue);
      expect(OfficialChallengesService.isValidUuid('C0A8010E-7F1B-4D32-9C44-554400000000'), isTrue);
    });

    test('isValidUuid rejects non-UUID mock or slug strings', () {
      expect(OfficialChallengesService.isValidUuid('challenge_snap_meal'), isFalse);
      expect(OfficialChallengesService.isValidUuid('challenge_2min_rowing'), isFalse);
      expect(OfficialChallengesService.isValidUuid(''), isFalse);
      expect(OfficialChallengesService.isValidUuid('invalid-uuid-string'), isFalse);
    });
  });

  group('DiscoverChallenge.applyOverview Integration Tests', () {
    test('applyOverview updates DiscoverChallenge with authoritative backend overview values', () {
      const base = DiscoverChallenge(
        id: 'c0a8010e-7f1b-4d32-9c44-554400000000',
        title: 'Initial Title',
        description: 'Initial Desc',
        category: 'Challenge',
        duration: '30 Days',
        participantCount: 10,
      );

      const overview = OfficialChallengeOverview(
        title: 'Updated Backend Title',
        description: 'Updated Backend Description',
        cardImageUrl: 'https://api.healthtribe.com/media/card.png',
        progressPromptText: 'Snap your water glass!',
        durationDays: 14,
        joinedCount: 5200,
      );

      final merged = base.applyOverview(overview);

      expect(merged.title, 'Updated Backend Title');
      expect(merged.description, 'Updated Backend Description');
      expect(merged.imageUrl, 'https://api.healthtribe.com/media/card.png');
      expect(merged.duration, '14 Days');
      expect(merged.participantCount, 5200);
      expect(merged.joinedCount, '5.2K Joined');
      expect(merged.progressPromptText, 'Snap your water glass!');
      expect(merged.overview, isNotNull);
      expect(merged.overview!.durationDays, 14);
    });

    test('applyOverview recomputes isSvg when overview overrides cardImageUrl', () {
      const base = DiscoverChallenge(
        id: 'c0a8010e-7f1b-4d32-9c44-554400000000',
        title: 'Initial',
        description: 'Desc',
        category: 'Challenge',
        isSvg: false,
      );

      const svgOverview = OfficialChallengeOverview(
        title: 'SVG Challenge',
        description: 'Desc',
        cardImageUrl: 'https://api.healthtribe.com/api/v1/media/admin-uploads/card.svg',
        durationDays: 7,
        joinedCount: 10,
      );

      final merged = base.applyOverview(svgOverview);
      expect(merged.isSvg, isTrue);
    });
  });

  group('ApiConstants.normalizeMediaUrl Tests', () {
    test('rewrites local dev origins and relative paths to apiBaseUrl', () {
      expect(
        ApiConstants.normalizeMediaUrl('http://127.0.0.1:8000/api/v1/media/admin-uploads/a.png'),
        '${ApiConstants.apiBaseUrl}/api/v1/media/admin-uploads/a.png',
      );
      expect(
        ApiConstants.normalizeMediaUrl('http://localhost:8000/api/v1/media/admin-uploads/a.png'),
        '${ApiConstants.apiBaseUrl}/api/v1/media/admin-uploads/a.png',
      );
      expect(
        ApiConstants.normalizeMediaUrl('http://10.0.2.2:8000/api/v1/media/admin-uploads/a.png'),
        '${ApiConstants.apiBaseUrl}/api/v1/media/admin-uploads/a.png',
      );
      expect(
        ApiConstants.normalizeMediaUrl('/api/v1/media/admin-uploads/a.png'),
        '${ApiConstants.apiBaseUrl}/api/v1/media/admin-uploads/a.png',
      );
    });
  });
}
