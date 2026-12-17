import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/thought_model.dart';
import 'package:health_tribe_app/core/services/thoughts_service.dart';
import 'package:health_tribe_app/features/wellness/reset/breaktheloopscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';
import 'package:health_tribe_app/features/wellness/reset/widget/reset_step_progress_header.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:lottie/lottie.dart';

class TriggerThoughtPickerPage extends StatefulWidget {
  final String title;
  final String l0Slug;
  final String signalSlug;
  final String signalNameFallback;
  final List<String> assetCodes;
  final Color accentColor;
  final Color backgroundColor;
  final ThoughtSignal? initialSignal;
  final List<Thought>? initialThoughts;

  const TriggerThoughtPickerPage({
    super.key,
    required this.title,
    required this.l0Slug,
    required this.signalSlug,
    required this.signalNameFallback,
    required this.assetCodes,
    required this.accentColor,
    this.backgroundColor = const Color(0xFFF9FAFB),
    this.initialSignal,
    this.initialThoughts,
  });

  @override
  State<TriggerThoughtPickerPage> createState() =>
      _TriggerThoughtPickerPageState();
}

class _TriggerThoughtPickerPageState extends State<TriggerThoughtPickerPage> {
  bool _loading = true;
  String? _error;

  ThoughtSignal? _signal;
  List<Thought> _thoughts = const <Thought>[];
  List<ThoughtAsset?> _assetsByPosition = const <ThoughtAsset?>[];
  final Set<String> _selectedThoughtIds = <String>{};

  @override
  void initState() {
    super.initState();
    List<Thought>? resolvedThoughts = widget.initialThoughts?.isNotEmpty == true
        ? widget.initialThoughts
        : null;

    if (resolvedThoughts == null && ThoughtsService.cachedMap != null) {
      final map = ThoughtsService.cachedMap!;
      final wantedL0 = widget.l0Slug.toLowerCase().trim();
      final wantedSignal = widget.signalSlug.toLowerCase().trim();
      final wantedSignalName = widget.signalNameFallback.toLowerCase().trim();

      for (final cat in map.categories) {
        if (cat.slug.toLowerCase().trim() == wantedL0 ||
            cat.id.toLowerCase().trim() == wantedL0) {
          for (final sig in cat.signals) {
            if (sig.slug.toLowerCase().trim() == wantedSignal ||
                sig.id.toLowerCase().trim() == wantedSignal ||
                sig.name.toLowerCase().trim() == wantedSignalName) {
              if (sig.thoughts.isNotEmpty) {
                resolvedThoughts = sig.thoughts;
              }
              break;
            }
          }
          break;
        }
      }
    }

    _thoughts = resolvedThoughts ?? const <Thought>[];
    _loading = _thoughts.isEmpty;
    _assetsByPosition = _thoughts
        .map((t) => _buildAssetForThought(t))
        .toList(growable: false);

    _load();
  }

  static ThoughtAsset? _buildAssetForThought(
    Thought thought, [
    Map<String, ThoughtAsset>? map,
  ]) {
    final code = thought.assetCode.trim();
    if (code.isEmpty) return null;
    if (map != null && map.containsKey(code)) {
      return map[code];
    }
    return ThoughtAsset(
      code: code,
      format: ThoughtAssetFormat.svg,
      url:
          'https://api.healthtribe.co.in/api/v1/media/thought-assets/$code/$code.svg',
      description: '$code.svg',
    );
  }

  Future<void> _load() async {
    try {
      ThoughtSignal? signal = widget.initialSignal;
      List<Thought>? thoughts = _thoughts.isNotEmpty
          ? _thoughts
          : widget.initialThoughts;

      if (thoughts == null || thoughts.isEmpty) {
        try {
          final map = await ThoughtsService.getMap();
          final wantedL0 = widget.l0Slug.toLowerCase().trim();
          final wantedSignal = widget.signalSlug.toLowerCase().trim();
          final wantedSignalName = widget.signalNameFallback
              .toLowerCase()
              .trim();

          for (final cat in map.categories) {
            if (cat.slug.toLowerCase().trim() == wantedL0 ||
                cat.id.toLowerCase().trim() == wantedL0) {
              for (final sig in cat.signals) {
                if (sig.slug.toLowerCase().trim() == wantedSignal ||
                    sig.id.toLowerCase().trim() == wantedSignal ||
                    sig.name.toLowerCase().trim() == wantedSignalName) {
                  if (sig.thoughts.isNotEmpty) {
                    thoughts = sig.thoughts;
                  }
                  break;
                }
              }
              break;
            }
          }
        } catch (_) {}
      }

      if (thoughts == null || thoughts.isEmpty) {
        final categories = await ThoughtsService.getCategories();
        final category = _pickCategory(categories);
        if (category != null) {
          final signals = await ThoughtsService.getSignals(l0Id: category.id);
          signal = _pickSignal(signals);
          if (signal != null) {
            final fetched = await ThoughtsService.listThoughts(
              l0Id: category.id,
              l1Id: signal.id,
            );
            if (fetched.isNotEmpty) {
              thoughts = fetched;
            }
          }
        }
      }

      thoughts ??= const <Thought>[];
      final assetMap = await _fetchAssetMap(thoughts);

      final pairedThoughts = <Thought>[];
      final pairedAssets = <ThoughtAsset?>[];
      for (final thought in thoughts) {
        pairedThoughts.add(thought);
        pairedAssets.add(_buildAssetForThought(thought, assetMap));
      }

      if (!mounted) return;
      setState(() {
        _signal = signal;
        _thoughts = pairedThoughts;
        _assetsByPosition = pairedAssets;
        _selectedThoughtIds.removeWhere(
          (id) => !pairedThoughts.any((t) => t.id == id),
        );
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<Map<String, ThoughtAsset>> _fetchAssetMap(
    List<Thought> thoughts,
  ) async {
    return {
      for (final t in thoughts)
        if (t.assetCode.trim().isNotEmpty)
          t.assetCode.trim(): _buildAssetForThought(t)!,
    };
  }

  ThoughtCategory? _pickCategory(List<ThoughtCategory> categories) {
    final wanted = widget.l0Slug.toLowerCase();
    for (final c in categories) {
      if (c.slug.toLowerCase() == wanted) return c;
    }
    return null;
  }

  ThoughtSignal? _pickSignal(List<ThoughtSignal> signals) {
    final wantedSlug = widget.signalSlug.toLowerCase();
    final wantedName = widget.signalNameFallback.toLowerCase();
    for (final s in signals) {
      if (s.slug.toLowerCase() == wantedSlug) return s;
    }
    for (final s in signals) {
      if (s.name.toLowerCase() == wantedName) return s;
    }
    return null;
  }

  Color get _accentColor {
    final hex = _signal?.themeColor;
    if (hex == null || hex.isEmpty) return widget.accentColor;
    return _parseHexColor(hex) ?? widget.accentColor;
  }

  static Color? _parseHexColor(String hex) {
    var s = hex.trim();
    if (s.startsWith('#')) s = s.substring(1);
    if (s.length == 3) {
      s = s.split('').map((c) => '$c$c').join();
    }
    if (s.length == 6) s = 'FF$s';
    if (s.length != 8) return null;
    final parsed = int.tryParse(s, radix: 16);
    return parsed == null ? null : Color(parsed);
  }

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedThoughtIds.contains(id)) {
        _selectedThoughtIds.remove(id);
      } else {
        _selectedThoughtIds.clear();
        _selectedThoughtIds.add(id);
      }
    });
  }

  void _handleContinue() {
    if (_selectedThoughtIds.isEmpty) return;

    final accent = _accentColor;
    AppState.context = widget.l0Slug;
    AppState.selectedEmotion = _signal?.name.isNotEmpty == true
        ? _signal!.name
        : widget.signalNameFallback;
    AppState.selectedEmotionColor = accent;
    AppState.selectedThoughtColor = accent;
    final selectedThoughts = _thoughts
        .where((t) => _selectedThoughtIds.contains(t.id))
        .map(_cardText)
        .toList(growable: false);
    AppState.selectedThoughtBattleCopies = {
      for (final thought in _thoughts.where(
        (t) => _selectedThoughtIds.contains(t.id),
      ))
        _cardText(thought): ThoughtBattleCopy(
          ground: thought.ground,
          reframe: thought.reframe,
          release: thought.release,
          takeAction: thought.takeAction,
          lottieUrl: thought.lottieUrl,
        ),
    };

    Navigator.push(
      context,
      buildResetSlideRoute(
        BattleHubFlowScreen(selectedThoughts: selectedThoughts),
      ),
    );
  }

  String _cardText(Thought thought) {
    final title = thought.title.trim();
    if (title.isNotEmpty) return title;
    final ground = thought.ground.trim();
    return ground.isEmpty ? '-' : ground;
  }

  @override
  Widget build(BuildContext context) {
    final accent = _accentColor;
    final hasSelection = _selectedThoughtIds.isNotEmpty;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Scaffold(
      backgroundColor: const Color(0xFFF9FAFB),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const SizedBox(height: 12),

            // Stepper Header (Step 2 of 5)
            ResetStepProgressHeader(
              currentStep: 2,
              totalSteps: 5,
              title: 'Identify the trigger',
              onBack: () => Navigator.pop(context),
            ),

            const SizedBox(height: 20),

            // 2-Column Grid (174 × 214 Aspect Ratio)
            Expanded(child: _buildBody(accent)),

            // Pinned Pill "Continue" Button
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomInset),
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    elevation: 0,
                    backgroundColor: hasSelection
                        ? const Color(0xFF14AE5C)
                        : const Color(0xFFD1D5DB),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                  onPressed: hasSelection ? _handleContinue : null,
                  child: Text(
                    'Continue',
                    style: GoogleFonts.dmSans(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(Color accent) {
    if (_loading && _thoughts.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: accent),
            const SizedBox(height: 16),
            Text(
              'Loading triggers...',
              style: GoogleFonts.dmSans(
                fontSize: 14,
                color: const Color(0xFF6B7280),
              ),
            ),
          ],
        ),
      );
    }
    if (_error != null && _thoughts.isEmpty) {
      return ApiErrorState(onRetry: _load);
    }
    if (_thoughts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.sentiment_neutral_rounded,
                size: 48,
                color: Color(0xFF9CA3AF),
              ),
              const SizedBox(height: 12),
              Text(
                'No triggers available yet',
                style: GoogleFonts.dmSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF374151),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Check back soon or choose another emotion.',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 14,
                  color: const Color(0xFF6B7280),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      physics: const BouncingScrollPhysics(),
      itemCount: _thoughts.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 16,
        childAspectRatio: 174 / 214, // Exact Figma dimension ratio
      ),
      itemBuilder: (context, index) {
        final thought = _thoughts[index];
        final asset = index < _assetsByPosition.length
            ? _assetsByPosition[index]
            : null;
        final isSelected = _selectedThoughtIds.contains(thought.id);
        return GestureDetector(
          onTap: () => _toggleSelection(thought.id),
          child: TriggerThoughtCard(
            text: _cardText(thought),
            asset: asset,
            isSelected: isSelected,
            accent: accent,
          ),
        );
      },
    );
  }
}

class TriggerThoughtCard extends StatelessWidget {
  final String text;
  final ThoughtAsset? asset;
  final bool isSelected;
  final Color accent;

  const TriggerThoughtCard({
    super.key,
    required this.text,
    required this.asset,
    required this.isSelected,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isSelected ? const Color(0xFF0088FF) : const Color(0xFFF3F4F6),
          width: isSelected ? 2.0 : 1.0,
        ),
      ),
      child: Column(
        children: [
          // Centered title in DM Sans with uniform fixed height so all cards match
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
            child: SizedBox(
              height: 56,
              child: Center(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF1C1C1E),
                    height: 1.25,
                    letterSpacing: 0,
                  ),
                ),
              ),
            ),
          ),
          // Character illustration resting at the bottom with stable sizing
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: 90,
                    height: 90,
                    child: _AssetView(asset: asset, accent: accent),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AssetView extends StatelessWidget {
  final ThoughtAsset? asset;
  final Color accent;

  const _AssetView({this.asset, required this.accent});

  @override
  Widget build(BuildContext context) {
    final a = asset;
    if (a != null && a.url.isNotEmpty) {
      switch (a.format) {
        case ThoughtAssetFormat.svg:
          return SvgPicture.network(
            a.url,
            fit: BoxFit.contain,
            placeholderBuilder: (_) => _buildLoadingPlaceholder(),
            errorBuilder: (_, __, ___) => _buildEmptyPlaceholder(),
          );
        case ThoughtAssetFormat.lottie:
          return Lottie.network(
            a.url,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _buildEmptyPlaceholder(),
          );
        case ThoughtAssetFormat.unknown:
          break;
      }
    }

    return _buildEmptyPlaceholder();
  }

  Widget _buildLoadingPlaceholder() {
    return Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          valueColor: AlwaysStoppedAnimation<Color>(
            accent.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyPlaceholder() {
    return Container(
      width: 60,
      height: 60,
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        shape: BoxShape.circle,
      ),
      child: const Icon(
        Icons.auto_awesome_rounded,
        size: 24,
        color: Color(0xFFD1D5DB),
      ),
    );
  }
}
