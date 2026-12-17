class AccountLifecycleStatus {
  const AccountLifecycleStatus({
    required this.accountStatus,
    required this.isPrivate,
    required this.isHiddenFromSearch,
    required this.deletionRequestStatus,
    required this.daysUntilPurge,
    required this.raw,
  });

  final String accountStatus;
  final bool isPrivate;
  final bool isHiddenFromSearch;
  final String? deletionRequestStatus;
  final int? daysUntilPurge;
  final Map<String, dynamic> raw;

  bool get isActive => accountStatus == 'active';

  bool get isDeactivated => accountStatus == 'deactivated';

  bool get isDeletionPending =>
      accountStatus == 'deletion_pending' ||
      deletionRequestStatus == 'pending' ||
      raw['is_deleted'] == true;

  bool get isDeletionProcessing =>
      accountStatus == 'deletion_processing' ||
      deletionRequestStatus == 'processing';

  bool get isTerminal =>
      accountStatus == 'deleted' || accountStatus == 'erasure_complete';

  factory AccountLifecycleStatus.fromJson(Map<String, dynamic> json) {
    final accountStatus =
        _readString(json, const [
          'account_status',
          'lifecycle_status',
          'status',
        ]) ??
        (json['is_deactivated'] == true
            ? 'deactivated'
            : json['is_deleted'] == true
            ? 'deletion_pending'
            : 'active');

    final deletionRequestStatus = _readString(json, const [
      'deletion_request_status',
      'request_status',
    ]);

    return AccountLifecycleStatus(
      accountStatus: accountStatus,
      isPrivate: json['is_private'] == true,
      isHiddenFromSearch: json['is_hidden_from_search'] == true,
      deletionRequestStatus: deletionRequestStatus,
      daysUntilPurge: _readDaysUntilPurge(json),
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  static String? _readString(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value != null && value.toString().trim().isNotEmpty) {
        return value.toString().trim().toLowerCase();
      }
    }
    return null;
  }

  static int? _readDaysUntilPurge(Map<String, dynamic> json) {
    final direct = json['days_until_purge'] ?? json['days_until_deletion'];
    if (direct is int) return direct;
    if (direct is num) return direct.toInt();
    if (direct != null) {
      final parsed = int.tryParse(direct.toString());
      if (parsed != null) return parsed;
    }

    for (final key in const [
      'grace_period_ends_at',
      'purge_scheduled_at',
      'deletion_scheduled_at',
    ]) {
      final rawDate = json[key];
      if (rawDate == null) continue;
      final dt = DateTime.tryParse(rawDate.toString());
      if (dt == null) continue;

      final now = DateTime.now().toUtc();
      final end = dt.toUtc();
      final remaining = end.difference(now);
      if (remaining.isNegative) return 0;
      return (remaining.inHours / 24).ceil();
    }

    return null;
  }
}
