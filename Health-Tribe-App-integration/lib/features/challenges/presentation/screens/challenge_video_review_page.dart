import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_video_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_video_success_page.dart';

/// Screen allowing users to review their story post before local mock submission.
class ChallengeVideoReviewPage extends StatefulWidget {
  final ChallengeVideoDraft draft;

  const ChallengeVideoReviewPage({
    super.key,
    required this.draft,
  });

  @override
  State<ChallengeVideoReviewPage> createState() =>
      _ChallengeVideoReviewPageState();
}

class _ChallengeVideoReviewPageState extends State<ChallengeVideoReviewPage> {
  bool _isSubmitting = false;

  void _showAudiencePicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final currentAudience = widget.draft.audience;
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
                      color: Colors.black26,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Map Story Destinations',
                  style: GoogleFonts.dmSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Choose where your challenge progress story will be mapped.',
                  style: GoogleFonts.dmSans(
                    fontSize: 12.5,
                    color: const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 16),
                ListTile(
                  leading: const Icon(Icons.public_rounded, color: Color(0xFF0FA958)),
                  title: Text('Feed, Friends & Challenge (Everyone)',
                      style: GoogleFonts.dmSans(fontWeight: FontWeight.w600, fontSize: 14)),
                  subtitle: Text('Mapped across Challenges tab, Community Feed, and Friends stream',
                      style: GoogleFonts.dmSans(fontSize: 11.5, color: const Color(0xFF64748B))),
                  trailing: currentAudience.toLowerCase().contains('everyone') ||
                          currentAudience.toLowerCase().contains('feed')
                      ? const Icon(Icons.check_circle_rounded, color: Color(0xFF0FA958))
                      : null,
                  onTap: () {
                    setState(() {
                      widget.draft.audience = 'Feed, Friends & Challenge';
                    });
                    Navigator.pop(ctx);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.people_alt_rounded, color: Color(0xFF0284C7)),
                  title: Text('Friends & Challenge',
                      style: GoogleFonts.dmSans(fontWeight: FontWeight.w600, fontSize: 14)),
                  subtitle: Text('Visible to friends and challenge participants only',
                      style: GoogleFonts.dmSans(fontSize: 11.5, color: const Color(0xFF64748B))),
                  trailing: currentAudience == 'Friends & Challenge'
                      ? const Icon(Icons.check_circle_rounded, color: Color(0xFF0FA958))
                      : null,
                  onTap: () {
                    setState(() {
                      widget.draft.audience = 'Friends & Challenge';
                    });
                    Navigator.pop(ctx);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.military_tech_rounded, color: Color(0xFFD97706)),
                  title: Text('Challenge Only',
                      style: GoogleFonts.dmSans(fontWeight: FontWeight.w600, fontSize: 14)),
                  subtitle: Text('Mapped strictly to this challenge',
                      style: GoogleFonts.dmSans(fontSize: 11.5, color: const Color(0xFF64748B))),
                  trailing: currentAudience == 'Challenge Only'
                      ? const Icon(Icons.check_circle_rounded, color: Color(0xFF0FA958))
                      : null,
                  onTap: () {
                    setState(() {
                      widget.draft.audience = 'Challenge Only';
                    });
                    Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _submitPost() async {
    setState(() {
      _isSubmitting = true;
    });

    // Simulate smooth local transition
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;

    final submittedStory =
        ChallengeVideoMockService.submitMockStory(widget.draft);

    // Map story to storyProvider across Challenges, Feed, and Friends
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      final bool mapToChallenges = widget.draft.isChallengeTagged;
      final String audLower = widget.draft.audience.toLowerCase();
      final bool mapToFeed = audLower.contains('everyone') || audLower.contains('feed');
      final bool mapToFriends = audLower.contains('friend') || audLower.contains('everyone');

      final newStoryPost = StoryPost(
        id: submittedStory.id,
        authorName: 'You',
        imageUrls: [
          'https://images.unsplash.com/photo-1552674605-db6ffd4facb5?auto=format&fit=crop&w=1080&q=80',
        ],
        caption: widget.draft.caption,
        audience: mapToFeed ? 'discover' : 'friends',
        challengeTitle: widget.draft.challengeTitle ?? '30-Day Challenge',
        challengeId: widget.draft.challengeId ?? 'mock-30-day',
        createdAt: DateTime.now(),
      );

      container.read(storyProvider.notifier).insertPublishedPost(
        newStoryPost,
        newStoryPost.audience,
        mapToChallenges: mapToChallenges,
        mapToFeed: mapToFeed,
        mapToFriends: mapToFriends,
      );
    } catch (_) {
      // Safely ignore if no ProviderScope exists (e.g. in isolated unit tests)
    }

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => ChallengeVideoSuccessPage(story: submittedStory),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final video = draft.video;

    if (video == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Review Post')),
        body: const Center(child: Text('Draft is empty.')),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          key: const Key('review_edit_back_button'),
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              color: Color(0xFF1E293B), size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: Text(
          'Review Story Post',
          style: GoogleFonts.dmSans(
            color: const Color(0xFF1E293B),
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('review_cancel_button'),
            onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
            child: Text(
              'Cancel',
              style: GoogleFonts.dmSans(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF64748B),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 52,
            child: ElevatedButton(
              key: const Key('post_to_stories_button'),
              onPressed: _isSubmitting ? null : _submitPost,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0FA958),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
              ),
              child: _isSubmitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.send_rounded,
                            size: 19, color: Colors.white),
                        const SizedBox(width: 8),
                        Text(
                          'Post to Stories',
                          style: GoogleFonts.dmSans(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
        children: [
          // 1. Post Preview Card (Video + Caption)
          _buildPostPreviewCard(video, draft),
          const SizedBox(height: 16),

          // 2. Challenge & Day Tag Details
          _buildChallengeTagSummary(draft),
          const SizedBox(height: 16),

          // 3. Technical & Editing Specifications Summary
          _buildEditingSummaryCard(video, draft),
          const SizedBox(height: 16),

          // 4. Strict Pedometer Independence Disclaimer
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.verified_user_outlined,
                    color: Color(0xFFD97706), size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Step Tracking Integrity',
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF92400E),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Submitting a progress video is for social inspiration and does not verify or alter your 10,000 steps record. Unverified days remain unverified until pedometer synchronization.',
                        style: GoogleFonts.dmSans(
                          fontSize: 11.5,
                          color: const Color(0xFFB45309),
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Combined Post Preview Card
  Widget _buildPostPreviewCard(MockChallengeVideo video, ChallengeVideoDraft draft) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Simulated Video Header Banner
          Container(
            height: 150,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  video.themeColor.withOpacity(0.9),
                  const Color(0xFF1E293B),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(video.icon, color: Colors.white, size: 40),
                      const SizedBox(height: 6),
                      Text(
                        video.title,
                        style: GoogleFonts.dmSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        draft.selectedCoverFrameLabel,
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          color: Colors.white.withOpacity(0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  bottom: 10,
                  right: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.6),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Ratio: ${draft.selectedAspectRatio}',
                      style: GoogleFonts.dmSans(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Caption Section
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: const Color(0xFFE8FDF0),
                      child: Text(
                        'You',
                        style: GoogleFonts.dmSans(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF0FA958),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Tribe Member',
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: _showAudiencePicker,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              draft.audience,
                              style: GoogleFonts.dmSans(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF475569),
                              ),
                            ),
                            const SizedBox(width: 3),
                            const Icon(Icons.arrow_drop_down_rounded, size: 14, color: Color(0xFF475569)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  draft.caption,
                  key: const Key('review_caption_text'),
                  style: GoogleFonts.dmSans(
                    fontSize: 13.5,
                    color: const Color(0xFF334155),
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Challenge Tagging Summary
  Widget _buildChallengeTagSummary(ChallengeVideoDraft draft) {
    final isTagged = draft.isChallengeTagged;

    return Container(
      key: const Key('review_challenge_tag_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isTagged ? const Color(0xFFB7F1CD) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isTagged ? const Color(0xFFE8FDF0) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isTagged ? Icons.emoji_events_rounded : Icons.label_off_rounded,
              color: isTagged ? const Color(0xFF0FA958) : const Color(0xFF94A3B8),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isTagged ? 'Tagged Challenge' : 'No Challenge Tagged',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isTagged ? const Color(0xFF0FA958) : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isTagged
                      ? '${draft.challengeTitle ?? "30-Day Challenge"} • Day ${draft.challengeDay ?? 8}'
                      : 'General Community Story',
                  key: const Key('review_tagged_challenge_title'),
                  style: GoogleFonts.dmSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Technical & Editing Selections Summary
  Widget _buildEditingSummaryCard(MockChallengeVideo video, ChallengeVideoDraft draft) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Simulated Edits Summary',
            style: GoogleFonts.dmSans(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 12),
          _buildSpecRow('Aspect Ratio', draft.selectedAspectRatio),
          const Divider(height: 16, color: Color(0xFFF1F5F9)),
          _buildSpecRow('Trim Range', draft.formattedTrimRange),
          const Divider(height: 16, color: Color(0xFFF1F5F9)),
          _buildSpecRow('Cover Frame', draft.selectedCoverFrameLabel),
          const Divider(height: 16, color: Color(0xFFF1F5F9)),
          _buildSpecRow('Mock File Size', video.fileSize),
        ],
      ),
    );
  }

  Widget _buildSpecRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF64748B),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
        ),
      ],
    );
  }
}
