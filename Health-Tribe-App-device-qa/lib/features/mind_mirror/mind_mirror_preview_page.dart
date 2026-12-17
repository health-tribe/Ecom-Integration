import 'dart:math' as math;
import 'mind_mirror_lottie_thumbnail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/services/mm_session_service.dart';

class MindMirrorPreviewPage extends StatefulWidget {
  final String sessionId;
  final String pageTitle;
  final String sessionTitle;
  final String descriptionTitle;
  final String imageUrl;
  final String videoUrl;
  final VoidCallback? onCardTap;
  final VoidCallback? onPlay;

  const MindMirrorPreviewPage({
    super.key,
    required this.sessionId,
    this.pageTitle = 'Mind Mirror',
    this.sessionTitle = 'Snow Calming Mediatation',
    this.descriptionTitle = '',
    this.imageUrl = '',
    this.videoUrl = '',
    this.onCardTap,
    this.onPlay,
  });

  @override
  State<MindMirrorPreviewPage> createState() => _MindMirrorPreviewPageState();
}

class _MindMirrorPreviewPageState extends State<MindMirrorPreviewPage> {
  static const String _descriptionFallback = '';

  late String _sessionTitle;
  late String _description;
  late String _imageUrl;
  late String _videoUrl;
  bool _isLoadingDetail = false;
  bool _isLoadingMediaList = false;
  List<SessionModel> _mediaSessions = const [];

  @override
  void initState() {
    super.initState();
    _sessionTitle = widget.sessionTitle;
    _description = widget.descriptionTitle;
    _imageUrl = widget.imageUrl;
    _videoUrl = widget.videoUrl;
    _fetchSessionDetail();
  }

  Future<void> _fetchSessionDetail() async {
    final sessionId = widget.sessionId.trim();
    if (sessionId.isEmpty) return;

    setState(() => _isLoadingDetail = true);
    try {
      final detail = await SessionService.getSessionDetail(sessionId);
      if (!mounted) return;

      setState(() {
        if (detail.title.trim().isNotEmpty) {
          _sessionTitle = detail.title;
        }
        if (detail.description.trim().isNotEmpty) {
          _description = detail.description;
        }
        if (_imageUrl.trim().isEmpty && detail.imageUrl.trim().isNotEmpty) {
          _imageUrl = detail.imageUrl;
        }
        if (detail.videoUrl.trim().isNotEmpty) {
          _videoUrl = detail.videoUrl;
        }
      });
    } catch (_) {
      // Keep initial list payload data if detail fetch fails.
    } finally {
      if (mounted) {
        setState(() => _isLoadingDetail = false);
      }
    }
  }

  String get _resolvedDescription {
    final value = _description.trim();
    if (value.isNotEmpty) {
      return value;
    }
    return _descriptionFallback;
  }

  bool _hasPlayableMedia(SessionModel session) {
    return session.audioUrl.trim().isNotEmpty ||
        session.videoUrl.trim().isNotEmpty;
  }

  Future<void> _fetchMediaList() async {
    setState(() => _isLoadingMediaList = true);
    try {
      final sessions = await SessionService.getAllSessions();
      if (!mounted) return;
      setState(() {
        final playableSessions = sessions.where(_hasPlayableMedia).toList();
        final currentId = widget.sessionId.trim();
        final otherSessions = playableSessions
            .where((session) => session.id.trim() != currentId)
            .toList();
        _mediaSessions = otherSessions.isNotEmpty
            ? otherSessions
            : playableSessions;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _mediaSessions = const []);
    } finally {
      if (mounted) {
        setState(() => _isLoadingMediaList = false);
      }
    }
  }

  Widget _buildBottomSection(double panelMinHeight) {
    if (_isLoadingMediaList) {
      return SizedBox(
        height: panelMinHeight,
        child: const Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: Color(0xFF17B85A),
          ),
        ),
      );
    }

    if (_mediaSessions.isEmpty) {
      return const _EmptyState();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      child: Column(
        children: _mediaSessions
            .map(
              (session) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _MediaSessionCard(session: session),
              ),
            )
            .toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final normalizedMediaQuery = mediaQuery.copyWith(
      textScaler: const TextScaler.linear(1.0),
    );
    final screenWidth = mediaQuery.size.width;
    final screenHeight = mediaQuery.size.height;
    final horizontalPadding = screenWidth < 390 ? 16.0 : 24.0;
    final contentMaxWidth = math.min(
      390.0,
      screenWidth - (horizontalPadding * 2),
    );
    final systemBottomInset = math.max(
      mediaQuery.viewPadding.bottom,
      mediaQuery.padding.bottom,
    );
    final keyboardInset = mediaQuery.viewInsets.bottom;
    final bottomPadding = math.max(systemBottomInset + 16, keyboardInset + 16);
    final emptyStateHeight = math.max(280.0, screenHeight * 0.36);
    const pageTitleSize = 22.0;
    const sessionTitleSize = 16.0;
    const descriptionBodySize = 12.0;
    const playTextSize = 16.0;

    return MediaQuery(
      data: normalizedMediaQuery,
      child: Scaffold(
        backgroundColor: AppColors.neutral100,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          top: true,
          bottom: false,
          maintainBottomViewPadding: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  8,
                  horizontalPadding,
                  0,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: contentMaxWidth),
                    child: _Header(
                      title: widget.pageTitle,
                      titleFontSize: pageTitleSize,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.only(bottom: bottomPadding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          22,
                          horizontalPadding,
                          0,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: contentMaxWidth,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(30),
                                    onTap: widget.onCardTap ?? widget.onPlay,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(30),
                                      child: AspectRatio(
                                        aspectRatio: 1.57,
                                        child: _PreviewImage(
                                          imageUrl: _imageUrl,
                                          videoUrl: _videoUrl,
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  _sessionTitle,
                                  style: const TextStyle(
                                    color: Color(0xFF0D0D0D),
                                    fontSize: sessionTitleSize,
                                    fontWeight: FontWeight.w700,
                                    height: 1.1,
                                  ),
                                ),
                                // const SizedBox(height: 6),
                                // Text(
                                //   widget.descriptionTitle,
                                //   style: const TextStyle(
                                //     color: Color(0xFF7F7F7F),
                                //     fontSize: 12,
                                //     fontWeight: FontWeight.w400,
                                //     height: 1.2,
                                //   ),
                                // ),
                                const SizedBox(height: 18),
                                _isLoadingDetail && _description.trim().isEmpty
                                    ? const Padding(
                                        padding: EdgeInsets.symmetric(
                                          vertical: 8,
                                        ),
                                        child: SizedBox(
                                          width: 22,
                                          height: 22,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.2,
                                            color: Color(0xFF17B85A),
                                          ),
                                        ),
                                      )
                                    : Text(
                                        _resolvedDescription,
                                        style: const TextStyle(
                                          color: Color(0xFF2A2A2A),
                                          fontSize: descriptionBodySize,
                                          fontWeight: FontWeight.w400,
                                          height: 1.45,
                                        ),
                                      ),
                                const SizedBox(height: 34),
                                SizedBox(
                                  width: double.infinity,
                                  height: 56,
                                  child: ElevatedButton(
                                    onPressed: widget.onPlay,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF17B85A),
                                      disabledBackgroundColor: const Color(
                                        0xFF17B85A,
                                      ),
                                      shadowColor: Colors.transparent,
                                      shape: const StadiumBorder(),
                                    ),
                                    child: const Text(
                                      'Play',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: playTextSize,
                                        fontWeight: FontWeight.w600,
                                        height: 1,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // const SizedBox(height: 20),
                      // Container(
                      //   width: double.infinity,
                      //   constraints: BoxConstraints(
                      //     minHeight: emptyStateHeight,
                      //   ),
                      //   decoration: const BoxDecoration(
                      //     color: Color(0xFFEDEDED),
                      //     borderRadius: BorderRadius.vertical(
                      //       bottom: Radius.circular(34),
                      //     ),
                      //   ),
                      //   child: _buildBottomSection(emptyStateHeight),
                      // ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  final double titleFontSize;

  const _Header({required this.title, required this.titleFontSize});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: IconButton(
            onPressed: () => Navigator.maybePop(context),
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: Color(0xFF212121),
              size: 18,
            ),
            splashRadius: 22,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          ),
        ),
        Expanded(
          child: Center(
            child: Text(
              title,
              style: GoogleFonts.dmSans(
                color: const Color(0xFF1F1F1F),
                fontSize: 20,
                fontWeight: FontWeight.w700,
                height: 1.05,
              ),
            ),
          ),
        ),
        const SizedBox(width: 48),
      ],
    );
  }
}

class _PreviewImage extends StatelessWidget {
  final String imageUrl;
  final String videoUrl;
  final BoxFit fit;

  const _PreviewImage({
    required this.imageUrl,
    required this.videoUrl,
    this.fit = BoxFit.cover,
  });

  @override
  Widget build(BuildContext context) {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty) {
      if (isMindMirrorLottiePreviewUrl(videoUrl)) {
        return MindMirrorLottieThumbnail(source: videoUrl);
      }
      return _placeholder();
    }

    final lower = trimmed.toLowerCase();
    if (trimmed.startsWith('assets/')) {
      return lower.endsWith('.svg')
          ? SvgPicture.asset(trimmed, fit: fit)
          : Image.asset(
              trimmed,
              fit: fit,
              errorBuilder: (_, __, ___) => _placeholder(),
            );
    }

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return lower.endsWith('.svg')
          ? SvgPicture.network(
              trimmed,
              fit: fit,
              placeholderBuilder: (_) => _placeholder(),
            )
          : Image.network(
              trimmed,
              fit: fit,
              errorBuilder: (_, __, ___) => _placeholder(),
            );
    }

    return _placeholder();
  }

  Widget _placeholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF8B8EA2), Color(0xFF72788C), Color(0xFF666C82)],
        ),
      ),
      child: const Center(
        child: Icon(Icons.image_rounded, size: 52, color: Colors.white70),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SvgPicture.asset(
              'assets/images/meditation_1.svg',
              width: 100,
              height: 100,
              fit: BoxFit.contain,
            ),
            const SizedBox(height: 18),
            const Text(
              'Nothing to see here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFD1D1D1),
                fontSize: 25,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MediaSessionCard extends StatelessWidget {
  final SessionModel session;

  const _MediaSessionCard({required this.session});

  @override
  Widget build(BuildContext context) {
    final subtitle = session.author.trim().isNotEmpty
        ? session.author.trim()
        : 'For Brain Neurons';

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF9F9F9),
        borderRadius: BorderRadius.circular(24),
      ),
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 30,
              height: 30,
              child: _MediaSessionImage(
                imageUrl: session.imageUrl,
                videoUrl: session.videoUrl,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF101010),
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF888888),
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MediaSessionImage extends StatelessWidget {
  final String imageUrl;
  final String videoUrl;

  const _MediaSessionImage({required this.imageUrl, required this.videoUrl});

  @override
  Widget build(BuildContext context) {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty) {
      if (isMindMirrorLottiePreviewUrl(videoUrl)) {
        return MindMirrorLottieThumbnail(source: videoUrl);
      }
      return _placeholder();
    }

    final lower = trimmed.toLowerCase();
    if (trimmed.startsWith('assets/')) {
      return lower.endsWith('.svg')
          ? SvgPicture.asset(trimmed, fit: BoxFit.cover)
          : Image.asset(
              trimmed,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _placeholder(),
            );
    }

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return lower.endsWith('.svg')
          ? SvgPicture.network(
              trimmed,
              fit: BoxFit.cover,
              placeholderBuilder: (_) => _placeholder(),
            )
          : Image.network(
              trimmed,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _placeholder(),
            );
    }

    return _placeholder();
  }

  Widget _placeholder() {
    return Container(
      color: const Color(0xFFC6CCD8),
      child: const Center(
        child: Icon(
          Icons.music_note_rounded,
          size: 28,
          color: Color(0xFF6C7484),
        ),
      ),
    );
  }
}
