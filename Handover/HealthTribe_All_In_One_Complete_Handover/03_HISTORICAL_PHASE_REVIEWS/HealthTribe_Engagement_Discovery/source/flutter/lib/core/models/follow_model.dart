import 'package:health_tribe_app/core/constants/api_endpoints.dart';

enum FollowStatus {
  none,
  pending,
  accepted,
  blocked;

  static FollowStatus fromString(String? val) {
    if (val == null) return FollowStatus.none;
    switch (val.toUpperCase()) {
      case 'PENDING':
        return FollowStatus.pending;
      case 'ACCEPTED':
        return FollowStatus.accepted;
      case 'BLOCKED':
        return FollowStatus.blocked;
      default:
        return FollowStatus.none;
    }
  }

  String toDbString() {
    switch (this) {
      case FollowStatus.pending:
        return 'PENDING';
      case FollowStatus.accepted:
        return 'ACCEPTED';
      case FollowStatus.blocked:
        return 'BLOCKED';
      case FollowStatus.none:
        return 'NONE';
    }
  }
}

enum FollowButtonState { follow, requested, following }

class FollowUser {
  final String id;
  final String username;
  final String displayName;
  final String? avatarUrl;
  final String? location;
  final bool isFollowing;
  final bool isFollower;
  final FollowStatus status;

  const FollowUser({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatarUrl,
    this.location,
    this.isFollowing = false,
    this.isFollower = false,
    this.status = FollowStatus.accepted,
  });

  FollowUser copyWith({
    String? id,
    String? username,
    String? displayName,
    String? avatarUrl,
    String? location,
    bool? isFollowing,
    bool? isFollower,
    FollowStatus? status,
  }) {
    return FollowUser(
      id: id ?? this.id,
      username: username ?? this.username,
      displayName: displayName ?? this.displayName,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      location: location ?? this.location,
      isFollowing: isFollowing ?? this.isFollowing,
      isFollower: isFollower ?? this.isFollower,
      status: status ?? this.status,
    );
  }

  factory FollowUser.fromJson(Map<String, dynamic> json) {
    final rawId = (json['id'] ?? json['user_id'] ?? json['userId'] ?? '').toString();
    final rawName = (json['name'] ?? json['full_name'] ?? json['displayName'] ?? json['display_name'] ?? '').toString();
    final rawUsername = (json['username'] ?? json['user_name'] ?? '').toString();
    final rawAvatar = (json['avatar_url'] ?? json['avatarUrl'] ?? json['image_url'] ?? json['profile_pic'])?.toString();
    final rawLocation = (json['location'] ?? json['city'] ?? json['address'])?.toString();
    final rawStatus = json['status']?.toString();

    final name = rawName.isNotEmpty ? rawName : (rawUsername.isNotEmpty ? rawUsername : 'User');
    final uname = rawUsername.isNotEmpty ? rawUsername : name.toLowerCase().replaceAll(RegExp(r'\s+'), '_');

    final parsedStatus = rawStatus != null ? FollowStatus.fromString(rawStatus) : FollowStatus.accepted;
    final isFollowingFlag = json['is_following'] == true || json['isFollowing'] == true || parsedStatus == FollowStatus.accepted;

    return FollowUser(
      id: rawId,
      username: uname,
      displayName: name,
      avatarUrl: (rawAvatar != null && rawAvatar.trim().isNotEmpty)
          ? ApiConstants.normalizeMediaUrl(rawAvatar.trim())
          : null,
      location: (rawLocation != null && rawLocation.trim().isNotEmpty) ? rawLocation.trim() : null,
      isFollowing: isFollowingFlag,
      isFollower: json['is_follower'] == true || json['isFollower'] == true,
      status: parsedStatus,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'username': username,
      'displayName': displayName,
      'avatarUrl': avatarUrl,
      'location': location,
      'isFollowing': isFollowing,
      'isFollower': isFollower,
      'status': status.toDbString(),
    };
  }
}

class FollowCounts {
  final int followersCount;
  final int followingCount;

  const FollowCounts({
    this.followersCount = 0,
    this.followingCount = 0,
  });

  factory FollowCounts.fromJson(Map<String, dynamic> json) {
    return FollowCounts(
      followersCount: int.tryParse((json['followers_count'] ?? json['followersCount'] ?? 0).toString()) ?? 0,
      followingCount: int.tryParse((json['following_count'] ?? json['followingCount'] ?? 0).toString()) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'followers_count': followersCount,
    'following_count': followingCount,
  };
}

class UserProfileSummary {
  final int followersCount;
  final int followingCount;
  final bool isFollowing;
  final FollowStatus status;
  final Map<String, dynamic>? profile;
  final bool isPrivate;

  const UserProfileSummary({
    this.followersCount = 0,
    this.followingCount = 0,
    this.isFollowing = false,
    this.status = FollowStatus.none,
    this.profile,
    this.isPrivate = false,
  });

  FollowButtonState get buttonState {
    if (status == FollowStatus.pending) return FollowButtonState.requested;
    if (isFollowing || status == FollowStatus.accepted) return FollowButtonState.following;
    return FollowButtonState.follow;
  }

  factory UserProfileSummary.fromJson(Map<String, dynamic> json) {
    final statusStr = json['status']?.toString();
    final parsedStatus = statusStr != null ? FollowStatus.fromString(statusStr) : FollowStatus.none;
    final isFollowingBool = json['is_following'] == true || json['isFollowing'] == true || parsedStatus == FollowStatus.accepted;
    final profileMap = json['profile'] is Map<String, dynamic> ? json['profile'] as Map<String, dynamic> : null;
    final isPrivateBool = json['is_private'] == true || (profileMap != null && profileMap['is_private'] == true);

    return UserProfileSummary(
      followersCount: int.tryParse((json['followers_count'] ?? json['followersCount'] ?? 0).toString()) ?? 0,
      followingCount: int.tryParse((json['following_count'] ?? json['followingCount'] ?? 0).toString()) ?? 0,
      isFollowing: isFollowingBool,
      status: parsedStatus,
      profile: profileMap,
      isPrivate: isPrivateBool,
    );
  }

  Map<String, dynamic> toJson() => {
    'followers_count': followersCount,
    'following_count': followingCount,
    'is_following': isFollowing,
    'status': status.toDbString(),
    'profile': profile,
    'is_private': isPrivate,
  };
}
