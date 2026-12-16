import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:health_tribe_app/core/services/story_content_validator.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/post_video_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_video_trim_page.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/story_text_editor_modal.dart';

class StoryEditorPage extends StatefulWidget {
  final List<File> mediaFiles;
  final bool isVideo;
  final String? initialOverlaysJson;
  final String? draftId;
  final String? initialCaption;
  final List<String>? initialHashtags;
  final String? initialAudience;
  final String? initialChallengeTitle;
  final String? initialChallengeId;
  final bool? initialMapToChallenges;
  final bool? initialMapToFeed;
  final bool? initialMapToFriends;
  final Map<String, dynamic>? initialMacroData;
  final bool initialShowGrid;

  const StoryEditorPage({
    super.key,
    required this.mediaFiles,
    this.isVideo = false,
    this.initialOverlaysJson,
    this.draftId,
    this.initialCaption,
    this.initialHashtags,
    this.initialAudience,
    this.initialChallengeTitle,
    this.initialChallengeId,
    this.initialMapToChallenges,
    this.initialMapToFeed,
    this.initialMapToFriends,
    this.initialMacroData,
    this.initialShowGrid = true,
  });

  @override
  State<StoryEditorPage> createState() => _StoryEditorPageState();
}

class _StoryEditorPageState extends State<StoryEditorPage> {
  final GlobalKey _canvasBoundaryKey = GlobalKey();
  bool _isRenderingMedia = false;

  late List<File> _currentMediaFiles;
  late PageController _pageController;
  int _currentMediaIndex = 0;

  bool _isMuted = false;
  bool _showGrid = true;

  VideoPlayerController? _videoController;
  bool _isVideoInitialized = false;
  int _videoGeneration = 0;

  final Map<int, List<StoryTextOverlayData>> _slideOverlays = {};
  int? _editingOverlayIndex;

  List<StoryTextOverlayData> get _currentTextOverlays =>
      _slideOverlays[_currentMediaIndex] ??= [];

  String _draftCaption = '';
  List<String> _draftHashtags = [];
  String _draftAudience = 'discover';

  Map<String, dynamic>? _macroData;
  Offset _macroCardPosition = const Offset(0, 160);
  double _macroCardScale = 1.0;
  double _macroCardRotation = 0.0;

  bool _isDraggingOverlay = false;
  bool _isOverTrashZone = false;
  double _baseScale = 1.0;
  double _baseRotation = 0.0;

  bool _checkIsVideo(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.3gp');
  }

  bool get _isCurrentMediaVideo {
    if (_currentMediaFiles.isEmpty) return false;
    return _checkIsVideo(_currentMediaFiles[_currentMediaIndex].path);
  }

  @override
  void initState() {
    super.initState();
    _showGrid = widget.initialShowGrid;
    _currentMediaFiles = List.from(widget.mediaFiles.take(5));
    _pageController = PageController();

    if (widget.initialCaption != null) {
      _draftCaption = widget.initialCaption!;
    }
    if (widget.initialHashtags != null) {
      _draftHashtags = List.from(widget.initialHashtags!);
    }
    if (widget.initialAudience != null) {
      _draftAudience = StoryContentValidator.sanitizeAudience(widget.initialAudience);
    }
    if (widget.initialOverlaysJson != null &&
        widget.initialOverlaysJson!.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(widget.initialOverlaysJson!);
        if (decoded is List) {
          final list = decoded
              .map((item) => StoryTextOverlayData.fromMap(
                  Map<String, dynamic>.from(item as Map)))
              .toList();
          _slideOverlays[0] = list;
        } else if (decoded is Map) {
          final slideMap = decoded['slides'] as Map?;
          if (slideMap != null) {
            slideMap.forEach((k, v) {
              final slideIdx = int.tryParse(k.toString()) ?? 0;
              if (v is List) {
                _slideOverlays[slideIdx] = v
                    .map((item) => StoryTextOverlayData.fromMap(
                        Map<String, dynamic>.from(item as Map)))
                    .toList();
              }
            });
          }
          if (decoded['macroData'] is Map) {
            _macroData = Map<String, dynamic>.from(decoded['macroData'] as Map);
            _macroCardPosition = Offset(
              (decoded['macroDx'] as num?)?.toDouble() ?? 0.0,
              (decoded['macroDy'] as num?)?.toDouble() ?? 160.0,
            );
            _macroCardScale = (decoded['macroScale'] as num?)?.toDouble() ?? 1.0;
            _macroCardRotation = (decoded['macroRotation'] as num?)?.toDouble() ?? 0.0;
          }
        }
      } catch (e) {
        debugPrint('Error restoring initial draft overlays: $e');
      }
    }

    if (widget.initialMacroData != null) {
      _macroData = Map<String, dynamic>.from(widget.initialMacroData!);
    }

    if (_currentMediaFiles.isNotEmpty &&
        _checkIsVideo(_currentMediaFiles.first.path)) {
      _initVideo(_currentMediaFiles.first);
    }
  }

  Future<void> _initVideo(File file) async {
    final generation = ++_videoGeneration;
    final oldController = _videoController;
    _videoController = null;
    _isVideoInitialized = false;
    final controller = kIsWeb
        ? VideoPlayerController.networkUrl(Uri.parse(file.path))
        : VideoPlayerController.file(file);
    try {
      await oldController?.dispose();
      await controller.initialize();
      await controller.setLooping(true);
      await controller.setVolume(_isMuted ? 0.0 : 1.0);
      if (!mounted || generation != _videoGeneration) {
        await controller.dispose();
        return;
      }
      setState(() {
        _videoController = controller;
        _isVideoInitialized = true;
      });
      await controller.play();
    } catch (error) {
      if (mounted && generation == _videoGeneration &&
          identical(_videoController, controller)) {
        setState(() {
          _videoController = null;
          _isVideoInitialized = false;
        });
      }
      await controller.dispose();
      debugPrint('Error initializing editor video: $error');
    }
  }

  @override
  void dispose() {
    _videoGeneration++;
    _videoController?.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onPageChanged(int index) {
    setState(() {
      _currentMediaIndex = index;
    });

    final currentFile = _currentMediaFiles[index];
    if (_checkIsVideo(currentFile.path)) {
      _initVideo(currentFile);
    } else {
      _videoGeneration++;
      _videoController?.dispose();
      _videoController = null;
      _isVideoInitialized = false;
    }
  }

  void _toggleMute() {
    setState(() {
      _isMuted = !_isMuted;
      _videoController?.setVolume(_isMuted ? 0.0 : 1.0);
    });
  }

  void _toggleGrid() {
    setState(() {
      _showGrid = !_showGrid;
    });
  }

  void _deleteCurrentMedia() {
    if (_currentMediaFiles.length <= 1) {
      Navigator.pop(context);
      return;
    }

    setState(() {
      _currentMediaFiles.removeAt(_currentMediaIndex);
      _slideOverlays.remove(_currentMediaIndex);
      for (var index = _currentMediaIndex; index < _currentMediaFiles.length; index++) {
        final overlays = _slideOverlays.remove(index + 1);
        if (overlays != null) _slideOverlays[index] = overlays;
      }
      if (_currentMediaIndex >= _currentMediaFiles.length) {
        _currentMediaIndex = _currentMediaFiles.length - 1;
      }
    });

    _pageController.jumpToPage(_currentMediaIndex);
    _onPageChanged(_currentMediaIndex);
  }

  Future<void> _addMoreMedia() async {
    if (_currentMediaFiles.length >= 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Maximum 5 media items allowed per post'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    try {
      final picker = ImagePicker();
      final List<XFile> picked = await picker.pickMultipleMedia();
      if (picked.isNotEmpty && mounted) {
        setState(() {
          for (final item in picked) {
            if (_currentMediaFiles.length < 5) {
              _currentMediaFiles.add(File(item.path));
            }
          }
        });
      }
    } catch (e) {
      debugPrint('Error adding media: $e');
    }
  }

  Future<void> _openTextEditor({
    StoryTextOverlayData? existingData,
    int? index,
  }) async {
    setState(() {
      _editingOverlayIndex = index;
    });

    final result = await Navigator.push<StoryTextOverlayData?>(
      context,
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (_, __, ___) => StoryTextEditorModal(
          initialData: existingData,
          isVideo: _isCurrentMediaVideo,
        ),
      ),
    );

    if (mounted) {
      setState(() {
        _editingOverlayIndex = null;
        if (result != null) {
          if (index != null && index < _currentTextOverlays.length) {
            _currentTextOverlays[index] = result;
          } else {
            _currentTextOverlays.add(result);
          }
        } else if (index != null &&
            existingData != null &&
            existingData.text.trim().isEmpty) {
          _currentTextOverlays.removeAt(index);
        }
      });
    }
  }

  void _showStickerSheet() {
    final fitnessBadges = [
      {'emoji': '🔥', 'label': '500 kcal burned', 'color': const Color(0xFFF29C38)},
      {'emoji': '💧', 'label': '2.5L Hydrated', 'color': const Color(0xFF3B82F6)},
      {'emoji': '🏃', 'label': '10,000 Steps', 'color': const Color(0xFF14AE5C)},
      {'emoji': '⚡', 'label': 'High Intensity', 'color': const Color(0xFFEAB308)},
      {'emoji': '🧘', 'label': 'Mindful & Calm', 'color': const Color(0xFFA056F3)},
      {'emoji': '🥗', 'label': 'Clean Nutrition', 'color': const Color(0xFF10B981)},
      {'emoji': '🏆', 'label': 'Personal Best', 'color': const Color(0xFFF59E0B)},
      {'emoji': '💪', 'label': 'Tribe Strong', 'color': const Color(0xFFEF4444)},
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Material(
          color: const Color(0xFF1C1C1E),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Health & Fitness Badges',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.pop(ctx),
                        child: const Icon(Icons.close_rounded, color: Colors.white54, size: 22),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 12,
                    children: fitnessBadges.map((badge) {
                      final emoji = badge['emoji'] as String;
                      final label = badge['label'] as String;
                      final accent = badge['color'] as Color;
                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            _currentTextOverlays.add(
                              StoryTextOverlayData(
                                text: label,
                                fontSize: 16,
                                backgroundStyle: 4,
                                badgeEmoji: emoji,
                                badgeAccentColor: accent,
                                position: const Offset(0, 50),
                              ),
                            );
                          });
                          Navigator.pop(ctx);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF28282C),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: accent.withOpacity(0.5),
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: accent.withOpacity(0.22),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: Text(emoji, style: const TextStyle(fontSize: 13)),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                label,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _trimVideo() async {
    final index = _currentMediaIndex;
    final source = _currentMediaFiles[index];
    final controller = _videoController;
    await controller?.pause();
    if (!mounted) return;
    final trimmed = await Navigator.of(context).push<File>(
      MaterialPageRoute(builder: (_) => StoryVideoTrimPage(source: source)),
    );
    if (!mounted) return;
    if (trimmed == null) {
      await controller?.play();
      return;
    }
    setState(() => _currentMediaFiles[index] = trimmed);
    await _initVideo(trimmed);
  }

  void _proceedToPost() async {
    if (_isRenderingMedia) return;

    final hasAnyOverlays = _slideOverlays.values.any((list) => list.isNotEmpty);
    final String? overlaysJson = (hasAnyOverlays || _macroData != null)
        ? jsonEncode({
            'slides': _slideOverlays.map(
              (k, v) => MapEntry(k.toString(), v.map((t) => t.toMap()).toList()),
            ),
            if (_macroData != null) ...{
              'macroData': _macroData,
              'macroDx': _macroCardPosition.dx,
              'macroDy': _macroCardPosition.dy,
              'macroScale': _macroCardScale,
              'macroRotation': _macroCardRotation,
            },
          })
        : null;

    final originalFiles = List<File>.of(_currentMediaFiles);
    final renderedMedia = <int, String>{};
    final originalIndex = _currentMediaIndex;
    setState(() => _isRenderingMedia = true);
    try {
      for (var index = 0; index < originalFiles.length; index++) {
        final file = originalFiles[index];
        if (_checkIsVideo(file.path)) continue;
        if (kIsWeb) {
          await precacheImage(NetworkImage(file.path), context);
        } else {
          await precacheImage(FileImage(file), context);
        }
        if (!mounted) return;
        if (_currentMediaIndex != index) _pageController.jumpToPage(index);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final rendered = await StoryMediaPipeline.compositeAndRasterizeImage(
          boundaryKey: _canvasBoundaryKey,
        );
        renderedMedia[index] = rendered.path;
        if (!mounted) return;
      }
    } catch (error) {
      debugPrint('Error rasterizing story image canvas: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not prepare the story photos. Try again.')),
        );
      }
      return;
    } finally {
      if (mounted) {
        if (_currentMediaIndex != originalIndex) _pageController.jumpToPage(originalIndex);
        setState(() => _isRenderingMedia = false);
      }
    }

    if (!mounted) return;

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostVideoPage(
          mediaFiles: originalFiles,
          renderedMediaByIndex: renderedMedia,
          renderedMediaPath: renderedMedia[0],
          overlaysJson: overlaysJson,
          draftId: widget.draftId,
          initialCaption: _draftCaption,
          initialHashtags: _draftHashtags,
          initialAudience: _draftAudience,
          initialChallengeTitle: widget.initialChallengeTitle,
          initialChallengeId: widget.initialChallengeId,
          initialMapToChallenges: widget.initialMapToChallenges,
          initialMapToFeed: widget.initialMapToFeed,
          initialMapToFriends: widget.initialMapToFriends,
        ),
      ),
    );

    if (result != null && result is Map) {
      setState(() {
        _draftCaption = result['caption'] as String? ?? _draftCaption;
        if (result['hashtags'] != null) {
          _draftHashtags = List<String>.from(result['hashtags'] as List);
        }
        _draftAudience = result['audience'] as String? ?? _draftAudience;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Isolated RepaintBoundary wrapping the media canvas and overlays
          RepaintBoundary(
            key: _canvasBoundaryKey,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Solid black background layer always rendered behind media and overlays
                Container(color: Colors.black),

                if (_currentMediaFiles.isNotEmpty)
                  PageView.builder(
                    controller: _pageController,
                    itemCount: _currentMediaFiles.length,
                    onPageChanged: _onPageChanged,
                    itemBuilder: (context, idx) {
                      final file = _currentMediaFiles[idx];
                      final isVideoItem = _checkIsVideo(file.path);

                      if (isVideoItem &&
                          _videoController != null &&
                          _isVideoInitialized &&
                          _currentMediaIndex == idx) {
                        return GestureDetector(
                          onTap: () {
                            if (_videoController!.value.isPlaying) {
                              _videoController!.pause();
                            } else {
                              _videoController!.play();
                            }
                          },
                          child: Container(
                            color: Colors.black,
                            child: Center(
                              child: InteractiveViewer(
                                minScale: 0.5,
                                maxScale: 5.0,
                                clipBehavior: Clip.none,
                                boundaryMargin: const EdgeInsets.all(100),
                                child: AspectRatio(
                                  aspectRatio: _videoController!.value.aspectRatio,
                                  child: VideoPlayer(_videoController!),
                                ),
                              ),
                            ),
                          ),
                        );
                      }

                      return Container(
                        color: Colors.black,
                        child: Center(
                          child: InteractiveViewer(
                            minScale: 0.5,
                            maxScale: 5.0,
                            clipBehavior: Clip.none,
                            boundaryMargin: const EdgeInsets.all(100),
                            child: kIsWeb
                                ? Image.network(
                                    file.path,
                                    fit: BoxFit.contain,
                                    width: double.infinity,
                                    height: double.infinity,
                                  )
                                : Image.file(
                                    file,
                                    fit: BoxFit.contain,
                                    width: double.infinity,
                                    height: double.infinity,
                                  ),
                          ),
                        ),
                      );
                    },
                  ),

                // Interactive Draggable Text Overlays (Rendered directly into canvas for current slide)
                for (int i = 0; i < _currentTextOverlays.length; i++)
                  if (_editingOverlayIndex != i)
                    _buildDraggableTextOverlay(_currentTextOverlays[i], i),

                // Interactive Draggable Macro Card (PRO, CARB, FAT, FIBR & Calories moveable together)
                if (_macroData != null)
                  _buildDraggableMacroCard(),
              ],
            ),
          ),

          // 2. Alignment 3x3 Grid Overlay (Non-rasterized UI overlay)
          if (_showGrid)
            IgnorePointer(
              child: CustomPaint(
                painter: _RuleOfThirdsGridPainter(),
                size: Size.infinite,
              ),
            ),

          // 3. Top-Right Carousel Index Pill
          if (_currentMediaFiles.length > 1)
            Positioned(
              top: MediaQuery.of(context).padding.top + 118,
              right: 18,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.65),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white24, width: 0.8),
                ),
                child: Text(
                  '${_currentMediaIndex + 1} / ${_currentMediaFiles.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),

          // 4. Loading overlay if rasterizing
          if (_isRenderingMedia)
            Container(
              color: Colors.black.withOpacity(0.7),
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      color: Color(0xFF14AE5C),
                      strokeWidth: 3,
                    ),
                    SizedBox(height: 16),
                    Text(
                      'Compositing 1080×1920 Story...',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // 5. Page Carousel Dot Indicators
          if (_currentMediaFiles.length > 1)
            Positioned(
              bottom: 100,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(_currentMediaFiles.length, (dotIdx) {
                  final isCurrent = _currentMediaIndex == dotIdx;
                  return Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 10,
                    ),
                    width: isCurrent ? 8.5 : 6.5,
                    height: isCurrent ? 8.5 : 6.5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isCurrent
                          ? Colors.white
                          : Colors.white.withOpacity(0.35),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.5),
                          blurRadius: 4,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                  );
                }),
              ),
            ),

          // 6. Top App Bar & Action Tools (Mockup 5)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.only(top: 8, bottom: 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black.withOpacity(0.7), Colors.transparent],
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Back Button
                      IconButton(
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                        onPressed: () => Navigator.pop(context),
                      ),

                      // Title: Edit Video / Edit Photo
                      Text(
                        _isCurrentMediaVideo ? 'Edit Video' : 'Edit Photo',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      // Next Button (Vibrant Green as in Mockup 5)
                      GestureDetector(
                        onTap: _proceedToPost,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 7,
                          ),
                          child: const Text(
                            'Next',
                            style: TextStyle(
                              color: Color(0xFF14AE5C),
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // 7. Floating Side Action Controls (Sound / Grid)
          Positioned(
            top: MediaQuery.of(context).padding.top + 62,
            right: 16,
            child: Column(
              children: [
                // Sound / Mute Toggle Button (for video)
                if (_isCurrentMediaVideo)
                  GestureDetector(
                    onTap: _toggleMute,
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.black.withOpacity(0.55),
                        border: Border.all(color: Colors.white24, width: 1),
                      ),
                      child: Icon(
                        _isMuted
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  ),

                if (_isCurrentMediaVideo) const SizedBox(height: 12),

                // Grid Alignment Toggle Button (Yellow active as in Mockup 5)
                GestureDetector(
                  onTap: _toggleGrid,
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _showGrid
                          ? const Color(0xFFFFEB3B)
                          : Colors.black.withOpacity(0.55),
                      border: Border.all(
                        color: _showGrid
                            ? const Color(0xFFFFEB3B)
                            : Colors.white24,
                        width: 1,
                      ),
                    ),
                    child: Icon(
                      Icons.grid_on_rounded,
                      color: _showGrid ? Colors.black : Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 8. Bottom Action Bar (or Trash Drop Zone while dragging)
          Positioned(
            bottom: 30,
            left: 0,
            right: 0,
            child: SafeArea(
              top: false,
              child: _isDraggingOverlay
                  ? Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: _isOverTrashZone ? 64 : 52,
                        height: _isOverTrashZone ? 64 : 52,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _isOverTrashZone
                              ? Colors.redAccent
                              : Colors.black.withOpacity(0.75),
                          border: Border.all(
                            color: _isOverTrashZone ? Colors.white : Colors.white38,
                            width: 1.5,
                          ),
                        ),
                        child: const Icon(
                          Icons.delete_outline_rounded,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_isCurrentMediaVideo) ...[
                          IconButton(
                            tooltip: 'Trim video',
                            onPressed: _trimVideo,
                            icon: SvgPicture.asset(
                              'assets/images/video_trim_icon.svg',
                              width: 36,
                              height: 36,
                            ),
                          ),
                          const SizedBox(width: 24),
                        ],
                        _buildBottomToolButton(
                          label: 'T',
                          onTap: () => _openTextEditor(),
                        ),
                        const SizedBox(width: 24),
                        _buildBottomToolButton(
                          icon: Icons.sentiment_satisfied_alt_rounded,
                          onTap: _showStickerSheet,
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

  Widget _buildBottomToolButton({
    String? label,
    IconData? icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withOpacity(0.6),
          border: Border.all(color: Colors.white24, width: 1),
        ),
        child: Center(
          child: label != null
              ? Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                )
              : Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }

  Widget _buildDraggableTextOverlay(StoryTextOverlayData data, int index) {
    final screenSize = MediaQuery.of(context).size;
    return Positioned(
      left: screenSize.width / 2 + data.position.dx,
      top: screenSize.height / 2 + data.position.dy,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: GestureDetector(
          onScaleStart: (_) {
            _baseScale = data.scale;
            _baseRotation = data.rotation;
            setState(() {
              _isDraggingOverlay = true;
              _isOverTrashZone = false;
            });
          },
          onScaleUpdate: (details) {
            final newPos = data.position + details.focalPointDelta;
            final absY = screenSize.height / 2 + newPos.dy;
            setState(() {
              _currentTextOverlays[index] = data.copyWith(
                position: newPos,
                scale: (_baseScale * details.scale).clamp(0.5, 3.0),
                rotation: _baseRotation + details.rotation,
              );
              _isOverTrashZone = absY > screenSize.height - 120;
            });
          },
          onScaleEnd: (_) {
            setState(() {
              if (_isOverTrashZone) {
                _currentTextOverlays.removeAt(index);
              }
              _isDraggingOverlay = false;
              _isOverTrashZone = false;
            });
          },
          onTap: () {
            _openTextEditor(existingData: data, index: index);
          },
          child: data.buildRenderWidget(),
        ),
      ),
    );
  }

  Widget _buildDraggableMacroCard() {
    final screenSize = MediaQuery.of(context).size;
    return Positioned(
      left: screenSize.width / 2 + _macroCardPosition.dx,
      top: screenSize.height / 2 + _macroCardPosition.dy,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: GestureDetector(
          onScaleStart: (_) {
            _baseScale = _macroCardScale;
            _baseRotation = _macroCardRotation;
            setState(() {
              _isDraggingOverlay = true;
              _isOverTrashZone = false;
            });
          },
          onScaleUpdate: (details) {
            final newPos = _macroCardPosition + details.focalPointDelta;
            final absY = screenSize.height / 2 + newPos.dy;
            setState(() {
              _macroCardPosition = newPos;
              _macroCardScale = (_baseScale * details.scale).clamp(0.65, 1.6);
              _macroCardRotation = _baseRotation + details.rotation;
              _isOverTrashZone = absY > screenSize.height - 120;
            });
          },
          onScaleEnd: (_) {
            setState(() {
              if (_isOverTrashZone) {
                _macroData = null;
              }
              _isDraggingOverlay = false;
              _isOverTrashZone = false;
            });
          },
          onTap: _showMacroEditorSheet,
          child: Transform.rotate(
            angle: _macroCardRotation,
            child: Transform.scale(
              scale: _macroCardScale,
              child: _buildVisualMacroSticker(),
            ),
          ),
        ),
      ),
    );
  }

  void _showMacroEditorSheet() {
    if (_macroData == null) return;
    final calCtrl = TextEditingController(text: '${_macroData!['calories'] ?? 0}');
    final proCtrl = TextEditingController(text: '${_macroData!['protein'] ?? 0}');
    final carbCtrl = TextEditingController(text: '${_macroData!['carbs'] ?? 0}');
    final fatCtrl = TextEditingController(text: '${_macroData!['fat'] ?? 0}');
    final fibrCtrl = TextEditingController(text: '${_macroData!['fiber'] ?? 0}');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Edit Meal Macros',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 14),
            _macroField('Calories (kcal)', calCtrl),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _macroField('PRO (g)', proCtrl)),
                const SizedBox(width: 8),
                Expanded(child: _macroField('CARB (g)', carbCtrl)),
                const SizedBox(width: 8),
                Expanded(child: _macroField('FAT (g)', fatCtrl)),
                const SizedBox(width: 8),
                Expanded(child: _macroField('FIBR (g)', fibrCtrl)),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                onPressed: () {
                  setState(() {
                    _macroData = {
                      'calories': int.tryParse(calCtrl.text.trim()) ?? 0,
                      'protein': int.tryParse(proCtrl.text.trim()) ?? 0,
                      'carbs': int.tryParse(carbCtrl.text.trim()) ?? 0,
                      'fat': int.tryParse(fatCtrl.text.trim()) ?? 0,
                      'fiber': int.tryParse(fibrCtrl.text.trim()) ?? 0,
                    };
                  });
                  Navigator.pop(ctx);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                  ),
                ),
                child: const Text(
                  'Update Sticker',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _macroField(String label, TextEditingController controller) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      style: const TextStyle(color: Colors.white, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white60, fontSize: 11.5),
        filled: true,
        fillColor: const Color(0xFF28282C),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _buildVisualMacroSticker() {
    final calories = _macroData?['calories'] as int? ?? 0;
    final protein = _macroData?['protein'] as int? ?? 0;
    final carbs = _macroData?['carbs'] as int? ?? 0;
    final fat = _macroData?['fat'] as int? ?? 0;
    final fiber = _macroData?['fiber'] as int? ?? 0;
    final total = (protein + carbs + fat + fiber).toDouble();

    return Container(
      width: MediaQuery.of(context).size.width - 32,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Floating Calories Pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.15),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SvgPicture.asset(
                  'assets/images/flame.svg',
                  width: 18,
                  height: 18,
                  fit: BoxFit.contain,
                ),
                const SizedBox(width: 6),
                Text(
                  '$calories kcal',
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF1E293B),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Floating Frosted Macro Cards Row
          Row(
            children: [
              Expanded(child: _buildStoryFrostedMacroCard('PRO', protein, total, const Color(0xFFF29C38))),
              const SizedBox(width: 8),
              Expanded(child: _buildStoryFrostedMacroCard('CARB', carbs, total, const Color(0xFF14AE5C))),
              const SizedBox(width: 8),
              Expanded(child: _buildStoryFrostedMacroCard('FAT', fat, total, const Color(0xFFA056F3))),
              const SizedBox(width: 8),
              Expanded(child: _buildStoryFrostedMacroCard('FIBR', fiber, total, const Color(0xFF3B82F6))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStoryFrostedMacroCard(String label, int value, double total, Color color) {
    final percent = total > 0 ? (value / total).clamp(0.05, 1.0) : 0.05;
    return Container(
      height: 96,
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.92),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.12),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 4),
              Text(
                label,
                style: GoogleFonts.dmSans(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$value',
                style: GoogleFonts.dmSans(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF1E293B),
                ),
              ),
              const SizedBox(width: 1),
              Text(
                'g',
                style: GoogleFonts.dmSans(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade600,
                ),
              ),
            ],
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              minHeight: 4,
              value: percent,
              backgroundColor: const Color(0xFFF1F5F9),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

class _RuleOfThirdsGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFFEB3B).withOpacity(0.75)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    final double x1 = size.width / 3;
    final double x2 = size.width * 2 / 3;
    final double y1 = size.height / 3;
    final double y2 = size.height * 2 / 3;

    canvas.drawLine(Offset(x1, 0), Offset(x1, size.height), paint);
    canvas.drawLine(Offset(x2, 0), Offset(x2, size.height), paint);
    canvas.drawLine(Offset(0, y1), Offset(size.width, y1), paint);
    canvas.drawLine(Offset(0, y2), Offset(size.width, y2), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
