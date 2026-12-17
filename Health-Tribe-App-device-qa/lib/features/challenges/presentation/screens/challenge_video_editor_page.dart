import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_video_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_review_page.dart';

/// Screen for previewing the video, adjusting simulated trim/crop, selecting cover frames,
/// entering caption, and optionally tagging a challenge day.
class ChallengeVideoEditorPage extends StatefulWidget {
  final ChallengeVideoDraft draft;

  const ChallengeVideoEditorPage({
    super.key,
    required this.draft,
  });

  @override
  State<ChallengeVideoEditorPage> createState() =>
      _ChallengeVideoEditorPageState();
}

class _ChallengeVideoEditorPageState extends State<ChallengeVideoEditorPage> {
  late ChallengeVideoDraft _draft;
  late TextEditingController _captionController;

  // Local simulated video player state
  bool _isPlaying = false;
  double _currentPlaybackSeconds = 0.0;

  final List<String> _suggestedHashtags = [
    '#10kSteps',
    '#HealthTribe',
    '#DailyDiscipline',
    '#Transformation',
    '#KeepMoving',
  ];

  @override
  void initState() {
    super.initState();
    _draft = widget.draft;
    _captionController = TextEditingController(text: _draft.caption);
    _captionController.addListener(() {
      setState(() {
        _draft.caption = _captionController.text;
      });
    });
  }

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  void _togglePlayPause() {
    setState(() {
      _isPlaying = !_isPlaying;
      if (_isPlaying) {
        _currentPlaybackSeconds = _draft.trimStartSeconds;
      }
    });
  }

  void _setAspectRatio(String ratio) {
    setState(() {
      _draft.selectedAspectRatio = ratio;
    });
  }

  void _setCoverFrame(int index) {
    setState(() {
      _draft.selectedCoverFrameIndex = index;
    });
  }

  void _addHashtag(String tag) {
    final currentText = _captionController.text;
    if (currentText.contains(tag)) return;

    final newText = currentText.isEmpty ? tag : '$currentText $tag';
    _captionController.text = newText;
    _captionController.selection = TextSelection.fromPosition(
      TextPosition(offset: newText.length),
    );
  }

  void _navigateToReview() {
    if (!_draft.isValid) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChallengeVideoReviewPage(draft: _draft),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final video = _draft.video;
    if (video == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edit Video')),
        body: const Center(child: Text('No video selected.')),
      );
    }

    final totalDurationSec = video.duration.inSeconds.toDouble();
    final isValid = _draft.isValid;
    final validationError = _draft.validationError;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          key: const Key('editor_back_button'),
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              color: Color(0xFF1E293B), size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: Text(
          'Edit & Tag Story',
          style: GoogleFonts.dmSans(
            color: const Color(0xFF1E293B),
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      bottomNavigationBar: Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (validationError != null && _captionController.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    validationError,
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: const Color(0xFFE11D48),
                    ),
                  ),
                ),
              SizedBox(
                height: 52,
                width: double.infinity,
                child: ElevatedButton(
                  key: const Key('continue_to_review_button'),
                  onPressed: isValid ? _navigateToReview : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0FA958),
                    disabledBackgroundColor: const Color(0xFFCBD5E1),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    elevation: 0,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'Review Post',
                        style: GoogleFonts.dmSans(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(Icons.arrow_forward_rounded,
                          size: 20, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
        children: [
          // 1. Large Simulated Video Preview Region
          _buildVideoPlayerPreview(video),
          const SizedBox(height: 18),

          // 2. Crop / Aspect-Ratio Selector
          _buildAspectRatioSelector(),
          const SizedBox(height: 18),

          // 3. Simulated Trim Range Slider
          _buildTrimSection(totalDurationSec),
          const SizedBox(height: 18),

          // 4. Cover Frame Selector
          _buildCoverFrameSelector(video),
          const SizedBox(height: 20),

          // 5. Challenge Day Tagging Card
          _buildChallengeTaggingCard(),
          const SizedBox(height: 20),

          // 6. Caption Entry & Character Limit
          _buildCaptionField(),
          const SizedBox(height: 12),

          // 7. Suggested Hashtags
          _buildSuggestedHashtags(),
        ],
      ),
    );
  }

  // Simulated Player Preview with Play/Pause and Aspect Ratio Framing
  Widget _buildVideoPlayerPreview(MockChallengeVideo video) {
    double containerAspect;
    switch (_draft.selectedAspectRatio) {
      case '1:1':
        containerAspect = 1.0;
        break;
      case '16:9':
        containerAspect = 16 / 9;
        break;
      case '9:16':
      default:
        containerAspect = 9 / 12; // Adjusted for screen fit
    }

    return Container(
      key: const Key('video_preview_region'),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: AspectRatio(
          aspectRatio: containerAspect,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Background Gradient Representation
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      video.themeColor.withOpacity(0.85),
                      const Color(0xFF0F172A),
                    ],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),

              // Watermark / Framing Grid
              Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      video.icon,
                      size: 48,
                      color: Colors.white.withOpacity(0.85),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      video.title,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.dmSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _draft.selectedCoverFrameLabel,
                      style: GoogleFonts.dmSans(
                        fontSize: 11.5,
                        color: Colors.white.withOpacity(0.75),
                      ),
                    ),
                  ],
                ),
              ),

              // Play / Pause Overlay Button
              Center(
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const Key('preview_play_pause_button'),
                    onTap: _togglePlayPause,
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.5),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white.withOpacity(0.6), width: 1.5),
                      ),
                      child: Icon(
                        _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 34,
                      ),
                    ),
                  ),
                ),
              ),

              // Top Badges
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.6),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'Ratio: ${_draft.selectedAspectRatio}',
                    style: GoogleFonts.dmSans(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),

              Positioned(
                top: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.6),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _isPlaying ? 'Playing Preview' : 'Paused',
                    style: GoogleFonts.dmSans(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: _isPlaying ? const Color(0xFF34D399) : Colors.white,
                    ),
                  ),
                ),
              ),

              // Bottom Progress Bar & Duration
              Positioned(
                bottom: 12,
                left: 16,
                right: 16,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _isPlaying ? '0:15' : '0:00',
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          video.formattedDuration,
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withOpacity(0.8),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: _isPlaying ? 0.33 : 0.0,
                        minHeight: 4,
                        backgroundColor: Colors.white.withOpacity(0.3),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFF0FA958)),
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

  // Aspect-Ratio Selector
  Widget _buildAspectRatioSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.crop_rounded, size: 18, color: Color(0xFF1E293B)),
            const SizedBox(width: 6),
            Text(
              'Crop / Aspect Ratio',
              style: GoogleFonts.dmSans(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF1E293B),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _buildRatioChip('9:16 (Story)', '9:16'),
            const SizedBox(width: 8),
            _buildRatioChip('1:1 (Square)', '1:1'),
            const SizedBox(width: 8),
            _buildRatioChip('16:9 (Landscape)', '16:9'),
          ],
        ),
      ],
    );
  }

  Widget _buildRatioChip(String label, String ratio) {
    final isSelected = _draft.selectedAspectRatio == ratio;
    return Expanded(
      child: InkWell(
        key: Key('ratio_chip_$ratio'),
        onTap: () => _setAspectRatio(ratio),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0FA958) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? const Color(0xFF0FA958)
                  : const Color(0xFFCBD5E1),
            ),
          ),
          child: Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 11.5,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? Colors.white : const Color(0xFF334155),
            ),
          ),
        ),
      ),
    );
  }

  // Trim Range Slider & Honest Disclosure
  Widget _buildTrimSection(double totalDurationSec) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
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
                    const Icon(Icons.content_cut_rounded,
                        size: 17, color: Color(0xFF1E293B)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Simulated Trim Range',
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _draft.formattedTrimRange,
                  style: GoogleFonts.dmSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F766E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          RangeSlider(
            key: const Key('trim_range_slider'),
            values: RangeValues(_draft.trimStartSeconds, _draft.trimEndSeconds),
            min: 0.0,
            max: totalDurationSec,
            divisions: totalDurationSec > 0 ? totalDurationSec.round() : 1,
            activeColor: const Color(0xFF0FA958),
            inactiveColor: const Color(0xFFE2E8F0),
            onChanged: (values) {
              if (values.end - values.start >= 3.0) {
                setState(() {
                  _draft.trimStartSeconds = values.start;
                  _draft.trimEndSeconds = values.end;
                });
              }
            },
          ),
          Text(
            'Preview only. The raw video file will not be modified or re-encoded.',
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontStyle: FontStyle.italic,
              color: const Color(0xFF94A3B8),
            ),
          ),
        ],
      ),
    );
  }

  // Cover Frame Selector
  Widget _buildCoverFrameSelector(MockChallengeVideo video) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.image_outlined,
                size: 18, color: Color(0xFF1E293B)),
            const SizedBox(width: 6),
            Text(
              'Select Cover Frame',
              style: GoogleFonts.dmSans(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF1E293B),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 72,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: video.coverFrameLabels.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final label = video.coverFrameLabels[index];
              final isSelected = _draft.selectedCoverFrameIndex == index;

              return InkWell(
                key: Key('cover_frame_tile_$index'),
                onTap: () => _setCoverFrame(index),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 100,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFFE8FDF0)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSelected
                          ? const Color(0xFF0FA958)
                          : const Color(0xFFCBD5E1),
                      width: isSelected ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.photo_size_select_actual_outlined,
                        size: 20,
                        color: isSelected
                            ? const Color(0xFF0FA958)
                            : const Color(0xFF64748B),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 10,
                          fontWeight:
                              isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected
                              ? const Color(0xFF065F46)
                              : const Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // Challenge Day Tagging Section
  Widget _buildChallengeTaggingCard() {
    final isTagged = _draft.isChallengeTagged;
    final currentDay = _draft.challengeDay ?? 8;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isTagged ? const Color(0xFFB7F1CD) : const Color(0xFFE2E8F0),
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
                        color: const Color(0xFFE8FDF0),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.emoji_events_rounded,
                        color: Color(0xFF0FA958),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Tag Challenge Day',
                            style: GoogleFonts.dmSans(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF1E293B),
                            ),
                          ),
                          Text(
                            'Optional challenge progress milestone',
                            style: GoogleFonts.dmSans(
                              fontSize: 11.5,
                              color: const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                key: const Key('tag_challenge_switch'),
                value: isTagged,
                activeColor: const Color(0xFF0FA958),
                onChanged: (val) {
                  setState(() {
                    _draft.isChallengeTagged = val;
                  });
                },
              ),
            ],
          ),

          if (isTagged) ...[
            const Divider(height: 24, color: Color(0xFFF1F5F9)),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    _draft.challengeTitle ?? '30-Day 10,000 Steps Challenge',
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF334155),
                    ),
                  ),
                ),
                // Challenge Day Selector Dropdown
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      key: const Key('challenge_day_dropdown'),
                      value: currentDay,
                      items: List.generate(30, (i) => i + 1).map((d) {
                        return DropdownMenuItem<int>(
                          value: d,
                          child: Text(
                            'Day $d',
                            style: GoogleFonts.dmSans(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF1E293B),
                            ),
                          ),
                        );
                      }).toList(),
                      onChanged: (newDay) {
                        if (newDay != null) {
                          setState(() {
                            _draft.challengeDay = newDay;
                          });
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Policy Notice
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline_rounded,
                      color: Color(0xFFD97706), size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Posting a story does not mark Day $currentDay as verified or complete the 10,000-step target. Step counts are tracked solely via your pedometer records.',
                      style: GoogleFonts.dmSans(
                        fontSize: 11,
                        color: const Color(0xFF92400E),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // Caption Input Field
  Widget _buildCaptionField() {
    final currentLength = _captionController.text.length;
    final isOverLimit = currentLength > ChallengeVideoDraft.maxCaptionLength;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Caption',
              style: GoogleFonts.dmSans(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF1E293B),
              ),
            ),
            Text(
              '$currentLength / ${ChallengeVideoDraft.maxCaptionLength}',
              key: const Key('caption_character_counter'),
              style: GoogleFonts.dmSans(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isOverLimit
                    ? const Color(0xFFE11D48)
                    : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('caption_input_field'),
          controller: _captionController,
          maxLines: 3,
          maxLength: ChallengeVideoDraft.maxCaptionLength,
          buildCounter: (_, {required currentLength, required isFocused, maxLength}) =>
              null, // Handled above
          style: GoogleFonts.dmSans(fontSize: 14, color: const Color(0xFF1E293B)),
          decoration: InputDecoration(
            hintText: 'Share how your workout felt today or leave an encouraging note for the Tribe...',
            hintStyle: GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF94A3B8)),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFF0FA958), width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  // Suggested Hashtag Chips
  Widget _buildSuggestedHashtags() {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: _suggestedHashtags.map((tag) {
        return InkWell(
          onTap: () => _addHashtag(tag),
          borderRadius: BorderRadius.circular(99),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: Text(
              tag,
              style: GoogleFonts.dmSans(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF475569),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}
