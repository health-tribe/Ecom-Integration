import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/theme/app_text_styles.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/core/models/thought_model.dart';
import 'package:health_tribe_app/core/services/thoughts_service.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';
import 'package:health_tribe_app/features/wellness/reset/widget/reset_step_progress_header.dart';
import 'package:lottie/lottie.dart';

class EmotionPage extends StatefulWidget {
  final String l0Slug;
  final String title;

  const EmotionPage({
    super.key,
    this.l0Slug = 'workspace',
    this.title = 'Workspace',
  });

  @override
  State<EmotionPage> createState() => _EmotionPageState();
}

class _EmotionPageState extends State<EmotionPage> {
  List<EmotionItem> _emotions = const <EmotionItem>[];
  bool _loading = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    final cached = ThoughtsService.cachedMap != null
        ? _buildFromMap(ThoughtsService.cachedMap!)
        : const <EmotionItem>[];
    if (cached.isNotEmpty) {
      _emotions = cached;
    } else {
      _emotions = _defaultEmotions();
    }
    _loadDynamicEmotions();
  }

  List<EmotionItem> _buildFromMap(ThoughtMap map) {
    final wanted = widget.l0Slug.toLowerCase().trim();
    ThoughtMapCategory? mapCategory;
    for (final c in map.categories) {
      if (c.slug.toLowerCase().trim() == wanted ||
          c.id.toLowerCase().trim() == wanted ||
          c.name.toLowerCase().trim() == wanted) {
        mapCategory = c;
        break;
      }
    }

    if (mapCategory == null) return const [];

    final visibleSignals = mapCategory.signals
        .where(
          (s) =>
              s.isActive && (s.hasImage || _hasLocalFallbackSvgForSlug(s.slug)),
        )
        .toList();

    if (visibleSignals.isEmpty) return const [];

    return visibleSignals.map((signal) {
      final convertedSignal = ThoughtSignal(
        id: signal.id,
        l0Id: mapCategory!.id,
        slug: signal.slug,
        name: signal.name,
        description: '',
        sortOrder: 0,
        imageUrl: signal.imageUrl,
        imageFormat: signal.imageFormat,
        themeColor: signal.themeColor,
        isActive: signal.isActive,
      );
      return _emotionFromSignal(
        convertedSignal,
        initialThoughts: signal.thoughts.isNotEmpty ? signal.thoughts : null,
      );
    }).toList();
  }

  List<Thought>? _findThoughtsForSignal(String signalSlug) {
    final map = ThoughtsService.cachedMap;
    if (map == null) return null;
    final wantedL0 = widget.l0Slug.toLowerCase().trim();
    final wantedSignal = signalSlug.toLowerCase().trim();

    for (final cat in map.categories) {
      if (cat.slug.toLowerCase().trim() == wantedL0 ||
          cat.id.toLowerCase().trim() == wantedL0) {
        for (final sig in cat.signals) {
          if (sig.slug.toLowerCase().trim() == wantedSignal ||
              sig.id.toLowerCase().trim() == wantedSignal ||
              sig.name.toLowerCase().trim() == wantedSignal) {
            return sig.thoughts.isNotEmpty ? sig.thoughts : null;
          }
        }
      }
    }
    return null;
  }

  List<EmotionItem> _defaultEmotions() {
    if (widget.l0Slug == 'relationships') {
      final list = [
        ('Anger', 'anger', 'assets/images/anger.svg', const Color(0xFFFB3748)),
        (
          'Fear',
          'fear',
          'assets/images/Fear_Card.svg',
          const Color(0xFF4C8DFF),
        ),
        ('Guilt', 'shame', 'assets/images/Guilt.svg', const Color(0xFFFF6378)),
        (
          'Helplessness',
          'helplessness',
          'assets/images/Helpless_Card.svg',
          const Color(0xFF94A3B8),
        ),
        (
          'Resentment',
          'resentment',
          'assets/images/Resentment.svg',
          const Color(0xFFFFA640),
        ),
      ];
      return list.map((item) {
        return EmotionItem(
          item.$1,
          item.$3,
          item.$4,
          (context) => TriggerThoughtPickerPage(
            title: item.$1,
            l0Slug: widget.l0Slug,
            signalSlug: item.$2,
            signalNameFallback: item.$1,
            assetCodes: _assetCodesForSignal(item.$2),
            accentColor: item.$4,
            backgroundColor: const Color(0xFFF2DFE4),
            initialThoughts: _findThoughtsForSignal(item.$2),
          ),
        );
      }).toList();
    }

    final list = [
      (
        'Anxiety',
        'anxiety',
        'assets/images/Anxiety_Card.svg',
        const Color(0xFF00AFA0),
      ),
      (
        'Burnout',
        'burnout',
        'assets/images/burnout.svg',
        const Color(0xFFFFA640),
      ),
      ('Fear', 'fear', 'assets/images/Fear_Card.svg', const Color(0xFF4C8DFF)),
      (
        'Frustration',
        'frustration',
        'assets/images/Frustration.svg',
        const Color(0xFFFF859B),
      ),
      (
        'Self-doubt',
        'self-doubt',
        'assets/images/Selfdoubt_Card.svg',
        const Color(0xFFB588FF),
      ),
      (
        'Shame',
        'shame',
        'assets/images/Shame Card.svg',
        const Color(0xFFFF6378),
      ),
    ];

    return list.map((item) {
      return EmotionItem(
        item.$1,
        item.$3,
        item.$4,
        (context) => TriggerThoughtPickerPage(
          title: item.$1,
          l0Slug: widget.l0Slug,
          signalSlug: item.$2,
          signalNameFallback: item.$1,
          assetCodes: _assetCodesForSignal(item.$2),
          accentColor: item.$4,
          backgroundColor: const Color(0xFFF1E8ED),
          initialThoughts: _findThoughtsForSignal(item.$2),
        ),
      );
    }).toList();
  }

  Future<void> _loadDynamicEmotions() async {
    try {
      // 1. Fast path: load full hierarchy via getMap (cached on disk / RAM)
      try {
        final map = await ThoughtsService.getMap();
        final dynamicEmotions = _buildFromMap(map);

        if (dynamicEmotions.isNotEmpty) {
          if (!mounted) return;
          setState(() {
            _emotions = dynamicEmotions;
            _loading = false;
          });
          return;
        }
      } catch (_) {
        // Fall back to category/signal fetch
      }

      // Fallback path: fetch categories and signals directly
      final categories = await ThoughtsService.getCategories();
      final category = _pickCategory(categories);
      if (category == null) {
        if (!mounted) return;
        return;
      }

      final signals = await ThoughtsService.getSignals(l0Id: category.id);
      final visibleSignals =
          signals
              .where(
                (signal) =>
                    signal.isActive && _hasRenderableSignalAsset(signal),
              )
              .toList()
            ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

      if (visibleSignals.isNotEmpty) {
        final dynamicEmotions = visibleSignals
            .map((signal) => _emotionFromSignal(signal))
            .toList();

        if (!mounted) return;
        setState(() {
          _emotions = dynamicEmotions;
          _loading = false;
        });
      }
    } catch (_) {
      // Retain default emotions if network call fails
    }
  }

  ThoughtCategory? _pickCategory(List<ThoughtCategory> categories) {
    final wanted = widget.l0Slug.toLowerCase();
    for (final category in categories) {
      if (category.slug.toLowerCase() == wanted) return category;
    }
    return null;
  }

  EmotionItem _emotionFromSignal(
    ThoughtSignal signal, {
    List<Thought>? initialThoughts,
  }) {
    final accentColor =
        _parseHexColor(signal.themeColor) ?? _fallbackColorForSlug(signal.slug);
    final backgroundColor = widget.l0Slug == 'relationships'
        ? const Color(0xFFF2DFE4)
        : const Color(0xFFF1E8ED);
    var displayName = signal.name.isEmpty
        ? _displayTitle(signal.slug)
        : signal.name;
    if (widget.l0Slug == 'relationships' &&
        signal.slug.toLowerCase() == 'shame') {
      displayName = 'Guilt';
    }
    return EmotionItem(
      displayName,
      _fallbackSvgForSlug(signal.slug),
      accentColor,
      (context) => TriggerThoughtPickerPage(
        title: displayName,
        l0Slug: widget.l0Slug,
        signalSlug: signal.slug,
        signalNameFallback: displayName,
        assetCodes: _assetCodesForSignal(signal.slug),
        accentColor: accentColor,
        backgroundColor: backgroundColor,
        initialSignal: signal,
        initialThoughts: initialThoughts,
      ),
      imageUrl: signal.imageUrl,
      imageFormat: signal.imageFormat,
    );
  }

  List<String> _assetCodesForSignal(String slug) {
    if (widget.l0Slug == 'relationships') return AssetCodes.relationship;
    switch (slug.trim().toLowerCase()) {
      case 'anxiety':
        return AssetCodes.workspaceAnxiety;
      case 'burnout':
        return AssetCodes.workspaceBurnout;
      case 'shame':
        return AssetCodes.workspaceShame;
      case 'frustration':
        return AssetCodes.workspaceFrustration;
      case 'anger':
        return AssetCodes.workspaceAnger;
      case 'fear':
        return AssetCodes.workspaceFear;
      case 'doubt':
      case 'self-doubt':
      case 'self_doubt':
        return AssetCodes.workspaceSelfDoubt;
      default:
        return const <String>[];
    }
  }

  String _fallbackSvgForSlug(String slug) {
    final normalized = slug.trim().toLowerCase();
    if (widget.l0Slug == 'relationships') {
      if (normalized.contains('guilt') || normalized.contains('shame')) {
        return 'assets/images/Guilt.svg';
      }
      if (normalized.contains('fear')) {
        return 'assets/images/Fear (1).svg';
      }
      if (normalized.contains('anger')) {
        return 'assets/images/anger.svg';
      }
      if (normalized.contains('jealousy')) {
        return 'assets/images/Jealousy.svg';
      }
      if (normalized.contains('insecurity')) {
        return 'assets/images/Insecurity.svg';
      }
      if (normalized.contains('resentment')) {
        return 'assets/images/Resentment.svg';
      }
      if (normalized.contains('helpless')) {
        return 'assets/images/Helplessness.svg';
      }
      return 'assets/images/feelings.svg';
    }

    if (normalized.contains('frustration')) {
      return 'assets/images/Frustration.svg';
    }
    if (normalized.contains('burnout') || normalized.contains('exhaust')) {
      return 'assets/images/burnout.svg';
    }
    if (normalized.contains('doubt')) {
      return 'assets/images/Selfdoubt_Card.svg';
    }
    if (normalized.contains('helpless')) {
      return 'assets/images/Helpless_Card.svg';
    }
    if (normalized.contains('shame')) {
      return 'assets/images/Shame Card.svg';
    }
    if (normalized.contains('fear')) {
      return 'assets/images/Fear_Card.svg';
    }
    if (normalized.contains('anxiety')) {
      return 'assets/images/Anxiety_Card.svg';
    }
    if (normalized.contains('anger')) {
      return 'assets/images/Emotions.svg';
    }
    return 'assets/images/burnout.svg';
  }

  bool _hasLocalFallbackSvgForSlug(String slug) {
    final normalized = slug.trim().toLowerCase();
    if (widget.l0Slug == 'relationships') {
      return const {
        'guilt',
        'shame',
        'fear',
        'anger',
        'jealousy',
        'insecurity',
        'resentment',
        'helpless',
        'helplessness',
      }.any((s) => normalized.contains(s));
    }

    return const {
      'anxiety',
      'burnout',
      'doubt',
      'self-doubt',
      'self_doubt',
      'shame',
      'frustration',
      'anger',
      'fear',
      'helpless',
      'helplessness',
    }.any((s) => normalized.contains(s));
  }

  bool _hasRenderableSignalAsset(ThoughtSignal signal) {
    return signal.hasImage || _hasLocalFallbackSvgForSlug(signal.slug);
  }

  Color _fallbackColorForSlug(String slug) {
    final normalized = slug.trim().toLowerCase();
    if (widget.l0Slug == 'relationships') {
      switch (normalized) {
        case 'guilt':
        case 'shame':
          return const Color(0xFFFF6378);
        case 'fear':
          return const Color(0xFF4C8DFF);
        case 'anger':
          return const Color(0xFFFB3748);
        case 'jealousy':
          return const Color(0xFF00AFA0);
        case 'insecurity':
          return const Color(0xFFB588FF);
        case 'resentment':
          return const Color(0xFFFFA640);
        case 'helpless':
        case 'helplessness':
          return const Color(0xFF94A3B8);
        default:
          return const Color(0xFFFF6378);
      }
    }

    switch (normalized) {
      case 'frustration':
        return const Color(0xFFFF859B);
      case 'burnout':
        return const Color(0xFFFFA640);
      case 'doubt':
      case 'self-doubt':
      case 'self_doubt':
        return const Color(0xFFB588FF);
      case 'helpless':
      case 'helplessness':
        return const Color(0xFF94A3B8);
      case 'shame':
      case 'guilt':
        return const Color(0xFFFF6378);
      case 'fear':
        return const Color(0xFF4C8DFF);
      case 'anxiety':
        return const Color(0xFF00AFA0);
      case 'anger':
        return const Color(0xFFFB3748);
      default:
        return const Color(0xFF00AFA0);
    }
  }

  String _displayTitle(String slug) {
    final words = slug
        .replaceAll('_', '-')
        .split('-')
        .where((word) => word.trim().isNotEmpty)
        .toList();
    if (words.isEmpty) return 'Emotion';
    return words
        .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
        .join('-');
  }

  Color? _parseHexColor(String? hex) {
    var value = hex?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('#')) value = value.substring(1);
    if (value.length == 3) {
      value = value.split('').map((char) => '$char$char').join();
    }
    if (value.length == 6) value = 'FF$value';
    if (value.length != 8) return null;
    final parsed = int.tryParse(value, radix: 16);
    return parsed == null ? null : Color(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final emotions = _emotions.isNotEmpty ? _emotions : _defaultEmotions();
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 12),

            // Top Bar with Back Arrow, 5 Steps Circles Stepper, Step X of 5, and Title
            ResetStepProgressHeader(
              currentStep: 1,
              totalSteps: 5,
              title: 'Which Emotion Feels Heavy?',
              onBack: () => Navigator.maybePop(context),
            ),

            const SizedBox(height: 20),

            // 2-Column Emotions Grid matching Figma redlines
            Expanded(child: _buildBody(emotions: emotions)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody({required List<EmotionItem> emotions}) {
    if (_loading && emotions.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      physics: const BouncingScrollPhysics(),
      itemCount: emotions.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 16,
        childAspectRatio: 174.5 / 124.75, // Matches 175 x 125 Figma card
      ),
      itemBuilder: (context, index) {
        return EmotionCard(emotion: emotions[index]);
      },
    );
  }
}

class EmotionItem {
  final String title;

  final String svgPath;
  final Color textColor;
  final WidgetBuilder pageBuilder;
  final String? imageUrl;
  final ThoughtSignalImageFormat imageFormat;

  EmotionItem(
    this.title,
    this.svgPath,
    this.textColor,
    this.pageBuilder, {
    this.imageUrl,
    this.imageFormat = ThoughtSignalImageFormat.unknown,
  });
}

class EmotionCard extends StatelessWidget {
  final EmotionItem emotion;

  const EmotionCard({super.key, required this.emotion});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        buildResetSlideRoute(emotion.pageBuilder(context)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _EmotionImage(emotion: emotion),
            Positioned(
              top: 17.33,
              left: 8,
              right: 8,
              child: Text(
                emotion.title,
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  letterSpacing: 0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmotionImage extends StatelessWidget {
  final EmotionItem emotion;

  const _EmotionImage({required this.emotion});

  @override
  Widget build(BuildContext context) {
    final url = emotion.imageUrl?.trim();
    if (url != null && url.isNotEmpty) {
      final lowerUrl = url.toLowerCase();
      if (emotion.imageFormat == ThoughtSignalImageFormat.lottie ||
          lowerUrl.endsWith('.json')) {
        return Lottie.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _fallbackAsset(),
        );
      }
      if (emotion.imageFormat == ThoughtSignalImageFormat.svg ||
          lowerUrl.endsWith('.svg')) {
        return SvgPicture.network(
          url,
          fit: BoxFit.cover,
          placeholderBuilder: (_) => _fallbackAsset(),
        );
      }
      return Image.network(
        url,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _fallbackAsset(),
      );
    }
    return _fallbackAsset();
  }

  Widget _fallbackAsset() {
    return SvgPicture.asset(
      emotion.svgPath,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(color: emotion.textColor),
    );
  }
}
