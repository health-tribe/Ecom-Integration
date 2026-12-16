import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/services/follow_service.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';

import 'package:health_tribe_app/core/services/api_service.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/moderation_refresh_provider.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';

enum FollowersFollowingTab { followers, following }

class FollowersFollowingPage extends ConsumerStatefulWidget {
  final String? userId;
  final FollowersFollowingTab initialTab;
  final String userName;
  final int initialFollowersCount;
  final int initialFollowingCount;
  final Future<List<FollowUser>> Function({String? userId, bool forceRefresh})?
  loadFollowers;
  final Future<List<FollowUser>> Function({String? userId, bool forceRefresh})?
  loadFollowing;
  final Future<List<FollowUser>> Function()? loadSuggestions;

  const FollowersFollowingPage({
    super.key,
    this.userId,
    required this.initialTab,
    required this.userName,
    this.initialFollowersCount = 0,
    this.initialFollowingCount = 0,
    this.loadFollowers,
    this.loadFollowing,
    this.loadSuggestions,
  });

  @override
  ConsumerState<FollowersFollowingPage> createState() =>
      _FollowersFollowingPageState();
}

class _FollowersFollowingPageState
    extends ConsumerState<FollowersFollowingPage> {
  late FollowersFollowingTab _activeTab;
  final TextEditingController _searchController = TextEditingController();
  String _searchText = '';
  bool _isSelectMode = false;
  bool _isOwner = true;
  final Set<String> _selectedUserIds = {};

  List<FollowUser> _followersList = [];
  List<FollowUser> _followingList = [];
  List<FollowUser> _suggestedList = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _searchController.addListener(() {
      setState(() {
        _searchText = _searchController.text;
      });
    });
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    String currentUserId = '';
    try {
      currentUserId =
          ref.read(moderationAccountProvider) ??
          (await ApiService.userId)?.trim() ??
          '';
    } catch (_) {}
    final isTargetOwner =
        widget.userId == null ||
        widget.userId!.trim().isEmpty ||
        widget.userId!.trim() == currentUserId;

    final blockedIds = ref
        .read(blockedUsersNotifierProvider)
        .map((u) => u.userId.toLowerCase())
        .toSet();

    // 1. Instant Cache-First Read (0ms wait)
    try {
      final cachedFollowers = widget.loadFollowers != null
          ? await widget.loadFollowers!(
              userId: widget.userId,
              forceRefresh: false,
            )
          : await FollowService.getFollowers(
              userId: widget.userId,
              forceRefresh: false,
            );
      final cachedFollowing = widget.loadFollowing != null
          ? await widget.loadFollowing!(
              userId: widget.userId,
              forceRefresh: false,
            )
          : await FollowService.getFollowing(
              userId: widget.userId,
              forceRefresh: false,
            );

      if (mounted &&
          (cachedFollowers.isNotEmpty || cachedFollowing.isNotEmpty)) {
        setState(() {
          _isOwner = isTargetOwner;
          _followersList = cachedFollowers
              .where((u) => !blockedIds.contains(u.id.toLowerCase()))
              .toList();
          _followingList = cachedFollowing
              .where((u) => !blockedIds.contains(u.id.toLowerCase()))
              .toList();
          _isLoading = false;
        });
      }
    } catch (_) {}

    // 2. Background Fresh Sync
    try {
      final followersFuture = widget.loadFollowers != null
          ? widget.loadFollowers!(userId: widget.userId, forceRefresh: true)
          : FollowService.getFollowers(
              userId: widget.userId,
              forceRefresh: true,
            );
      final followingFuture = widget.loadFollowing != null
          ? widget.loadFollowing!(userId: widget.userId, forceRefresh: true)
          : FollowService.getFollowing(
              userId: widget.userId,
              forceRefresh: true,
            );
      final suggestionsFuture = widget.loadSuggestions != null
          ? widget.loadSuggestions!()
          : (isTargetOwner
              ? FollowService.getSuggestedToFollow()
              : Future.value(const <FollowUser>[]));

      final results = await Future.wait([
        followersFuture,
        followingFuture,
        suggestionsFuture,
      ]);

      if (mounted) {
        setState(() {
          _isOwner = isTargetOwner;
          _followersList = results[0]
              .where((u) => !blockedIds.contains(u.id.toLowerCase()))
              .toList();
          _followingList = results[1]
              .where((u) => !blockedIds.contains(u.id.toLowerCase()))
              .toList();
          _suggestedList = results[2]
              .where((u) => !blockedIds.contains(u.id.toLowerCase()))
              .toList();
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error loading followers/following: $e');
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  int get _displayFollowersCount => _isLoading ? widget.initialFollowersCount : _followersList.length;
  int get _displayFollowingCount => _isLoading ? widget.initialFollowingCount : _followingList.length;

  List<FollowUser> get _currentFilteredList {
    final list = _activeTab == FollowersFollowingTab.followers
        ? _followersList
        : _followingList;
    if (_searchText.trim().isEmpty) return list;
    final term = _searchText.toLowerCase();
    return list.where((user) {
      return user.username.toLowerCase().contains(term) ||
          user.displayName.toLowerCase().contains(term) ||
          (user.location ?? '').toLowerCase().contains(term);
    }).toList();
  }

  void _toggleFollowState(FollowUser user) async {
    final newIsFollowing = !user.isFollowing;
    setState(() {
      final idx = _followersList.indexWhere((u) => u.id == user.id);
      if (idx != -1) {
        _followersList[idx] = user.copyWith(isFollowing: newIsFollowing);
      }
      final sIdx = _suggestedList.indexWhere((u) => u.id == user.id);
      if (sIdx != -1) {
        _suggestedList[sIdx] = _suggestedList[sIdx].copyWith(isFollowing: newIsFollowing);
      }
      if (newIsFollowing) {
        if (!_followingList.any((u) => u.id == user.id)) {
          _followingList.add(user.copyWith(isFollowing: true));
        }
      } else {
        _followingList.removeWhere((u) => u.id == user.id);
      }
    });

    try {
      if (newIsFollowing) {
        await FollowService.followUser(targetUserId: user.id);
      } else {
        await FollowService.unfollowUser(user.id);
      }
    } catch (e) {
      debugPrint('Error toggling follow: $e');
    }
  }

  void _removeFollower(FollowUser user) async {
    setState(() {
      _followersList.removeWhere((item) => item.id == user.id);
    });

    try {
      await FollowService.removeFollower(user.id);
    } catch (e) {
      debugPrint('Error removing follower: $e');
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Removed @${user.username} from followers'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _unfollowUser(FollowUser user) async {
    setState(() {
      _followingList.removeWhere((item) => item.id == user.id);
      final idx = _followersList.indexWhere((u) => u.id == user.id);
      if (idx != -1) {
        _followersList[idx] = _followersList[idx].copyWith(isFollowing: false);
      }
      final sIdx = _suggestedList.indexWhere((u) => u.id == user.id);
      if (sIdx != -1) {
        _suggestedList[sIdx] = _suggestedList[sIdx].copyWith(isFollowing: false);
      }
    });

    try {
      await FollowService.unfollowUser(user.id);
    } catch (e) {
      debugPrint('Error unfollowing: $e');
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unfollowed @${user.username}'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _toggleSelection(String userId) {
    setState(() {
      if (_selectedUserIds.contains(userId)) {
        _selectedUserIds.remove(userId);
      } else {
        _selectedUserIds.add(userId);
      }
    });
  }

  void _selectAll() {
    setState(() {
      final allFilteredIds = _currentFilteredList.map((e) => e.id).toSet();
      if (_selectedUserIds.containsAll(allFilteredIds)) {
        _selectedUserIds.removeAll(allFilteredIds);
      } else {
        _selectedUserIds.addAll(allFilteredIds);
      }
    });
  }

  void _unfollowSelected() async {
    if (_selectedUserIds.isEmpty) return;

    final selectedCount = _selectedUserIds.length;
    final idsToRemove = Set<String>.from(_selectedUserIds);

    setState(() {
      _followingList.removeWhere((user) => idsToRemove.contains(user.id));
      _selectedUserIds.clear();
      _isSelectMode = false;
    });

    for (final id in idsToRemove) {
      try {
        await FollowService.unfollowUser(id);
      } catch (_) {}
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unfollowed $selectedCount users'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(moderationRelationshipRevisionProvider, (_, __) {
      _loadData();
    });
    final filteredUsers = _currentFilteredList;

    return Scaffold(
      backgroundColor: const Color(0xFFFBFBFB),
      body: SafeArea(
        child: Column(
          children: [
            // 1. Top Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: Color(0xFF242424)),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Text(
                      widget.userName,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF242424),
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),

            // 2. Segmented Tab Control (Followers / Following)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 8.0),
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFFEBEBEB),
                  borderRadius: BorderRadius.circular(24),
                ),
                padding: const EdgeInsets.all(4),
                child: Row(
                  children: [
                    // Followers Tab
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _activeTab = FollowersFollowingTab.followers;
                            _isSelectMode = false;
                            _selectedUserIds.clear();
                          });
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            color: _activeTab == FollowersFollowingTab.followers
                                ? Colors.white
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: _activeTab == FollowersFollowingTab.followers
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(0.06),
                                      blurRadius: 4,
                                      offset: const Offset(0, 2),
                                    )
                                  ]
                                : [],
                          ),
                          child: Center(
                            child: Text(
                              "Followers ($_displayFollowersCount)",
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: _activeTab == FollowersFollowingTab.followers
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: _activeTab == FollowersFollowingTab.followers
                                    ? const Color(0xFF242424)
                                    : const Color(0xFF8E8E8E),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Following Tab
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _activeTab = FollowersFollowingTab.following;
                            _isSelectMode = false;
                            _selectedUserIds.clear();
                          });
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            color: _activeTab == FollowersFollowingTab.following
                                ? Colors.white
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: _activeTab == FollowersFollowingTab.following
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(0.06),
                                      blurRadius: 4,
                                      offset: const Offset(0, 2),
                                    )
                                  ]
                                : [],
                          ),
                          child: Center(
                            child: Text(
                              "Following ($_displayFollowingCount)",
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: _activeTab == FollowersFollowingTab.following
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: _activeTab == FollowersFollowingTab.following
                                    ? const Color(0xFF242424)
                                    : const Color(0xFF8E8E8E),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 3. Search Bar
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F0F0),
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    const Icon(Icons.search_rounded, color: Color(0xFF9E9E9E), size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          color: const Color(0xFF242424),
                        ),
                        decoration: InputDecoration(
                          hintText: 'Search ${_activeTab == FollowersFollowingTab.followers ? 'followers' : 'following'}...',
                          hintStyle: GoogleFonts.inter(
                            fontSize: 14,
                            color: const Color(0xFF9E9E9E),
                          ),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                      ),
                    ),
                    if (_searchText.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          _searchController.clear();
                        },
                        child: const Icon(Icons.close_rounded, color: Color(0xFF9E9E9E), size: 18),
                      ),
                  ],
                ),
              ),
            ),

            // 4. Batch Actions (for Following tab on own profile)
            if (_isOwner && _activeTab == FollowersFollowingTab.following && _followingList.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 4.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (_isSelectMode)
                      GestureDetector(
                        onTap: _selectAll,
                        child: Text(
                          _selectedUserIds.containsAll(filteredUsers.map((e) => e.id).toSet()) && filteredUsers.isNotEmpty
                              ? "Deselect all"
                              : "Select all",
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF14AE5C),
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _isSelectMode = !_isSelectMode;
                          if (!_isSelectMode) _selectedUserIds.clear();
                        });
                      },
                      child: Text(
                        _isSelectMode ? "Cancel" : "Select",
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF14AE5C),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // 5. Main Content (List or Empty State + Suggestions)
            Expanded(
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(color: Color(0xFF14AE5C)),
                    )
                  : filteredUsers.isEmpty
                      ? RefreshIndicator(
                          color: const Color(0xFF14AE5C),
                          onRefresh: _loadData,
                          child: SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                            child: Column(
                              children: [
                                const SizedBox(height: 16),
                                Container(
                                  width: 64,
                                  height: 64,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFF2F2F2),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    _activeTab == FollowersFollowingTab.followers
                                        ? Icons.people_outline_rounded
                                        : Icons.person_add_alt_1_outlined,
                                    color: const Color(0xFF9E9E9E),
                                    size: 32,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _searchText.isNotEmpty
                                      ? "No users found"
                                      : _activeTab == FollowersFollowingTab.followers
                                          ? (_isOwner ? "No followers yet" : "No followers")
                                          : (_isOwner ? "Not following anyone yet" : "Not following anyone"),
                                  style: GoogleFonts.inter(
                                    color: const Color(0xFF242424),
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _activeTab == FollowersFollowingTab.followers
                                      ? (_isOwner
                                          ? "When people follow you, they'll appear here."
                                          : "@${widget.userName} doesn't have any followers yet.")
                                      : (_isOwner
                                          ? "Follow people to see their stories and updates."
                                          : "@${widget.userName} isn't following anyone yet."),
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.inter(
                                    color: const Color(0xFF8E8E8E),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                                const SizedBox(height: 32),

                                // Instagram-Style "Suggested For You"
                                if (_isOwner && _suggestedList.isNotEmpty) ...[
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        "Suggested for you",
                                        style: GoogleFonts.inter(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: const Color(0xFF242424),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  ListView.separated(
                                    shrinkWrap: true,
                                    physics: const NeverScrollableScrollPhysics(),
                                    itemCount: _suggestedList.length,
                                    separatorBuilder: (_, __) => const Divider(height: 16, color: Color(0xFFF2F2F2)),
                                    itemBuilder: (context, index) {
                                      final user = _suggestedList[index];
                                      return InkWell(
                                        onTap: () {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) => UserProfilePage(
                                                userId: user.id,
                                                userName: user.displayName,
                                                avatarUrl: user.avatarUrl,
                                                initialIsFollowing: user.isFollowing,
                                              ),
                                            ),
                                          );
                                        },
                                        borderRadius: BorderRadius.circular(12),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 6.0),
                                          child: Row(
                                            children: [
                                              _buildAvatar(user),
                                              const SizedBox(width: 14),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      user.displayName,
                                                      style: GoogleFonts.inter(
                                                        fontSize: 15,
                                                        fontWeight: FontWeight.w700,
                                                        color: const Color(0xFF242424),
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      "Suggested for you",
                                                      style: GoogleFonts.inter(
                                                        fontSize: 12,
                                                        fontWeight: FontWeight.w500,
                                                        color: const Color(0xFF8E8E8E),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              GestureDetector(
                                                onTap: () => _toggleFollowState(user),
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                                                  decoration: BoxDecoration(
                                                    color: user.isFollowing
                                                        ? const Color(0xFFECECEC)
                                                        : const Color(0xFF14AE5C),
                                                    borderRadius: BorderRadius.circular(16),
                                                  ),
                                                  child: Text(
                                                    user.isFollowing ? "Following" : "Follow",
                                                    style: GoogleFonts.inter(
                                                      color: user.isFollowing ? const Color(0xFF242424) : Colors.white,
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : RefreshIndicator(
                          color: const Color(0xFF14AE5C),
                          onRefresh: _loadData,
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                            itemCount: filteredUsers.length,
                            separatorBuilder: (_, __) => const Divider(height: 16, color: Color(0xFFF2F2F2)),
                            itemBuilder: (context, index) {
                              final user = filteredUsers[index];
                              final isSelected = _selectedUserIds.contains(user.id);

                              return InkWell(
                                onTap: _isSelectMode
                                    ? () => _toggleSelection(user.id)
                                    : () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => UserProfilePage(
                                              userId: user.id,
                                              userName: user.displayName,
                                              avatarUrl: user.avatarUrl,
                                              location: user.location,
                                              initialIsFollowing: user.isFollowing,
                                            ),
                                          ),
                                        );
                                      },
                                borderRadius: BorderRadius.circular(12),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 6.0),
                                  child: Row(
                                    children: [
                                      _buildAvatar(user),
                                      const SizedBox(width: 14),

                                      // User Info
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              user.displayName,
                                              style: GoogleFonts.inter(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: const Color(0xFF242424),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              "@${user.username}",
                                              style: GoogleFonts.inter(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w500,
                                                color: const Color(0xFF8E8E8E),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),

                                      // Trailing Action Button
                                      _buildTrailingWidget(user, isSelected),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
            ),

            // 6. Bottom Selection Bar
            if (_isSelectMode && _selectedUserIds.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.08),
                      blurRadius: 10,
                      offset: const Offset(0, -2),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "${_selectedUserIds.length} selected",
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF242424),
                        ),
                      ),
                      ElevatedButton(
                        onPressed: _unfollowSelected,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFD32F2F),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                        ),
                        child: Text(
                          "Unfollow (${_selectedUserIds.length})",
                          style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAvatar(FollowUser user) {
    final initials = user.displayName.isNotEmpty
        ? user.displayName
            .trim()
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .take(2)
            .map((part) => part[0].toUpperCase())
            .join()
        : 'U';

    return Container(
      width: 48,
      height: 48,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xFFF2F2F2),
      ),
      clipBehavior: Clip.antiAlias,
      child: (user.avatarUrl != null && user.avatarUrl!.isNotEmpty)
          ? CachedNetworkImage(
              imageUrl: user.avatarUrl!,
              fit: BoxFit.cover,
              errorWidget: (_, __, ___) => _buildAvatarFallback(initials),
            )
          : _buildAvatarFallback(initials),
    );
  }

  Widget _buildAvatarFallback(String initials) {
    return Container(
      color: const Color(0xFFE9E6E0),
      child: Center(
        child: Text(
          initials,
          style: GoogleFonts.inter(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF585858),
          ),
        ),
      ),
    );
  }

  Widget _buildTrailingWidget(FollowUser user, bool isSelected) {
    if (!_isOwner) {
      return GestureDetector(
        onTap: () => _toggleFollowState(user),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: user.isFollowing ? const Color(0xFFECECEC) : const Color(0xFF14AE5C),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            user.isFollowing ? "Following" : "Follow",
            style: GoogleFonts.inter(
              color: user.isFollowing ? const Color(0xFF242424) : Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    if (_activeTab == FollowersFollowingTab.followers) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () => _toggleFollowState(user),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: user.isFollowing ? const Color(0xFFECECEC) : const Color(0xFF14AE5C),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                user.isFollowing ? "Following" : "Follow back",
                style: GoogleFonts.inter(
                  color: user.isFollowing ? const Color(0xFF242424) : Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => _removeFollower(user),
            child: const Padding(
              padding: EdgeInsets.all(4.0),
              child: Icon(Icons.close_rounded, color: Color(0xFF9E9E9E), size: 18),
            ),
          ),
        ],
      );
    } else {
      if (_isSelectMode) {
        return _buildCircularCheckbox(
          isChecked: isSelected,
          onTap: () => _toggleSelection(user.id),
        );
      } else {
        return GestureDetector(
          onTap: () => _unfollowUser(user),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF0F0),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              "Unfollow",
              style: GoogleFonts.inter(
                color: const Color(0xFFD32F2F),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      }
    }
  }

  Widget _buildCircularCheckbox({required bool isChecked, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isChecked ? const Color(0xFF14AE5C) : Colors.transparent,
          border: Border.all(
            color: isChecked ? const Color(0xFF14AE5C) : const Color(0xFFD0D0D0),
            width: 2,
          ),
        ),
        child: isChecked
            ? const Icon(Icons.check, color: Colors.white, size: 14)
            : null,
      ),
    );
  }
}
