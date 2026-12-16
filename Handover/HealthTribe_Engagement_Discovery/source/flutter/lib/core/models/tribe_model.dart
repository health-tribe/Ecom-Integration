export 'tribe_match_model.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';

enum PrivacyType { public, private, inviteOnly }

enum MemberRole { owner, admin, member, unknown }

enum MemberStatus { none, requested, joined, invited, owner, unknown }

enum GoalType {
  weightLoss,
  stayAccountable,
  betterSleep,
  stressRelief,
  muscleBuilding,
  endurance,
}

enum ExperienceLevel { beginner, intermediate, advanced, expert }

class TribeMembership {
  final MemberRole role;
  final MemberStatus status;

  const TribeMembership({required this.role, required this.status});

  factory TribeMembership.fromJson(Map<String, dynamic> json) {
    return TribeMembership(
      role: memberRoleFromString(json['role']?.toString()),
      status: memberStatusFromString(json['status']?.toString()),
    );
  }

  Map<String, dynamic> toJson() => {
    'role': memberRoleToApi(role),
    'status': memberStatusToApi(status),
  };
}

class Tribe {
  final String id;
  final String name;
  final String description;
  final String? coverImage;
  final String? avatarImage;
  final PrivacyType privacy;
  final List<String> guidelines;
  final int memberCount;
  final DateTime createdAt;
  final List<String> tags;
  final List<GoalType> goals;
  final ExperienceLevel? experience;
  final TribeMembership? membership;

  const Tribe({
    required this.id,
    required this.name,
    required this.description,
    this.coverImage,
    this.avatarImage,
    required this.privacy,
    required this.guidelines,
    required this.memberCount,
    required this.createdAt,
    this.tags = const [],
    this.goals = const [],
    this.experience,
    this.membership,
  });

  Tribe copyWith({
    String? id,
    String? name,
    String? description,
    String? coverImage,
    String? avatarImage,
    PrivacyType? privacy,
    List<String>? guidelines,
    int? memberCount,
    DateTime? createdAt,
    List<String>? tags,
    List<GoalType>? goals,
    ExperienceLevel? experience,
    TribeMembership? membership,
    bool clearMembership = false,
  }) {
    return Tribe(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      coverImage: coverImage ?? this.coverImage,
      avatarImage: avatarImage ?? this.avatarImage,
      privacy: privacy ?? this.privacy,
      guidelines: guidelines ?? this.guidelines,
      memberCount: memberCount ?? this.memberCount,
      createdAt: createdAt ?? this.createdAt,
      tags: tags ?? this.tags,
      goals: goals ?? this.goals,
      experience: experience ?? this.experience,
      membership: clearMembership ? null : membership ?? this.membership,
    );
  }

  factory Tribe.fromJson(Map<String, dynamic> json) {
    final legacyMembership = json['my_membership'];
    final role = json['membershipRole'] ?? json['role'];
    final status = json['membershipStatus'] ?? json['status'];

    TribeMembership? membership;
    if (legacyMembership is Map<String, dynamic>) {
      membership = TribeMembership.fromJson(legacyMembership);
    } else if (role != null || status != null) {
      membership = TribeMembership(
        role: memberRoleFromString(role?.toString()),
        status: memberStatusFromString(status?.toString()),
      );
    }

    return Tribe(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      coverImage: _stringOrNull(
        json['coverImage'] ??
            json['cover_image'] ??
            json['coverImageUrl'] ??
            json['cover_image_url'],
      ),
      avatarImage: _stringOrNull(
        json['avatarImage'] ??
            json['avatar_image'] ??
            json['avatarUrl'] ??
            json['avatar_url'],
      ),
      privacy: privacyTypeFromString(json['privacy']?.toString()),
      guidelines: _stringList(json['guidelines']),
      memberCount: _intValue(json['memberCount'] ?? json['member_count']),
      createdAt:
          DateTime.tryParse(
            json['createdAt']?.toString() ??
                json['created_at']?.toString() ??
                '',
          ) ??
          DateTime.now(),
      tags: _stringList(json['tags']),
      goals: _goalList(json['goals']),
      experience: experienceLevelFromString(_stringOrNull(json['experience'])),
      membership: membership,
    );
  }

  String get privacyLabel {
    switch (privacy) {
      case PrivacyType.private:
        return 'Private';
      case PrivacyType.inviteOnly:
        return 'Invite Only';
      case PrivacyType.public:
        return 'Public';
    }
  }

  bool get isMember =>
      membership != null &&
      (membership!.status == MemberStatus.joined ||
          membership!.status == MemberStatus.owner);

  bool get isOwner =>
      membership?.role == MemberRole.owner ||
      membership?.status == MemberStatus.owner;

  bool get isAdmin =>
      membership?.role == MemberRole.owner ||
      membership?.role == MemberRole.admin;

  bool get isRequested => membership?.status == MemberStatus.requested;
}

class MemberInfo {
  final String userId;
  final MemberRole role;
  final MemberStatus status;
  final String? fullName;
  final String? email;
  final Map<String, dynamic>? metadata;
  final String? avatarUrl;

  const MemberInfo({
    required this.userId,
    required this.role,
    required this.status,
    this.fullName,
    this.email,
    this.metadata,
    this.avatarUrl,
  });

  factory MemberInfo.fromJson(Map<String, dynamic> json) {
    final metadata = json['metadata'];
    return MemberInfo(
      userId: json['userId']?.toString() ?? json['user_id']?.toString() ?? '',
      role: memberRoleFromString(json['role']?.toString()),
      status: memberStatusFromString(json['status']?.toString()),
      fullName: _stringOrNull(json['fullName'] ?? json['full_name']),
      email: _stringOrNull(json['email']),
      metadata: metadata is Map<String, dynamic> ? metadata : null,
      avatarUrl: _stringOrNull(
        json['avatarUrl'] ?? json['avatar_url'] ?? json['avatarUri'],
      ),
    );
  }
}

class SuggestedUser {
  final String id;
  final String name;
  final String? avatarUrl;
  final String? mobileNo;

  const SuggestedUser({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.mobileNo,
  });

  factory SuggestedUser.fromJson(Map<String, dynamic> json) {
    final profile = json['profile'] is Map<String, dynamic>
        ? json['profile'] as Map<String, dynamic>
        : null;
    final user = json['user'] is Map<String, dynamic>
        ? json['user'] as Map<String, dynamic>
        : null;

    return SuggestedUser(
      id: _firstValidUuid([
        json['id'],
        json['uuid'],
        json['user_id'],
        json['userId'],
        json['profile_id'],
        json['profileId'],
        profile?['id'],
        profile?['uuid'],
        profile?['user_id'],
        profile?['userId'],
        user?['id'],
        user?['uuid'],
        user?['user_id'],
        user?['userId'],
      ]),
      name:
          _firstNonEmptyString([
            json['name'],
            json['displayName'],
            json['display_name'],
            json['fullName'],
            json['full_name'],
            json['username'],
            profile?['name'],
            profile?['displayName'],
            profile?['display_name'],
            profile?['fullName'],
            profile?['full_name'],
            profile?['username'],
            user?['name'],
            user?['displayName'],
            user?['display_name'],
            user?['fullName'],
            user?['full_name'],
            user?['username'],
          ]) ??
          'Unknown User',
      avatarUrl: _stringOrNull(
        json['avatarUrl'] ??
            json['avatar_url'] ??
            json['avatarUri'] ??
            profile?['avatarUrl'] ??
            profile?['avatar_url'] ??
            profile?['avatarUri'] ??
            user?['avatarUrl'] ??
            user?['avatar_url'] ??
            user?['avatarUri'],
      ),
      mobileNo: _stringOrNull(
        json['mobile_no'] ??
            json['mobileNo'] ??
            json['phone'] ??
            json['phone_number'] ??
            json['phoneNumber'] ??
            profile?['mobile_no'] ??
            profile?['mobileNo'] ??
            profile?['phone'] ??
            profile?['phone_number'] ??
            profile?['phoneNumber'] ??
            user?['mobile_no'] ??
            user?['mobileNo'] ??
            user?['phone'] ??
            user?['phone_number'] ??
            user?['phoneNumber'],
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'avatar_url': avatarUrl,
      'mobile_no': mobileNo,
    };
  }
}

class TribePost {
  final String id;
  final String tribeId;
  final String authorId;
  final String? authorName;
  final String? authorAvatar;
  final String content;
  final String? mediaUrl;
  final String? mediaType;
  final DateTime createdAt;

  const TribePost({
    required this.id,
    required this.tribeId,
    required this.authorId,
    this.authorName,
    this.authorAvatar,
    required this.content,
    this.mediaUrl,
    this.mediaType,
    required this.createdAt,
  });

  factory TribePost.fromJson(Map<String, dynamic> json) {
    return TribePost(
      id: json['id']?.toString() ?? '',
      tribeId: json['tribe_id']?.toString() ?? '',
      authorId: json['author_id']?.toString() ?? '',
      authorName: _stringOrNull(json['author_name'] ?? json['full_name']),
      authorAvatar: _stringOrNull(json['author_avatar'] ?? json['avatar_url']),
      content: json['content']?.toString() ?? '',
      mediaUrl: _stringOrNull(json['media_url']),
      mediaType: _stringOrNull(json['media_type']),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  String get timeAgo {
    final diff = DateTime.now().difference(createdAt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

PrivacyType privacyTypeFromString(String? value) {
  switch (value?.toUpperCase()) {
    case 'PRIVATE':
      return PrivacyType.private;
    case 'INVITE_ONLY':
      return PrivacyType.inviteOnly;
    default:
      return PrivacyType.public;
  }
}

String privacyTypeToApi(PrivacyType value) {
  switch (value) {
    case PrivacyType.private:
      return 'PRIVATE';
    case PrivacyType.inviteOnly:
      return 'INVITE_ONLY';
    case PrivacyType.public:
      return 'PUBLIC';
  }
}

MemberRole memberRoleFromString(String? value) {
  switch (value?.toUpperCase()) {
    case 'OWNER':
      return MemberRole.owner;
    case 'ADMIN':
      return MemberRole.admin;
    case 'MEMBER':
      return MemberRole.member;
    default:
      return MemberRole.unknown;
  }
}

String memberRoleToApi(MemberRole value) {
  switch (value) {
    case MemberRole.owner:
      return 'OWNER';
    case MemberRole.admin:
      return 'ADMIN';
    case MemberRole.member:
      return 'MEMBER';
    case MemberRole.unknown:
      return 'MEMBER';
  }
}

MemberStatus memberStatusFromString(String? value) {
  switch (value?.toUpperCase()) {
    case 'NONE':
      return MemberStatus.none;
    case 'REQUESTED':
      return MemberStatus.requested;
    case 'JOINED':
      return MemberStatus.joined;
    case 'INVITED':
      return MemberStatus.invited;
    case 'OWNER':
      return MemberStatus.owner;
    default:
      return MemberStatus.unknown;
  }
}

String memberStatusToApi(MemberStatus value) {
  switch (value) {
    case MemberStatus.none:
      return 'NONE';
    case MemberStatus.requested:
      return 'REQUESTED';
    case MemberStatus.joined:
      return 'JOINED';
    case MemberStatus.invited:
      return 'INVITED';
    case MemberStatus.owner:
      return 'OWNER';
    case MemberStatus.unknown:
      return 'NONE';
  }
}

GoalType? goalTypeFromString(String? value) {
  switch (value?.toUpperCase()) {
    case 'WEIGHT_LOSS':
      return GoalType.weightLoss;
    case 'STAY_ACCOUNTABLE':
      return GoalType.stayAccountable;
    case 'BETTER_SLEEP':
      return GoalType.betterSleep;
    case 'STRESS_RELIEF':
      return GoalType.stressRelief;
    case 'MUSCLE_BUILDING':
      return GoalType.muscleBuilding;
    case 'ENDURANCE':
      return GoalType.endurance;
    default:
      return null;
  }
}

String goalTypeToApi(GoalType value) {
  switch (value) {
    case GoalType.weightLoss:
      return 'WEIGHT_LOSS';
    case GoalType.stayAccountable:
      return 'STAY_ACCOUNTABLE';
    case GoalType.betterSleep:
      return 'BETTER_SLEEP';
    case GoalType.stressRelief:
      return 'STRESS_RELIEF';
    case GoalType.muscleBuilding:
      return 'MUSCLE_BUILDING';
    case GoalType.endurance:
      return 'ENDURANCE';
  }
}

ExperienceLevel? experienceLevelFromString(String? value) {
  switch (value?.toUpperCase()) {
    case 'BEGINNER':
      return ExperienceLevel.beginner;
    case 'INTERMEDIATE':
      return ExperienceLevel.intermediate;
    case 'ADVANCED':
      return ExperienceLevel.advanced;
    case 'EXPERT':
      return ExperienceLevel.expert;
    default:
      return null;
  }
}

String experienceLevelToApi(ExperienceLevel value) {
  switch (value) {
    case ExperienceLevel.beginner:
      return 'BEGINNER';
    case ExperienceLevel.intermediate:
      return 'INTERMEDIATE';
    case ExperienceLevel.advanced:
      return 'ADVANCED';
    case ExperienceLevel.expert:
      return 'EXPERT';
  }
}

String goalTypeLabel(GoalType value) {
  switch (value) {
    case GoalType.weightLoss:
      return 'Weight Loss';
    case GoalType.stayAccountable:
      return 'Stay Accountable';
    case GoalType.betterSleep:
      return 'Better Sleep';
    case GoalType.stressRelief:
      return 'Stress Relief';
    case GoalType.muscleBuilding:
      return 'Muscle Building';
    case GoalType.endurance:
      return 'Endurance';
  }
}

String experienceLevelLabel(ExperienceLevel value) {
  switch (value) {
    case ExperienceLevel.beginner:
      return 'Beginner';
    case ExperienceLevel.intermediate:
      return 'Intermediate';
    case ExperienceLevel.advanced:
      return 'Advanced';
    case ExperienceLevel.expert:
      return 'Expert';
  }
}

List<String> _stringList(dynamic value) {
  if (value is List) {
    return value
        .map((item) => item?.toString())
        .whereType<String>()
        .where((item) => item.isNotEmpty)
        .toList();
  }
  return const [];
}

List<GoalType> _goalList(dynamic value) {
  if (value is List) {
    return value
        .map((item) => goalTypeFromString(item?.toString()))
        .whereType<GoalType>()
        .toList();
  }
  return const [];
}

String? _stringOrNull(dynamic value) {
  final string = value?.toString();
  if (string == null || string.isEmpty || string == 'null') return null;
  return ApiConstants.normalizeMediaUrl(string);
}

String? _firstNonEmptyString(List<dynamic> values) {
  for (final value in values) {
    final text = value?.toString().trim();
    if (text != null && text.isNotEmpty && text.toLowerCase() != 'null') {
      return text;
    }
  }
  return null;
}

int _intValue(dynamic value) {
  if (value is int) return value;
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

String _firstValidUuid(List<dynamic> values) {
  for (final value in values) {
    final text = value?.toString().trim();
    if (text != null &&
        RegExp(
          r'^[0-9a-fA-F]{8}-'
          r'[0-9a-fA-F]{4}-'
          r'[1-5][0-9a-fA-F]{3}-'
          r'[89abAB][0-9a-fA-F]{3}-'
          r'[0-9a-fA-F]{12}$',
        ).hasMatch(text)) {
      return text;
    }
  }
  return '';
}
