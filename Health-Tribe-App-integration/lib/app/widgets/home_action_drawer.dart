import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/search_meals_page.dart';

const String svgHeaderPlus =
    '''<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M12 4V20M4 12H20" stroke="#2D3142" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>''';

const String svgDrawerStory =
    '''<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M4.68 3H18.82C19.73 3 20.5 3.76 20.5 4.74V15.59C20.5 16.56 19.73 17.32 18.82 17.32H4.68C3.77 17.32 3 16.56 3 15.59V4.74C3 3.76 3.77 3 4.68 3Z" stroke="#2D3142" stroke-width="1.8"/><path d="M20.59 20.34H2.91C2.55 20.34 2.25 20.64 2.25 21.01C2.25 21.38 2.55 21.69 2.91 21.69H20.59C20.95 21.69 21.25 21.38 21.25 21.01C21.25 20.64 20.95 20.34 20.59 20.34Z" fill="#2D3142"/><path d="M10.4 6.19C10.58 6.19 10.77 6.25 10.92 6.35L15.21 9.09C15.59 9.34 15.81 9.64 15.81 10.17C15.81 10.69 15.59 10.99 15.21 11.24L10.92 13.98C10.77 14.08 10.59 14.14 10.4 14.14C9.87 14.14 9.47 13.78 9.47 13.06V7.27C9.47 6.55 9.87 6.19 10.4 6.19Z" stroke="#2D3142" stroke-width="1.2"/></svg>''';

const String svgDrawerPicture =
    '''<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><rect x="3" y="3" width="18" height="18" rx="4" stroke="#2D3142" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/><circle cx="8.5" cy="8.5" r="1.5" stroke="#2D3142" stroke-width="1.5"/><path d="M21 15.5L15.5 10L4 21" stroke="#2D3142" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/><path d="M14 14.5L17.5 11L21 14.5" stroke="#2D3142" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>''';

const String svgDrawerKlik =
    '''<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><circle cx="12" cy="12" r="8.5" stroke="#2D3142" stroke-width="1.8"/></svg>''';

const String svgDrawerFood =
    '''<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M3 19H21" stroke="#2D3142" stroke-width="1.8" stroke-linecap="round"/><path d="M4.5 16.5C4.5 12.36 7.86 9 12 9C16.14 9 19.5 12.36 19.5 16.5H4.5Z" stroke="#2D3142" stroke-width="1.8" stroke-linejoin="round"/><path d="M10 5.5C10 4.5 10.5 4 11 3.5" stroke="#2D3142" stroke-width="1.5" stroke-linecap="round"/><path d="M13.5 5.5C13.5 4.5 14 4 14.5 3.5" stroke="#2D3142" stroke-width="1.5" stroke-linecap="round"/></svg>''';

void openHomeActionDrawer(BuildContext context) {
  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    elevation: 0,
    barrierColor: Colors.black.withOpacity(0.4),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (bottomSheetContext) {
      return HomeActionDrawer(
        onStoryTap: () {
          Navigator.pop(bottomSheetContext);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CreateStoryPage()),
          );
        },
        onPictureTap: () {
          Navigator.pop(bottomSheetContext);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CreateStoryPage()),
          );
        },
        onKlikTap: () {
          Navigator.pop(bottomSheetContext);
          openFullCameraScreen(context);
        },
        onFoodTap: () {
          Navigator.pop(bottomSheetContext);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SearchMealsPage()),
          );
        },
      );
    },
  );
}

class HomeActionDrawer extends StatelessWidget {
  final VoidCallback onStoryTap;
  final VoidCallback onPictureTap;
  final VoidCallback onKlikTap;
  final VoidCallback onFoodTap;

  const HomeActionDrawer({
    super.key,
    required this.onStoryTap,
    required this.onPictureTap,
    required this.onKlikTap,
    required this.onFoodTap,
  });

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(16, 24, 16, 16 + bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildItem(
            svgString: svgDrawerStory,
            title: 'Story',
            onTap: onStoryTap,
          ),
          const Divider(height: 1, thickness: 0.8, color: Color(0xFFF1F3F5)),
          _buildItem(
            svgString: svgDrawerPicture,
            title: 'Picture',
            onTap: onPictureTap,
          ),
          const Divider(height: 1, thickness: 0.8, color: Color(0xFFF1F3F5)),
          _buildItem(
            svgString: svgDrawerKlik,
            title: 'Klik',
            onTap: onKlikTap,
          ),
          const Divider(height: 1, thickness: 0.8, color: Color(0xFFF1F3F5)),
          _buildItem(
            svgString: svgDrawerFood,
            title: 'Food',
            onTap: onFoodTap,
          ),
        ],
      ),
    );
  }

  Widget _buildItem({
    required String svgString,
    required String title,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Row(
            children: [
              SizedBox(
                width: 26,
                height: 26,
                child: Center(
                  child: SvgPicture.string(
                    svgString,
                    width: 22,
                    height: 22,
                    colorFilter: const ColorFilter.mode(
                      Color(0xFF2D3142),
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Text(
                title,
                style: GoogleFonts.dmSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF2D3142),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
