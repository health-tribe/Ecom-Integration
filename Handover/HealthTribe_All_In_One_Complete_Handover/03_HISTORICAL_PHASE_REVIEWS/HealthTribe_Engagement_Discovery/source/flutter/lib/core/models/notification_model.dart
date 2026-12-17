class NotificationItem {
  final String id;
  final String userId;
  final String? actorId;
  final String notificationType;
  final String title;
  final String body;
  final bool read;
  final String? actionStatus;
  final DateTime createdAt;
  final Map<String, dynamic> raw;

  NotificationItem({
    required this.id,
    required this.userId,
    this.actorId,
    required this.notificationType,
    required this.title,
    required this.body,
    required this.read,
    this.actionStatus,
    required this.createdAt,
    this.raw = const {},
  });

  factory NotificationItem.fromJson(Map<String, dynamic> json) {
    final createdAtRaw =
        json['created_at'] ?? json['createdAt'] ?? DateTime.now().toIso8601String();
    return NotificationItem(
      id: (json['id'] ?? '').toString(),
      userId: (json['user_id'] ?? json['userId'] ?? '').toString(),
      actorId: json['actor_id']?.toString() ?? json['actorId']?.toString(),
      notificationType:
          (json['notification_type'] ?? json['type'] ?? 'SYSTEM').toString(),
      title: (json['title'] ?? '').toString(),
      body: (json['body'] ?? json['message'] ?? '').toString(),
      read: json['read'] ?? false,
      actionStatus: _parseActionStatus(
        json['action_status'] ?? json['actionStatus'] ?? json['status'],
      ),
      createdAt: DateTime.tryParse(createdAtRaw.toString()) ?? DateTime.now(),
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'actor_id': actorId,
      'notification_type': notificationType,
      'title': title,
      'body': body,
      'read': read,
      'action_status': actionStatus,
      'created_at': createdAt.toIso8601String(),
    };
  }

  String? get inviteId => _firstString([
    raw['invite_id'],
    raw['inviteId'],
    raw['invitation_id'],
    raw['invitationId'],
    raw['tribe_invite_id'],
    raw['tribeInviteId'],
    _nestedValue(raw['invite'], 'id'),
    _nestedValue(raw['invitation'], 'id'),
  ]);

  String? get requestId => _firstString([
    raw['request_id'],
    raw['requestId'],
    raw['buddy_request_id'],
    raw['buddyRequestId'],
    raw['friend_request_id'],
    raw['friendRequestId'],
    _nestedValue(raw['request'], 'id'),
    _nestedValue(raw['buddy_request'], 'id'),
    _nestedValue(raw['friend_request'], 'id'),
  ]);

  String? get challengeId => _firstString([
    raw['challenge_id'],
    raw['challengeId'],
    raw['challenge_request_id'],
    raw['challengeRequestId'],
    _nestedValue(raw['challenge'], 'id'),
  ]);

  List<String> get inviteIdCandidates => _candidateIds([
    inviteId,
    raw['id'],
    raw['target_id'],
    raw['resource_id'],
  ]);

  List<String> get requestIdCandidates => _candidateIds([
    requestId,
    raw['id'],
    raw['target_id'],
    raw['resource_id'],
  ]);

  List<String> get challengeIdCandidates => _candidateIds([
    challengeId,
    raw['id'],
    raw['target_id'],
    raw['resource_id'],
  ]);

  String? get actorName =>
      raw['user_name']?.toString() ??
      raw['inviter_name']?.toString() ??
      raw['actor_name']?.toString() ??
      raw['full_name']?.toString();
  String? get actorAvatar =>
      raw['avatar_uri']?.toString() ??
      raw['actor_avatar_uri']?.toString() ??
      raw['avatar_url']?.toString();
  bool get isActionable => actionStatus != null;
  bool get isAcceptedAction => actionStatus == 'ACCEPTED';
  bool get isDeclinedAction => actionStatus == 'DECLINED';
  String? get actionStatusLabel {
    switch (actionStatus) {
      case 'ACCEPTED':
        return 'Accepted';
      case 'DECLINED':
        return 'Declined';
      case 'PENDING':
        return 'Pending';
      default:
        return null;
    }
  }

  bool get isFollow =>
      notificationType == 'FOLLOW' ||
      notificationType == 'FOLLOW_REQUEST' ||
      notificationType == 'NEW_FOLLOWER' ||
      title.toLowerCase().contains('follow');

  bool get isInvite =>
      notificationType == 'INVITES' ||
      notificationType == 'TRIBE_INVITE' ||
      notificationType == 'ACTIVITY_INVITE' ||
      notificationType == 'CHALLENGE_INVITE' ||
      title.toLowerCase().contains('invite') ||
      inviteId != null;

  bool get isRequest =>
      notificationType == 'FRIEND_REQUEST' ||
      notificationType == 'FOLLOW' ||
      notificationType == 'FOLLOW_REQUEST' ||
      notificationType == 'NEW_FOLLOWER' ||
      notificationType == 'REQUESTS' ||
      title.toLowerCase().contains('follow') ||
      title.toLowerCase().contains('friend') ||
      requestId != null;

  String? get targetUserId =>
      actorId ??
      _firstString([
        raw['actor_id'],
        raw['actorId'],
        raw['sender_id'],
        raw['senderId'],
        raw['from_user_id'],
        raw['fromUserId'],
      ]);

  bool get isChallenge => challengeId != null || notificationType == 'CHALLENGE_INVITE';
  bool get isPendingAction => actionStatus == 'PENDING';
}

String? _parseActionStatus(dynamic value) {
  final normalized = value?.toString().trim().toUpperCase();
  switch (normalized) {
    case 'PENDING':
    case 'ACCEPTED':
    case 'DECLINED':
      return normalized;
    default:
      return null;
  }
}

String? _firstString(List<dynamic> values) {
  for (final value in values) {
    final text = value?.toString().trim();
    if (text != null && text.isNotEmpty && text != 'null') {
      return text;
    }
  }
  return null;
}

dynamic _nestedValue(dynamic source, String key) {
  if (source is Map<String, dynamic>) {
    return source[key];
  }
  return null;
}

List<String> _candidateIds(List<dynamic> values) {
  final seen = <String>{};
  final ids = <String>[];
  for (final value in values) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty || text == 'null' || !seen.add(text)) {
      continue;
    }
    ids.add(text);
  }
  return ids;
}

class InviteItem {
  final String id;
  final String? notificationId;
  final String userId;
  final String? fromUserId;
  final String userName;
  final String? userBio;
  final String? avatarUri;
  final String status;
  final DateTime createdAt;

  InviteItem({
    required this.id,
    this.notificationId,
    required this.userId,
    this.fromUserId,
    required this.userName,
    this.userBio,
    this.avatarUri,
    required this.status,
    required this.createdAt,
  });

  factory InviteItem.fromJson(Map<String, dynamic> json) {
    return InviteItem(
      id: json['id'],
      notificationId: json['notification_id'],
      userId: json['user_id'],
      fromUserId: json['from_user_id'],
      userName: json['user_name'],
      userBio: json['user_bio'],
      avatarUri: json['avatar_uri'],
      status: json['status'],
      createdAt: DateTime.parse(json['created_at']),
    );
  }
}

class ChallengeActionResponse {
  final String id;
  final String? notificationId;
  final String userId;
  final String challengeId;
  final String? inviterName;
  final String? groupName;
  final String status;
  final DateTime createdAt;

  ChallengeActionResponse({
    required this.id,
    this.notificationId,
    required this.userId,
    required this.challengeId,
    this.inviterName,
    this.groupName,
    required this.status,
    required this.createdAt,
  });

  factory ChallengeActionResponse.fromJson(Map<String, dynamic> json) {
    return ChallengeActionResponse(
      id: (json['id'] ?? '').toString(),
      notificationId: json['notification_id']?.toString(),
      userId: (json['user_id'] ?? '').toString(),
      challengeId: (json['challenge_id'] ?? '').toString(),
      inviterName: json['inviter_name']?.toString(),
      groupName: json['group_name']?.toString(),
      status: (json['status'] ?? '').toString().toUpperCase(),
      createdAt:
          DateTime.tryParse((json['created_at'] ?? '').toString()) ??
          DateTime.now(),
    );
  }
}
