import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/features/community/presentation/screens/communityprofile/activity_tab.dart';
import 'package:health_tribe_app/features/community/presentation/screens/communityprofile/edit_community_screen.dart';
import 'package:health_tribe_app/features/community/presentation/screens/communityprofile/members_tab.dart';
import 'package:health_tribe_app/features/community/presentation/screens/communityprofile/overview_tab.dart';
import 'package:health_tribe_app/shared/widgets/invite_friend_dialog.dart';

class CommunityDetailPage extends StatefulWidget {
  final Tribe tribe;
  final String? initialNotice;

  const CommunityDetailPage({
    super.key,
    required this.tribe,
    this.initialNotice,
  });

  @override
  State<CommunityDetailPage> createState() => _CommunityDetailPageState();
}

class _CommunityDetailPageState extends State<CommunityDetailPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late Tribe _tribe;
  bool _loadingTribe = true;

  @override
  void initState() {
    super.initState();
    _tribe = widget.tribe;
    _tabController = TabController(length: 3, vsync: this);
    final initialNotice = widget.initialNotice;
    if (initialNotice != null && initialNotice.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(initialNotice)),
        );
      });
    }
    _refreshTribe();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _refreshTribe() async {
    try {
      final fresh = await TribeService.getTribeDetailWithMembership(_tribe.id);
      if (mounted) {
        setState(() => _tribe = fresh);
      }
    } catch (_) {
      // Keep the existing view state when refresh fails.
    } finally {
      if (mounted) {
        setState(() => _loadingTribe = false);
      }
    }
  }

  Future<void> _joinTribe() async {
    try {
      final status = await TribeService.joinTribe(_tribe.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            status == MemberStatus.requested
                ? 'Join request sent'
                : 'You joined ${_tribe.name}',
          ),
        ),
      );
      if (status != MemberStatus.requested) {
        InviteFriendDialog.show(context);
      }
      _refreshTribe();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  Future<void> _leaveTribe() async {
    try {
      await TribeService.leaveTribe(_tribe.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You left the community')),
      );
      _refreshTribe();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  Future<void> _openEditScreen() async {
    final result = await Navigator.push<Object?>(
      context,
      MaterialPageRoute(
        builder: (_) => EditCommunityScreen(tribe: _tribe),
      ),
    );
    if (!mounted || result == null) return;

    if (result == EditCommunityScreenResult.deleted) {
      Navigator.pop(context);
      return;
    }

    if (result is Tribe) {
      setState(() => _tribe = result);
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
        actions: [
          if (_tribe.isAdmin)
            IconButton(
              icon: const Icon(Icons.settings_outlined, color: Colors.black),
              onPressed: _openEditScreen,
            ),
        ],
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
      body: Column(
        children: [
          _buildHeader(),
          if (!_loadingTribe) _buildPrimaryAction(),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
            ),
            child: TabBar(
              controller: _tabController,
              labelColor: Colors.black,
              unselectedLabelColor: Colors.grey.shade500,
              indicatorColor: Colors.black,
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
              tabs: const [
                Tab(text: 'Overview'),
                Tab(text: 'Activity'),
                Tab(text: 'Members'),
              ],
            ),
          ),
          Expanded(
            child: _loadingTribe
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      OverviewTab(tribe: _tribe),
                      ActivityTab(tribeId: _tribe.id),
                      MembersTab(
                        tribeId: _tribe.id,
                        isAdmin: _tribe.isAdmin,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryAction() {
    if (_tribe.isOwner) {
      return const SizedBox.shrink();
    }

    if (_tribe.isMember) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _leaveTribe,
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            child: const Text('Leave Community'),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: _tribe.isRequested ? null : _joinTribe,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF34A853),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          child: Text(
            _tribe.isRequested ? 'Request Pending' : 'Join Community',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              height: 140,
              margin: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: Colors.amber.shade100,
              ),
              child: _tribe.coverImage != null && _tribe.coverImage!.isNotEmpty
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Image.network(
                        _tribe.coverImage!,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        errorBuilder: (_, __, ___) =>
                            Container(color: Colors.orange.shade200),
                      ),
                    )
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.purple.shade200,
                              Colors.orange.shade200,
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
            Positioned(
              bottom: -20,
              right: 32,
              child: Row(
                children: [
                  Icon(
                    _tribe.privacy == PrivacyType.public
                        ? Icons.language
                        : Icons.lock_outline,
                    color: const Color(0xFF34A853),
                    size: 16,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _tribe.privacyLabel,
                    style: const TextStyle(
                      color: Color(0xFF34A853),
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: -40,
              left: 40,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.1),
                      blurRadius: 10,
                    ),
                  ],
                ),
                child: CircleAvatar(
                  radius: 40,
                  backgroundColor: Colors.purple.shade50,
                  child: ClipOval(
                    child: SizedBox(
                      width: 80,
                      height: 80,
                      child: _tribe.avatarImage != null &&
                              _tribe.avatarImage!.isNotEmpty
                          ? Image.network(
                              _tribe.avatarImage!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Center(
                                child: Text(
                                  _tribe.name.isNotEmpty
                                      ? _tribe.name[0].toUpperCase()
                                      : 'T',
                                  style: const TextStyle(
                                    fontSize: 32,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.purple,
                                  ),
                                ),
                              ),
                            )
                          : Center(
                              child: Text(
                                _tribe.name.isNotEmpty
                                    ? _tribe.name[0].toUpperCase()
                                    : 'T',
                                style: const TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.purple,
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 50),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _tribe.name,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(
                    Icons.calendar_today_outlined,
                    size: 14,
                    color: Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${_tribe.createdAt.day}/${_tribe.createdAt.month}/${_tribe.createdAt.year}',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(width: 16),
                  const Icon(
                    Icons.people_outline,
                    size: 16,
                    color: Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${_tribe.memberCount} Members',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}
