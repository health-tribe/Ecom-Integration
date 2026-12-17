import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/features/community/presentation/screens/community_detail_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_slide_route.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_step1.dart';
import 'package:health_tribe_app/features/community/presentation/screens/tribe/tribes_list_page.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';

class MyTribeListPage extends StatefulWidget {
  const MyTribeListPage({super.key});

  @override
  State<MyTribeListPage> createState() => _MyTribeListPageState();
}

class _MyTribeListPageState extends State<MyTribeListPage> {
  static const double _kMinSwipeVelocity = 250;

  int _tabIndex = 0;
  bool _loading = true;
  bool _isTabTransitioning = false;
  String? _error;
  List<Tribe> _owned = const [];
  List<Tribe> _joined = const [];

  @override
  void initState() {
    super.initState();
    _loadMyTribes();
  }

  Future<void> _loadMyTribes() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final results = await Future.wait([
        TribeService.getMyTribes(type: MyTribesFilter.owned),
        TribeService.getMyTribes(type: MyTribesFilter.joined),
      ]);
      setState(() {
        _owned = results[0];
        _joined = results[1];
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openTribes() async {
    if (_isTabTransitioning) return;
    _isTabTransitioning = true;
    try {
      await Navigator.pushReplacement(
        context,
        buildCommunitySlideRoute(
          const TribesListPage(),
          direction: CommunitySlideDirection.fromRight,
        ),
      );
    } finally {
      _isTabTransitioning = false;
    }
  }

  Future<void> _openCreate() async {
    if (_isTabTransitioning) return;
    _isTabTransitioning = true;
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

    if (velocity < 0) {
      _openTribes();
    }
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
              const SizedBox(height: 8),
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
      return ApiErrorState(onRetry: _loadMyTribes);
    }

    if (_owned.isEmpty && _joined.isEmpty) {
      return const Center(child: Text("You haven't joined a tribe yet"));
    }

    return RefreshIndicator(
      onRefresh: _loadMyTribes,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          const SizedBox(height: 12),
          _buildSection('Active Tribes', _owned),
          const SizedBox(height: 24),
          _buildSection('Joined', _joined),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildSection(String title, List<Tribe> tribes) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Colors.black87,
          ),
        ),
        const SizedBox(height: 14),
        if (tribes.isEmpty)
          Text(
            'No tribes in this section yet',
            style: TextStyle(color: Colors.grey.shade500),
          )
        else
          ...tribes.map(_buildTribeRow),
      ],
    );
  }

  Widget _buildTabBar() {
    final tabs = ['My Tribe', 'Tribes', 'Create'];
    return Row(
      children: List.generate(3, (i) {
        final active = i == _tabIndex;
        return Expanded(
          child: GestureDetector(
            onTap: () {
              if (i == 1) {
                _openTribes();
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
    return InkWell(
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => CommunityDetailPage(tribe: tribe)),
        );
        _loadMyTribes();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 60,
                height: 60,
                color: Colors.blueGrey.withOpacity(0.15),
                child: tribe.avatarImage != null
                    ? Image.network(tribe.avatarImage!, fit: BoxFit.cover)
                    : const Icon(
                        Icons.self_improvement,
                        color: Colors.blueGrey,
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
                  Text(
                    '${tribe.memberCount} members',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
                  ),
                  Text(
                    'Created on ${tribe.createdAt.day}/${tribe.createdAt.month}/${tribe.createdAt.year}',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                  ),
                ],
              ),
            ),
            const Text(
              'View',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Color(0xFF2196F3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
