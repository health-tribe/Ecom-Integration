import 'dart:async';
import 'mind_mirror_lottie_thumbnail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/features/mind_mirror/mind_mirror_player_page.dart';
import 'package:health_tribe_app/features/mind_mirror/mind_mirror_preview_page.dart';
import 'package:health_tribe_app/core/services/mm_session_service.dart';

class MindMirrorPage extends StatefulWidget {
  const MindMirrorPage({super.key});

  @override
  State<MindMirrorPage> createState() => _MindMirrorPageState();
}

class _MindMirrorPageState extends State<MindMirrorPage> {
  String _selectedCategory = 'All';
  String _searchQuery = '';
  late Future<List<SessionModel>> _sessionsFuture;
  late Future<List<String>> _categoriesFuture;
  bool _isNavigating = false;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _categoriesFuture = _loadCategories();
    _loadSessions();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  Future<List<String>> _loadCategories() async {
    final categories = await SessionService.getCategories();
    return ['All', ...categories];
  }

  void _loadSessions() {
    setState(() {
      _sessionsFuture = SessionService.getAllSessions(
        type: _selectedCategory != 'All'
            ? _selectedCategory.toUpperCase()
            : null,
        query: _searchQuery,
      );
    });
  }

  Future<void> _navigateToPlayer(SessionModel session) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => MindMirrorPlayerPage(
          sessionId: session.id,
          title: session.title,
          author: session.author,
          level: session.levelType,
          videoUrl: session.videoUrl,
          audioUrl: session.audioUrl,
          durationSeconds: session.durationSeconds,
          videoMute: session.videoMute,
          lottieOffsetX: session.lottieOffsetX,
          lottieOffsetY: session.lottieOffsetY,
        ),
      ),
    );
  }

  void _navigateToPreview(SessionModel session) async {
    if (_isNavigating) return;
    setState(() {
      _isNavigating = true;
    });

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => MindMirrorPreviewPage(
          sessionId: session.id,
          pageTitle: 'Mind Mirror',
          sessionTitle: session.title,
          descriptionTitle: session.description,
          imageUrl: session.imageUrl,
          videoUrl: session.videoUrl,
          onCardTap: () => _openSession(session),
          onPlay: () => _openSession(session),
        ),
      ),
    );

    await Future.delayed(const Duration(milliseconds: 500));
    if (mounted) {
      setState(() {
        _isNavigating = false;
      });
    }
  }

  Future<void> _openSession(SessionModel session) async {
    if (_isNavigating) return;
    setState(() {
      _isNavigating = true;
    });

    try {
      final detail = await SessionService.getSessionDetail(session.id);
      if (!mounted) return;
      final resolvedVideoUrl = detail.videoUrl.isNotEmpty
          ? detail.videoUrl
          : session.videoUrl;
      final resolvedAudioUrl = detail.audioUrl.isNotEmpty
          ? detail.audioUrl
          : session.audioUrl;

      if (resolvedVideoUrl.isEmpty && resolvedAudioUrl.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No media URL available for this session.'),
          ),
        );
        setState(() {
          _isNavigating = false;
        });
        return;
      }

      await _navigateToPlayer(
        SessionModel(
          id: detail.id.isNotEmpty ? detail.id : session.id,
          title: detail.title,
          description: detail.description,
          audioUrl: resolvedAudioUrl,
          videoUrl: resolvedVideoUrl,
          videoMute: detail.videoMute,
          imageUrl: detail.imageUrl,
          durationSeconds: detail.durationSeconds,
          author: detail.author,
          rating: detail.rating,
          ratingCount: detail.ratingCount,
          filterTag: detail.filterTag,
          levelType: detail.levelType,
          createdAt: detail.createdAt,
          lottieOffsetX: detail.lottieOffsetX,
          lottieOffsetY: detail.lottieOffsetY,
        ),
      );
    } catch (error) {
      if (session.videoUrl.isNotEmpty || session.audioUrl.isNotEmpty) {
        await _navigateToPlayer(session);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
    } finally {
      await Future.delayed(const Duration(milliseconds: 500));
      if (mounted) {
        setState(() {
          _isNavigating = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.neutral100,
      appBar: AppBar(
        backgroundColor: AppColors.neutral100,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 58,
        leading: Padding(
          padding: const EdgeInsets.only(left: 18),
          child: IconButton(
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: Color(0xFF212121),
              size: 18,
            ),
            onPressed: () => Navigator.maybePop(context),
          ),
        ),
        centerTitle: true,
        title: Text(
          'Mind Mirror',
          style: GoogleFonts.dmSans(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1F1F1F),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 8),
                  Container(
                    height: 48,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: TextField(
                      onChanged: (value) {
                        _searchQuery = value;
                        _debounceTimer?.cancel();
                        _debounceTimer = Timer(
                          const Duration(milliseconds: 300),
                          () {
                            if (mounted) {
                              _loadSessions();
                            }
                          },
                        );
                      },
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search, color: Colors.grey),
                        hintText: 'Search sessions',
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),

                  // const SizedBox(height: 16),
                  // FutureBuilder<List<String>>(
                  //   future: _categoriesFuture,
                  //   builder: (context, snapshot) {
                  //     if (snapshot.connectionState == ConnectionState.waiting) {
                  //       return const SizedBox(
                  //         height: 40,
                  //         child: Center(
                  //           child: CircularProgressIndicator(strokeWidth: 2),
                  //         ),
                  //       );
                  //     }

                  //     final categories = snapshot.data ?? const ['All'];
                  //     return SingleChildScrollView(
                  //       scrollDirection: Axis.horizontal,
                  //       child: Row(
                  //         children: categories
                  //             .map(
                  //               (category) => _chip(
                  //                 category,
                  //                 _selectedCategory == category,
                  //               ),
                  //             )
                  //             .toList(),
                  //       ),
                  //     );
                  //   },
                  // ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Expanded(
              child: FutureBuilder<List<SessionModel>>(
                future: _sessionsFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  } else if (snapshot.hasError) {
                    return Center(child: Text('Error: ${snapshot.error}'));
                  } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                    return const Center(child: Text('No sessions found'));
                  }

                  final sessions = snapshot.data!;
                  return RefreshIndicator(
                    onRefresh: () async {
                      _categoriesFuture = _loadCategories();
                      _loadSessions();
                      await _sessionsFuture;
                    },
                    child: ListView.builder(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                      itemCount: sessions.length,
                      itemBuilder: (context, index) {
                        final session = sessions[index];
                        final minutes = (session.durationSeconds / 60).round();
                        final durationString = minutes <= 1
                            ? '$minutes minute'
                            : '$minutes minutes';
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 20),
                          child: _buildMeditationCard(
                            title: session.title,
                            instructor: session.author,
                            duration: durationString,
                            type: session.filterTag,
                            level: session.levelType,
                            levelColor: _getLevelColor(session.levelType),
                            rating: session.rating,
                            showStartNow: true,
                            imageUrl: session.imageUrl,
                            videoUrl: session.videoUrl,
                            hasAudio: session.audioUrl.trim().isNotEmpty,
                            hasVideo: session.videoUrl.trim().isNotEmpty,
                            onTap: () => _navigateToPreview(session),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _getLevelColor(String level) {
    switch (level.trim().toLowerCase()) {
      case 'classical':
        return const Color(0xFF1CE57A);
      case 'sleep':
        return const Color(0xFFAF52DE);
      case 'calm':
        return const Color(0xFF0063FF);
      default:
        return const Color(0xFF42A5F5);
    }
  }

  String _getLevelIconPath(String level) {
    switch (level.trim().toLowerCase()) {
      case 'classical':
        return 'assets/images/classical.svg';
      case 'sleep':
        return 'assets/images/sleep.svg';
      case 'calm':
        return 'assets/images/music.svg';
      default:
        return 'assets/images/music.svg';
    }
  }

  Widget _chip(String label, bool selected) {
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: GestureDetector(
        onTap: () {
          setState(() => _selectedCategory = label);
          _loadSessions();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF34A853) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? const Color(0xFF34A853) : Colors.grey.shade300,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.black87,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMeditationCard({
    required String title,
    required String instructor,
    required String duration,
    required String type,
    required String level,
    required Color levelColor,
    required double? rating,
    required bool showStartNow,
    required String imageUrl,
    required String videoUrl,
    required bool hasAudio,
    required bool hasVideo,
    VoidCallback? onTap,
  }) {
    final mediaLabel = hasAudio && hasVideo
        ? 'Guided'
        : hasVideo
        ? 'Video'
        : hasAudio
        ? 'Audio'
        : type;
    final mediaIcon = hasVideo && !hasAudio
        ? Icons.videocam_rounded
        : Icons.headphones;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFF9F9F9),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              child: SizedBox(
                height: 160,
                width: double.infinity,
                child: _buildImage(imageUrl, videoUrl),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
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
                            const SizedBox(height: 2),
                            Text(
                              instructor,
                              style: TextStyle(
                                fontSize: 14,
                                color: Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: levelColor,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SvgPicture.asset(
                              _getLevelIconPath(level),
                              width: 16,
                              height: 16,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              level,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.access_time,
                        size: 16,
                        color: Colors.grey.shade500,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        duration,
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Icon(mediaIcon, size: 16, color: Colors.grey.shade500),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          mediaLabel,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ),
                      if (rating != null && rating > 0) ...[
                        const Icon(
                          Icons.star,
                          size: 16,
                          color: Color(0xFFFFC107),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          rating.toStringAsFixed(1),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImage(String imageUrl, String videoUrl) {
    if (imageUrl.trim().isEmpty && isMindMirrorLottiePreviewUrl(videoUrl)) {
      return MindMirrorLottieThumbnail(source: videoUrl);
    }
    if (imageUrl.isEmpty) {
      return Container(
        color: const Color(0xFFE8F5E9),
        child: const Center(
          child: Icon(
            Icons.self_improvement,
            size: 48,
            color: Color(0xFF34A853),
          ),
        ),
      );
    }

    if (imageUrl.startsWith('assets/')) {
      return imageUrl.endsWith('.svg')
          ? SvgPicture.asset(imageUrl, fit: BoxFit.cover)
          : Image.asset(imageUrl, fit: BoxFit.cover);
    }

    return imageUrl.endsWith('.svg')
        ? SvgPicture.network(
            imageUrl,
            fit: BoxFit.cover,
            placeholderBuilder: (_) => Container(
              color: const Color(0xFFE8F5E9),
              child: const Center(child: CircularProgressIndicator()),
            ),
          )
        : Image.network(
            imageUrl,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(
              color: const Color(0xFFE8F5E9),
              child: const Center(
                child: Icon(
                  Icons.self_improvement,
                  size: 48,
                  color: Color(0xFF34A853),
                ),
              ),
            ),
          );
  }
}
