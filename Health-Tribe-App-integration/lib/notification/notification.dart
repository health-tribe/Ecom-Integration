import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/services/notification_permission_service.dart';
import 'package:health_tribe_app/core/services/push_notification_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';
import '../core/services/notification_service.dart';
import '../core/models/notification_model.dart';

class NotificationPage extends StatefulWidget {
  final String? initialFilter;

  const NotificationPage({super.key, this.initialFilter});

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}

class _NotificationPageState extends State<NotificationPage> {
  late String _selectedFilter;
  final _filters = ['All', 'Challenges', 'Invites', 'Requests'];
  final Set<String> _processingNotificationIds = <String>{};
  bool _markingAllAsRead = false;
  bool _showTurnOnNotificationPrompt = false;
  late Future<List<NotificationItem>> _notificationsFuture;

  @override
  void initState() {
    super.initState();
    _selectedFilter = widget.initialFilter ?? 'All';
    _loadNotifications();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshNotificationPermissionState();
    });
  }

  void _loadNotifications({bool forceRefresh = false}) {
    setState(() {
      _notificationsFuture = NotificationService.getNotifications(
        filter: _selectedFilter,
        forceRefresh: forceRefresh,
      );
    });
  }

  Future<void> _refreshNotifications() async {
    final future = NotificationService.getNotifications(
      filter: _selectedFilter,
      forceRefresh: true,
    );

    setState(() {
      _notificationsFuture = future;
    });

    try {
      await future;
    } catch (_) {
      // FutureBuilder handles the visible fallback state for refresh failures.
    }
  }

  Future<void> _refreshNotificationPermissionState() async {
    final status = await PushNotificationService.getPermissionStatus();
    if (!mounted) return;

    setState(() {
      _showTurnOnNotificationPrompt = status != PushPermissionStatus.granted;
    });
  }

  Future<void> _requestNotificationPermission() async {
    await NotificationPermissionService.requestPermission(context);
    await _refreshNotificationPermissionState();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.black, size: 20),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: const Text(
          'Notification',
          style: TextStyle(
            color: Colors.black,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          TextButton(
            onPressed: _markingAllAsRead ? null : _markAllAsRead,
            child: _markingAllAsRead
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text(
                    'Read all',
                    style: TextStyle(
                      color: Color(0xFF34A853),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),

          // ── Filter Chips ──
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: _filters.map((f) {
                  final selected = f == _selectedFilter;
                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _selectedFilter = f);
                        _loadNotifications();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? const Color(0xFF34A853)
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: selected
                                ? const Color(0xFF34A853)
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (selected) ...[
                              const Icon(
                                Icons.close,
                                color: Colors.white,
                                size: 15,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              f,
                              style: TextStyle(
                                color: selected
                                    ? Colors.white
                                    : Colors.grey.shade600,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ── Notification Items ──
          Expanded(
            child: FutureBuilder<List<NotificationItem>>(
              future: _notificationsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                } else if (snapshot.hasError ||
                    !snapshot.hasData ||
                    snapshot.data!.isEmpty) {
                  // Fallback to empty state if there's no data or the API throws an error (e.g. not logged in)
                  return RefreshIndicator(
                    onRefresh: _refreshNotifications,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                      children: [
                        SizedBox(
                          height: MediaQuery.of(context).size.height * 0.6,
                          child: _buildEmptyState(),
                        ),
                      ],
                    ),
                  );
                }

                final notifications = snapshot.data!;
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$_selectedFilter (${notifications.length})',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: Colors.black,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.grey.withValues(alpha: 0.1),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                            border: Border.all(color: Colors.grey.shade100),
                          ),
                          child: RefreshIndicator(
                            onRefresh: _refreshNotifications,
                            child: Scrollbar(
                              thumbVisibility: true,
                              radius: const Radius.circular(12),
                              child: ListView.separated(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                physics: const AlwaysScrollableScrollPhysics(
                                  parent: BouncingScrollPhysics(),
                                ),
                                itemCount: notifications.length,
                                separatorBuilder: (_, __) => const Divider(
                                  height: 1,
                                  color: Color(0xFFF0F0F0),
                                ),
                                itemBuilder: (context, index) {
                                  final item = notifications[index];
                                  return _buildNotificationItem(item);
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.new_releases_outlined,
            size: 64,
            color: Colors.grey.shade400,
          ),
          const SizedBox(height: 16),
          const Text(
            'No Notification',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "we'll let you know if anything comes up:)",
            style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
          ),
          const SizedBox(height: 24),
          if (_showTurnOnNotificationPrompt)
            GestureDetector(
              onTap: _requestNotificationPermission,
              child: const Text(
                'Turn on Notification',
                style: TextStyle(
                  color: Color(0xFF34A853),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                  decorationColor: Color(0xFF34A853),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _formatTimeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return "Just now";
    if (diff.inMinutes < 60) return "${diff.inMinutes}m ago";
    if (diff.inHours < 24) return "${diff.inHours}h ago";
    return "${diff.inDays}d ago";
  }

  Widget _buildNotificationItem(NotificationItem item) {
    final bool hasAction = item.isPendingAction;
    final bool showStatus = item.isAcceptedAction || item.isDeclinedAction;
    final bool isProcessing = _processingNotificationIds.contains(item.id);

    Widget avatarWidget;
    if (item.actorAvatar != null && item.actorAvatar!.isNotEmpty) {
      avatarWidget = CircleAvatar(
        radius: 24,
        backgroundImage: NetworkImage(item.actorAvatar!),
        backgroundColor: Colors.grey.shade200,
      );
    } else if (item.notificationType == 'FRIEND_REQUEST') {
      avatarWidget = CircleAvatar(
        backgroundColor: Colors.grey.shade200,
        radius: 20,
        child: const Icon(Icons.person, color: Colors.grey),
      );
    } else if (item.notificationType == 'WALK' ||
        item.title.toLowerCase().contains('walk')) {
      avatarWidget = const Padding(
        padding: EdgeInsets.only(top: 8, left: 8),
        child: Icon(Icons.directions_walk, color: Color(0xFF2196F3), size: 36),
      );
    } else {
      String initials = "";
      if (item.title.isNotEmpty) {
        initials = item.title
            .split(' ')
            .where((e) => e.isNotEmpty)
            .take(2)
            .map((e) => e[0].toUpperCase())
            .join();
      }
      if (initials.isEmpty) initials = "?";

      avatarWidget = CircleAvatar(
        radius: 24,
        backgroundColor: const Color(0xFF6B7AF5), // Purple from mock
        child: Text(
          initials,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
    }

    final targetId = item.targetUserId;
    final canOpenProfile = targetId != null && targetId.isNotEmpty;
    final challengeId = item.challengeId?.trim();
    final canOpenChallenge =
        item.isChallenge && challengeId != null && challengeId.isNotEmpty;

    return InkWell(
      onTap: canOpenProfile
          ? () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => UserProfilePage(
                    userId: targetId,
                    userName: item.actorName?.trim().isNotEmpty == true
                        ? item.actorName!.trim()
                        : (item.title.trim().isNotEmpty ? item.title.trim() : 'Member'),
                    avatarUrl: item.actorAvatar,
                  ),
                ),
              );
            }
          : canOpenChallenge
              ? () => _openChallengeFromNotification(item, challengeId)
              : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            avatarWidget,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _notificationTitle(item),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _notificationBody(item),
                    style: TextStyle(
                      fontSize: 14,
                      color: Colors.grey.shade600,
                      height: 1.4,
                    ),
                  ),
                  if (item.isFollow && canOpenProfile) ...[
                    const SizedBox(height: 6),
                    Text(
                      'View Profile →',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF34A853),
                      ),
                    ),
                  ] else if (canOpenChallenge) ...[
                    const SizedBox(height: 6),
                    Text(
                      'View Challenge →',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF34A853),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _formatTimeAgo(item.createdAt),
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                ),
                const SizedBox(height: 12),
                if (!item.read)
                  GestureDetector(
                    onTap: () => _markAsRead(item),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'Mark read',
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                if (hasAction && isProcessing)
                  const SizedBox(
                    width: 28,
                    height: 28,
                    child: Padding(
                      padding: EdgeInsets.all(4),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                if (hasAction && !isProcessing)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _actionButton(
                        icon: Icons.check,
                        color: const Color(0xFF4CAF50),
                        bgColor: const Color(0xFFE8F5E9),
                        onTap: () => _handleAction(item, 'accept'),
                      ),
                      const SizedBox(width: 8),
                      _actionButton(
                        icon: Icons.close,
                        color: const Color(0xFFF44336),
                        bgColor: const Color(0xFFFFEBEE),
                        onTap: () => _handleAction(item, 'decline'),
                      ),
                    ],
                  ),
                if (showStatus)
                  _statusChip(
                    label: item.actionStatusLabel ?? '',
                    textColor: item.isAcceptedAction
                        ? const Color(0xFF2E7D32)
                        : const Color(0xFFC62828),
                    backgroundColor: item.isAcceptedAction
                        ? const Color(0xFFE8F5E9)
                        : const Color(0xFFFFEBEE),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _notificationTitle(NotificationItem item) {
    if (item.title.trim().isNotEmpty) {
      return item.title.trim();
    }

    if (item.notificationType == 'CHALLENGE_INVITE') {
      return 'New Challenge!';
    }

    if (item.isFollow && item.actorName != null && item.actorName!.isNotEmpty) {
      return '${item.actorName} started following you';
    }

    if (item.notificationType == 'FRIEND_REQUEST' && item.actorName != null) {
      return '${item.actorName} sent you a friend request';
    }

    if (item.actorName != null && item.actorName!.trim().isNotEmpty) {
      return item.actorName!.trim();
    }

    return 'Notification';
  }

  String _notificationBody(NotificationItem item) {
    if (item.body.trim().isNotEmpty) {
      return item.body.trim();
    }

    if (item.isFollow) {
      return 'Tap to view their profile and follow back.';
    }

    if (item.isPendingAction) {
      return 'Choose accept or reject for this notification.';
    }

    if (item.isAcceptedAction) {
      return 'You accepted this notification.';
    }

    if (item.isDeclinedAction) {
      return 'You declined this notification.';
    }

    return 'No additional message';
  }

  Future<void> _openChallengeFromNotification(
    NotificationItem item,
    String challengeId,
  ) async {
    if (OfficialChallengesService.isValidUuid(challengeId)) {
      try {
        final overview =
            await OfficialChallengesService.instance.fetchOverview(challengeId);
        if (!mounted) return;
        if (overview != null) {
          final challenge = DiscoverChallenge(
            id: challengeId,
            title: overview.title.isNotEmpty ? overview.title : _notificationTitle(item),
            description: overview.description,
            category: 'Challenge',
            imageUrl: overview.cardImageUrl,
            isSvg: overview.isSvg,
            progressPromptText: overview.progressPromptText,
            duration: overview.durationDays > 0
                ? '${overview.durationDays} Days'
                : '',
            participantCount: overview.joinedCount,
            isJoined: overview.isJoined ?? false,
            overview: overview,
          );
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => buildChallengeExperience(challenge: challenge),
            ),
          );
          return;
        }
      } catch (_) {}
    }

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OngoingChallengePage(challengeId: challengeId),
      ),
    );
  }

  Future<void> _markAsRead(NotificationItem item) async {
    try {
      await NotificationService.markAsRead(item.id);
      if (!mounted) return;
      _loadNotifications();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _handleAction(NotificationItem item, String action) async {
    if (_processingNotificationIds.contains(item.id)) {
      return;
    }

    setState(() {
      _processingNotificationIds.add(item.id);
    });

    try {
      await NotificationService.respondToNotificationAction(item, action);
      if (!mounted) return;
      final actionLabel = action == 'accept'
          ? 'accepted'
          : action == 'decline'
          ? 'declined'
          : '${action}ed';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Notification $actionLabel')));
      _loadNotifications();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) {
        setState(() {
          _processingNotificationIds.remove(item.id);
        });
      }
    }
  }

  Future<void> _markAllAsRead() async {
    setState(() => _markingAllAsRead = true);
    try {
      await NotificationService.markAllAsRead();
      if (!mounted) return;
      _loadNotifications();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All notifications marked as read.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) {
        setState(() => _markingAllAsRead = false);
      }
    }
  }

  Widget _actionButton({
    required IconData icon,
    required Color color,
    required Color bgColor,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(color: bgColor, shape: BoxShape.circle),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }

  Widget _statusChip({
    required String label,
    required Color textColor,
    required Color backgroundColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: textColor,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
