import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart'
    show SuggestedUser;
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';

class FindYourPeoplePage extends ConsumerStatefulWidget {
  const FindYourPeoplePage({super.key});

  @override
  ConsumerState<FindYourPeoplePage> createState() => _FindYourPeoplePageState();
}

class _FindYourPeoplePageState extends ConsumerState<FindYourPeoplePage> {
  bool _isLoading = true;
  List<SuggestedUser> _allUsers = const [];
  List<SuggestedUser> _filteredUsers = const [];
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadUsers();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(followProvider.notifier).refreshFollowing();
      }
    });
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final users = await BuddyService.getSuggestedUsers();
      if (!mounted) return;
      setState(() {
        _allUsers = users;
        _filteredUsers = users;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _allUsers = const [];
        _filteredUsers = const [];
        _isLoading = false;
      });
    }
  }

  void _onSearchChanged() {
    final query = _searchController.text.trim().toLowerCase();
    setState(() {
      if (query.isEmpty) {
        _filteredUsers = _allUsers;
      } else {
        _filteredUsers = _allUsers.where((u) {
          return u.name.toLowerCase().contains(query);
        }).toList();
      }
    });
  }

  void _toggleFollow(String userId) async {
    try {
      await ref.read(followProvider.notifier).toggleFollow(userId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to update follow status. Please try again.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.chevron_left_rounded,
            size: 32,
            color: Color(0xFF1E1E1E),
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                style: GoogleFonts.dmSans(
                  fontSize: 16,
                  color: const Color(0xFF1E1E1E),
                  fontWeight: FontWeight.w500,
                ),
                decoration: InputDecoration(
                  hintText: 'Search people...',
                  hintStyle: GoogleFonts.dmSans(
                    fontSize: 16,
                    color: const Color(0xFF9E9E9E),
                  ),
                  border: InputBorder.none,
                ),
              )
            : Text(
                'Find your people',
                style: GoogleFonts.dmSans(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF1E1E1E),
                ),
              ),
        centerTitle: false,
        actions: [
          IconButton(
            icon: _isSearching
                ? const Icon(
                    Icons.close_rounded,
                    size: 24,
                    color: Color(0xFF1E1E1E),
                  )
                : SvgPicture.asset(
                    'assets/images/discover_icon.svg',
                    width: 24,
                    height: 24,
                    colorFilter: const ColorFilter.mode(
                      Color(0xFF1E1E1E),
                      BlendMode.srcIn,
                    ),
                  ),
            onPressed: () {
              setState(() {
                if (_isSearching) {
                  _isSearching = false;
                  _searchController.clear();
                } else {
                  _isSearching = true;
                }
              });
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _isLoading && _filteredUsers.isEmpty
          ? _buildSkeletonGrid()
          : _filteredUsers.isEmpty
          ? _buildEmptyState()
          : _buildUserGrid(),
    );
  }

  Widget _buildUserGrid() {
    final followState = ref.watch(followProvider);

    return GridView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: 158,
      ),
      itemCount: _filteredUsers.length,
      itemBuilder: (context, index) {
        final person = _filteredUsers[index];
        final buttonState = followState.getButtonState(person.id);

        return _buildUserCard(person, buttonState);
      },
    );
  }

  Widget _buildUserCard(SuggestedUser person, FollowButtonState followState) {
    final hasAvatar = person.avatarUrl != null && person.avatarUrl!.isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF9F9F9),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEEEEEE), width: 1),
      ),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Avatar & Name (Tappable)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => UserProfilePage(
                    userId: person.id,
                    userName: person.name,
                    avatarUrl: person.avatarUrl,
                    initialIsFollowing:
                        followState == FollowButtonState.following,
                  ),
                ),
              );
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: const Color(0xFFE0E0E0),
                  backgroundImage: hasAvatar
                      ? CachedNetworkImageProvider(person.avatarUrl!)
                      : null,
                  child: !hasAvatar
                      ? const Icon(Icons.person, size: 32, color: Colors.white)
                      : null,
                ),
                const SizedBox(height: 8),
                Text(
                  person.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF242424),
                  ),
                ),
              ],
            ),
          ),

          // Follow / Following / Requested Action Button
          _buildActionButton(person.id, followState),
        ],
      ),
    );
  }

  Widget _buildActionButton(String userId, FollowButtonState state) {
    String label;
    Color bgColor;
    Color textColor;

    switch (state) {
      case FollowButtonState.following:
        label = 'Following';
        bgColor = const Color(0xFFEFEFEF);
        textColor = const Color(0xFF333333);
        break;
      case FollowButtonState.requested:
        label = 'Requested';
        bgColor = const Color(0xFFEFEFEF);
        textColor = const Color(0xFF333333);
        break;
      case FollowButtonState.follow:
        label = 'Follow';
        bgColor = const Color(0xFF14AE5C);
        textColor = Colors.white;
        break;
    }

    return GestureDetector(
      onTap: () => _toggleFollow(userId),
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        height: 32,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: textColor,
          ),
        ),
      ),
    );
  }

  Widget _buildSkeletonGrid() {
    return GridView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: 158,
      ),
      itemCount: 8,
      itemBuilder: (context, index) {
        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF9F9F9),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFEEEEEE)),
          ),
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              CircleAvatar(radius: 28, backgroundColor: Colors.grey.shade200),
              Container(
                width: 70,
                height: 10,
                decoration: BoxDecoration(
                  color: Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
              Container(
                width: double.infinity,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.people_outline_rounded,
            size: 56,
            color: Colors.grey.shade400,
          ),
          const SizedBox(height: 12),
          Text(
            'No people found',
            style: GoogleFonts.dmSans(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF6B7280),
            ),
          ),
        ],
      ),
    );
  }
}
