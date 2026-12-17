import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_block_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_mute_service.dart';

void main() {
  const id = '11111111-1111-4111-8111-111111111111';

  test('server block list maps authoritative metadata', () {
    final records = ApiUserBlockService.parseBlockedUsers({
      'items': [
        {
          'blocked_user_id': id,
          'full_name': 'Test User',
          'avatar_url': 'https://example.com/avatar.png',
          'created_at': '2026-10-19T06:00:00Z',
        },
      ],
    });
    expect(records.single.userId, id);
    expect(records.single.userName, 'Test User');
    expect(records.single.blockedAt.isUtc, isTrue);
  });

  test('block list rejects malformed response', () {
    expect(
      () => ApiUserBlockService.parseBlockedUsers({'items': 'broken'}),
      throwsFormatException,
    );
  });

  test('mute list maps IDs and deduplicates', () {
    final ids = ApiUserMuteService.parseMutedIds({
      'items': [
        {'muted_user_id': id},
        {'muted_user_id': id},
      ],
    });
    expect(ids, {id});
  });

  test('mute list rejects invalid UUID', () {
    expect(
      () => ApiUserMuteService.parseMutedIds({
        'items': [
          {'muted_user_id': 'bogus'},
        ],
      }),
      throwsFormatException,
    );
  });
}
