import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/models/community_draft.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';

void main() {
  test('Tribe parses documented camelCase payloads', () {
    final tribe = Tribe.fromJson({
      'id': 'tribe-1',
      'name': 'Morning Runners',
      'description': 'A tribe for runners',
      'coverImage': 'https://example.com/cover.jpg',
      'avatarImage': 'https://example.com/avatar.jpg',
      'privacy': 'PUBLIC',
      'guidelines': ['Be respectful'],
      'memberCount': 12,
      'createdAt': '2026-03-21T09:12:11.308000+00:00',
      'goals': ['ENDURANCE', 'STAY_ACCOUNTABLE'],
      'experience': 'INTERMEDIATE',
      'membershipStatus': 'JOINED',
      'membershipRole': 'ADMIN',
    });

    expect(tribe.name, 'Morning Runners');
    expect(tribe.privacy, PrivacyType.public);
    expect(tribe.memberCount, 12);
    expect(tribe.goals, [GoalType.endurance, GoalType.stayAccountable]);
    expect(tribe.experience, ExperienceLevel.intermediate);
    expect(tribe.membership?.status, MemberStatus.joined);
    expect(tribe.membership?.role, MemberRole.admin);
  });

  test('Tribe keeps snake_case compatibility', () {
    final tribe = Tribe.fromJson({
      'id': 'tribe-2',
      'name': 'Legacy Tribe',
      'description': 'Legacy response',
      'cover_image': 'https://example.com/cover.jpg',
      'avatar_image': 'https://example.com/avatar.jpg',
      'privacy': 'INVITE_ONLY',
      'member_count': 5,
      'created_at': '2026-03-21T09:12:11.308000+00:00',
      'my_membership': {'role': 'OWNER', 'status': 'OWNER'},
    });

    expect(tribe.coverImage, isNotNull);
    expect(tribe.avatarImage, isNotNull);
    expect(tribe.privacy, PrivacyType.inviteOnly);
    expect(tribe.isOwner, isTrue);
  });

  test('CommunityDraft maps to documented create payload', () {
    final draft = CommunityDraft(
      name: 'Morning Runners',
      description: 'A community for early runs',
      tags: const ['fitness', 'running'],
      goals: const [GoalType.endurance],
      experience: ExperienceLevel.beginner,
      privacy: PrivacyType.private,
      guidelines: const ['Be kind'],
    );

    expect(draft.toCreatePayload(), {
      'name': 'Morning Runners',
      'description': 'A community for early runs',
      'tags': ['fitness', 'running'],
      'goals': ['ENDURANCE'],
      'experience': 'BEGINNER',
      'privacy': 'PRIVATE',
      'guidelines': ['Be kind'],
    });
  });

  test('CommunityDraft validates required create fields', () {
    final draft = CommunityDraft(
      name: 'Hi',
      description: '',
    );

    expect(
      draft.validateForCreate(),
      [
        'Community name must be at least 3 characters.',
        'Description is required.',
      ],
    );
  });

  test('CommunityDraft cleans lists before sending payload', () {
    final draft = CommunityDraft(
      name: 'Morning Runners',
      description: 'A community for early runs',
      tags: const ['fitness', 'fitness', '  ', 'running'],
      guidelines: const ['Be kind', '', 'Be kind'],
      inviteUserIds: const ['abc', ' ', 'abc', 'def'],
    );

    expect(draft.toCreatePayload()['tags'], ['fitness', 'running']);
    expect(draft.toCreatePayload()['guidelines'], ['Be kind']);
    expect(draft.validInviteUserIds, ['abc', 'def']);
  });
}
