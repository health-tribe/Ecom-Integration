import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_draft_model.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/post_video_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';

class StoryDraftsPage extends ConsumerStatefulWidget {
  const StoryDraftsPage({super.key});

  @override
  ConsumerState<StoryDraftsPage> createState() => _StoryDraftsPageState();
}

class _StoryDraftsPageState extends ConsumerState<StoryDraftsPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(storyProvider.notifier).loadDrafts();
    });
  }

  Future<void> _openDraft(StoryDraft draft) async {
    // Check if media files still exist on disk
    final List<File> availableFiles = [];
    final pathsToCheck = draft.originalMediaPaths.isNotEmpty
        ? draft.originalMediaPaths
        : (draft.renderedMediaPath != null
              ? [draft.renderedMediaPath!]
              : <String>[]);

    for (final path in pathsToCheck) {
      final file = File(path);
      if (file.existsSync()) {
        availableFiles.add(file);
      }
    }

    if (availableFiles.isNotEmpty && availableFiles.length != pathsToCheck.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Some draft slides are missing from this device.')),
      );
      return;
    }

    if (availableFiles.isEmpty && pathsToCheck.length <= 1 &&
        draft.renderedMediaPath != null) {
      final renderedFile = File(draft.renderedMediaPath!);
      if (renderedFile.existsSync()) {
        availableFiles.add(renderedFile);
      }
    }

    if (availableFiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Original media file could not be found on this device.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final overlaysJson = await _restoreEditableOverlays(draft, availableFiles);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostVideoPage(
          mediaFiles: availableFiles,
          renderedMediaPath: draft.renderedMediaPath,
          renderedMediaByIndex: draft.renderedMediaByIndex,
          overlaysJson: overlaysJson,
          draftId: draft.id,
          initialCaption: draft.caption,
          initialHashtags: draft.hashtags,
          initialAudience: draft.audience,
          location: draft.location,
          initialChallengeTitle: draft.challengeTitle,
          initialChallengeId: draft.challengeId,
          initialMapToChallenges: draft.mapToChallenges,
          initialMapToFeed: draft.mapToFeed,
          initialMapToFriends: draft.mapToFriends,
        ),
      ),
    );
  }

  Future<String?> _restoreEditableOverlays(
    StoryDraft draft,
    List<File> availableFiles,
  ) async {
    final overlays = draft.overlaysJson;
    final renderedPath = draft.renderedMediaPath;
    if (overlays == null || renderedPath == null) return overlays;

    try {
      final rendered = File(renderedPath);
      if (!await rendered.exists()) return overlays;
      final renderedBytes = await rendered.readAsBytes();
      final bakedSlides = <String>{};
      for (final file in availableFiles) {
        if (file.path != renderedPath &&
            (await file.length() != renderedBytes.length ||
                !listEquals(await file.readAsBytes(), renderedBytes))) {
          continue;
        }
        final index = draft.originalMediaPaths.indexOf(file.path);
        if (index < 0) return null;
        bakedSlides.add(index.toString());
      }
      if (bakedSlides.isEmpty) return overlays;

      // Older drafts may have kept an exact copy of the export as source media.
      // The exported pixels already include these overlays.
      final decoded = jsonDecode(overlays);
      if (decoded is List) return bakedSlides.contains('0') ? null : overlays;
      if (decoded is Map<String, dynamic>) {
        final slides = decoded['slides'];
        if (slides is Map<String, dynamic>) {
          bakedSlides.forEach(slides.remove);
        }
        decoded.remove('macroData');
        return jsonEncode(decoded);
      }
    } on Exception catch (error) {
      debugPrint('Could not inspect rendered draft media: $error');
    }
    return overlays;
  }

  void _confirmDeleteDraft(StoryDraft draft) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Delete Draft?'),
        content: const Text('This drafted post will be permanently deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () {
              ref.read(storyProvider.notifier).deleteDraft(draft.id);
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Draft deleted'),
                  duration: Duration(seconds: 2),
                ),
              );
            },
            child: const Text(
              'Delete',
              style: TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmClearAllDrafts() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Clear All Drafts?'),
        content: const Text(
          'Are you sure you want to delete all saved drafts?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () async {
              final drafts = ref.read(storyProvider).drafts;
              for (final d in drafts) {
                await ref.read(storyProvider.notifier).deleteDraft(d.id);
              }
              if (mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('All drafts cleared'),
                    duration: Duration(seconds: 2),
                  ),
                );
              }
            },
            child: const Text(
              'Clear All',
              style: TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatTimeAgo(DateTime dateTime) {
    final diff = DateTime.now().difference(dateTime);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${dateTime.day}/${dateTime.month}/${dateTime.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final storyData = ref.watch(storyProvider);
    final drafts = storyData.drafts;

    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF121212)
          : const Color(0xFFF9F9F9),
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF181818) : Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 20,
            color: isDark ? Colors.white : const Color(0xFF242424),
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Drafts (${drafts.length})',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : const Color(0xFF242424),
          ),
        ),
        actions: [
          if (drafts.isNotEmpty)
            TextButton(
              onPressed: _confirmClearAllDrafts,
              child: const Text(
                'Clear All',
                style: TextStyle(
                  color: Colors.redAccent,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
        ],
      ),
      body: drafts.isEmpty
          ? _buildEmptyState(isDark)
          : GridView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: drafts.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.72,
              ),
              itemBuilder: (context, index) {
                final draft = drafts[index];
                return _buildDraftCard(draft, isDark);
              },
            ),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF242424) : Colors.grey.shade200,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.drafts_outlined,
                size: 42,
                color: isDark ? Colors.white54 : Colors.grey.shade600,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'No Saved Drafts',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : const Color(0xFF242424),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'When you save stories without publishing, they will appear here so you can finish them later.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: isDark ? Colors.white60 : Colors.grey.shade600,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const CreateStoryPage()),
                );
              },
              icon: const Icon(Icons.add_a_photo_rounded, size: 18),
              label: const Text('Create Story'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftCard(StoryDraft draft, bool isDark) {
    final previewPath =
        draft.renderedMediaPath ??
        (draft.originalMediaPaths.isNotEmpty
            ? draft.originalMediaPaths.first
            : null);

    final bool isVideo =
        previewPath != null && StoryPost.isVideoUrl(previewPath);
    final bool fileExists =
        previewPath != null && File(previewPath).existsSync();

    return GestureDetector(
      onTap: () => _openDraft(draft),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? Colors.white10 : Colors.grey.shade200,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.3 : 0.05),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Thumbnail Section
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (fileExists &&
                      !StoryMediaPipeline.isVideoFile(previewPath ?? ''))
                    Image.file(
                      File(previewPath),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _buildMediaFallback(isDark),
                    )
                  else
                    _buildMediaFallback(
                      isDark,
                      isVideo: StoryMediaPipeline.isVideoFile(
                        previewPath ?? '',
                      ),
                    ),

                  // Gradient scrim
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withOpacity(0.4),
                            Colors.transparent,
                            Colors.black.withOpacity(0.6),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Top Status / Actions Bar
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 8,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildStatusBadge(draft.status),
                        GestureDetector(
                          onTap: () => _confirmDeleteDraft(draft),
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.6),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Video indicator
                  if (isVideo)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.65),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          size: 24,
                          color: Colors.white,
                        ),
                      ),
                    ),

                  // Multi-media count
                  if (draft.originalMediaPaths.length > 1)
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.collections_rounded,
                              size: 11,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '${draft.originalMediaPaths.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Draft Details (Caption & Time)
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    draft.caption.isNotEmpty ? draft.caption : 'No caption',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: draft.caption.isNotEmpty
                          ? (isDark ? Colors.white : const Color(0xFF242424))
                          : (isDark ? Colors.white38 : Colors.grey.shade500),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatTimeAgo(draft.updatedAt),
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.white54 : Colors.grey.shade600,
                        ),
                      ),
                      Row(
                        children: [
                          Icon(
                            Icons.arrow_forward_ios_rounded,
                            size: 11,
                            color: isDark
                                ? AppColors.primaryLight
                                : AppColors.primary,
                          ),
                        ],
                      ),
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

  Widget _buildStatusBadge(String status) {
    Color bg;
    String label;
    IconData icon;

    switch (status) {
      case 'failed_upload':
        bg = Colors.redAccent.withOpacity(0.85);
        label = 'Failed';
        icon = Icons.error_outline_rounded;
        break;
      case 'uploading':
        bg = Colors.orangeAccent.withOpacity(0.85);
        label = 'Uploading';
        icon = Icons.cloud_upload_outlined;
        break;
      case 'published':
        bg = const Color(0xFF14AE5C).withOpacity(0.85);
        label = 'Published';
        icon = Icons.check_circle_outline_rounded;
        break;
      default:
        bg = Colors.black.withOpacity(0.65);
        label = 'Draft';
        icon = Icons.edit_note_rounded;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: Colors.white),
          const SizedBox(width: 3),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMediaFallback(bool isDark, {bool isVideo = false}) {
    return Container(
      color: isDark ? const Color(0xFF2C2C2C) : Colors.grey.shade300,
      child: Center(
        child: Icon(
          isVideo ? Icons.videocam_rounded : Icons.image_outlined,
          size: 36,
          color: Colors.grey,
        ),
      ),
    );
  }
}
