import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/story_content_validator.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/core/services/story_service.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_draft_model.dart';

enum StoryUploadStage {
  idle,
  preparing,
  optimizing,
  uploading,
  publishing,
  complete,
  failed,
}

class StoryPostingProgressScreen extends ConsumerStatefulWidget {
  final List<File> mediaFiles;
  final List<File>? originalMediaFiles;
  final String? renderedMediaPath;
  final Map<int, String> renderedMediaByIndex;
  final String? overlaysJson;
  final String? draftId;
  final String caption;
  final String audience;
  final List<String> hashtags;
  final String? location;
  final String? challengeTitle;
  final String? challengeId;
  final bool mapToChallenges;
  final bool mapToFeed;
  final bool mapToFriends;
  final Route<dynamic>? returnToRoute;

  const StoryPostingProgressScreen({
    super.key,
    required this.mediaFiles,
    this.originalMediaFiles,
    this.renderedMediaPath,
    this.renderedMediaByIndex = const {},
    this.overlaysJson,
    this.draftId,
    required this.caption,
    required this.audience,
    this.hashtags = const [],
    this.location,
    this.challengeTitle,
    this.challengeId,
    this.mapToChallenges = true,
    this.mapToFeed = true,
    this.mapToFriends = true,
    this.returnToRoute,
  });

  @override
  ConsumerState<StoryPostingProgressScreen> createState() =>
      _StoryPostingProgressScreenState();
}

class _StoryPostingProgressScreenState
    extends ConsumerState<StoryPostingProgressScreen> {
  StoryUploadStage _currentStage = StoryUploadStage.idle;
  double _stageProgress = 0.0;
  double _totalOverallProgress = 0.0;

  int _bytesUploaded = 0;
  int _totalBytes = 0;

  String? _errorMessage;
  late String _activeDraftId;
  String? _attemptIdempotencyKey;
  bool _isPublishing = false;
  bool _isCancelled = false;

  void _cancelPublishing() {
    _isCancelled = true;
  }

  @override
  void initState() {
    super.initState();
    _activeDraftId = widget.draftId ??
        'draft_${DateTime.now().millisecondsSinceEpoch}';
    _startPostingLifecycle();
  }

  void _updateStage(StoryUploadStage stage, {double stageProgress = 0.0}) {
    if (!mounted) return;
    setState(() {
      _currentStage = stage;
      _stageProgress = stageProgress.clamp(0.0, 1.0);

      // Map stages to overall honest percentage (0.0 to 1.0)
      switch (stage) {
        case StoryUploadStage.idle:
          _totalOverallProgress = 0.0;
          break;
        case StoryUploadStage.preparing:
          _totalOverallProgress = 0.05 + (_stageProgress * 0.10); // 5% -> 15%
          break;
        case StoryUploadStage.optimizing:
          _totalOverallProgress = 0.15 + (_stageProgress * 0.20); // 15% -> 35%
          break;
        case StoryUploadStage.uploading:
          _totalOverallProgress = 0.35 + (_stageProgress * 0.55); // 35% -> 90%
          break;
        case StoryUploadStage.publishing:
          _totalOverallProgress = 0.90 + (_stageProgress * 0.09); // 90% -> 99%
          break;
        case StoryUploadStage.complete:
          _totalOverallProgress = 1.0;
          break;
        case StoryUploadStage.failed:
          break;
      }
    });
  }

  Future<void> _startPostingLifecycle() async {
    // 1. Guard against concurrent publishing
    if (_isPublishing) return;
    _isPublishing = true;

    _updateStage(StoryUploadStage.preparing, stageProgress: 0.2);
    _errorMessage = null;
    _isCancelled = false;
    final List<File> tempFilesToClean = [];

    final sanitizedAudience = StoryContentValidator.sanitizeAudience(widget.audience);
    final normalizedTags = StoryContentValidator.normalizeHashtags(widget.hashtags);
    final finalCaption = StoryContentValidator.buildFinalCaption(
      caption: widget.caption,
      hashtags: normalizedTags,
    );
    final cleanLocation = (widget.location != null && widget.location!.trim().isNotEmpty)
        ? widget.location!.trim()
        : null;

    // Pre-flight content validation
    try {
      StoryContentValidator.validate(
        caption: finalCaption,
        audience: sanitizedAudience,
        hashtags: normalizedTags,
      );
    } on StoryValidationException catch (e) {
      _updateStage(StoryUploadStage.failed);
      setState(() {
        _errorMessage = e.message;
      });
      return;
    }

    // Media verification: source files must exist and be readable
    if (widget.mediaFiles.isEmpty) {
      _updateStage(StoryUploadStage.failed);
      setState(() {
        _errorMessage = 'No media files provided to publish.';
      });
      return;
    }

    for (final file in widget.mediaFiles) {
      if (!file.existsSync()) {
        final name = file.path.split(Platform.pathSeparator).last;
        _updateStage(StoryUploadStage.failed);
        setState(() {
          _errorMessage = 'Media file not found: "$name". Draft has been preserved.';
        });
        return;
      }
      try {
        final len = file.lengthSync();
        if (len == 0) {
          final name = file.path.split(Platform.pathSeparator).last;
          _updateStage(StoryUploadStage.failed);
          setState(() {
            _errorMessage = 'Media file is empty or corrupted: "$name". Draft has been preserved.';
          });
          return;
        }
      } catch (e) {
        final name = file.path.split(Platform.pathSeparator).last;
        _updateStage(StoryUploadStage.failed);
        setState(() {
          _errorMessage = 'Unable to read media file "$name": $e. Draft has been preserved.';
        });
        return;
      }
    }

    // Ensure media files are stored in app-managed durable storage so draft remains safe if interrupted
    final originalFiles = widget.originalMediaFiles ?? widget.mediaFiles;
    final durableFiles = <File>[];
    for (int i = 0; i < originalFiles.length; i++) {
      try {
        final persisted = await StoryMediaPipeline.persistMediaForDraft(
          draftId: _activeDraftId,
          file: originalFiles[i],
          isRendered: false,
          index: i,
        );
        durableFiles.add(persisted);
      } catch (e) {
        debugPrint('Warning persisting posting media file: $e');
        durableFiles.add(originalFiles[i]);
      }
    }

    String? durableRenderedPath = widget.renderedMediaPath;
    if (widget.renderedMediaPath != null && File(widget.renderedMediaPath!).existsSync()) {
      try {
        final persisted = await StoryMediaPipeline.persistMediaForDraft(
          draftId: _activeDraftId,
          file: File(widget.renderedMediaPath!),
          isRendered: true,
        );
        durableRenderedPath = persisted.path;
      } catch (e) {
        debugPrint('Warning persisting posting rendered media: $e');
      }
    }

    // Check if an existing draft is available to preserve its stable idempotencyKey,
    // createdAt, and already uploaded media URLs
    final existingDraft = ref
        .read(storyProvider)
        .drafts
        .where((d) => d.id == _activeDraftId)
        .firstOrNull;

    final reuseUpload = existingDraft != null &&
        ((_attemptIdempotencyKey != null &&
            existingDraft.idempotencyKey == _attemptIdempotencyKey) ||
          existingDraft.matchesMedia(
      originalFiles.map((file) => file.path).toList(),
      widget.renderedMediaByIndex,
      widget.renderedMediaPath,
    ));
    final stableIdempotencyKey = reuseUpload
        ? existingDraft.idempotencyKey ?? 'idemp_$_activeDraftId'
        : 'idemp_${_activeDraftId}_${DateTime.now().microsecondsSinceEpoch}';
    _attemptIdempotencyKey = stableIdempotencyKey;
    final preservedCreatedAt = existingDraft?.createdAt ?? DateTime.now();
    final List<String> currentUploadedUrls =
        reuseUpload ? existingDraft.uploadedMediaUrls.take(durableFiles.length).toList() : [];

    final isVid = durableFiles.isNotEmpty &&
        StoryMediaPipeline.isVideoFile(durableFiles.first.path);

    StoryDraft activeDraft = StoryDraft(
      id: _activeDraftId,
      originalMediaPaths: durableFiles.map((f) => f.path).toList(),
      renderedMediaPath: durableRenderedPath,
      overlaysJson: widget.overlaysJson,
      caption: finalCaption,
      hashtags: normalizedTags,
      audience: sanitizedAudience,
      location: cleanLocation,
      status: 'uploading',
      uploadProgress: 0.1,
      renderVersion: 1,
      uploadedMediaUrls: currentUploadedUrls,
      idempotencyKey: stableIdempotencyKey,
      mediaType: isVid ? 'video' : 'image',
      challengeTitle: widget.challengeTitle,
      challengeId: widget.challengeId,
      mapToChallenges: widget.mapToChallenges,
      mapToFeed: widget.mapToFeed,
      mapToFriends: widget.mapToFriends,
      createdAt: preservedCreatedAt,
      updatedAt: DateTime.now(),
    );

    // Save initial uploading draft state to Hive
    try {
      final durableRenders = <int, String>{};
      for (final entry in widget.renderedMediaByIndex.entries) {
        final file = await StoryMediaPipeline.persistMediaForDraft(
          draftId: _activeDraftId,
          file: File(entry.value),
          isRendered: true,
          index: entry.key,
        );
        durableRenders[entry.key] = file.path;
      }
      activeDraft = activeDraft.copyWith(
        renderedMediaPath: durableRenders[0],
        renderedMediaByIndex: durableRenders,
      );
      await ref.read(storyProvider.notifier).saveDraft(activeDraft);
      final totalFiles = durableFiles.length;

      // 2. Check if all media files were already uploaded in a previous attempt
      final bool allMediaAlreadyUploaded =
          currentUploadedUrls.length == totalFiles && totalFiles > 0;

      if (!allMediaAlreadyUploaded) {
        // Optimization & Upload Stage
        for (int i = currentUploadedUrls.length; i < totalFiles; i++) {
          final postingFile = widget.mediaFiles[i];
          final rawFile = postingFile.path == originalFiles[i].path
              ? durableFiles[i]
              : postingFile;
          File fileToUpload;

          if (StoryMediaPipeline.isVideoFile(rawFile.path)) {
            _updateStage(StoryUploadStage.optimizing, stageProgress: 0.1);
            fileToUpload = await StoryMediaPipeline.processVideo(
              videoFile: rawFile,
              onProgress: (p) => _updateStage(
                StoryUploadStage.optimizing,
                stageProgress: (i + p) / totalFiles,
              ),
            );
            tempFilesToClean.add(fileToUpload);
          } else {
            final renderPath = activeDraft.renderedMediaByIndex[i] ??
                (totalFiles == 1 ? activeDraft.renderedMediaPath : null);
            fileToUpload = renderPath != null ? File(renderPath) : rawFile;
            // Validate image specifications and dimensions
            await StoryMediaPipeline.validateImageFile(fileToUpload);
            _updateStage(
              StoryUploadStage.optimizing,
              stageProgress: (i + 1.0) / totalFiles,
            );
          }

          // Upload single media file with real-time stream progress and abort support
          _updateStage(
            StoryUploadStage.uploading,
            stageProgress: i / totalFiles,
          );
          final url = await StoryService.uploadMediaWithProgress(
            fileToUpload,
            isCancelled: () => _isCancelled,
            onProgress: (sentBytes, totalBytes) {
              _bytesUploaded = sentBytes;
              _totalBytes = totalBytes;
              final fileRatio = totalBytes > 0 ? sentBytes / totalBytes : 0.0;
              final overallUploadRatio = (i + fileRatio) / totalFiles;
              _updateStage(
                StoryUploadStage.uploading,
                stageProgress: overallUploadRatio,
              );
            },
          );

          currentUploadedUrls.add(url);

          // Persist each uploaded media URL incrementally to Hive so partial uploads are preserved
          activeDraft = activeDraft.copyWith(
            uploadedMediaUrls: List<String>.from(currentUploadedUrls),
            uploadProgress: _totalOverallProgress,
            updatedAt: DateTime.now(),
          );
          await ref.read(storyProvider.notifier).saveDraft(activeDraft);
        }
      }

      // 3. Publishing Stage (Metadata & Stream Creation)
      _updateStage(StoryUploadStage.publishing, stageProgress: 0.5);

      try {
        await ref.read(storyProvider.notifier).addPost(
              finalCaption,
              currentUploadedUrls,
              sanitizedAudience,
              location: cleanLocation,
              idempotencyKey: stableIdempotencyKey,
              challengeId: widget.challengeId,
              challengeTitle: widget.challengeTitle,
              mapToChallenges: widget.mapToChallenges,
              mapToFeed: widget.mapToFeed,
              mapToFriends: widget.mapToFriends,
            );
      } catch (postError) {
        debugPrint(
          'Story creation failed ($postError). Checking if story was created on server...',
        );
        // Ambiguous timeout recovery: verify if backend accepted the post
        final existingStory = await StoryService.findExistingStory(
          idempotencyKey: stableIdempotencyKey,
          imageUrls: currentUploadedUrls,
          caption: finalCaption,
        );

        if (existingStory != null) {
          debugPrint(
            'Story successfully recovered from ambiguous network timeout: ${existingStory.id}',
          );
          ref.read(storyProvider.notifier).insertPublishedPost(
                existingStory,
                sanitizedAudience,
                mapToChallenges: widget.mapToChallenges,
                mapToFeed: widget.mapToFeed,
                mapToFriends: widget.mapToFriends,
              );
        } else {
          // If story was truly not created, rethrow to trigger the failed draft state
          rethrow;
        }
      }

      // 4. Complete & Clear Draft from Hive
      _updateStage(StoryUploadStage.complete, stageProgress: 1.0);
      await ref.read(storyProvider.notifier).deleteDraft(_activeDraftId);

      if (mounted) {
        await Future.delayed(const Duration(milliseconds: 600));
        if (mounted) {
          Navigator.of(context).popUntil(
            (route) =>
                (widget.returnToRoute != null &&
                    route == widget.returnToRoute) ||
                route.isFirst,
          );
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: Colors.white),
                  SizedBox(width: 10),
                  Text(
                    'Story published to Tribe! 🎉',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              backgroundColor: const Color(0xFF14AE5C),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Story Posting Error: $e');
      if (mounted) {
        final isCancel = e is UploadCancelledException;
        setState(() {
          _errorMessage = isCancel ? 'Upload cancelled by user' : e.toString();
          _currentStage = StoryUploadStage.failed;
        });

        // Persist failed/cancelled draft to Hive with uploaded media URLs preserved for one-tap retry
        final failedDraft = activeDraft.copyWith(
          status: isCancel ? 'draft' : 'failed_upload',
          uploadError: isCancel ? 'Upload cancelled' : e.toString(),
          uploadProgress: _totalOverallProgress,
          uploadedMediaUrls: List<String>.from(currentUploadedUrls),
          updatedAt: DateTime.now(),
        );
        try {
          await ref.read(storyProvider.notifier).saveDraft(failedDraft);
        } catch (saveError) {
          debugPrint('Could not preserve the failed story draft: $saveError');
        }
      }
    } finally {
      _isPublishing = false;
      // Clean up temporary processing files from cache
      for (final tempFile in tempFilesToClean) {
        await StoryMediaPipeline.cleanupTempFile(tempFile);
      }
    }
  }

  String get _stageHeaderText {
    switch (_currentStage) {
      case StoryUploadStage.idle:
      case StoryUploadStage.preparing:
        return 'Preparing story...';
      case StoryUploadStage.optimizing:
        return 'Optimizing media (1080×1920)...';
      case StoryUploadStage.uploading:
        final percent = (_stageProgress * 100).toInt().clamp(0, 100);
        if (_totalBytes > 0) {
          final sentMb = (_bytesUploaded / (1024 * 1024)).toStringAsFixed(1);
          final totalMb = (_totalBytes / (1024 * 1024)).toStringAsFixed(1);
          return 'Uploading media ($percent%) • $sentMb / $totalMb MB';
        }
        return 'Uploading media ($percent%)...';
      case StoryUploadStage.publishing:
        return 'Publishing story to Tribe...';
      case StoryUploadStage.complete:
        return 'Story published! 🎉';
      case StoryUploadStage.failed:
        return 'Upload failed';
    }
  }

  @override
  Widget build(BuildContext context) {
    final previewFile = widget.renderedMediaPath != null
        ? File(widget.renderedMediaPath!)
        : (widget.mediaFiles.isNotEmpty ? widget.mediaFiles.first : null);

    final displayPercent = (_totalOverallProgress * 100).toInt().clamp(0, 100);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF161616),
      body: SafeArea(
        child: Column(
          children: [
            // Top App Bar
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 12.0,
              ),
              child: Row(
                children: [
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                      onPressed: () {
                        if (_isPublishing && mounted) {
                          _cancelPublishing();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Publishing cancelled. Saved to drafts 📝',
                              ),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }
                        Navigator.of(context).popUntil(
                          (route) =>
                              (widget.returnToRoute != null &&
                                  route == widget.returnToRoute) ||
                              route.isFirst,
                        );
                      },
                    ),
                  const Expanded(
                    child: Center(
                      child: Text(
                        'Posting Story',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),

            const Spacer(flex: 1),

            // Central Rounded Media Card with Honest Progress Overlay
            Center(
              child: Container(
                width: 220,
                height: 320,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.45),
                      blurRadius: 20,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Thumbnail Image / Frame
                      if (previewFile != null)
                        kIsWeb
                            ? Image.network(previewFile.path, fit: BoxFit.cover)
                            : (previewFile.existsSync()
                                ? (StoryMediaPipeline.isVideoFile(previewFile.path)
                                    ? Container(
                                        decoration: const BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: [Color(0xFF2C2C2C), Color(0xFF141414)],
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                          ),
                                        ),
                                        child: const Center(
                                          child: Icon(
                                            Icons.videocam_rounded,
                                            color: Colors.white30,
                                            size: 48,
                                          ),
                                        ),
                                      )
                                    : Image.file(
                                        previewFile,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => Container(color: const Color(0xFF242424)),
                                      ))
                                : Container(color: const Color(0xFF242424)))
                      else
                        Container(color: const Color(0xFF242424)),

                      // Dark semi-transparent tint overlay
                      Container(color: Colors.black.withOpacity(0.42)),

                      // Large Percentage Indicator
                      Center(
                        child: Text(
                          '$displayPercent%',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 44,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            const SizedBox(height: 34),

            // Vibrant Green Linear Progress Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40.0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: _totalOverallProgress,
                  minHeight: 7,
                  backgroundColor: Colors.white.withOpacity(0.12),
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    Color(0xFF14AE5C),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 20),

            // Real-Time Stage Header Status
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32.0),
              child: Text(
                _stageHeaderText,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),

            const SizedBox(height: 8),

            // Helper text or error details
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32.0),
              child: Text(
                _errorMessage != null
                    ? _errorMessage!
                    : _currentStage == StoryUploadStage.complete
                        ? 'Story successfully synced to live stream'
                        : 'Do not close the app while story is publishing',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _errorMessage != null
                      ? Colors.redAccent
                      : Colors.white.withOpacity(0.55),
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  height: 1.4,
                ),
              ),
            ),

            if (_currentStage == StoryUploadStage.failed)
              Padding(
                padding: const EdgeInsets.only(top: 24.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).popUntil(
                        (route) =>
                            (widget.returnToRoute != null &&
                                route == widget.returnToRoute) ||
                            route.isFirst,
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      child: const Text('Saved to Drafts'),
                    ),
                    const SizedBox(width: 14),
                    ElevatedButton.icon(
                      onPressed: _isPublishing
                          ? null
                          : () {
                              setState(() {
                                _errorMessage = null;
                                _currentStage = StoryUploadStage.idle;
                                _totalOverallProgress = 0.0;
                              });
                              _startPostingLifecycle();
                            },
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Retry Upload'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            const Spacer(flex: 2),
          ],
        ),
      ),
    ),
    );
  }
}
