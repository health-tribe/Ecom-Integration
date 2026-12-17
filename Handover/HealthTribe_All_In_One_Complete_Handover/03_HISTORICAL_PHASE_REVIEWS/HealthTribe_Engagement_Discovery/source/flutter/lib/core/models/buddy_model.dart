class BuddyProfile {
  final String id;
  final String name;
  final String? avatarUrl;
  final String? subtitle;

  const BuddyProfile({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.subtitle,
  });

  factory BuddyProfile.fromJson(Map<String, dynamic> json) {
    final profile = _mapOrNull(json['profile']);
    final user = _mapOrNull(json['user']);
    final isBuddyRelation = json['buddy_name'] != null ||
        json['buddy_avatar'] != null ||
        json['buddy_avatar_url'] != null;
    final isRequesterRow = json['requester_name'] != null ||
        json['requester_avatar'] != null ||
        json['requester_avatar_url'] != null;

    return BuddyProfile(
      id: _idValue(
        (isBuddyRelation ? json['buddy_id'] : null) ??
            (isRequesterRow ? json['requester_id'] ?? json['user_id'] : null) ??
            json['id'] ??
            json['uuid'] ??
            json['buddy_id'] ??
            json['user_id'] ??
            json['profile_id'] ??
            profile?['id'] ??
            profile?['uuid'] ??
            user?['id'],
      ),
      name: _stringValue(
        json['buddy_name'] ??
            json['buddyName'] ??
            json['name'] ??
            json['full_name'] ??
            json['fullName'] ??
            json['display_name'] ??
            json['displayName'] ??
            json['requester_name'] ??
            json['requesterName'] ??
            json['sender_name'] ??
            json['senderName'] ??
            json['recipient_name'] ??
            json['recipientName'] ??
            profile?['name'] ??
            profile?['full_name'] ??
            user?['name'] ??
            user?['full_name'],
        fallback: 'Unknown User',
      ),
      avatarUrl: _nullableString(
        json['buddy_avatar'] ??
            json['buddy_avatar_url'] ??
            json['buddyAvatar'] ??
            json['buddyAvatarUrl'] ??
            json['avatar_url'] ??
            json['avatarUrl'] ??
            json['requester_avatar'] ??
            json['requester_avatar_url'] ??
            json['requesterAvatar'] ??
            json['requesterAvatarUrl'] ??
            json['sender_avatar'] ??
            json['sender_avatar_url'] ??
            json['senderAvatar'] ??
            json['senderAvatarUrl'] ??
            json['recipient_avatar'] ??
            json['recipient_avatar_url'] ??
            json['recipientAvatar'] ??
            json['recipientAvatarUrl'] ??
            profile?['avatar_url'] ??
            profile?['avatarUrl'] ??
            user?['avatar_url'] ??
            user?['avatarUrl'],
      ),
      subtitle: _nullableString(
        json['subtitle'] ??
            json['headline'] ??
            json['goal'] ??
            profile?['headline'] ??
            profile?['goal'],
      ),
    );
  }
}

class BuddyRequest {
  final String id;
  final BuddyProfile sender;
  final BuddyProfile? recipient;
  final DateTime? createdAt;
  final String? status;

  const BuddyRequest({
    required this.id,
    required this.sender,
    this.recipient,
    this.createdAt,
    this.status,
  });

  factory BuddyRequest.fromJson(Map<String, dynamic> json) {
    final flatRequester = _flatRequesterFromJson(json);
    final sender =
        _mapOrNull(
          json['sender'] ??
              json['from_user'] ??
              json['fromUser'] ??
              json['requester'],
        ) ??
        flatRequester ??
        json;
    final recipient = _requestRecipientFromJson(json);

    return BuddyRequest(
      id: _idValue(
        json['id'] ??
            json['uuid'] ??
            json['request_id'] ??
            json['buddy_request_id'] ??
            json['buddyRequestId'] ??
            json['buddy_relation_id'] ??
            json['buddyRelationId'],
      ),
      sender: BuddyProfile.fromJson(sender),
      recipient: recipient,
      createdAt: _dateValue(json['created_at'] ?? json['createdAt']),
      status: _nullableString(json['status']),
    );
  }

  bool isOutgoingFor(String currentUserId) {
    if (currentUserId.trim().isEmpty) return false;
    return sender.id == currentUserId &&
        recipient != null &&
        recipient!.id.isNotEmpty;
  }

  BuddyProfile participantFor(String currentUserId) {
    if (isOutgoingFor(currentUserId)) {
      return recipient!;
    }

    if (sender.id.isNotEmpty ||
        (sender.name.trim().isNotEmpty && sender.name != 'Unknown User')) {
      return sender;
    }

    return recipient ?? const BuddyProfile(id: '', name: 'Unknown User');
  }
}

Map<String, dynamic>? _flatRequesterFromJson(Map<String, dynamic> json) {
  final requester = BuddyProfile(
    id: _idValue(
      json['requester_id'] ??
          json['requesterId'] ??
          json['user_id'] ??
          json['userId'] ??
          json['sender_id'] ??
          json['senderId'] ??
          json['from_user_id'] ??
          json['fromUserId'],
    ),
    name: _stringValue(
      json['requester_name'] ??
          json['requesterName'] ??
          json['sender_name'] ??
          json['senderName'] ??
          json['from_user_name'] ??
          json['fromUserName'],
      fallback: '',
    ),
    avatarUrl: _nullableString(
      json['requester_avatar'] ??
          json['requester_avatar_url'] ??
          json['requesterAvatar'] ??
          json['requesterAvatarUrl'] ??
          json['sender_avatar'] ??
          json['sender_avatar_url'] ??
          json['senderAvatar'] ??
          json['senderAvatarUrl'] ??
          json['from_user_avatar'] ??
          json['from_user_avatar_url'] ??
          json['fromUserAvatar'] ??
          json['fromUserAvatarUrl'],
    ),
  );

  if (requester.id.isEmpty &&
      requester.name.isEmpty &&
      requester.avatarUrl == null) {
    return null;
  }

  return {
    'id': requester.id,
    'name': requester.name,
    if (requester.avatarUrl != null) 'avatar_url': requester.avatarUrl,
  };
}

class ChallengeTemplate {
  final String id;
  final String title;
  final String? description;
  final String? durationLabel;
  final String? timeLabel;
  final String? intensityLabel;
  final String? icon;
  final String? exerciseId;
  final Map<String, dynamic>? exercise;

  const ChallengeTemplate({
    required this.id,
    required this.title,
    this.description,
    this.durationLabel,
    this.timeLabel,
    this.intensityLabel,
    this.icon,
    this.exerciseId,
    this.exercise,
  });

  factory ChallengeTemplate.fromJson(Map<String, dynamic> json) {
    final template = _mapOrNull(json['template']);
    final challengeTemplate = _mapOrNull(
      json['challenge_template'] ?? json['challengeTemplate'],
    );
    final rawTime = _nullableString(
      json['time_label'] ??
          json['timeLabel'] ??
          json['time_estimate'] ??
          json['timeEstimate'] ??
          json['time'] ??
          template?['time_label'] ??
          template?['time'],
    );
    String? parsedTime = rawTime;
    String? fallbackExId;
    if (rawTime != null && rawTime.startsWith('ex:')) {
      final parts = rawTime.substring(3).split('|');
      fallbackExId = parts.first.trim();
      parsedTime = parts.length > 1 ? parts[1].trim() : null;
    }

    return ChallengeTemplate(
      id: _idValue(
        json['id'] ??
            json['uuid'] ??
            json['template_id'] ??
            json['templateId'] ??
            json['template_uuid'] ??
            template?['id'] ??
            template?['uuid'] ??
            challengeTemplate?['id'] ??
            challengeTemplate?['uuid'],
      ),
      title: _stringValue(
        json['title'] ??
            json['name'] ??
            template?['title'] ??
            template?['name'] ??
            challengeTemplate?['title'] ??
            challengeTemplate?['name'],
        fallback: 'Challenge',
      ),
      description: _nullableString(
        json['description'] ??
            json['subtitle'] ??
            template?['description'] ??
            template?['subtitle'] ??
            challengeTemplate?['description'] ??
            challengeTemplate?['subtitle'],
      ),
      durationLabel: _nullableString(
        json['duration_label'] ??
            json['durationLabel'] ??
            json['duration'] ??
            template?['duration_label'] ??
            template?['duration'],
      ),
      timeLabel: parsedTime,
      intensityLabel: _nullableString(
        json['intensity_label'] ??
            json['intensityLabel'] ??
            json['intensity'] ??
            json['intensity_level'] ??
            template?['intensity_label'] ??
            template?['intensity'],
      ),
      icon: _nullableString(
        json['icon_url'] ??
            json['iconUrl'] ??
            json['icon'] ??
            template?['icon_url'] ??
            template?['iconUrl'] ??
            template?['icon'],
      ),
      exerciseId: _nullableString(
        json['exercise_id'] ??
            json['exerciseId'] ??
            template?['exercise_id'] ??
            challengeTemplate?['exercise_id'] ??
            fallbackExId,
      ),
      exercise: _mapOrNull(
        json['exercise'] ??
            template?['exercise'] ??
            challengeTemplate?['exercise'],
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'duration_label': durationLabel,
    'time_label': timeLabel,
    'intensity_label': intensityLabel,
    'icon_url': icon,
    'exercise_id': exerciseId,
    'exercise': exercise,
  };
}

class ChallengeParticipant {
  final String id;
  final String name;
  final String? avatarUrl;
  final bool isCurrentUser;
  final bool isWinner;
  final double progress;
  final int? stepsLogged;
  final int? goalSteps;

  const ChallengeParticipant({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.isCurrentUser = false,
    this.isWinner = false,
    this.progress = 0,
    this.stepsLogged,
    this.goalSteps,
  });

  factory ChallengeParticipant.fromJson(Map<String, dynamic> json) {
    final user = _mapOrNull(json['user']);
    final profile = _mapOrNull(json['profile']);
    final progressValue = _progressValue(
      json['progress'] ?? json['completion'] ?? json['progress_value'],
    );
    return ChallengeParticipant(
      id: _idValue(
        json['id'] ??
            json['uuid'] ??
            json['participant_id'] ??
            user?['id'] ??
            profile?['id'],
      ),
      name: _stringValue(
        json['name'] ??
            json['full_name'] ??
            json['display_name'] ??
            json['user_name'] ??
            user?['name'] ??
            user?['user_name'] ??
            profile?['name'],
        fallback: 'Participant',
      ),
      avatarUrl: _nullableString(
        json['avatar_url'] ??
            json['avatarUrl'] ??
            json['user_avatar'] ??
            json['userAvatar'] ??
            user?['avatar_url'] ??
            user?['user_avatar'] ??
            profile?['avatar_url'],
      ),
      isCurrentUser:
          json['is_current_user'] == true ||
          json['isCurrentUser'] == true ||
          json['me'] == true,
      isWinner:
          json['is_winner'] == true ||
          json['isWinner'] == true ||
          json['winner'] == true,
      progress: progressValue,
      stepsLogged: _intValue(json['steps_logged'] ?? json['stepsLogged']),
      goalSteps: _intValue(json['goal_steps'] ?? json['goalSteps']),
    );
  }

  String get progressLabel => '${(progress * 100).round()}%';

  String? get stepsLabel {
    if (stepsLogged == null && goalSteps == null) return null;
    if (stepsLogged != null && goalSteps != null) {
      return '$stepsLogged / $goalSteps steps';
    }
    if (stepsLogged != null) return '$stepsLogged steps';
    return '$goalSteps steps';
  }
}

class ChallengeResult {
  final String? winnerName;
  final String? walkedLabel;
  final String? timeLabel;
  final String? intensityLabel;

  const ChallengeResult({
    this.winnerName,
    this.walkedLabel,
    this.timeLabel,
    this.intensityLabel,
  });

  factory ChallengeResult.fromJson(Map<String, dynamic> json) {
    final winner = _mapOrNull(json['winner']);
    return ChallengeResult(
      winnerName: _nullableString(
        json['winner_name'] ?? json['winnerName'] ?? winner?['name'],
      ),
      walkedLabel: _nullableString(
        json['walked'] ?? json['walked_label'] ?? json['steps_label'],
      ),
      timeLabel: _nullableString(
        json['time'] ?? json['time_label'] ?? json['duration_label'],
      ),
      intensityLabel: _nullableString(
        json['intensity'] ?? json['intensity_label'] ?? json['pace_label'],
      ),
    );
  }
}

class BuddyChallenge {
  final String id;
  final String title;
  final String? subtitle;
  final double progress;
  final bool isFinished;
  final String? status;
  final String? buddyName;
  final DateTime? updatedAt;
  final String? durationLabel;
  final String? timeLabel;
  final String? intensityLabel;
  final List<ChallengeParticipant> participants;
  final ChallengeResult? result;

  const BuddyChallenge({
    required this.id,
    required this.title,
    this.subtitle,
    required this.progress,
    required this.isFinished,
    this.status,
    this.buddyName,
    this.updatedAt,
    this.durationLabel,
    this.timeLabel,
    this.intensityLabel,
    this.participants = const [],
    this.result,
  });

  factory BuddyChallenge.fromJson(Map<String, dynamic> json) {
    final challenge = _mapOrNull(json['challenge']);
    final template = _mapOrNull(
      json['template'] ??
          json['challenge_template'] ??
          json['challengeTemplate'] ??
          challenge?['template'] ??
          challenge?['challenge_template'],
    );
    final participantsRaw = _listOrEmpty(
      json['participants'] ?? challenge?['participants'],
    );
    final participants = participantsRaw
        .map(_mapOrNull)
        .whereType<Map<String, dynamic>>()
        .map(ChallengeParticipant.fromJson)
        .toList();
    final participantNames = participants
        .map((item) => item.name)
        .where((item) => item.isNotEmpty)
        .toList();
    final normalizedProgress = _progressValue(
      json['progress'] ??
          json['completion'] ??
          json['progress_value'] ??
          json['progressValue'] ??
          challenge?['progress'],
    );
    final status = _nullableString(
      json['status'] ?? challenge?['status'],
    )?.toUpperCase();
    final resultMap = _mapOrNull(json['result']);

    return BuddyChallenge(
      id: _idValue(
        json['id'] ??
            json['uuid'] ??
            json['challenge_id'] ??
            json['challengeId'] ??
            json['challenge_uuid'] ??
            challenge?['id'] ??
            challenge?['uuid'],
      ),
      title: _stringValue(
        json['title'] ??
            json['name'] ??
            challenge?['title'] ??
            challenge?['name'] ??
            template?['title'] ??
            template?['name'],
        fallback: 'Challenge',
      ),
      subtitle: _nullableString(
        json['description'] ??
            json['subtitle'] ??
            challenge?['description'] ??
            challenge?['subtitle'] ??
            template?['description'] ??
            template?['subtitle'],
      ),
      progress: normalizedProgress,
      isFinished:
          status == 'FINISHED' ||
          status == 'COMPLETED' ||
          status == 'DONE' ||
          normalizedProgress >= 1,
      status: status,
      buddyName: participantNames.length > 1
          ? participantNames.last
          : participantNames.firstOrNull,
      updatedAt: _dateValue(
        json['updated_at'] ??
            json['updatedAt'] ??
            json['created_at'] ??
            challenge?['updated_at'],
      ),
      durationLabel: _nullableString(
        json['duration'] ??
            json['duration_label'] ??
            challenge?['duration'] ??
            challenge?['duration_label'] ??
            template?['duration'] ??
            template?['duration_label'],
      ),
      timeLabel: _nullableString(
        json['time'] ??
            json['time_label'] ??
            challenge?['time'] ??
            challenge?['time_label'] ??
            template?['time'] ??
            template?['time_label'],
      ),
      intensityLabel: _nullableString(
        json['intensity'] ??
            json['intensity_label'] ??
            challenge?['intensity'] ??
            challenge?['intensity_label'] ??
            template?['intensity'] ??
            template?['intensity_label'],
      ),
      participants: participants,
      result: resultMap == null ? null : ChallengeResult.fromJson(resultMap),
    );
  }

  String get progressLabel => '${(progress * 100).round()}%';

  bool get hasValidId => id.isNotEmpty;

  ChallengeParticipant? get currentUserParticipant {
    for (final participant in participants) {
      if (participant.isCurrentUser) return participant;
    }
    return participants.isEmpty ? null : participants.first;
  }

  List<ChallengeParticipant> get otherParticipants {
    final mine = currentUserParticipant;
    if (mine == null) return participants;
    return participants.where((participant) => participant != mine).toList();
  }
}

Map<String, dynamic>? _mapOrNull(dynamic value) {
  return value is Map<String, dynamic> ? value : null;
}

List<dynamic> _listOrEmpty(dynamic value) {
  return value is List ? value : const [];
}

String _idValue(dynamic value, {String fallback = ''}) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') {
    return fallback;
  }
  return text;
}

String _stringValue(dynamic value, {String fallback = ''}) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') {
    return fallback;
  }
  return text;
}

String? _nullableString(dynamic value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') {
    return null;
  }
  return text;
}

double _doubleValue(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

double _progressValue(dynamic value) {
  final parsed = _doubleValue(value);
  if (parsed > 1) {
    return (parsed / 100).clamp(0.0, 1.0).toDouble();
  }
  return parsed.clamp(0.0, 1.0).toDouble();
}

int? _intValue(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

DateTime? _dateValue(dynamic value) {
  return DateTime.tryParse(value?.toString() ?? '');
}

BuddyProfile? _requestRecipientFromJson(Map<String, dynamic> json) {
  final nestedRecipient = _mapOrNull(
    json['recipient'] ??
        json['to_user'] ??
        json['toUser'] ??
        json['receiver'] ??
        json['target_user'] ??
        json['targetUser'],
  );

  final recipient = BuddyProfile(
    id: _idValue(
      nestedRecipient?['id'] ??
          nestedRecipient?['uuid'] ??
          nestedRecipient?['user_id'] ??
          json['buddy_id'] ??
          json['buddyId'] ??
          json['recipient_id'] ??
          json['to_user_id'] ??
          json['toUserId'] ??
          json['receiver_id'] ??
          json['target_user_id'] ??
          json['targetUserId'],
    ),
    name: _stringValue(
      nestedRecipient?['name'] ??
          nestedRecipient?['full_name'] ??
          nestedRecipient?['display_name'] ??
          json['buddy_name'] ??
          json['buddyName'] ??
          json['recipient_name'] ??
          json['to_user_name'] ??
          json['toUserName'] ??
          json['receiver_name'] ??
          json['target_user_name'] ??
          json['targetUserName'],
      fallback: '',
    ),
    avatarUrl: _nullableString(
      nestedRecipient?['avatar_url'] ??
          nestedRecipient?['avatarUrl'] ??
          json['buddy_avatar'] ??
          json['buddy_avatar_url'] ??
          json['buddyAvatar'] ??
          json['buddyAvatarUrl'] ??
          json['recipient_avatar_url'] ??
          json['recipientAvatarUrl'] ??
          json['to_user_avatar_url'] ??
          json['toUserAvatarUrl'] ??
          json['receiver_avatar_url'] ??
          json['receiverAvatarUrl'] ??
          json['target_user_avatar_url'] ??
          json['targetUserAvatarUrl'],
    ),
    subtitle: _nullableString(
      nestedRecipient?['subtitle'] ??
          nestedRecipient?['headline'] ??
          nestedRecipient?['goal'],
    ),
  );

  if (recipient.id.isEmpty &&
      recipient.name.isEmpty &&
      recipient.avatarUrl == null &&
      recipient.subtitle == null) {
    return null;
  }

  return recipient;
}

extension _FirstOrNullExt<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
