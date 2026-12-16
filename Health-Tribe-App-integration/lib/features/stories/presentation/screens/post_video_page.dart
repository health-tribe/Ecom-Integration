import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/story_content_validator.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_draft_model.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_editor_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_posting_progress_screen.dart';

class PostVideoPage extends ConsumerStatefulWidget {
  final List<File> mediaFiles;
  final List<File>? originalMediaFiles;
  final String? renderedMediaPath;
  final Map<int, String> renderedMediaByIndex;
  final String? overlaysJson;
  final String? draftId;
  final String initialCaption;
  final List<String>? initialHashtags;
  final String? initialAudience;
  final String? location;
  final bool? isCarousel;
  final bool isEditing;
  final String? postId;
  final String? initialCoverUrl;
  final String? initialChallengeTitle;
  final String? initialChallengeId;
  final bool? initialMapToChallenges;
  final bool? initialMapToFeed;
  final bool? initialMapToFriends;
  final Route<dynamic>? returnToRoute;

  const PostVideoPage({
    super.key,
    required this.mediaFiles,
    this.originalMediaFiles,
    this.renderedMediaPath,
    this.renderedMediaByIndex = const {},
    this.overlaysJson,
    this.draftId,
    this.initialCaption = '',
    this.initialHashtags,
    this.initialAudience,
    this.location,
    this.isCarousel,
    this.isEditing = false,
    this.postId,
    this.initialCoverUrl,
    this.initialChallengeTitle,
    this.initialChallengeId,
    this.initialMapToChallenges,
    this.initialMapToFeed,
    this.initialMapToFriends,
    this.returnToRoute,
  });

  @override
  ConsumerState<PostVideoPage> createState() => _PostVideoPageState();
}

class _JoinedChallengeOption {
  final String id;
  final String title;
  final String description;

  const _JoinedChallengeOption({
    required this.id,
    required this.title,
    required this.description,
  });
}

class _PostVideoPageState extends ConsumerState<PostVideoPage> {
  late TextEditingController _captionController;
  final TextEditingController _customTagController = TextEditingController();

  String? _selectedChallengeTitle;
  String? _selectedChallengeId;

  late List<String> _selectedHashtags;

  List<String> get _recommendedHashtags {
    final challenge = (_selectedChallengeTitle ?? '').toLowerCase();
    final caption = _captionController.text.toLowerCase();
    final contextString = '$challenge $caption';

    List<String> pool;
    if (contextString.contains('meal') ||
        contextString.contains('klik') ||
        contextString.contains('food') ||
        contextString.contains('nutrition') ||
        contextString.contains('diet') ||
        contextString.contains('lunch') ||
        contextString.contains('breakfast') ||
        contextString.contains('dinner')) {
      pool = [
        '#Nutrition',
        '#CleanEating',
        '#HealthyFood',
        '#HealthyDiet',
        '#MealLog',
        '#MindfulEating',
        '#Protein',
        '#WholeFoods',
      ];
    } else if (contextString.contains('running') ||
        contextString.contains('run') ||
        contextString.contains('marathon') ||
        contextString.contains('lap')) {
      pool = [
        '#DailyRun',
        '#MorningRun',
        '#Cardio',
        '#Pace',
        '#5KRun',
        '#Endurance',
        '#RunnerCommunity',
      ];
    } else if (contextString.contains('step') ||
        contextString.contains('walk') ||
        contextString.contains('10k')) {
      pool = [
        '#DailyWalk',
        '#StepCount',
        '#ActiveLiving',
        '#HealthyHabits',
        '#DailyMovement',
      ];
    } else if (contextString.contains('hydration') || contextString.contains('water')) {
      pool = [
        '#Hydration',
        '#DrinkWater',
        '#HealthyHabits',
        '#DailyWellness',
        '#WaterIntake',
      ];
    } else if (contextString.contains('workout') ||
        contextString.contains('gym') ||
        contextString.contains('strength') ||
        contextString.contains('lift')) {
      pool = [
        '#Workout',
        '#Strength',
        '#Fitness',
        '#GymLife',
        '#Discipline',
        '#Consistency',
        '#Transformation',
      ];
    } else {
      pool = [
        '#HealthTribe',
        '#Wellness',
        '#Fitness',
        '#HealthyLiving',
        '#Consistency',
        '#DailyGoals',
        '#Discipline',
      ];
    }

    // Exclude any tags already selected by the user
    final selectedLower = _selectedHashtags.map((t) => t.toLowerCase()).toSet();
    return pool.where((t) => !selectedLower.contains(t.toLowerCase())).toList();
  }

  late List<File> _currentMediaFiles;
  late String _selectedAudience; // 'discover' = Everyone, 'friends' = Friends Only
  late String _audienceLabel;
  bool _mapToChallenges = true;
  bool _mapToFeed = true;
  bool _mapToFriends = true;

  static const int maxWordLimit = 2000;

  bool get _isCarouselMode {
    if (widget.isCarousel != null) return widget.isCarousel!;
    return _currentMediaFiles.length > 1 ||
        (_currentMediaFiles.isNotEmpty && !StoryMediaPipeline.isVideoFile(_currentMediaFiles.first.path));
  }

  int get _wordCount {
    final text = _captionController.text.trim();
    if (text.isEmpty) return 0;
    return text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  }

  @override
  void initState() {
    super.initState();
    _currentMediaFiles = List.from(widget.mediaFiles);
    _selectedAudience = StoryContentValidator.sanitizeAudience(widget.initialAudience);

    final restoringDraft = widget.draftId != null;
    // Identify active/joined challenge (prefer real coordinator enrollments)
    _selectedChallengeTitle = widget.initialChallengeTitle;
    _selectedChallengeId = widget.initialChallengeId;

    if (!restoringDraft && _selectedChallengeTitle == null) {
      try {
        final coordinator = ref.read(challengesCoordinatorProvider);
        final primaryEnrollment = coordinator.primaryActiveEnrollment;
        if (primaryEnrollment != null) {
          _selectedChallengeTitle = primaryEnrollment.challenge.title;
          _selectedChallengeId = primaryEnrollment.challengeId;
        }
      } catch (_) {}
    }

    if (!restoringDraft && _selectedChallengeTitle == null) {
      final activeMock = ChallengeMockService.currentMockChallenge ??
          (ChallengeMockService.acceptedChallenges.isNotEmpty
              ? ChallengeMockService.acceptedChallenges.last
              : null);
      _selectedChallengeTitle = activeMock?.title;
      _selectedChallengeId ??= activeMock?.id;
    }

    if (_selectedChallengeTitle != null) {
      _mapToChallenges = true;
      _mapToFeed = _selectedAudience != 'friends';
      _mapToFriends = true;
      _audienceLabel = _mapToFeed ? 'Feed, Friends & Challenge' : 'Friends & Challenge';
    } else {
      _mapToChallenges = false;
      _mapToFeed = _selectedAudience != 'friends';
      _mapToFriends = true;
      _audienceLabel = _selectedAudience == 'friends' ? 'Friends Only' : 'Everyone';
    }

    _mapToChallenges = widget.initialMapToChallenges ?? _mapToChallenges;
    _mapToFeed = widget.initialMapToFeed ?? _mapToFeed;
    _mapToFriends = widget.initialMapToFriends ?? _mapToFriends;
    _syncAudienceFromChips();

    // Context-sensitive default hashtags
    _selectedHashtags = StoryContentValidator.normalizeHashtags(widget.initialHashtags);
    if (_selectedHashtags.isEmpty && !widget.isEditing) {
      if (_selectedChallengeTitle != null) {
        final lower = _selectedChallengeTitle!.toLowerCase();
        if (lower.contains('running')) {
          _selectedHashtags = ['#7DaysRunning', '#DailyRun'];
        } else if (lower.contains('klik') || lower.contains('meal')) {
          _selectedHashtags = ['#SnapMeal', '#Nutrition'];
        } else if (lower.contains('steps') || lower.contains('walk')) {
          _selectedHashtags = ['#10kSteps', '#DailyWalk'];
        } else {
          final cleanTitle = '#${_selectedChallengeTitle!.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')}';
          _selectedHashtags = [cleanTitle];
        }
      } else {
        _selectedHashtags = ['#HealthTribe'];
      }
    } else if (_selectedChallengeTitle != null && !widget.isEditing) {
      final lower = _selectedChallengeTitle!.toLowerCase();
      String primaryTag = '#${_selectedChallengeTitle!.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')}';
      if (lower.contains('running')) {
        primaryTag = '#7DaysRunning';
      } else if (lower.contains('klik') || lower.contains('meal')) {
        primaryTag = '#SnapMeal';
      } else if (lower.contains('steps') || lower.contains('walk')) {
        primaryTag = '#10kSteps';
      }
      if (!_selectedHashtags.contains(primaryTag)) {
        _selectedHashtags.insert(0, primaryTag);
      }
    }

    _captionController = TextEditingController(
      text: widget.initialCaption,
    );
    _captionController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  String get _captionHintText {
    if (_selectedChallengeTitle == null) return 'Caption For Video';
    final lower = _selectedChallengeTitle!.toLowerCase();
    if (lower.contains('running')) {
      return 'Caption For Video (e.g. 3 sets of 6 laps)';
    } else if (lower.contains('klik') || lower.contains('meal')) {
      return 'Caption For Video (e.g. Nutritious lunch logged with KLIK)';
    } else if (lower.contains('steps') || lower.contains('walk')) {
      return 'Caption For Video (e.g. Completed today\'s 10,000 steps!)';
    }
    return 'Caption For Video';
  }

  List<_JoinedChallengeOption> _getJoinedChallenges() {
    final Map<String, _JoinedChallengeOption> joinedMap = {};

    // 1. From Coordinator active enrollments
    try {
      final coordinator = ref.read(challengesCoordinatorProvider);
      for (final e in coordinator.enrollments.values) {
        if (e.isActive) {
          final key = e.challengeId.isNotEmpty ? e.challengeId : e.challenge.title;
          joinedMap[key] = _JoinedChallengeOption(
            id: e.challengeId,
            title: e.challenge.title,
            description: e.challenge.description,
          );
        }
      }
    } catch (_) {}

    // 2. From Discover Challenges state
    try {
      final coordinator = ref.read(challengesCoordinatorProvider);
      final discover = ref.read(discoverChallengesProvider).allChallenges;
      for (final c in discover) {
        if (c.isJoined || coordinator.isEnrolled(c.id)) {
          joinedMap[c.id] = _JoinedChallengeOption(
            id: c.id,
            title: c.title,
            description: c.description,
          );
        }
      }
    } catch (_) {}

    // 3. Fallback to ChallengeMockService only when no real joined challenges exist
    if (joinedMap.isEmpty) {
      try {
        if (ChallengeMockService.currentMockChallenge != null) {
          final c = ChallengeMockService.currentMockChallenge!;
          joinedMap[c.id] = _JoinedChallengeOption(
            id: c.id,
            title: c.title,
            description: c.subtitle ?? '',
          );
        }
        for (final c in ChallengeMockService.acceptedChallenges) {
          joinedMap[c.id] = _JoinedChallengeOption(
            id: c.id,
            title: c.title,
            description: c.subtitle ?? '',
          );
        }
      } catch (_) {}
    }

    // 4. If current widget was launched with a specific challenge context
    if (widget.initialChallengeTitle != null && widget.initialChallengeTitle!.isNotEmpty) {
      final id = (widget.initialChallengeId != null && widget.initialChallengeId!.isNotEmpty)
          ? widget.initialChallengeId!
          : widget.initialChallengeTitle!;
      joinedMap.putIfAbsent(
        id,
        () => _JoinedChallengeOption(
          id: id,
          title: widget.initialChallengeTitle!,
          description: 'Active challenge',
        ),
      );
    }

    // 5. If _selectedChallengeTitle is already set in state, ensure it's in the list
    if (_selectedChallengeTitle != null && _selectedChallengeTitle!.isNotEmpty) {
      final id = _selectedChallengeId ?? _selectedChallengeTitle!;
      joinedMap.putIfAbsent(
        id,
        () => _JoinedChallengeOption(
          id: id,
          title: _selectedChallengeTitle!,
          description: 'Currently selected challenge',
        ),
      );
    }

    return joinedMap.values.toList();
  }

  void _showChallengePickerSheet() {
    final joined = _getJoinedChallenges();

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF242424),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Select Joined Challenge',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (_selectedChallengeTitle != null)
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          setState(() {
                            _selectedChallengeTitle = null;
                            _selectedChallengeId = null;
                            _mapToChallenges = false;
                            _syncAudienceFromChips();
                          });
                        },
                        child: const Text(
                          'Detach',
                          style: TextStyle(
                            color: Colors.redAccent,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Only challenges you have enrolled in or joined are shown here.',
                  style: TextStyle(
                    color: Colors.white60,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 16),
                if (joined.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Column(
                        children: const [
                          Icon(Icons.military_tech_outlined, color: Colors.white24, size: 36),
                          SizedBox(height: 10),
                          Text(
                            'No joined challenges yet',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Join a challenge from Discover or MyBoard to tag your story proof.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white38, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: joined.length,
                      separatorBuilder: (_, __) => const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (context, idx) {
                        final item = joined[idx];
                        final isSelected = _selectedChallengeTitle == item.title ||
                            _selectedChallengeId == item.id;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(vertical: 4),
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? const Color(0xFF14AE5C).withOpacity(0.2)
                                  : Colors.white.withOpacity(0.06),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.military_tech_rounded,
                              color: isSelected ? const Color(0xFF14AE5C) : Colors.white70,
                              size: 20,
                            ),
                          ),
                          title: Text(
                            item.title,
                            style: TextStyle(
                              color: isSelected ? const Color(0xFF14AE5C) : Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            item.description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11.5,
                            ),
                          ),
                          trailing: isSelected
                              ? const Icon(Icons.check_circle_rounded, color: Color(0xFF14AE5C), size: 20)
                              : null,
                          onTap: () {
                            Navigator.pop(ctx);
                            _applyChallengeSelection(item.title, item.id);
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _applyChallengeSelection(String title, String id) {
    setState(() {
      _selectedChallengeTitle = title;
      _selectedChallengeId = id;
      _mapToChallenges = true;
      if (!_mapToFeed && !_mapToFriends) {
        _mapToFeed = true;
        _mapToFriends = true;
      }
      _syncAudienceFromChips();

      // Map challenge words into hashtags
      final lower = title.toLowerCase();
      String primaryTag = '#${title.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')}';
      if (lower.contains('running')) {
        primaryTag = '#7DaysRunning';
      } else if (lower.contains('klik') || lower.contains('meal')) {
        primaryTag = '#SnapMeal';
      } else if (lower.contains('steps') || lower.contains('walk')) {
        primaryTag = '#10kSteps';
      }

      if (!_selectedHashtags.contains(primaryTag)) {
        _selectedHashtags.insert(0, primaryTag);
      }
    });
  }

  @override
  void dispose() {
    _captionController.dispose();
    _customTagController.dispose();
    super.dispose();
  }

  void _handleBackToEditor() {
    if (widget.isEditing) {
      Navigator.pop(context);
      return;
    }
    if (widget.draftId == null) {
      Navigator.pop(context, {
        'caption': _captionController.text,
        'hashtags': _selectedHashtags,
        'audience': _selectedAudience,
      });
    } else {
      final originalFiles = widget.originalMediaFiles ?? _currentMediaFiles;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => StoryEditorPage(
            mediaFiles: originalFiles,
            isVideo: originalFiles.isNotEmpty &&
                StoryMediaPipeline.isVideoFile(originalFiles.first.path),
            initialOverlaysJson: widget.overlaysJson,
            draftId: widget.draftId,
            initialCaption: _captionController.text,
            initialHashtags: _selectedHashtags,
            initialAudience: _selectedAudience,
            initialChallengeTitle: _selectedChallengeTitle,
            initialChallengeId: _selectedChallengeId,
            initialMapToChallenges: _mapToChallenges,
            initialMapToFeed: _mapToFeed,
            initialMapToFriends: _mapToFriends,
          ),
        ),
      );
    }
  }

  void _syncAudienceFromChips() {
    if (_selectedChallengeTitle != null && _mapToChallenges) {
      if (_mapToFeed && _mapToFriends) {
        _selectedAudience = 'discover';
        _audienceLabel = 'Feed, Friends & Challenge';
      } else if (_mapToFeed) {
        _selectedAudience = 'discover';
        _audienceLabel = 'Feed & Challenge';
      } else if (_mapToFriends) {
        _selectedAudience = 'friends';
        _audienceLabel = 'Friends & Challenge';
      } else {
        _selectedAudience = 'discover';
        _audienceLabel = 'Challenge Only';
      }
    } else {
      if (_mapToFeed) {
        _selectedAudience = 'discover';
        _audienceLabel = 'Everyone';
      } else {
        _selectedAudience = 'friends';
        _audienceLabel = 'Friends Only';
      }
    }
  }

  String get _destinationHelperSummary {
    final list = <String>[];
    if (_selectedChallengeTitle != null && _mapToChallenges) {
      list.add('Challenges (${_selectedChallengeTitle!})');
    }
    if (_mapToFeed) list.add('Community Feed');
    if (_mapToFriends) list.add('Friends stream');

    if (list.isEmpty) return 'Choose at least one destination to share your story.';
    return 'Your story will be mapped to: ${list.join(' + ')}.';
  }

  Widget _buildDestinationChip({
    required String title,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: isActive
              ? const Color(0xFF14AE5C).withOpacity(0.18)
              : Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isActive ? const Color(0xFF14AE5C) : Colors.white12,
            width: isActive ? 1.4 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isActive ? Icons.check_circle_rounded : icon,
              size: 15,
              color: isActive ? const Color(0xFF14AE5C) : Colors.white60,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isActive ? const Color(0xFF14AE5C) : Colors.white70,
                  fontSize: 12,
                  fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAudienceSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final hasChallenge = _selectedChallengeTitle != null;
        return Material(
          color: const Color(0xFF1E1E1E),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Who can see this story?',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                if (hasChallenge) ...[
                  ListTile(
                    leading: const Icon(Icons.public_rounded, color: Color(0xFF14AE5C)),
                    title: const Text('Feed, Friends & Challenge',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Maps to Challenges tab, Community Feed, and Friends stream (Recommended)',
                        style: TextStyle(color: Colors.white60, fontSize: 12)),
                    trailing: (_mapToChallenges && _mapToFeed && _mapToFriends)
                        ? const Icon(Icons.check_circle_rounded, color: Color(0xFF14AE5C))
                        : null,
                    onTap: () {
                      setState(() {
                        _mapToChallenges = true;
                        _mapToFeed = true;
                        _mapToFriends = true;
                        _syncAudienceFromChips();
                      });
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.people_alt_rounded, color: Color(0xFF52B788)),
                    title: const Text('Friends & Challenge',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Visible to your Tribe friends and Challenge participants only',
                        style: TextStyle(color: Colors.white60, fontSize: 12)),
                    trailing: (_mapToChallenges && !_mapToFeed && _mapToFriends)
                        ? const Icon(Icons.check_circle_rounded, color: Color(0xFF14AE5C))
                        : null,
                    onTap: () {
                      setState(() {
                        _mapToChallenges = true;
                        _mapToFeed = false;
                        _mapToFriends = true;
                        _syncAudienceFromChips();
                      });
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.military_tech_rounded, color: Color(0xFFEAB308)),
                    title: const Text('Challenge Only',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Maps strictly to this challenge\'s feed and proof gallery',
                        style: TextStyle(color: Colors.white60, fontSize: 12)),
                    trailing: (_mapToChallenges && !_mapToFeed && !_mapToFriends)
                        ? const Icon(Icons.check_circle_rounded, color: Color(0xFF14AE5C))
                        : null,
                    onTap: () {
                      setState(() {
                        _mapToChallenges = true;
                        _mapToFeed = false;
                        _mapToFriends = false;
                        _syncAudienceFromChips();
                      });
                      Navigator.pop(ctx);
                    },
                  ),
                ] else ...[
                  ListTile(
                    leading: const Icon(Icons.public_rounded, color: Color(0xFF14AE5C)),
                    title: const Text('Everyone',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Visible to the entire Tribe community in Feed and Friends',
                        style: TextStyle(color: Colors.white60, fontSize: 12)),
                    trailing: _mapToFeed
                        ? const Icon(Icons.check_circle_rounded, color: Color(0xFF14AE5C))
                        : null,
                    onTap: () {
                      setState(() {
                        _mapToFeed = true;
                        _mapToFriends = true;
                        _syncAudienceFromChips();
                      });
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.people_alt_rounded, color: Color(0xFF52B788)),
                    title: const Text('Friends Only',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    subtitle: const Text('Only users following you can view',
                        style: TextStyle(color: Colors.white60, fontSize: 12)),
                    trailing: (!_mapToFeed && _mapToFriends)
                        ? const Icon(Icons.check_circle_rounded, color: Color(0xFF14AE5C))
                        : null,
                    onTap: () {
                      setState(() {
                        _mapToFeed = false;
                        _mapToFriends = true;
                        _syncAudienceFromChips();
                      });
                      Navigator.pop(ctx);
                    },
                  ),
                ],
                const SizedBox(height: 16),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showAddTagDialog() {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF242424),
          title: const Text('Add Hashtag', style: TextStyle(color: Colors.white)),
          content: TextField(
            controller: _customTagController,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: 'e.g. #Hydration or #PR',
              hintStyle: TextStyle(color: Colors.white54),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF14AE5C))),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: Colors.white60)),
            ),
            TextButton(
              onPressed: () {
                final tag = _customTagController.text.trim();
                if (tag.isNotEmpty) {
                  final normalizedList = StoryContentValidator.normalizeHashtags([tag]);
                  if (normalizedList.isNotEmpty) {
                    final cleanedTag = normalizedList.first;
                    final existingLower = _selectedHashtags.map((t) => t.toLowerCase()).toSet();
                    if (!existingLower.contains(cleanedTag.toLowerCase())) {
                      setState(() {
                        _selectedHashtags.add(cleanedTag);
                      });
                    }
                  }
                  _customTagController.clear();
                }
                Navigator.pop(ctx);
              },
              child: const Text('Add', style: TextStyle(color: Color(0xFF14AE5C), fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }

  Future<void> _saveDraft() async {
    if (widget.isEditing) return;

    final draftId = widget.draftId ?? 'draft_${DateTime.now().millisecondsSinceEpoch}';
    final existingDraft = widget.draftId != null
        ? ref.read(storyProvider).drafts.where((d) => d.id == widget.draftId).firstOrNull
        : null;

    final sanitizedAudience = StoryContentValidator.sanitizeAudience(_selectedAudience);
    final normalizedTags = StoryContentValidator.normalizeHashtags(_selectedHashtags);

    // Persist original media into app-managed durable storage so files survive app restarts
    final originalFiles = widget.originalMediaFiles ?? _currentMediaFiles;
    final reuseUpload = existingDraft?.matchesMedia(
      originalFiles.map((file) => file.path).toList(),
      widget.renderedMediaByIndex,
      widget.renderedMediaPath,
    ) ?? false;
    final durableFiles = <File>[];
    for (int i = 0; i < originalFiles.length; i++) {
      try {
        final persisted = await StoryMediaPipeline.persistMediaForDraft(
          draftId: draftId,
          file: originalFiles[i],
          isRendered: false,
          index: i,
        );
        durableFiles.add(persisted);
      } catch (e) {
        debugPrint('Warning persisting draft file: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save the draft media. Try again.')),
          );
        }
        return;
      }
    }

    String? durableRenderedPath = widget.renderedMediaPath;
    if (widget.renderedMediaPath != null && File(widget.renderedMediaPath!).existsSync()) {
      try {
        final persistedRendered = await StoryMediaPipeline.persistMediaForDraft(
          draftId: draftId,
          file: File(widget.renderedMediaPath!),
          isRendered: true,
        );
        durableRenderedPath = persistedRendered.path;
      } catch (e) {
        debugPrint('Warning persisting rendered media: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save the draft preview. Try again.')),
          );
        }
        return;
      }
    }

    final durableRenders = <int, String>{};
    try {
      for (final entry in widget.renderedMediaByIndex.entries) {
        final file = await StoryMediaPipeline.persistMediaForDraft(
          draftId: draftId,
          file: File(entry.value),
          isRendered: true,
          index: entry.key,
        );
        durableRenders[entry.key] = file.path;
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the draft previews. Try again.')),
        );
      }
      return;
    }

    final isVid = _currentMediaFiles.isNotEmpty &&
        StoryMediaPipeline.isVideoFile(_currentMediaFiles.first.path);

    final draft = StoryDraft(
      id: draftId,
      originalMediaPaths: durableFiles.map((f) => f.path).toList(),
      renderedMediaPath: durableRenders[0] ?? durableRenderedPath,
      renderedMediaByIndex: durableRenders,
      overlaysJson: widget.overlaysJson,
      caption: _captionController.text.trim(),
      hashtags: normalizedTags,
      audience: sanitizedAudience,
      location: widget.location,
      status: 'draft',
      mediaType: isVid ? 'video' : 'image',
      idempotencyKey: reuseUpload
          ? existingDraft!.idempotencyKey
          : 'idemp_${draftId}_${DateTime.now().microsecondsSinceEpoch}',
      uploadedMediaUrls: reuseUpload ? existingDraft!.uploadedMediaUrls : const [],
      challengeTitle: _selectedChallengeTitle,
      challengeId: _selectedChallengeId,
      mapToChallenges: _mapToChallenges,
      mapToFeed: _mapToFeed,
      mapToFriends: _mapToFriends,
      createdAt: existingDraft?.createdAt ?? DateTime.now(),
      updatedAt: DateTime.now(),
    );

    try {
      await ref.read(storyProvider.notifier).saveDraft(draft);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the draft. Try again.')),
        );
      }
      return;
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Saved to drafts 📝'),
          backgroundColor: Colors.grey[800],
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
      Navigator.of(context).popUntil(
        (route) =>
            (widget.returnToRoute != null && route == widget.returnToRoute) ||
            route.isFirst,
      );
    }
  }

  void _navigateToPosting() {
    if (widget.isEditing) {
      final normalizedTags = StoryContentValidator.normalizeHashtags(_selectedHashtags);
      final finalCaption = StoryContentValidator.buildFinalCaption(
        caption: _captionController.text,
        hashtags: normalizedTags,
      );

      try {
        StoryContentValidator.validate(
          caption: finalCaption,
          audience: _selectedAudience,
          hashtags: normalizedTags,
        );
      } on StoryValidationException catch (e) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: Colors.redAccent,
          ),
        );
        return;
      }

      Navigator.pop(context, {'caption': finalCaption});
      return;
    }

    if (_currentMediaFiles.isEmpty) return;

    final sanitizedAudience = StoryContentValidator.sanitizeAudience(_selectedAudience);
    final normalizedTags = StoryContentValidator.normalizeHashtags(_selectedHashtags);
    final finalCaption = StoryContentValidator.buildFinalCaption(
      caption: _captionController.text,
      hashtags: normalizedTags,
    );

    try {
      StoryContentValidator.validate(
        caption: finalCaption,
        audience: sanitizedAudience,
        hashtags: normalizedTags,
      );
    } on StoryValidationException catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoryPostingProgressScreen(
          mediaFiles: _currentMediaFiles,
          originalMediaFiles: widget.originalMediaFiles,
          renderedMediaPath: widget.renderedMediaPath,
          renderedMediaByIndex: widget.renderedMediaByIndex,
          overlaysJson: widget.overlaysJson,
          draftId: widget.draftId,
          caption: finalCaption,
          audience: sanitizedAudience,
          hashtags: normalizedTags,
          location: widget.location,
          challengeTitle: _selectedChallengeTitle,
          challengeId: _selectedChallengeId,
          mapToChallenges: _selectedChallengeTitle != null ? _mapToChallenges : false,
          mapToFeed: _mapToFeed,
          mapToFriends: _mapToFriends,
          returnToRoute: widget.returnToRoute,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final previewFile = _currentMediaFiles.isNotEmpty ? _currentMediaFiles.first : null;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF161616),
      body: SafeArea(
        child: Column(
          children: [
            // Top App Bar matching Mockup 2
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                    onPressed: () {
                      if (widget.isEditing) {
                        Navigator.pop(context);
                      } else {
                        _handleBackToEditor();
                      }
                    },
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        widget.isEditing
                            ? 'Edit Story'
                            : (_isCarouselMode ? 'Post Carousel' : 'Post Video'),
                        style: const TextStyle(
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

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 12.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top Section: Left Cover Card + Right Caption Input (Image 2)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Cover Card with "Cover" Badge and Pencil Edit Icon
                        GestureDetector(
                          onTap: widget.isEditing ? null : _handleBackToEditor,
                          child: Container(
                            width: 105,
                            height: 145,
                            decoration: BoxDecoration(
                              color: const Color(0xFF242424),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white12,
                                width: 1,
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (previewFile != null)
                                    kIsWeb
                                        ? Image.network(previewFile.path, fit: BoxFit.cover)
                                        : (StoryMediaPipeline.isVideoFile(previewFile.path)
                                            ? Container(
                                                decoration: const BoxDecoration(
                                                  gradient: LinearGradient(
                                                    colors: [Color(0xFF2C2C2C), Color(0xFF181818)],
                                                    begin: Alignment.topCenter,
                                                    end: Alignment.bottomCenter,
                                                  ),
                                                ),
                                                child: const Center(
                                                  child: Icon(
                                                    Icons.play_circle_fill_rounded,
                                                    color: Colors.white70,
                                                    size: 36,
                                                  ),
                                                ),
                                              )
                                            : Image.file(
                                                previewFile,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) => Container(color: Colors.grey[900]),
                                              ))
                                  else if (widget.initialCoverUrl != null && widget.initialCoverUrl!.isNotEmpty)
                                    AuthenticatedCachedImage(
                                      imageUrl: widget.initialCoverUrl!,
                                      fit: BoxFit.cover,
                                      placeholder: (_, __) => Container(
                                        color: Colors.grey[900],
                                        child: const Center(
                                          child: SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white54,
                                            ),
                                          ),
                                        ),
                                      ),
                                      errorWidget: (_, __, ___) => Container(color: Colors.grey[900]),
                                    )
                                  else
                                    Container(color: Colors.grey[900]),

                                  // Center "Cover" Text
                                  Center(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withOpacity(0.55),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: const Text(
                                        'Cover',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Edit Pencil Circle Icon Button
                                  Positioned(
                                    bottom: 8,
                                    right: 8,
                                    child: Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: const BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black26,
                                            blurRadius: 4,
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        Icons.edit_rounded,
                                        color: Colors.black,
                                        size: 14,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(width: 12),

                        // Caption TextField Card (Image 2)
                        Expanded(
                          child: Container(
                            height: 145,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF282828),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _captionController,
                                    maxLines: null,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      height: 1.35,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: _captionHintText,
                                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 13.5),
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.bottomRight,
                                  child: Text(
                                    '$_wordCount / 2000 words',
                                    style: TextStyle(
                                      color: _wordCount > maxWordLimit ? Colors.redAccent : Colors.white30,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // Mapped Ongoing Challenge Banner (Interactive: tap to switch or clear)
                    if (_selectedChallengeTitle != null) ...[
                      GestureDetector(
                        onTap: _showChallengePickerSheet,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF242424),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0xFF14AE5C).withOpacity(0.35),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF14AE5C).withOpacity(0.18),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  '⚔ Ongoing Challenge',
                                  style: TextStyle(
                                    color: Color(0xFF14AE5C),
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _selectedChallengeTitle!,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const Icon(
                                Icons.swap_horiz_rounded,
                                color: Color(0xFF14AE5C),
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _selectedChallengeTitle = null;
                                    _selectedChallengeId = null;
                                    _mapToChallenges = false;
                                    _syncAudienceFromChips();
                                  });
                                },
                                child: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white54,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                    ] else ...[
                      GestureDetector(
                        onTap: _showChallengePickerSheet,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF242424),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Colors.white12,
                              width: 1,
                            ),
                          ),
                          child: Row(
                            children: const [
                              Icon(
                                Icons.add_circle_outline_rounded,
                                color: Color(0xFF14AE5C),
                                size: 18,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Tag Ongoing Challenge',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Spacer(),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: Colors.white38,
                                size: 18,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // Hashtag Row Container (Interactive Selected Chips)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF242424),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (_selectedHashtags.isEmpty)
                            GestureDetector(
                              onTap: _showAddTagDialog,
                              child: const Padding(
                                padding: EdgeInsets.symmetric(vertical: 4),
                                child: Text(
                                  'Add hashtags...',
                                  style: TextStyle(
                                    color: Colors.white38,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          ..._selectedHashtags.map((tag) => GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _selectedHashtags.remove(tag);
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF14AE5C).withOpacity(0.18),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: const Color(0xFF14AE5C).withOpacity(0.4)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        tag,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(Icons.close_rounded, color: Colors.white70, size: 12),
                                    ],
                                  ),
                                ),
                              )),
                          GestureDetector(
                            onTap: _showAddTagDialog,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.add, color: Color(0xFF14AE5C), size: 14),
                                  SizedBox(width: 4),
                                  Text(
                                    'Tag',
                                    style: TextStyle(
                                      color: Color(0xFF14AE5C),
                                      fontSize: 12,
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

                    if (_recommendedHashtags.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(Icons.auto_awesome_rounded, color: Color(0xFF14AE5C), size: 13),
                          const SizedBox(width: 6),
                          Text(
                            'Recommended Tags',
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.55),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.1,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Suggested Quick Tag Chips (context-aware & never duplicates selected tags)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _recommendedHashtags.map((tag) {
                          return GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedHashtags.add(tag);
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFF242424),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: Colors.white.withOpacity(0.12),
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.add_rounded, color: Color(0xFF14AE5C), size: 13),
                                  const SizedBox(width: 4),
                                  Text(
                                    tag,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],

                    const SizedBox(height: 16),

                    // Story Destination Mapping Container (User-requested mapping across Challenges, Feed, and Friends)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF242424),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: Colors.white.withOpacity(0.06),
                          width: 1,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF14AE5C).withOpacity(0.15),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Icon(
                                        Icons.share_location_rounded,
                                        color: Color(0xFF14AE5C),
                                        size: 16,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    const Flexible(
                                      child: Text(
                                        'Map Story Destinations',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: -0.2,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: _showAudienceSheet,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF14AE5C).withOpacity(0.12),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: const Color(0xFF14AE5C).withOpacity(0.35),
                                      width: 1,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 110),
                                        child: Text(
                                          _audienceLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFF14AE5C),
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      const Icon(
                                        Icons.arrow_drop_down_rounded,
                                        color: Color(0xFF14AE5C),
                                        size: 16,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          // 3 Interactive Destination Chips: Challenges, Feed, Friends
                          Row(
                            children: [
                              // Challenges Destination Chip
                              Expanded(
                                child: _buildDestinationChip(
                                  title: 'Challenges',
                                  icon: Icons.military_tech_rounded,
                                  isActive: _mapToChallenges && _selectedChallengeTitle != null,
                                  onTap: () {
                                    if (_selectedChallengeTitle == null) {
                                      _showChallengePickerSheet();
                                      return;
                                    }
                                    setState(() {
                                      // Toggle challenges mapping
                                      if (_mapToChallenges && !_mapToFeed && !_mapToFriends) {
                                        return; // Keep at least one destination active
                                      }
                                      _mapToChallenges = !_mapToChallenges;
                                      _syncAudienceFromChips();
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              // Feed Destination Chip
                              Expanded(
                                child: _buildDestinationChip(
                                  title: 'Feed',
                                  icon: Icons.dynamic_feed_rounded,
                                  isActive: _mapToFeed,
                                  onTap: () {
                                    setState(() {
                                      if (_mapToFeed && !_mapToChallenges && !_mapToFriends) {
                                        return; // Keep at least one active
                                      }
                                      _mapToFeed = !_mapToFeed;
                                      _syncAudienceFromChips();
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              // Friends Destination Chip
                              Expanded(
                                child: _buildDestinationChip(
                                  title: 'Friends',
                                  icon: Icons.people_alt_rounded,
                                  isActive: _mapToFriends,
                                  onTap: () {
                                    setState(() {
                                      if (_mapToFriends && !_mapToChallenges && !_mapToFeed) {
                                        return; // Keep at least one active
                                      }
                                      _mapToFriends = !_mapToFriends;
                                      _syncAudienceFromChips();
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          // Helper Note Text
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(Icons.info_outline_rounded, color: Colors.white38, size: 13),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _destinationHelperSummary,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 11.5,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Bottom Action Buttons: Save Changes (when editing) or Draft & Post
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: widget.isEditing
                  ? SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: _navigateToPosting,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF14AE5C),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(26),
                          ),
                        ),
                        child: const Text(
                          'Save Changes',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        // Draft Button (Outlined with white border)
                        Expanded(
                          child: SizedBox(
                            height: 52,
                            child: OutlinedButton(
                              onPressed: _saveDraft,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: const BorderSide(color: Colors.white, width: 1.4),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(26),
                                ),
                              ),
                              child: const Text(
                                'Draft',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        // Post Button (Solid Vibrant Green)
                        Expanded(
                          child: SizedBox(
                            height: 52,
                            child: ElevatedButton(
                              onPressed: _navigateToPosting,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF14AE5C),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(26),
                                ),
                              ),
                              child: const Text(
                                'Post',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
