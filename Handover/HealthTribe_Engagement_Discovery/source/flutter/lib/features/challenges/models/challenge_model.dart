import 'package:flutter/foundation.dart';

/// Supported challenge difficulty tiers.
enum ChallengeDifficulty {
  beginner,
  advanced,
  expert;

  static ChallengeDifficulty fromString(String? val) {
    switch (val?.toUpperCase()) {
      case 'MEDIUM':
      case 'ADVANCED':
        return ChallengeDifficulty.advanced;
      case 'HIGH':
      case 'EXPERT':
        return ChallengeDifficulty.expert;
      case 'LOW':
      case 'BEGINNER':
      default:
        return ChallengeDifficulty.beginner;
    }
  }

  String get label => switch (this) {
        ChallengeDifficulty.beginner => 'Beginner',
        ChallengeDifficulty.advanced => 'Advanced',
        ChallengeDifficulty.expert => 'Expert',
      };
}

/// Participation mode: solo or with buddies.
enum ChallengeParticipationMode {
  solo,
  buddy,
}

/// Overall status of an enrollment.
enum ChallengeEnrollmentStatus {
  active,
  completed,
  failed,
  abandoned,
}

/// Status of an individual calendar day within a challenge.
enum ChallengeDayStatus {
  completed,
  inProgress,
  missed,
  upcoming,
  unverified,
}

/// Status of evidence uploaded by the user.
enum EvidenceReviewStatus {
  pending,
  approved,
  rejected,
}

/// Canonical Challenge Model.
/// Represents the challenge definition, independent of individual user progress.
@immutable
class UnifiedChallenge {
  final String id;
  final String title;
  final String description;
  final String category; // 'Challenge', 'Nutrition', 'Running', 'Steps', 'Wellness'
  final List<String> tags;
  final int totalDays;
  final int dailyTargetSteps;
  final String durationLabel; // e.g. '30 Days', '7 Days'
  final String targetLabel; // e.g. '10,000 steps/day', '1 Meal'
  final ChallengeDifficulty difficulty;
  final int points;
  final int participantCount;
  final String? assetPath;
  final String? imageUrl;
  final bool isSvg;
  final double bottomImageHeight;
  final bool strictMissedDayPolicy;

  const UnifiedChallenge({
    required this.id,
    required this.title,
    required this.description,
    this.category = 'Challenge',
    this.tags = const [],
    this.totalDays = 30,
    this.dailyTargetSteps = 10000,
    this.durationLabel = '30 Days',
    this.targetLabel = '10,000 steps/day',
    this.difficulty = ChallengeDifficulty.beginner,
    this.points = 100,
    this.participantCount = 1200,
    this.assetPath,
    this.imageUrl,
    this.isSvg = false,
    this.bottomImageHeight = 76.0,
    this.strictMissedDayPolicy = true,
  });

  String get displayJoinedCount {
    if (participantCount >= 1000) {
      final k = (participantCount / 1000).toStringAsFixed(1);
      final cleanK = k.endsWith('.0') ? k.substring(0, k.length - 2) : k;
      return '${cleanK}K Joined';
    }
    return '$participantCount Joined';
  }

  UnifiedChallenge copyWith({
    String? id,
    String? title,
    String? description,
    String? category,
    List<String>? tags,
    int? totalDays,
    int? dailyTargetSteps,
    String? durationLabel,
    String? targetLabel,
    ChallengeDifficulty? difficulty,
    int? points,
    int? participantCount,
    String? assetPath,
    String? imageUrl,
    bool? isSvg,
    double? bottomImageHeight,
    bool? strictMissedDayPolicy,
  }) {
    return UnifiedChallenge(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      tags: tags ?? this.tags,
      totalDays: totalDays ?? this.totalDays,
      dailyTargetSteps: dailyTargetSteps ?? this.dailyTargetSteps,
      durationLabel: durationLabel ?? this.durationLabel,
      targetLabel: targetLabel ?? this.targetLabel,
      difficulty: difficulty ?? this.difficulty,
      points: points ?? this.points,
      participantCount: participantCount ?? this.participantCount,
      assetPath: assetPath ?? this.assetPath,
      imageUrl: imageUrl ?? this.imageUrl,
      isSvg: isSvg ?? this.isSvg,
      bottomImageHeight: bottomImageHeight ?? this.bottomImageHeight,
      strictMissedDayPolicy: strictMissedDayPolicy ?? this.strictMissedDayPolicy,
    );
  }
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'category': category,
        'tags': tags,
        'totalDays': totalDays,
        'dailyTargetSteps': dailyTargetSteps,
        'durationLabel': durationLabel,
        'targetLabel': targetLabel,
        'difficulty': difficulty.name,
        'points': points,
        'participantCount': participantCount,
        'assetPath': assetPath,
        'imageUrl': imageUrl,
        'isSvg': isSvg,
        'bottomImageHeight': bottomImageHeight,
        'strictMissedDayPolicy': strictMissedDayPolicy,
      };

  factory UnifiedChallenge.fromJson(Map<String, dynamic> json) => UnifiedChallenge(
        id: json['id'] as String,
        title: json['title'] as String,
        description: json['description'] as String,
        category: (json['category'] as String?) ?? 'Challenge',
        tags: (json['tags'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
        totalDays: (json['totalDays'] as num?)?.toInt() ?? 30,
        dailyTargetSteps: (json['dailyTargetSteps'] as num?)?.toInt() ?? 10000,
        durationLabel: (json['durationLabel'] as String?) ?? '30 Days',
        targetLabel: (json['targetLabel'] as String?) ?? '10,000 steps/day',
        difficulty: ChallengeDifficulty.fromString(json['difficulty'] as String?),
        points: (json['points'] as num?)?.toInt() ?? 100,
        participantCount: (json['participantCount'] as num?)?.toInt() ?? 1000,
        assetPath: json['assetPath'] as String?,
        imageUrl: json['imageUrl'] as String?,
        isSvg: (json['isSvg'] as bool?) ?? false,
        bottomImageHeight: (json['bottomImageHeight'] as num?)?.toDouble() ?? 76.0,
        strictMissedDayPolicy: (json['strictMissedDayPolicy'] as bool?) ?? true,
      );
}

/// Daily tracking record for an enrolled user.
@immutable
class DailyProgressRecord {
  final int dayNumber;
  final DateTime date;
  final ChallengeDayStatus status;
  final int? measuredSteps;
  final int targetSteps;
  final String? note;
  final String? publishedPostId;
  final String? publishedThumbnailUrl;

  const DailyProgressRecord({
    required this.dayNumber,
    required this.date,
    required this.status,
    this.measuredSteps,
    this.targetSteps = 10000,
    this.note,
    this.publishedPostId,
    this.publishedThumbnailUrl,
  });

  bool get isCompleted => status == ChallengeDayStatus.completed;
  bool get isPosted => publishedThumbnailUrl != null && publishedThumbnailUrl!.isNotEmpty;
  bool get stepsCompleted =>
      (targetSteps > 0 && (measuredSteps ?? 0) >= targetSteps) ||
      status == ChallengeDayStatus.completed;
  bool get photoPublished =>
      (publishedThumbnailUrl != null && publishedThumbnailUrl!.isNotEmpty) ||
      (publishedPostId != null && publishedPostId!.isNotEmpty);
  bool get isDayComplete => stepsCompleted && photoPublished;

  String get formattedSteps {
    if (measuredSteps == null) return '0';
    return measuredSteps.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
  }

  DailyProgressRecord copyWith({
    int? dayNumber,
    DateTime? date,
    ChallengeDayStatus? status,
    int? measuredSteps,
    int? targetSteps,
    String? note,
    String? publishedPostId,
    String? publishedThumbnailUrl,
  }) {
    return DailyProgressRecord(
      dayNumber: dayNumber ?? this.dayNumber,
      date: date ?? this.date,
      status: status ?? this.status,
      measuredSteps: measuredSteps ?? this.measuredSteps,
      targetSteps: targetSteps ?? this.targetSteps,
      note: note ?? this.note,
      publishedPostId: publishedPostId ?? this.publishedPostId,
      publishedThumbnailUrl: publishedThumbnailUrl ?? this.publishedThumbnailUrl,
    );
  }

  Map<String, dynamic> toJson() => {
        'dayNumber': dayNumber,
        'date': date.toIso8601String(),
        'status': status.name,
        'measuredSteps': measuredSteps,
        'targetSteps': targetSteps,
        'note': note,
        'publishedPostId': publishedPostId,
        'publishedThumbnailUrl': publishedThumbnailUrl,
      };

  factory DailyProgressRecord.fromJson(Map<String, dynamic> json) => DailyProgressRecord(
        dayNumber: (json['dayNumber'] as num).toInt(),
        date: DateTime.parse(json['date'] as String),
        status: ChallengeDayStatus.values.firstWhere(
          (s) => s.name == json['status'],
          orElse: () => ChallengeDayStatus.upcoming,
        ),
        measuredSteps: (json['measuredSteps'] as num?)?.toInt(),
        targetSteps: (json['targetSteps'] as num?)?.toInt() ?? 10000,
        note: json['note'] as String?,
        publishedPostId: json['publishedPostId'] as String?,
        publishedThumbnailUrl: json['publishedThumbnailUrl'] as String?,
      );
}

/// Represents evidence submitted for verification (e.g. video or screenshot).
@immutable
class ChallengeEvidence {
  final String id;
  final String challengeId;
  final String enrollmentId;
  final String userId;
  final int dayNumber;
  final String mediaUrl;
  final String? caption;
  final EvidenceReviewStatus reviewStatus;
  final String? rejectionReason;
  final DateTime submittedAt;
  final DateTime? reviewedAt;

  const ChallengeEvidence({
    required this.id,
    required this.challengeId,
    this.enrollmentId = '',
    this.userId = 'current_user',
    required this.dayNumber,
    required this.mediaUrl,
    this.caption,
    this.reviewStatus = EvidenceReviewStatus.approved,
    this.rejectionReason,
    required this.submittedAt,
    this.reviewedAt,
  });

  ChallengeEvidence copyWith({
    String? id,
    String? challengeId,
    String? enrollmentId,
    String? userId,
    int? dayNumber,
    String? mediaUrl,
    String? caption,
    EvidenceReviewStatus? reviewStatus,
    String? rejectionReason,
    DateTime? submittedAt,
    DateTime? reviewedAt,
  }) {
    return ChallengeEvidence(
      id: id ?? this.id,
      challengeId: challengeId ?? this.challengeId,
      enrollmentId: enrollmentId ?? this.enrollmentId,
      userId: userId ?? this.userId,
      dayNumber: dayNumber ?? this.dayNumber,
      mediaUrl: mediaUrl ?? this.mediaUrl,
      caption: caption ?? this.caption,
      reviewStatus: reviewStatus ?? this.reviewStatus,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      submittedAt: submittedAt ?? this.submittedAt,
      reviewedAt: reviewedAt ?? this.reviewedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'challengeId': challengeId,
        'enrollmentId': enrollmentId,
        'userId': userId,
        'dayNumber': dayNumber,
        'mediaUrl': mediaUrl,
        'caption': caption,
        'reviewStatus': reviewStatus.name,
        'rejectionReason': rejectionReason,
        'submittedAt': submittedAt.toIso8601String(),
        'reviewedAt': reviewedAt?.toIso8601String(),
      };

  factory ChallengeEvidence.fromJson(Map<String, dynamic> json) => ChallengeEvidence(
        id: json['id'] as String,
        challengeId: json['challengeId'] as String,
        enrollmentId: (json['enrollmentId'] as String?) ?? '',
        userId: (json['userId'] as String?) ?? 'current_user',
        dayNumber: (json['dayNumber'] as num).toInt(),
        mediaUrl: json['mediaUrl'] as String,
        caption: json['caption'] as String?,
        reviewStatus: EvidenceReviewStatus.values.firstWhere(
          (s) => s.name == json['reviewStatus'],
          orElse: () => EvidenceReviewStatus.approved,
        ),
        rejectionReason: json['rejectionReason'] as String?,
        submittedAt: DateTime.parse(json['submittedAt'] as String),
        reviewedAt: json['reviewedAt'] != null
            ? DateTime.parse(json['reviewedAt'] as String)
            : null,
      );
}

/// Represents an immutable point transaction ledger entry for auditing and duplicate prevention.
@immutable
class ChallengeRewardTransaction {
  final String transactionId;
  final String challengeId;
  final String eventType; // 'enrollment', 'daily_completion', 'challenge_completion', 'reversal'
  final int? dayNumber;
  final int points;
  final DateTime timestamp;
  final String idempotencyKey;
  final bool isReversed;

  const ChallengeRewardTransaction({
    required this.transactionId,
    required this.challengeId,
    required this.eventType,
    this.dayNumber,
    required this.points,
    required this.timestamp,
    required this.idempotencyKey,
    this.isReversed = false,
  });

  Map<String, dynamic> toJson() => {
        'transactionId': transactionId,
        'challengeId': challengeId,
        'eventType': eventType,
        'dayNumber': dayNumber,
        'points': points,
        'timestamp': timestamp.toIso8601String(),
        'idempotencyKey': idempotencyKey,
        'isReversed': isReversed,
      };

  factory ChallengeRewardTransaction.fromJson(Map<String, dynamic> json) =>
      ChallengeRewardTransaction(
        transactionId: json['transactionId'] as String,
        challengeId: json['challengeId'] as String,
        eventType: json['eventType'] as String,
        dayNumber: (json['dayNumber'] as num?)?.toInt(),
        points: (json['points'] as num).toInt(),
        timestamp: DateTime.parse(json['timestamp'] as String),
        idempotencyKey: json['idempotencyKey'] as String,
        isReversed: (json['isReversed'] as bool?) ?? false,
      );

  ChallengeRewardTransaction markReversed() => ChallengeRewardTransaction(
        transactionId: transactionId,
        challengeId: challengeId,
        eventType: eventType,
        dayNumber: dayNumber,
        points: points,
        timestamp: timestamp,
        idempotencyKey: idempotencyKey,
        isReversed: true,
      );
}

/// An individual user's active or past enrollment in a challenge.
@immutable
class ChallengeEnrollment {
  final String id;
  final String challengeId;
  final UnifiedChallenge challenge;
  final DateTime startDate;
  final DateTime endDate;
  final ChallengeParticipationMode mode;
  final ChallengeEnrollmentStatus status;
  final List<DailyProgressRecord> dailyRecords;
  final List<String> invitedBuddyNames;
  final int currentStreak;
  final int completedDaysCount;
  final double progressRatio; // 0.0 to 1.0
  final bool hasClaimedReward;

  const ChallengeEnrollment({
    required this.id,
    required this.challengeId,
    required this.challenge,
    required this.startDate,
    required this.endDate,
    this.mode = ChallengeParticipationMode.solo,
    this.status = ChallengeEnrollmentStatus.active,
    this.dailyRecords = const [],
    this.invitedBuddyNames = const [],
    this.currentStreak = 0,
    this.completedDaysCount = 0,
    this.progressRatio = 0.0,
    this.hasClaimedReward = false,
  });

  bool get isActive => status == ChallengeEnrollmentStatus.active;
  bool get isCompleted => status == ChallengeEnrollmentStatus.completed;

  DailyProgressRecord? get todayRecord {
    if (dailyRecords.isEmpty) return null;
    return dailyRecords.firstWhere(
      (d) => d.status == ChallengeDayStatus.inProgress,
      orElse: () => dailyRecords.first,
    );
  }

  ChallengeEnrollment copyWith({
    String? id,
    String? challengeId,
    UnifiedChallenge? challenge,
    DateTime? startDate,
    DateTime? endDate,
    ChallengeParticipationMode? mode,
    ChallengeEnrollmentStatus? status,
    List<DailyProgressRecord>? dailyRecords,
    List<String>? invitedBuddyNames,
    int? currentStreak,
    int? completedDaysCount,
    double? progressRatio,
    bool? hasClaimedReward,
  }) {
    return ChallengeEnrollment(
      id: id ?? this.id,
      challengeId: challengeId ?? this.challengeId,
      challenge: challenge ?? this.challenge,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      mode: mode ?? this.mode,
      status: status ?? this.status,
      dailyRecords: dailyRecords ?? this.dailyRecords,
      invitedBuddyNames: invitedBuddyNames ?? this.invitedBuddyNames,
      currentStreak: currentStreak ?? this.currentStreak,
      completedDaysCount: completedDaysCount ?? this.completedDaysCount,
      progressRatio: progressRatio ?? this.progressRatio,
      hasClaimedReward: hasClaimedReward ?? this.hasClaimedReward,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'challengeId': challengeId,
        'challenge': challenge.toJson(),
        'startDate': startDate.toIso8601String(),
        'endDate': endDate.toIso8601String(),
        'mode': mode.name,
        'status': status.name,
        'dailyRecords': dailyRecords.map((r) => r.toJson()).toList(),
        'invitedBuddyNames': invitedBuddyNames,
        'currentStreak': currentStreak,
        'completedDaysCount': completedDaysCount,
        'progressRatio': progressRatio,
        'hasClaimedReward': hasClaimedReward,
      };

  factory ChallengeEnrollment.fromJson(Map<String, dynamic> json) => ChallengeEnrollment(
        id: json['id'] as String,
        challengeId: json['challengeId'] as String,
        challenge: UnifiedChallenge.fromJson(json['challenge'] as Map<String, dynamic>),
        startDate: DateTime.parse(json['startDate'] as String),
        endDate: DateTime.parse(json['endDate'] as String),
        mode: ChallengeParticipationMode.values.firstWhere(
          (m) => m.name == json['mode'],
          orElse: () => ChallengeParticipationMode.solo,
        ),
        status: ChallengeEnrollmentStatus.values.firstWhere(
          (s) => s.name == json['status'],
          orElse: () => ChallengeEnrollmentStatus.active,
        ),
        dailyRecords: (json['dailyRecords'] as List<dynamic>?)
                ?.map((r) => DailyProgressRecord.fromJson(r as Map<String, dynamic>))
                .toList() ??
            const [],
        invitedBuddyNames: (json['invitedBuddyNames'] as List<dynamic>?)
                ?.map((b) => b.toString())
                .toList() ??
            const [],
        currentStreak: (json['currentStreak'] as num?)?.toInt() ?? 0,
        completedDaysCount: (json['completedDaysCount'] as num?)?.toInt() ?? 0,
        progressRatio: (json['progressRatio'] as num?)?.toDouble() ?? 0.0,
        hasClaimedReward: (json['hasClaimedReward'] as bool?) ?? false,
      );
}

