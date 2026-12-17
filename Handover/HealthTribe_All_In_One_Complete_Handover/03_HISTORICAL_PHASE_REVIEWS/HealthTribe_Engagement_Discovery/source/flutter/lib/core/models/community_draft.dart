import 'tribe_model.dart';

class CommunityDraft {
  String name;
  String description;
  List<String> tags;
  List<GoalType> goals;
  ExperienceLevel experience;
  PrivacyType privacy;
  List<String> guidelines;
  List<String> inviteUserIds;
  String? coverImagePath;
  String? avatarImagePath;

  CommunityDraft({
    this.name = '',
    this.description = '',
    this.tags = const [],
    this.goals = const [],
    this.experience = ExperienceLevel.beginner,
    this.privacy = PrivacyType.public,
    this.guidelines = const [],
    this.inviteUserIds = const [],
    this.coverImagePath,
    this.avatarImagePath,
  });

  List<String> validateForCreate() {
    final errors = <String>[];
    final trimmedName = name.trim();
    final trimmedDescription = description.trim();

    if (trimmedName.isEmpty) {
      errors.add('Community name is required.');
    } else {
      if (trimmedName.length < 3) {
        errors.add('Community name must be at least 3 characters.');
      }
      if (trimmedName.length > 100) {
        errors.add('Community name must be 100 characters or fewer.');
      }
    }

    if (trimmedDescription.isEmpty) {
      errors.add('Description is required.');
    } else if (trimmedDescription.length > 2000) {
      errors.add('Description must be 2000 characters or fewer.');
    }

    return errors;
  }

  Map<String, dynamic> toCreatePayload() {
    return {
      'name': name.trim(),
      'description': description.trim(),
      if (_cleanedValues(tags).isNotEmpty) 'tags': _cleanedValues(tags),
      if (goals.isNotEmpty) 'goals': goals.map(goalTypeToApi).toList(),
      'experience': experienceLevelToApi(experience),
      'privacy': privacyTypeToApi(privacy),
      if (_cleanedValues(guidelines).isNotEmpty)
        'guidelines': _cleanedValues(guidelines),
    };
  }

  List<String> get validInviteUserIds => _cleanedValues(inviteUserIds);

  List<String> _cleanedValues(List<String> values) {
    return values
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList();
  }
}
