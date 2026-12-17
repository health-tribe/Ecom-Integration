import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/myboard/presentation/screens/my_board_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/find_your_people_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/mybuddy/friends_share_page.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:lottie/lottie.dart';


class MyBuddyPage extends StatefulWidget {
  const MyBuddyPage({super.key});

  @override
  State<MyBuddyPage> createState() => _MyBuddyPageState();
}

class _MyBuddyPageState extends State<MyBuddyPage> {
  bool _isLoading = true;
  bool _isRemoving = false;
  String? _error;
  BuddyProfile? _currentBuddy;
  List<BuddyProfile> _friends = const [];
  List<BuddyRequest> _requests = const [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      BuddyProfile? currentBuddy;
      List<BuddyProfile> friends = const [];
      List<BuddyRequest> requests = const [];

      try {
        currentBuddy = await BuddyService.getCurrentBuddy();
      } catch (error) {
        _captureError(error);
      }

      try {
        friends = await BuddyService.getFriends();
      } catch (error) {
        _captureError(error);
      }

      try {
        requests = await BuddyService.getPendingRequests();
      } catch (error) {
        _captureError(error);
      }

      if (!mounted) return;
      setState(() {
        _currentBuddy = currentBuddy;
        _friends = friends;
        _requests = requests;
        if (_currentBuddy == null &&
            _friends.isEmpty &&
            _requests.isEmpty &&
            (_error?.toLowerCase().contains('not found') ?? false)) {
          _error = null;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _normalizedError(error));
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _removeBuddy() async {
    setState(() => _isRemoving = true);

    try {
      await BuddyService.removeBuddy();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Buddy removed successfully.')),
      );
      await _loadData();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_normalizedError(error))));
    } finally {
      if (mounted) {
        setState(() => _isRemoving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasBuddy = _currentBuddy != null;
    final showAppBar = _isLoading || _error != null || !hasBuddy;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: showAppBar
          ? AppBar(
              backgroundColor: Colors.white,
              elevation: 0,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back_ios, color: Colors.black, size: 20),
                onPressed: () => Navigator.maybePop(context),
              ),
              centerTitle: true,
              title: const Text(
                'My Buddy',
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
            )
          : null,
      bottomNavigationBar: showAppBar
          ? (_isLoading || _error != null
              ? null
              : _buildBottomActions(context, hasBuddy: hasBuddy))
          : null,
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return ApiErrorState(onRetry: _loadData);
    }

    final buddy = _currentBuddy;
    final hasBuddy = buddy != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableHeight = constraints.maxHeight > 0
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;

        return SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: _loadData,
            child: hasBuddy
                ? _buildBuddyEmptyStateScreen(context, buddy)
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: availableHeight > 8
                              ? availableHeight - 8
                              : 0,
                        ),
                        child: Column(
                          children: [
                            _buildQuote(
                              '"Fitness feels better with someone\'s company."',
                            ),
                            const SizedBox(height: 110),
                            Text(
                              _friends.isEmpty
                                  ? '"No Friends"'
                                  : 'You have ${_friends.length} buddy connection${_friends.length == 1 ? '' : 's'}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xFFC8C8C8),
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 24),
                            _buildPhoneIllustration(),
                            if (_requests.isNotEmpty) ...[
                              const SizedBox(height: 18),
                              Text(
                                '${_requests.length} pending buddy request${_requests.length == 1 ? '' : 's'}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }

  Widget _buildBuddyEmptyStateScreen(BuildContext context, BuddyProfile buddy) {
    final image = buddy.avatarUrl != null && buddy.avatarUrl!.isNotEmpty
        ? NetworkImage(buddy.avatarUrl!)
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight,
            ),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Custom Back Button
                  Padding(
                    padding: const EdgeInsets.only(left: 8, top: 8),
                    child: IconButton(
                      icon: const Icon(
                        Icons.arrow_back_ios_new,
                        color: Color(0xFF1A1A1A),
                        size: 20,
                      ),
                      onPressed: () => Navigator.maybePop(context),
                    ),
                  ),
                  // Top Card container
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0xFFEFF3F9), width: 1.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.02),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 26,
                            backgroundColor: const Color(0xFFE3F2FD),
                            backgroundImage: image,
                            child: image == null
                                ? Text(
                                    _initials(buddy.name),
                                    style: const TextStyle(
                                      color: Color(0xFF2196F3),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 18,
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    buddy.name,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFF1A1A1A),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Text('👋', style: TextStyle(fontSize: 16)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          const MomentumGauge(score: 0.4, isDark: true),
                        ],
                      ),
                    ),
                  ),
                  // Central content
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Lottie.asset(
                          'assets/animations/post.json',
                          width: 220,
                          height: 220,
                          fit: BoxFit.contain,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Add to friend to view posts',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.dmSans(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF8A8A8A),
                          ),
                        ),
                        const SizedBox(height: 24),
                        ElevatedButton(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const FriendsSharePage()),
                            );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF00CC66),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 36,
                              vertical: 14,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(28),
                            ),
                            elevation: 0,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.add, size: 20, color: Colors.white),
                              const SizedBox(width: 8),
                              Text(
                                'Send invite',
                                style: GoogleFonts.dmSans(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Bottom wave footer with chevron
                  _buildBottomWavesWithChevron(context),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomWavesWithChevron(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        const DoubleWaveWidget(
          height: 100,
          clipDownward: false,
          primaryColor: Color(0xFF0066FF),
        ),
        Positioned(
          top: -20,
          left: 0,
          right: 0,
          child: Center(
            child: GestureDetector(
              onTap: () {
                Navigator.maybePop(context);
              },
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.08),
                      blurRadius: 10,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.keyboard_arrow_up,
                  color: Color(0xFF1A1A1A),
                  size: 24,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuote(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Color(0xFF2F80ED),
          fontSize: 16,
          fontWeight: FontWeight.w500,
          fontStyle: FontStyle.italic,
          height: 1.4,
        ),
      ),
    );
  }

  Widget _buildBottomActions(BuildContext context, {required bool hasBuddy}) {
    return Container(
      color: Colors.white,
      child: SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const FindYourPeoplePage(),
                        ),
                      );
                      if (!context.mounted) return;
                      await _loadData();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1FC16B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(28),
                      ),
                      elevation: 0,
                    ),
                    child: Center(
                      child: Text(
                        _friends.isEmpty ? 'Add Buddy' : 'Manage Friends',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: SizedBox(
                  height: 50,
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const DiscoverPage(showBackButton: true),
                        ),
                      );
                    },
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: hasBuddy
                            ? const Color(0xFFBDE9CF)
                            : const Color(0xFFD9D9D9),
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(28),
                      ),
                      backgroundColor: Colors.white,
                    ),
                    child: const Text(
                      'Challenges',
                      style: TextStyle(
                        color: Color(0xFF1FC16B),
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPhoneIllustration() {
    return Center(
      child: Lottie.asset(
        'assets/animations/add_friend.lottie',
        width: 250,
        height: 250,
        fit: BoxFit.contain,
        decoder: _decodeDotLottie,
      ),
    );
  }

  void _captureError(Object error) {
    _error ??= _normalizedError(error);
  }

  String _normalizedError(Object error) {
    return error.toString();
  }
}

class _BuddyCard extends StatelessWidget {
  final BuddyProfile buddy;
  final int friendsCount;
  final int pendingCount;
  final VoidCallback? onRemove;

  const _BuddyCard({
    required this.buddy,
    required this.friendsCount,
    required this.pendingCount,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final image = buddy.avatarUrl != null && buddy.avatarUrl!.isNotEmpty
        ? NetworkImage(buddy.avatarUrl!)
        : null;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.grey.shade100,
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          CircleAvatar(
            radius: 38,
            backgroundColor: const Color(0xFFE3F2FD),
            backgroundImage: image,
            child: image == null
                ? Text(
                    _initials(buddy.name),
                    style: const TextStyle(
                      color: Color(0xFF2196F3),
                      fontWeight: FontWeight.bold,
                      fontSize: 26,
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 12),
          Text(
            buddy.name,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: Colors.black,
            ),
          ),
          if (buddy.subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              buddy.subtitle!,
              style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _StatTile(label: 'Friends', value: '$friendsCount'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatTile(label: 'Pending', value: '$pendingCount'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: onRemove,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFE57373),
                side: const BorderSide(color: Color(0xFFE57373)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: const Text('Remove Buddy'),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;

  const _StatTile({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2196F3),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}

String _initials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((item) => item.isNotEmpty)
      .take(2)
      .toList();
  if (parts.isEmpty) return '?';
  return parts.map((item) => item[0].toUpperCase()).join();
}

Future<LottieComposition?> _decodeDotLottie(List<int> bytes) async {
  return LottieComposition.decodeZip(
    bytes,
    filePicker: (files) {
      dynamic animationJson;
      dynamic fallbackJson;
      dynamic manifestJson;

      for (final file in files) {
        final fileName = file.name.toString().toLowerCase();
        if (!fileName.endsWith('.json')) continue;

        final isManifest = fileName.endsWith('manifest.json');
        final isAnimationPath =
            fileName.contains('/animations/') ||
            fileName.startsWith('animations/') ||
            fileName.contains('/a/') ||
            fileName.startsWith('a/');

        if (isManifest) {
          manifestJson ??= file;
        } else if (isAnimationPath) {
          animationJson ??= file;
        } else {
          fallbackJson ??= file;
        }
      }

      return animationJson ?? fallbackJson ?? manifestJson;
    },
  );
}
