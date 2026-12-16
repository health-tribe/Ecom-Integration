import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/community/presentation/screens/createcommunity/community_slide_route.dart';
import 'package:health_tribe_app/features/community/presentation/screens/tribe/tribe_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/mybuddy/my_buddy_page.dart';
import 'package:health_tribe_app/shared/widgets/invite_friend_dialog.dart';

enum MyBoardState { dashboard, emptyState, creatingPost, publishedFeed }

class MyBoardPage extends ConsumerStatefulWidget {
  const MyBoardPage({super.key});

  @override
  ConsumerState<MyBoardPage> createState() => _MyBoardPageState();
}

class _MyBoardPageState extends ConsumerState<MyBoardPage> {
  MyBoardState _currentState = MyBoardState.dashboard;
  String _customCaption = '';
  bool _hasImageAttached = false;
  String? _attachedImagePath;
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _captionController = TextEditingController();

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  Future<void> _openPage(Widget destination) async {
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => destination),
    );
  }

  Future<void> _openProtectedCommunityPage() async {
    if (!mounted) return;
    await Navigator.push(
      context,
      buildCommunitySlideRoute(
        const TribePage(),
        direction: CommunitySlideDirection.fromRight,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);

    Widget content;
    switch (_currentState) {
      case MyBoardState.dashboard:
        content = _buildDashboardScreen(auth);
        break;
      case MyBoardState.emptyState:
        content = _buildEmptyStateScreen(auth);
        break;
      case MyBoardState.creatingPost:
        content = _buildCreatingPostScreen(auth);
        break;
      case MyBoardState.publishedFeed:
        content = _buildPublishedFeedScreen(auth);
        break;
    }

    return Scaffold(
      backgroundColor: _currentState == MyBoardState.dashboard
          ? Colors.white
          : const Color(0xFFF5F6F8),
      bottomNavigationBar: const Bottomnavigation(activeIndex: 2),
      body: BottomNavSwipeContainer(activeIndex: 2, child: content),
    );
  }

  // SCREEN 1: Dashboard Home
  Widget _buildDashboardScreen(AuthProvider auth) {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        _buildTopHeaderWithWaves(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 28),
              Center(
                child: Text(
                  "Start you Story",
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    fontSize: 18,
                    color: const Color(0xFF1A1A1A),
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              _buildTracker(),
              const SizedBox(height: 20),
              _buildFeatureCard(
                title: 'My Buddy',
                description: "Let's get you set up for your fitness journey",
                buttonLabel: '+ Add Buddy',
                assetPath: 'assets/images/New_Buddy.svg',
                onTap: () => _openPage(const MyBuddyPage()),
                imageWidth: 174,
                imageHeight: 134,
                imageRightPadding: 12,
              ),
              const SizedBox(height: 16),
              _buildFeatureCard(
                title: 'My Tribe',
                description: "Let's get you set up for your fitness journey",
                buttonLabel: 'Join Tribe',
                assetPath: 'assets/images/My_Tribe.svg',
                onTap: _openProtectedCommunityPage,
                imageWidth: 186,
                imageHeight: 140,
                imageRightPadding: 14,
              ),
              const SizedBox(height: 30),
            ],
          ),
        ),
      ],
    );
  }

  // SCREEN 2: MyBoard (Empty State)
  Widget _buildEmptyStateScreen(AuthProvider auth) {
    return Column(
      children: [
        _buildTopHeaderWithWavesOnly(),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              GestureDetector(
                onTap: () {
                  setState(() {
                    _currentState = MyBoardState.creatingPost;
                  });
                },
                child: SvgPicture.asset(
                  'assets/images/Post_Character.svg',
                  height: 180,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 20),
              GestureDetector(
                onTap: () {
                  setState(() {
                    _currentState = MyBoardState.creatingPost;
                  });
                },
                child: Text(
                  'Share your first post',
                  style: GoogleFonts.dmSans(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF8A8A8A),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    _currentState = MyBoardState.creatingPost;
                  });
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0066FF),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 48,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                  elevation: 0,
                ),
                child: Text(
                  'Share',
                  style: GoogleFonts.dmSans(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
        _buildBottomWavesWithChevron(),
      ],
    );
  }

  // SCREEN 4: Creating Post Sheet
  Widget _buildCreatingPostScreen(AuthProvider auth) {
    return Container(
      color: const Color(0xFFF5F6F8),
      child: SingleChildScrollView(child: _buildCreatingPostContent(auth)),
    );
  }

  Widget _buildCreatingPostContent(AuthProvider auth) {
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.only(
            top: 48,
            left: 20,
            right: 20,
            bottom: 16,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SizedBox(width: 24),
              Text(
                'Creating post',
                style: GoogleFonts.dmSans(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF1A1A1A),
                ),
              ),
              GestureDetector(
                onTap: () {
                  setState(() {
                    _currentState = MyBoardState.emptyState;
                  });
                },
                child: const Icon(Icons.close, color: Color(0xFF8A8A8A)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 30),
        GestureDetector(
          onTap: _attachPhoto,
          child: _hasImageAttached && _attachedImagePath != null
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Image.file(
                    File(_attachedImagePath!),
                    height: 180,
                    width: 180,
                    fit: BoxFit.cover,
                  ),
                )
              : SvgPicture.asset(
                  'assets/images/add_post.svg',
                  height: 180,
                  fit: BoxFit.contain,
                ),
        ),
        const SizedBox(height: 20),
        GestureDetector(
          onTap: _attachPhoto,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE6F7ED),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.add,
                    color: Color(0xFF00CC66),
                    size: 16,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _hasImageAttached ? 'Photo attached' : 'Add your photo',
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: _hasImageAttached
                        ? const Color(0xFF00CC66)
                        : const Color(0xFF8A8A8A),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 28),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Description',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF8A8A8A),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: TextField(
                  controller: _captionController,
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: "Let's get you set up for your fitness journey",
                    hintStyle: GoogleFonts.dmSans(
                      color: const Color(0xFF8A8A8A),
                    ),
                    border: InputBorder.none,
                  ),
                  style: GoogleFonts.dmSans(color: const Color(0xFF1A1A1A)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 32),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ElevatedButton(
            onPressed: () {
              setState(() {
                _customCaption = _captionController.text.trim();
                if (_customCaption.isEmpty) {
                  _customCaption =
                      "This is a tough journey to begin with at last completed dgbdfjgbdfjgbdfbfbdfb...";
                }
                _currentState = MyBoardState.publishedFeed;
              });
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0066FF),
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(25),
              ),
              elevation: 0,
            ),
            child: Text(
              'Post',
              style: GoogleFonts.dmSans(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
        const SizedBox(height: 30),
      ],
    );
  }

  // SCREEN 5: Published Feed State
  Widget _buildPublishedFeedScreen(AuthProvider auth) {
    return Column(
      children: [
        _buildTopHeaderWithWavesOnly(),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  height: 320,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.06),
                        blurRadius: 15,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: _attachedImagePath != null
                        ? Image.file(
                            File(_attachedImagePath!),
                            fit: BoxFit.cover,
                          )
                        : Image.network(
                            'https://images.unsplash.com/photo-1544947950-fa07a98d237f?q=80&w=800',
                            fit: BoxFit.cover,
                            loadingBuilder: (context, child, loadingProgress) {
                              if (loadingProgress == null) return child;
                              return Container(
                                color: Colors.grey[200],
                                child: const Center(
                                  child: CircularProgressIndicator(
                                    color: Color(0xFF0066FF),
                                  ),
                                ),
                              );
                            },
                            errorBuilder: (context, error, stackTrace) {
                              return Container(
                                color: const Color(0xFFEBF2FF),
                                child: Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(
                                        Icons.book_rounded,
                                        size: 60,
                                        color: Color(0xFF0066FF),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        'A tough journey to begin',
                                        style: GoogleFonts.dmSans(
                                          fontWeight: FontWeight.bold,
                                          color: const Color(0xFF0066FF),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(5, (index) {
                    return Container(
                      margin: EdgeInsets.only(right: index == 4 ? 0 : 12),
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: index == 0
                            ? const Color(0xFF0066FF)
                            : const Color(0xFFD2D6DC),
                      ),
                    );
                  }),
                ),
                const SizedBox(height: 16),
                RichText(
                  text: TextSpan(
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF1A1A1A),
                      fontSize: 14,
                      height: 1.4,
                    ),
                    children: [
                      TextSpan(
                        text: _customCaption.endsWith(' ')
                            ? _customCaption
                            : '$_customCaption ',
                      ),
                      TextSpan(
                        text: '...more',
                        style: GoogleFonts.dmSans(
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF1A1A1A),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Text(
                      '0',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1A1A1A),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.star_outline_rounded,
                      size: 20,
                      color: Color(0xFF1A1A1A),
                    ),
                    const SizedBox(width: 16),
                    const Text(
                      '0',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1A1A1A),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.favorite_outline_rounded,
                      size: 20,
                      color: Color(0xFF1A1A1A),
                    ),
                  ],
                ),
                const SizedBox(height: 30),
              ],
            ),
          ),
        ),
        _buildBottomWavesWithChevron(),
      ],
    );
  }

  // COMMON WIDGETS
  Widget _buildHeader({required bool isDarkBg}) {
    final Color textColor = isDarkBg ? Colors.white : const Color(0xFF1A1A1A);
    final Color subColor = isDarkBg
        ? Colors.white.withOpacity(0.8)
        : const Color(0xFF8A8A8A);
    final Color backBtnColor = isDarkBg
        ? Colors.white
        : const Color(0xFF1A1A1A);

    final auth = ref.watch(authProvider);
    final profile = auth.profile ?? const <String, dynamic>{};
    final avatarUrl = profile['avatar_url']?.toString();

    // Fetch the actual user display name from auth provider
    final rawName =
        auth.profile?['name']?.toString().trim() ??
        auth.profile?['full_name']?.toString().trim() ??
        auth.user?['user_metadata']?['name']?.toString().trim() ??
        auth.user?['user_metadata']?['full_name']?.toString().trim();
    final name = rawName != null && rawName.isNotEmpty ? rawName : 'Siya Aren';

    Widget avatarWidget;
    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      avatarWidget = ClipOval(
        child: SizedBox(
          width: 44,
          height: 44,
          child: AuthenticatedCachedImage(
            imageUrl: avatarUrl,
            fit: BoxFit.cover,
            errorWidget: (_, __, ___) => Container(
              color: isDarkBg
                  ? Colors.white.withOpacity(0.2)
                  : const Color(0xFFE2E8F0),
              child: Icon(
                Icons.person,
                color: isDarkBg ? Colors.white : const Color(0xFF8A8A8A),
                size: 24,
              ),
            ),
          ),
        ),
      );
    } else {
      // Default circular profile placeholder - NOT AI generated
      avatarWidget = Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: isDarkBg
              ? Colors.white.withOpacity(0.2)
              : const Color(0xFFE2E8F0),
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.person,
          color: isDarkBg ? Colors.white : const Color(0xFF8A8A8A),
          size: 24,
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.only(top: 52, left: 16, right: 16, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () {
              if (_currentState == MyBoardState.dashboard) {
                navigateToBottomNavTab(
                  context,
                  currentIndex: VisibleTabIndex.discover,
                  targetIndex: VisibleTabIndex.discover,
                );
              } else {
                setState(() {
                  _currentState = MyBoardState.dashboard;
                });
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
              child: Icon(
                Icons.arrow_back_ios_new,
                color: backBtnColor,
                size: 20,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              avatarWidget,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Good Evening,',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        color: subColor,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            style: GoogleFonts.dmSans(
                              fontSize: 18,
                              color: textColor,
                              fontWeight: FontWeight.bold,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Text('👋', style: TextStyle(fontSize: 16)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              MomentumGauge(score: 0.0, isDark: !isDarkBg),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTopHeaderWithWavesOnly() {
    return DoubleWaveWidget(
      height: 185,
      clipDownward: true,
      primaryColor: const Color(0xFF0066FF),
      child: _buildHeader(isDarkBg: true),
    );
  }

  Widget _buildTopHeaderWithWaves() {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _buildTopHeaderWithWavesOnly(),
        Positioned(
          bottom: -20,
          left: 0,
          right: 0,
          child: Center(
            child: GestureDetector(
              onTap: () {
                setState(() {
                  _currentState = MyBoardState.emptyState;
                });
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
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.keyboard_arrow_down,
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

  Widget _buildBottomWavesWithChevron() {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        DoubleWaveWidget(
          height: 100,
          clipDownward: false,
          primaryColor: const Color(0xFF0066FF),
        ),
        Positioned(
          top: -20,
          left: 0,
          right: 0,
          child: Center(
            child: GestureDetector(
              onTap: () {
                setState(() {
                  _currentState = MyBoardState.dashboard;
                });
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

  Future<void> _attachPhoto() async {
    final source = await _pickImageSource(
      title: 'Add a photo',
      cameraLabel: 'Capture photo',
      galleryLabel: 'Choose from gallery',
    );
    if (source == null) return;

    try {
      if (source == ImageSource.camera) {
        await AppPermissionService.requestCamera();
      } else if (source == ImageSource.gallery) {
        await AppPermissionService.requestGalleryImages();
      }
    } catch (e) {
      debugPrint('Permission request error: $e');
    }

    try {
      final picked = await _picker.pickImage(source: source, imageQuality: 92);
      if (picked == null) return;

      setState(() {
        _attachedImagePath = picked.path;
        _hasImageAttached = true;
      });
    } catch (e) {
      debugPrint('Image picking error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open camera/gallery: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<ImageSource?> _pickImageSource({
    required String title,
    required String cameraLabel,
    required String galleryLabel,
  }) {
    return showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.dmSans(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 16),
              _sourceActionTile(
                icon: Icons.photo_camera_outlined,
                label: cameraLabel,
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
              const SizedBox(height: 10),
              _sourceActionTile(
                icon: Icons.photo_library_outlined,
                label: galleryLabel,
                onTap: () => Navigator.pop(context, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourceActionTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, color: const Color(0xFF334155)),
              const SizedBox(width: 12),
              Text(
                label,
                style: GoogleFonts.dmSans(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Dashboard specific sub-widgets
  Widget _buildStepItem({
    required String label,
    required bool isCompleted,
    required bool isActive,
    String? assetPath,
    VoidCallback? onTap,
  }) {
    final Color primaryColor = const Color(0xFF0066FF);
    final Color inactiveColor = const Color(0xFF8A8A8A);

    Widget circleContent;
    if (isCompleted) {
      circleContent = Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
        child: SvgPicture.asset(
          assetPath ?? 'assets/images/check.svg',
          fit: BoxFit.contain,
          colorFilter: ColorFilter.mode(primaryColor, BlendMode.srcIn),
        ),
      );
    } else {
      circleContent = Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(
            color: isActive ? primaryColor : const Color(0xFFE2E8F0),
            width: isActive ? 2 : 1.5,
          ),
        ),
        padding: const EdgeInsets.all(7),
        child: assetPath != null
            ? SvgPicture.asset(
                assetPath,
                colorFilter: ColorFilter.mode(
                  isActive ? primaryColor : inactiveColor,
                  BlendMode.srcIn,
                ),
              )
            : null,
      );
    }

    final item = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        circleContent,
        const SizedBox(height: 8),
        Text(
          label,
          textAlign: TextAlign.center,
          style: GoogleFonts.dmSans(
            fontSize: 10,
            fontWeight: (isActive || isCompleted)
                ? FontWeight.bold
                : FontWeight.w500,
            color: (isActive || isCompleted)
                ? const Color(0xFF1A1A1A)
                : inactiveColor,
          ),
        ),
      ],
    );

    if (onTap != null) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: item,
      );
    }
    return item;
  }

  Widget _buildTracker() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segmentWidth = constraints.maxWidth / 5;
          final halfSegment = segmentWidth / 2;

          final steps = [
            (
              label: 'Check-in',
              isCompleted: true,
              isActive: false,
              assetPath: 'assets/images/check.svg',
              onTap: null as VoidCallback?,
            ),
            (
              label: 'Add Buddy',
              isCompleted: false,
              isActive: true,
              assetPath: 'assets/images/add_buddy1.svg',
              onTap: () => _openPage(const MyBuddyPage()),
            ),
            (
              label: 'Join Tribe',
              isCompleted: false,
              isActive: false,
              assetPath: 'assets/images/join_tribe1.svg',
              onTap: _openProtectedCommunityPage,
            ),
            (
              label: 'Invite a friend',
              isCompleted: false,
              isActive: false,
              assetPath: 'assets/images/invite_a_friend1.svg',
              onTap: () => InviteFriendDialog.show(context),
            ),
            (
              label: 'Gift',
              isCompleted: false,
              isActive: false,
              assetPath: 'assets/images/gift1.svg',
              onTap: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Gifts flow coming soon!')),
                );
              },
            ),
          ];

          return Stack(
            children: [
              Positioned(
                top: 18,
                left: halfSegment,
                right: halfSegment,
                child: Row(
                  children: List.generate(steps.length - 1, (index) {
                    final nextStep = steps[index + 1];
                    final isLineActive =
                        nextStep.isCompleted || nextStep.isActive;
                    return Expanded(
                      child: Container(
                        height: 2.0,
                        color: isLineActive
                            ? const Color(0xFF0066FF)
                            : const Color(0xFFE2E8F0),
                      ),
                    );
                  }),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: steps.map((step) {
                  return Expanded(
                    child: _buildStepItem(
                      label: step.label,
                      isCompleted: step.isCompleted,
                      isActive: step.isActive,
                      assetPath: step.assetPath,
                      onTap: step.onTap,
                    ),
                  );
                }).toList(),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFeatureCard({
    required String title,
    required String description,
    required String buttonLabel,
    required String assetPath,
    required VoidCallback onTap,
    double? imageWidth,
    double? imageHeight,
    double? imageRightPadding,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 176),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF4FC),
        borderRadius: BorderRadius.circular(24),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 18, top: 18, bottom: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.dmSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600, // SemiBold
                      color: const Color(0xFF1A1A1A),
                      height: 1.0,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    description,
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w500, // Medium
                      color: const Color(0xFF8A8A8A),
                      height: 1.6,
                      letterSpacing: 0.12,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: onTap,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0066FF),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      buttonLabel,
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: EdgeInsets.only(right: imageRightPadding ?? 14),
            child: SvgPicture.asset(
              assetPath,
              width: imageWidth,
              height: imageHeight,
              fit: BoxFit.contain,
            ),
          ),
        ],
      ),
    );
  }
}

// STACKED DOUBLE WAVES WIDGET (ANIMATED / RUNNING WAVES)
class DoubleWaveWidget extends StatefulWidget {
  final double height;
  final bool clipDownward;
  final Color primaryColor;
  final Widget? child;

  const DoubleWaveWidget({
    super.key,
    required this.height,
    required this.clipDownward,
    required this.primaryColor,
    this.child,
  });

  @override
  State<DoubleWaveWidget> createState() => _DoubleWaveWidgetState();
}

class _DoubleWaveWidgetState extends State<DoubleWaveWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final double phase = _controller.value * 2 * pi;
        return SizedBox(
          height: widget.height,
          width: double.infinity,
          child: Stack(
            children: [
              ClipPath(
                clipper: WaveClipper(
                  clipDownward: widget.clipDownward,
                  wavePhase: phase + pi * 0.8,
                  waveAmplitude: 14,
                  waveFrequency: 1.2,
                ),
                child: Container(color: widget.primaryColor.withOpacity(0.4)),
              ),
              ClipPath(
                clipper: WaveClipper(
                  clipDownward: widget.clipDownward,
                  wavePhase: -phase,
                  waveAmplitude: 12,
                  waveFrequency: 1.0,
                ),
                child: Container(
                  color: widget.primaryColor,
                  child: widget.child,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// CUSTOM WAVE CLIPPER
class WaveClipper extends CustomClipper<Path> {
  final bool clipDownward;
  final double wavePhase;
  final double waveAmplitude;
  final double waveFrequency;

  WaveClipper({
    required this.clipDownward,
    required this.wavePhase,
    required this.waveAmplitude,
    required this.waveFrequency,
  });

  @override
  Path getClip(Size size) {
    final path = Path();
    final double w = size.width;
    final double h = size.height;

    if (clipDownward) {
      path.lineTo(0, h - waveAmplitude);
      for (double x = 0; x <= w; x += 2) {
        final double y =
            (h - waveAmplitude) +
            waveAmplitude * sin((x / w * 2 * pi * waveFrequency) + wavePhase);
        path.lineTo(x, y);
      }
      path.lineTo(w, 0);
      path.close();
    } else {
      path.moveTo(0, h);
      path.lineTo(0, waveAmplitude);
      for (double x = 0; x <= w; x += 2) {
        final double y =
            waveAmplitude +
            waveAmplitude * sin((x / w * 2 * pi * waveFrequency) + wavePhase);
        path.lineTo(x, y);
      }
      path.lineTo(w, h);
      path.close();
    }
    return path;
  }

  @override
  bool shouldReclip(covariant WaveClipper oldClipper) {
    return oldClipper.clipDownward != clipDownward ||
        oldClipper.wavePhase != wavePhase ||
        oldClipper.waveAmplitude != waveAmplitude ||
        oldClipper.waveFrequency != waveFrequency;
  }
}

// CUSTOM MOMENTUM SCORE GAUGE
class MomentumGauge extends StatelessWidget {
  final double score;
  final bool isDark;

  const MomentumGauge({super.key, required this.score, this.isDark = false});

  @override
  Widget build(BuildContext context) {
    final Color labelColor = isDark
        ? const Color(0xFF8A8A8A)
        : Colors.white.withOpacity(0.9);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: const Size(60, 30),
          painter: _GaugePainter(score: score, isDark: isDark),
        ),
        const SizedBox(height: 10),
        Text(
          'Momentum Score',
          style: GoogleFonts.dmSans(
            fontSize: 9,
            fontWeight: FontWeight.w600,
            color: labelColor,
          ),
        ),
      ],
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double score;
  final bool isDark;

  _GaugePainter({required this.score, required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(0, 0, size.width, size.height * 2);

    final bgPaint = Paint()
      ..color = isDark ? const Color(0xFFE2E8F0) : Colors.white.withOpacity(0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, pi, pi, false, bgPaint);

    final progressPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFFFFCC00), Color(0xFF00CC66)],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, pi, pi * score, false, progressPaint);

    final textPainter = TextPainter(
      text: TextSpan(
        text: '${(score * 100).toInt()}%',
        style: GoogleFonts.dmSans(
          fontSize: 14,
          fontWeight: FontWeight.w800,
          color: isDark ? const Color(0xFF1A1A1A) : Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    textPainter.paint(
      canvas,
      Offset(
        size.width / 2 - textPainter.width / 2,
        size.height - textPainter.height / 2 + 4,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) {
    return oldDelegate.score != score || oldDelegate.isDark != isDark;
  }
}
