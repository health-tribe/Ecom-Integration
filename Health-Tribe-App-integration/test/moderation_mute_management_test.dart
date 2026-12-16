import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_mute_service.dart';

void main() {
  const id = '11111111-1111-4111-8111-111111111111';

  test('mute management parses server-provided profile metadata', () {
    final users = ApiUserMuteService.parseMutedUsers({
      'items': [
        {
          'muted_user_id': id,
          'full_name': 'Example User',
          'avatar_url': 'https://example.com/u.png',
          'created_at': '2026-10-19T06:00:00Z',
        },
      ],
    });
    expect(users.single.userId, id);
    expect(users.single.displayName, 'Example User');
    expect(users.single.avatarUrl, 'https://example.com/u.png');
    expect(users.single.mutedAt?.isUtc, isTrue);
  });

  test('mute management rejects malformed server responses', () {
    expect(
      () => ApiUserMuteService.parseMutedUsers({'items': 'broken'}),
      throwsFormatException,
    );
    expect(
      () => ApiUserMuteService.parseMutedUsers({
        'items': [
          {'muted_user_id': 'not-a-uuid'},
        ],
      }),
      throwsFormatException,
    );
  });
}
