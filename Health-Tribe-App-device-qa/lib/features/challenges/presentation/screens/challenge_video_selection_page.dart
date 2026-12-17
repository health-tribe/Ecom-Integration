import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_editor_page.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_video_mock_service.dart';

/// Screen allowing users to select a mock video for sharing challenge progress.
/// Frontend-only: uses deterministic mock videos and does not require camera or storage permissions.
class ChallengeVideoSelectionPage extends StatefulWidget {
  final String? challengeId;
  final String? challengeTitle;
  final int? currentDayNumber;

  const ChallengeVideoSelectionPage({
    super.key,
    this.challengeId,
    this.challengeTitle,
    this.currentDayNumber,
  });

  @override
  State<ChallengeVideoSelectionPage> createState() =>
      _ChallengeVideoSelectionPageState();
}

class _ChallengeVideoSelectionPageState
    extends State<ChallengeVideoSelectionPage> {
  MockChallengeVideo? _selectedVideo;
  final List<MockChallengeVideo> _availableVideos =
      ChallengeVideoMockService.getMockVideos();

  void _onVideoSelected(MockChallengeVideo video) {
    setState(() {
      _selectedVideo = video;
    });
  }

  void _showVideoPickerModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Choose Video',
                  style: GoogleFonts.dmSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Select a recording for your challenge proof.',
                  style: GoogleFonts.dmSans(
                    fontSize: 12.5,
                    color: const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 16),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.5,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _availableVideos.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final video = _availableVideos[index];
                      final isSelected = _selectedVideo?.id == video.id;
                      return _buildModalVideoTile(video, isSelected, () {
                        Navigator.pop(ctx);
                        _onVideoSelected(video);
                      });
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

  Widget _buildModalVideoTile(
      MockChallengeVideo video, bool isSelected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFE8FDF0) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected
                ? const Color(0xFF0FA958)
                : const Color(0xFFE2E8F0),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: video.themeColor.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(video.icon, color: video.themeColor, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    style: GoogleFonts.dmSans(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${video.formattedDuration} • ${video.aspectRatio} • ${video.fileSize}',
                    style: GoogleFonts.dmSans(
                      fontSize: 11.5,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            if (isSelected)
              const Icon(Icons.check_circle_rounded,
                  color: Color(0xFF0FA958), size: 22)
            else
              const Icon(Icons.arrow_forward_ios_rounded,
                  color: Color(0xFF94A3B8), size: 14),
          ],
        ),
      ),
    );
  }

  void _onContinue() {
    if (_selectedVideo == null) return;

    final draft = ChallengeVideoDraft(
      video: _selectedVideo,
      challengeId: widget.challengeId ?? '30-day-10k-steps',
      challengeTitle:
          widget.challengeTitle ?? '30-Day 10,000 Steps Challenge',
      challengeDay: widget.currentDayNumber ?? 8,
      isChallengeTagged: true,
      caption: 'Day ${widget.currentDayNumber ?? 8} workout check-in! Keeping the momentum strong with the Tribe. 🔥 #10kSteps',
      trimStartSeconds: 0.0,
      trimEndSeconds: _selectedVideo!.duration.inSeconds.toDouble(),
      selectedAspectRatio: '9:16',
      selectedCoverFrameIndex: 0,
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChallengeVideoEditorPage(draft: draft),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSelection = _selectedVideo != null;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          key: const Key('video_selection_back_button'),
          icon: const Icon(Icons.close_rounded,
              color: Color(0xFF1E293B), size: 24),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: Text(
          'Share Progress',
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
          child: SizedBox(
            height: 52,
            child: ElevatedButton(
              key: const Key('continue_to_editor_button'),
              onPressed: hasSelection ? _onContinue : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0FA958),
                disabledBackgroundColor: const Color(0xFFCBD5E1),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      'Continue to Edit',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.arrow_forward_rounded,
                      size: 19, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          // Header Text
          Text(
            'Share Your Transformation',
            style: GoogleFonts.dmSans(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF1E293B),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Post a video check-in to inspire your Tribe members during the 30-Day Challenge.',
            style: GoogleFonts.dmSans(
              fontSize: 13,
              color: const Color(0xFF64748B),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),

          // Media Selection Area (Empty State vs Selected State)
          if (!hasSelection)
            _buildEmptySelectionState()
          else
            _buildSelectedVideoHero(),

          const SizedBox(height: 20),

          // Choose Video Action Button
          SizedBox(
            height: 48,
            child: OutlinedButton(
              key: const Key('choose_video_button'),
              onPressed: _showVideoPickerModal,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFF0FA958), width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                backgroundColor: const Color(0xFFE8FDF0).withOpacity(0.5),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.video_library_rounded,
                      color: Color(0xFF0FA958), size: 20),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      hasSelection ? 'Choose Different Video' : 'Choose Video (Gallery)',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0FA958),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 24),

          // Available Mock Samples List on-screen for direct tap
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Available Workout Videos',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${_availableVideos.length} items',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  color: const Color(0xFF64748B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          ..._availableVideos.map((video) {
            final isSelected = _selectedVideo?.id == video.id;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _buildVideoSelectionCard(video, isSelected),
            );
          }),
        ],
      ),
    );
  }

  // Empty State Widget when no video has been chosen yet
  Widget _buildEmptySelectionState() {
    return Container(
      key: const Key('video_selection_empty_state'),
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFFCBD5E1),
          style: BorderStyle.solid,
          width: 1.5,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.videocam_outlined,
              size: 32,
              color: Color(0xFF94A3B8),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'No Video Selected',
            style: GoogleFonts.dmSans(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF334155),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Select a mock transformation recording below to preview, trim, and tag with your challenge day.',
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              fontSize: 12.5,
              color: const Color(0xFF64748B),
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  // Hero Card for Selected Video
  Widget _buildSelectedVideoHero() {
    final video = _selectedVideo!;

    return Container(
      key: const Key('selected_video_preview_card'),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF0FA958), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Video Graphic Container
          Container(
            height: 180,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  video.themeColor.withOpacity(0.9),
                  video.themeColor.withOpacity(0.7),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.25),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 36,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Tap Continue to Edit',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.timer_outlined,
                            color: Colors.white, size: 13),
                        const SizedBox(width: 4),
                        Text(
                          video.formattedDuration,
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  bottom: 12,
                  left: 14,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.35),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      video.aspectRatio,
                      style: GoogleFonts.dmSans(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Metadata Details
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        video.title,
                        style: GoogleFonts.dmSans(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                    const Icon(Icons.check_circle_rounded,
                        color: Color(0xFF0FA958), size: 22),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  video.description,
                  style: GoogleFonts.dmSans(
                    fontSize: 12.5,
                    color: const Color(0xFF64748B),
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    _buildMetaPill(Icons.aspect_ratio_rounded, video.resolution),
                    _buildMetaPill(Icons.data_usage_rounded, video.fileSize),
                    _buildMetaPill(Icons.timelapse_rounded, '${video.duration.inSeconds} seconds'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaPill(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: const Color(0xFF64748B)),
        const SizedBox(width: 4),
        Text(
          text,
          style: GoogleFonts.dmSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF475569),
          ),
        ),
      ],
    );
  }

  Widget _buildVideoSelectionCard(MockChallengeVideo video, bool isSelected) {
    return InkWell(
      key: Key('mock_video_tile_${video.id}'),
      onTap: () => _onVideoSelected(video),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFE8FDF0) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? const Color(0xFF0FA958) : const Color(0xFFE2E8F0),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: video.themeColor.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(video.icon, color: video.themeColor, size: 24),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${video.formattedDuration} • ${video.aspectRatio} • ${video.fileSize}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isSelected ? const Color(0xFF0FA958) : Colors.transparent,
                border: Border.all(
                  color: isSelected ? const Color(0xFF0FA958) : const Color(0xFFCBD5E1),
                  width: 1.5,
                ),
              ),
              child: isSelected
                  ? const Icon(Icons.check, size: 14, color: Colors.white)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
