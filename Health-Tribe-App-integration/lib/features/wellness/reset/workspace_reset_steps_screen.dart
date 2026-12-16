import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/wellness/reset/EmotionPage.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';

const String _workspaceStepsCardSvg = '''<svg width="393" height="145" viewBox="0 0 393 145" fill="none" xmlns="http://www.w3.org/2000/svg">
<path d="M-42 204.856C-42 317.996 64.7801 409.713 196.5 409.713C328.22 409.713 435 317.996 435 204.856C435 91.7174 328.22 0 196.5 0C64.7801 0 -42 91.7174 -42 204.856Z" fill="#14AE5C"/>
<path d="M236.946 32.4643C225.275 28.3275 213.357 37.7967 210.345 53.5735C207.351 69.3503 214.418 85.4189 226.109 89.3945C237.723 93.3419 249.508 83.8753 252.483 68.2111C255.458 52.5469 248.523 36.5705 236.946 32.4643Z" fill="#1F2633"/>
<path d="M168.742 32.4643C157.07 28.3275 145.152 37.7967 142.14 53.5735C139.146 69.3503 146.214 85.4189 157.904 89.3945C169.518 93.3419 181.304 83.8753 184.278 68.2111C187.253 52.5469 180.318 36.5705 168.742 32.4643Z" fill="#1F2633"/>
<path d="M114.173 88.7145C177 138.713 216 138.713 280.995 88.7145" stroke="#1F2633" stroke-width="6" stroke-linecap="round"/>
<path d="M209.779 31.4937C226.642 13.0989 239.466 13.099 253.051 27.2192" stroke="#1F2633" stroke-width="4" stroke-linecap="round"/>
<path d="M141.574 31.4937C158.437 13.0989 171.262 13.099 184.846 27.2192" stroke="#1F2633" stroke-width="4" stroke-linecap="round"/>
<path d="M283.767 79.8894C283.622 78.1368 282.262 76.8997 280.73 77.1264C279.198 77.353 278.075 78.9575 278.221 80.7102L280.994 80.2998L283.767 79.8894ZM287.735 94.9745C289.119 95.6913 290.785 94.9627 291.457 93.3474C292.128 91.732 291.549 89.8415 290.165 89.1248L288.95 92.0496L287.735 94.9745ZM280.994 80.2998L278.221 80.7102C278.498 84.044 279.124 86.9077 280.769 89.3625C282.375 91.7606 284.722 93.4151 287.735 94.9745L288.95 92.0496L290.165 89.1248C287.402 87.6945 286.026 86.5463 285.227 85.353C284.465 84.2164 284.001 82.7 283.767 79.8894L280.994 80.2998Z" fill="#1F2633"/>
<path d="M111.399 79.8894C111.545 78.1367 112.905 76.8997 114.436 77.1263C115.968 77.3529 117.092 78.9575 116.946 80.7101L114.173 80.2997L111.399 79.8894ZM107.432 94.9745C106.047 95.6912 104.381 94.9627 103.71 93.3473C103.039 91.7319 103.617 89.8414 105.002 89.1247L106.217 92.0496L107.432 94.9745ZM114.173 80.2997L116.946 80.7101C116.669 84.0439 116.043 86.9076 114.398 89.3624C112.791 91.7605 110.444 93.4151 107.432 94.9745L106.217 92.0496L105.002 89.1247C107.765 87.6944 109.14 86.5463 109.94 85.3529C110.701 84.2163 111.166 82.6999 111.399 79.8894L114.173 80.2997Z" fill="#1F2633"/>
<ellipse cx="8.07061" cy="11.4491" rx="8.07061" ry="11.4491" transform="matrix(0.83128 0.555854 -0.446139 0.894964 96.8684 62.1503)" fill="#0B6234"/>
<ellipse cx="8.07061" cy="11.4491" rx="8.07061" ry="11.4491" transform="matrix(0.83128 -0.555854 0.446139 0.894964 284.88 71.1226)" fill="#0B6234"/>
</svg>''';

const String _relationshipStepsCardSvg = '''<svg width="393" height="145" viewBox="0 0 393 145" fill="none" xmlns="http://www.w3.org/2000/svg">
<path d="M-42 204.856C-42 317.996 64.7801 409.713 196.5 409.713C328.22 409.713 435 317.996 435 204.856C435 91.7174 328.22 0 196.5 0C64.7801 0 -42 91.7174 -42 204.856Z" fill="#FB3748"/>
<path d="M162.473 38C159.238 38 155.897 39.5098 152.698 42.3767C149.499 39.5098 146.158 38 142.924 38C134.589 38 127.818 44.4633 127.818 52.4193C127.818 62.8861 137.557 73.4207 152.076 78.6117C152.272 78.6795 152.485 78.7134 152.698 78.7134C152.912 78.7134 153.125 78.6795 153.32 78.6117C167.822 73.4207 177.579 62.9031 177.579 52.4193C177.579 44.4633 170.808 38 162.473 38Z" fill="#1F2633"/>
<path d="M253.845 39.7431C250.647 39.7431 247.343 41.236 244.18 44.0707C241.017 41.236 237.713 39.7431 234.515 39.7431C226.274 39.7431 219.578 46.1339 219.578 54.0008C219.578 64.3501 229.208 74.7666 243.565 79.8994C243.758 79.9665 243.969 80 244.18 80C244.391 80 244.602 79.9665 244.795 79.8994C259.134 74.7666 268.781 64.3669 268.781 54.0008C268.781 46.1339 262.086 39.7431 253.845 39.7431Z" fill="#1F2633"/>
<path d="M114.173 88.7145C177 138.713 216 138.713 280.995 88.7145" stroke="#1F2633" stroke-width="6" stroke-linecap="round"/>
<path d="M283.767 79.8894C283.622 78.1368 282.262 76.8997 280.73 77.1264C279.198 77.353 278.075 78.9575 278.221 80.7102L280.994 80.2998L283.767 79.8894ZM287.735 94.9745C289.119 95.6913 290.785 94.9627 291.457 93.3474C292.128 91.732 291.549 89.8415 290.165 89.1248L288.95 92.0496L287.735 94.9745ZM280.994 80.2998L278.221 80.7102C278.498 84.044 279.124 86.9077 280.769 89.3625C282.375 91.7606 284.722 93.4151 287.735 94.9745L288.95 92.0496L290.165 89.1248C287.402 87.6945 286.026 86.5463 285.227 85.353C284.465 84.2164 284.001 82.7 283.767 79.8894L280.994 80.2998Z" fill="#1F2633"/>
<path d="M111.399 79.8894C111.545 78.1367 112.905 76.8997 114.436 77.1263C115.968 77.3529 117.092 78.9575 116.946 80.7101L114.173 80.2997L111.399 79.8894ZM107.432 94.9745C106.047 95.6912 104.381 94.9627 103.71 93.3473C103.039 91.7319 103.617 89.8414 105.002 89.1247L106.217 92.0496L107.432 94.9745ZM114.173 80.2997L116.946 80.7101C116.669 84.0439 116.043 86.9076 114.398 89.3624C112.791 91.7605 110.444 93.4151 107.432 94.9745L106.217 92.0496L105.002 89.1247C107.765 87.6944 109.14 86.5463 109.94 85.3529C110.701 84.2163 111.166 82.6999 111.399 79.8894L114.173 80.2997Z" fill="#1F2633"/>
<ellipse cx="8.07061" cy="11.4491" rx="8.07061" ry="11.4491" transform="matrix(0.83128 0.555854 -0.446139 0.894964 96.8684 62.1504)" fill="#D00416"/>
<ellipse cx="8.07061" cy="11.4491" rx="8.07061" ry="11.4491" transform="matrix(0.83128 -0.555854 0.446139 0.894964 284.88 71.1226)" fill="#D00416"/>
</svg>''';

class FiveStepResetScreen extends StatelessWidget {
  final String l0Slug;
  final String title;
  final String? bottomAsset;
  final VoidCallback? onNext;

  const FiveStepResetScreen({
    super.key,
    this.l0Slug = 'workspace',
    this.title = 'Workspace',
    this.bottomAsset,
    this.onNext,
  });

  static const List<String> _steps = [
    'Identify Emotions',
    'Spot Trigger',
    'Slash Patterns',
    'Reframe Thought',
    'Take Action',
  ];

  void _handleNext(BuildContext context) {
    if (onNext != null) {
      onNext!();
      return;
    }

    Navigator.push(
      context,
      buildResetSlideRoute(
        EmotionPage(
          l0Slug: l0Slug,
          title: title,
        ),
      ),
    );
  }

  Widget _buildBottomIllustration() {
    final isRelationship = l0Slug.toLowerCase() == 'relationships';
    final svgString = isRelationship
        ? _relationshipStepsCardSvg
        : _workspaceStepsCardSvg;

    return AspectRatio(
      aspectRatio: 393 / 145,
      child: SvgPicture.string(
        svgString,
        fit: BoxFit.fill,
        alignment: Alignment.bottomCenter,
      ),
    );
  }

  Widget _buildStepsList() {
    return Column(
      children: List.generate(_steps.length, (index) {
        final stepNumber = index + 1;
        final stepLabel = _steps[index];
        final isLast = index == _steps.length - 1;

        return Column(
          children: [
            // Step Row: 54px height with bigger circle & text
            SizedBox(
              height: 54,
              child: Row(
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: const BoxDecoration(
                      color: Color(0xFFF3F5F4),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '$stepNumber',
                      style: GoogleFonts.dmSans(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0B6234),
                        height: 1.0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14), // clean gap
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        stepLabel,
                        style: GoogleFonts.dmSans(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF1C1C1E),
                          height: 1.1,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Connecting gap & divider: 42px height
            if (!isLast)
              SizedBox(
                height: 42,
                child: Row(
                  children: [
                    SizedBox(
                      width: 54,
                      child: Center(
                        child: Container(
                          width: 2.0,
                          height: 42,
                          color: const Color(0xFFE5E7EB),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        color: Color(0xFFF3F4F6),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Bar: Back icon on left, 'Next' on right
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () => Navigator.maybePop(context),
                    icon: SvgPicture.asset(
                      'assets/images/profile_back_button.svg',
                      width: 11,
                      height: 20,
                      fit: BoxFit.contain,
                      colorFilter: const ColorFilter.mode(
                        Color(0xFF1C1C1E),
                        BlendMode.srcIn,
                      ),
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    splashRadius: 24,
                  ),
                  TextButton(
                    onPressed: () => _handleNext(context),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      'Next',
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF14AE5C),
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Header: 5 STEP RESET
            Padding(
              padding: const EdgeInsets.only(left: 16, top: 4, right: 16),
              child: SizedBox(
                height: 31,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '5 STEP RESET',
                    style: GoogleFonts.dmSans(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFFD1D5DB),
                      height: 1.0,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ),
            ),

            // Spacing below 5 STEP RESET
            const SizedBox(height: 16),

            // Steps container
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                width: double.infinity,
                child: _buildStepsList(),
              ),
            ),

            // Flexible space pushing the bottom asset firmly to the bottom
            const Spacer(),

            // Bottom character asset fixed at bottom edge
            _buildBottomIllustration(),
          ],
        ),
      ),
    );
  }
}
