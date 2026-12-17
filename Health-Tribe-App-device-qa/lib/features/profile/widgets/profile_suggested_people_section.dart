import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart'
    show SuggestedUser;
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/community/presentation/screens/find_your_people_page.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';

class ProfileSuggestedPeopleSection extends StatelessWidget {
  final bool isLoading;
  final List<SuggestedUser> suggestedPeople;
  final VoidCallback? onClose;

  const ProfileSuggestedPeopleSection({
    super.key,
    required this.isLoading,
    required this.suggestedPeople,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Find your people',
                    style: GoogleFonts.dmSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF242424),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const FindYourPeoplePage(),
                    ),
                  ),
                  child: Text(
                    'View All',
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF585858),
                    ),
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    tooltip: 'Close find friends',
                    onPressed: onClose,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 19),
                    color: const Color(0xFF777777),
                  ),
              ],
            ),
          ),
          if (isLoading)
            const SizedBox(
              height: 116,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (suggestedPeople.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Text(
                'No suggestions right now. Tap View All to discover people.',
                style: TextStyle(color: Color(0xFF777777), fontSize: 13),
              ),
            )
          else
            SizedBox(
              height: 162,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: suggestedPeople.length,
                itemBuilder: (context, index) =>
                    _SuggestedUserCard(person: suggestedPeople[index]),
              ),
            ),
        ],
      ),
    );
  }
}

class _SuggestedUserCard extends ConsumerWidget {
  final SuggestedUser person;

  const _SuggestedUserCard({required this.person});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followState = ref.watch(followProvider);
    final buttonState = followState.getButtonState(person.id);

    final isFollowing = buttonState == FollowButtonState.following;
    final isRequested = buttonState == FollowButtonState.requested;

    final label = isRequested
        ? 'Requested'
        : (isFollowing ? 'Following' : 'Follow');

    final bgColor = isFollowing
        ? const Color(0xFFE9ECEF)
        : (isRequested ? const Color(0xFFF1F3F5) : const Color(0xFF1CB162));

    final textColor = isFollowing
        ? const Color(0xFF495057)
        : (isRequested ? const Color(0xFF6C757D) : Colors.white);

    final hasAvatar = person.avatarUrl != null && person.avatarUrl!.isNotEmpty;

    return Container(
      width: 108,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF9F9F9),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEEEEEE)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => UserProfilePage(
                    userId: person.id,
                    userName: person.name,
                    avatarUrl: person.avatarUrl,
                    initialIsFollowing: isFollowing,
                  ),
                ),
              );
            },
            borderRadius: BorderRadius.circular(12),
            child: Column(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF1CB162).withOpacity(0.1),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: hasAvatar
                      ? AuthenticatedCachedImage(
                          imageUrl: person.avatarUrl!,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => Center(
                            child: Text(
                              person.name.isNotEmpty
                                  ? person.name[0].toUpperCase()
                                  : '',
                              style: const TextStyle(
                                color: Color(0xFF1CB162),
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        )
                      : Center(
                          child: Text(
                            person.name.isNotEmpty
                                ? person.name[0].toUpperCase()
                                : '',
                            style: const TextStyle(
                              color: Color(0xFF1CB162),
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ),
                ),
                const SizedBox(height: 6),
                Text(
                  person.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF242424),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 86,
            height: 28,
            child: ElevatedButton(
              onPressed: () async {
                try {
                  await ref
                      .read(followProvider.notifier)
                      .toggleFollow(person.id);
                } catch (e) {
                  debugPrint('Suggested follow toggle error: $e');
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: bgColor,
                foregroundColor: textColor,
                elevation: 0,
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
