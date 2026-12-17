import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/community/presentation/screens/tribe/tribepreviewsheet.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/features/community/presentation/screens/community_detail_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_slide_route.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_step1.dart';
import 'package:health_tribe_app/features/community/presentation/screens/tribe/my_tribe_list_page.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:health_tribe_app/shared/widgets/invite_friend_dialog.dart';

class TribesListPage extends StatefulWidget {
  const TribesListPage({super.key});

  @override
  State<TribesListPage> createState() => _TribesListPageState();
}

class _TribesListPageState extends State<TribesListPage> {
  static const double _kMinSwipeVelocity = 250;

  final TextEditingController _searchController = TextEditingController();

  int _tabIndex = 1;
  int _page = 1;
  static const int _limit = 10;
  bool _loading = true;
  bool _isTabTransitioning = false;
  String? _error;
  String _search = '';
  List<Tribe> _tribes = const [];

  @override
  void initState() {
    super.initState();
    _loadTribes();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadTribes() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final tribes = await TribeService.listTribes(
        search: _search.isEmpty ? null : _search,
        page: _page,
        limit: _limit,
      );

      final currentUserId = await ApiService.userId;
      if (currentUserId == null || currentUserId.isEmpty) {
        setState(() => _tribes = tribes);
      } else {
        final withMembership = await Future.wait(
          tribes.map((tribe) async {
            try {
              final membership = await TribeService.getCurrentMembership(
                tribe.id,
              );
              return tribe.copyWith(
                membership: membership,
                clearMembership: membership == null,
              );
            } catch (_) {
              return tribe;
            }
          }),
        );
        setState(() => _tribes = withMembership);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _joinTribe(Tribe tribe) async {
    try {
      final status = await TribeService.joinTribe(tribe.id);
      final updated = tribe.copyWith(
        membership: TribeMembership(
          role: status == MemberStatus.owner
              ? MemberRole.owner
              : MemberRole.member,
          status: status,
        ),
      );
      setState(() {
        _tribes = _tribes
            .map((item) => item.id == tribe.id ? updated : item)
            .toList();
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            status == MemberStatus.requested
                ? 'Join request sent'
                : 'You joined ${tribe.name}',
          ),
        ),
      );
      if (status != MemberStatus.requested) {
        InviteFriendDialog.show(context);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  void _submitSearch() {
    FocusScope.of(context).unfocus();
    setState(() => _page = 1);
    _search = _searchController.text.trim();
    _loadTribes();
  }

  String _ctaLabel(Tribe tribe) {
    if (tribe.isOwner) return 'Owner';
    if (tribe.isMember) return 'Joined';
    if (tribe.isRequested) return 'Requested';
    return 'Join';
  }

  Future<void> _showTribePreview(Tribe tribe) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (_) => TribePreviewSheet(initialTribe: tribe),
    );

    if (mounted) {
      _loadTribes();
    }
  }

  Future<void> _openTribeDetail(Tribe tribe) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CommunityDetailPage(tribe: tribe)),
    );

    if (mounted) {
      _loadTribes();
    }
  }

  Future<void> _openMyTribe() async {
    if (_isTabTransitioning) return;
    _isTabTransitioning = true;
    FocusScope.of(context).unfocus();
    try {
      await Navigator.pushReplacement(
        context,
        buildCommunitySlideRoute(
          const MyTribeListPage(),
          direction: CommunitySlideDirection.fromLeft,
        ),
      );
    } finally {
      _isTabTransitioning = false;
    }
  }

  Future<void> _openCreate() async {
    if (_isTabTransitioning) return;
    _isTabTransitioning = true;
    FocusScope.of(context).unfocus();
    try {
      await Navigator.pushReplacement(
        context,
        buildCommunitySlideRoute(
          const CommunityStep1(),
          direction: CommunitySlideDirection.fromRight,
        ),
      );
    } finally {
      _isTabTransitioning = false;
    }
  }

  void _handleHorizontalSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < _kMinSwipeVelocity) {
      return;
    }

    if (velocity > 0) {
      _openMyTribe();
      return;
    }

    _openCreate();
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
          'Community',
          style: TextStyle(
            color: Colors.black,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: _handleHorizontalSwipe,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              _buildTabBar(),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  height: 46,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TextField(
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _submitSearch(),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, color: Colors.grey),
                      suffixIcon: IconButton(
                        onPressed: _submitSearch,
                        icon: const Icon(
                          Icons.arrow_forward,
                          color: Colors.black54,
                        ),
                      ),
                      hintText: 'Search tribes',
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Expanded(child: _buildBody()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return ApiErrorState(onRetry: _loadTribes);
    }

    if (_tribes.isEmpty) {
      return const Center(child: Text('No tribes found'));
    }

    return RefreshIndicator(
      onRefresh: _loadTribes,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        separatorBuilder: (_, __) =>
            Divider(color: Colors.grey.shade100, height: 1),
        itemCount: _tribes.length,
        itemBuilder: (context, i) => _buildTribeRow(_tribes[i]),
      ),
    );
  }

  Widget _buildTabBar() {
    final tabs = ['My Tribe', 'Tribes', 'Create'];
    return Row(
      children: List.generate(tabs.length, (i) {
        final active = i == _tabIndex;
        return Expanded(
          child: GestureDetector(
            onTap: () {
              if (i == 0) {
                _openMyTribe();
                return;
              }
              if (i == 2) {
                _openCreate();
                return;
              }
              setState(() => _tabIndex = i);
            },
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    tabs[i],
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: active
                          ? const Color(0xFF2196F3)
                          : Colors.grey.shade500,
                    ),
                  ),
                ),
                Container(
                  height: 3,
                  color: active ? const Color(0xFF2196F3) : Colors.transparent,
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  Widget _buildTribeRow(Tribe tribe) {
    final cta = _ctaLabel(tribe);
    final canJoin = cta == 'Join';
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () {
        if (tribe.isOwner || tribe.isMember) {
          _openTribeDetail(tribe);
          return;
        }
        _showTribePreview(tribe);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 64,
                height: 64,
                color: Colors.blueGrey.withValues(alpha: 0.2),
                child: tribe.avatarImage != null
                    ? Image.network(tribe.avatarImage!, fit: BoxFit.cover)
                    : const Icon(
                        Icons.people,
                        color: Colors.blueGrey,
                        size: 32,
                      ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tribe.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(
                        Icons.people_outline,
                        size: 14,
                        color: Colors.grey.shade500,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${tribe.memberCount} members',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'Created on ${tribe.createdAt.day}/${tribe.createdAt.month}/${tribe.createdAt.year}',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: canJoin ? () => _joinTribe(tribe) : null,
              child: Text(
                cta,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: canJoin
                      ? const Color(0xFF2196F3)
                      : Colors.grey.shade600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
