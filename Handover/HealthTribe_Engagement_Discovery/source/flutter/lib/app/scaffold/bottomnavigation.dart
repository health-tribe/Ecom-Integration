import 'package:health_tribe_app/core/services/widget_navigation_coordinator.dart';
import 'package:health_tribe_app/core/utils/perf_probe.dart';
import 'package:health_tribe_app/core/services/notification_action_coordinator.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_insight_page.dart';
// import 'package:health_tribe_app/app/scaffold/homepage.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/profile_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/stories_page.dart';
import 'package:lottie/lottie.dart';
import 'package:vibration/vibration.dart';

bool? _navHasVibrator;
bool? _navHasCustomVibrations;
bool? _navHasAmplitudeControl;

/// Triggers a single, crisp Myntra-style micro-haptic on navbar tab switch.
void _triggerNavTabHaptic() {
  if (kIsWeb) return;
  if (Platform.isIOS || Platform.isMacOS) {
    unawaited(HapticFeedback.lightImpact());
    return;
  }
  unawaited(_triggerAndroidNavHaptic());
}

Future<void> _triggerAndroidNavHaptic() async {
  try {
    _navHasVibrator ??= await Vibration.hasVibrator();
    if (_navHasVibrator != true) {
      await HapticFeedback.lightImpact();
      return;
    }

    _navHasCustomVibrations ??= await Vibration.hasCustomVibrationsSupport();
    if (_navHasCustomVibrations != true) {
      await HapticFeedback.lightImpact();
      return;
    }

    _navHasAmplitudeControl ??= await Vibration.hasAmplitudeControl();
    await Vibration.vibrate(
      duration: 12,
      amplitude: _navHasAmplitudeControl == true ? 80 : -1,
    );
  } catch (_) {
    try {
      await HapticFeedback.lightImpact();
    } catch (_) {}
  }
}

/// Shell page indices for [BottomNavShell]'s [PageView].
abstract final class ShellPageIndex {
  static const int camera = 0;
  // static const int home = 1;
  static const int klik = 1;
  static const int discover = 2;
  static const int stories = 3;
  static const int profile = 4;

  /// Single source of truth for the app's default landing tab.
  static const int defaultLanding = discover;
}

/// Visible bottom navigation bar tab indices (0 to 3).
abstract final class VisibleTabIndex {
  // static const int home = 0;
  static const int klik = 0;
  static const int discover = 1;
  static const int stories = 2;
  static const int profile = 3;
}

/// Owns the top-level destinations and keeps each destination alive.
///
/// Page Indices:
/// 0 - FullCameraScreen (camera route)
/// // 1 - Homepage (hidden)
/// 1 - KlikInsightPage (Tab 0: Klik)
/// 2 - DiscoverPage (Tab 1: Discover)
/// 3 - StoriesPage (Tab 2: Stories)
/// 4 - ProfilePage (Tab 3: Profile)
class BottomNavShell extends StatefulWidget {
  final int initialIndex;

  const BottomNavShell({
    super.key,
    this.initialIndex = ShellPageIndex.defaultLanding,
  });

  @override
  State<BottomNavShell> createState() => _BottomNavShellState();
}

class _BottomNavShellState extends State<BottomNavShell> {
  late int _currentIndex;
  late final PageController _pageController;
  static const int _totalPages = 5;
  late final ValueNotifier<double> _pageOffsetNotifier;
  int _previousTabIndex = ShellPageIndex.defaultLanding;

  List<Widget> _buildPages() {
    return [
      const KeepAliveWrapper(keepAlive: false, child: FullCameraScreen()),
      // const KeepAliveWrapper(child: Homepage()),
      const KeepAliveWrapper(child: KlikInsightPage()),
      const KeepAliveWrapper(child: DiscoverPage()),
      KeepAliveWrapper(
        child: StoriesPage(isActive: _currentIndex == ShellPageIndex.stories),
      ),
      KeepAliveWrapper(
        child: ProfilePage(isActive: _currentIndex == ShellPageIndex.profile),
      ),
    ];
  }

  @override
  void initState() {
    super.initState();
    PerfProbe.markOnce('bottom_nav_ready');
    _currentIndex = widget.initialIndex.clamp(0, _totalPages - 1).toInt();
    _pageOffsetNotifier = ValueNotifier<double>(_currentIndex.toDouble());
    _pageController = PageController(initialPage: _currentIndex);
    _pageController.addListener(_onPageScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetNavigationCoordinator.setNavigationReady();
      NotificationActionCoordinator.setNavigationReady();
      unawaited(AppPermissionService.requestStartupPermissions());
    });
  }

  void _onPageScroll() {
    if (!_pageController.hasClients || _pageController.page == null) return;
    _pageOffsetNotifier.value = _pageController.page!;
  }

  @override
  void dispose() {
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    _pageOffsetNotifier.dispose();
    super.dispose();
  }

  void _select(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (index == _currentIndex || index < 0 || index >= _totalPages) return;
    if (_currentIndex > 0) {
      _previousTabIndex = _currentIndex;
    }
    setState(() => _currentIndex = index);
    if (_pageController.hasClients) {
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reduceMotion) {
        _pageController.jumpToPage(index);
      } else {
        _pageController.animateToPage(
          index,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeIndex =
        _currentIndex - 1; // -1 for FullCameraScreen, 0-3 for tabs
    final isKeyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

    return PopScope(
      canPop: _currentIndex == ShellPageIndex.defaultLanding,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentIndex != ShellPageIndex.defaultLanding) {
          _select(ShellPageIndex.defaultLanding);
        }
      },
      child: GestureDetector(
        onTap: () {
          FocusManager.instance.primaryFocus?.unfocus();
          SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
        },
        behavior: HitTestBehavior.translucent,
        child: _BottomNavScope(
          currentIndex: _currentIndex,
          previousTabIndex: _previousTabIndex,
          onChanged: _select,
          child: Scaffold(
            extendBody: true,
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                PageView(
                  controller: _pageController,
                  // Disable horizontal root swipe to prevent gesture interference
                  // with Stories reels, Discover carousels, and Home cards.
                  physics: const NeverScrollableScrollPhysics(),
                  onPageChanged: (index) {
                    FocusManager.instance.primaryFocus?.unfocus();
                    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
                    if (index != _currentIndex) {
                      setState(() {
                        _currentIndex = index;
                      });
                    }
                  },
                  children: _buildPages(),
                ),
                ValueListenableBuilder<double>(
                  valueListenable: _pageOffsetNotifier,
                  builder: (context, pageOffset, child) {
                    // Hide bottom navigation if keyboard is visible
                    if (isKeyboardVisible) {
                      return const SizedBox.shrink();
                    }

                    final double cameraFactor = pageOffset.clamp(0.0, 1.0);
                    final double tabProgress =
                        (pageOffset - 1.0).clamp(0.0, 3.0);

                    if (cameraFactor <= 0.001) {
                      return const SizedBox.shrink();
                    }

                    return Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Opacity(
                        opacity: cameraFactor,
                        child: Transform.translate(
                          offset: Offset(0, (1.0 - cameraFactor) * 80),
                          child: Bottomnavigation(
                            activeIndex: activeIndex,
                            progressOffset: tabProgress,
                            onChanged: (index) {
                              _select(index + 1);
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomNavScope extends InheritedWidget {
  final int currentIndex;
  final int previousTabIndex;
  final ValueChanged<int> onChanged;

  const _BottomNavScope({
    required this.currentIndex,
    required this.previousTabIndex,
    required this.onChanged,
    required super.child,
  });

  static _BottomNavScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_BottomNavScope>();
  }

  @override
  bool updateShouldNotify(_BottomNavScope oldWidget) {
    return currentIndex != oldWidget.currentIndex ||
        previousTabIndex != oldWidget.previousTabIndex;
  }
}

void navigateToBottomNavTab(
  BuildContext context, {
  required int currentIndex,
  required int targetIndex,
  bool animateRoute = false,
}) {
  if (targetIndex < 0 || targetIndex > 3) return;

  final scope = _BottomNavScope.maybeOf(context);
  if (scope != null) {
    scope.onChanged(targetIndex + 1);
    return;
  }

  Navigator.of(context).pushReplacement(
    PageRouteBuilder<void>(
      transitionDuration: animateRoute
          ? const Duration(milliseconds: 220)
          : Duration.zero,
      pageBuilder: (_, __, ___) =>
          BottomNavShell(initialIndex: targetIndex + 1),
      transitionsBuilder: (_, animation, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    ),
  );
}

/// Returns the active Shell page index (0 to 5):
/// - `0`: [FullCameraScreen] (fullscreen camera route)
/// - `1`: [Homepage] (visible Tab 0: Home)
/// - `2`: [KlikInsightPage] (visible Tab 1: Klik)
/// - `3`: [StoriesPage] (visible Tab 2: Stories)
/// - `4`: [DiscoverPage] (visible Tab 3: Discover)
/// - `5`: [ProfilePage] (visible Tab 4: Profile)
///
/// Returns `null` if invoked outside of a [BottomNavShell] scope.
int? getActiveBottomNavIndex(BuildContext context) {
  final scope = _BottomNavScope.maybeOf(context);
  return scope?.currentIndex;
}

/// Returns the active visible navigation bar tab index (0 to 4):
/// - `0`: Home
/// - `1`: Klik
/// - `2`: Stories
/// - `3`: Discover
/// - `4`: Profile
///
/// Returns `-1` if the camera screen (shell page 0) is active.
/// Returns `null` if invoked outside of a [BottomNavShell] scope.
int? getActiveVisibleTabIndex(BuildContext context) {
  final shellIndex = getActiveBottomNavIndex(context);
  if (shellIndex == null) return null;
  return shellIndex == 0 ? -1 : (shellIndex - 1);
}

void openFullCameraScreen(BuildContext context) {
  final scope = _BottomNavScope.maybeOf(context);
  if (scope != null) {
    scope.onChanged(0);
    return;
  }
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const FullCameraScreen()),
  );
}

/// Switches back to the tab from which [FullCameraScreen] was opened when
/// hosted inside [BottomNavShell]. Returns `true` if handled.
bool returnToPreviousTabFromCamera(BuildContext context) {
  final scope = _BottomNavScope.maybeOf(context);
  if (scope == null) return false;
  final target = scope.previousTabIndex > 0
      ? scope.previousTabIndex
      : ShellPageIndex.defaultLanding;
  scope.onChanged(target);
  return true;
}

/// Platform-Adaptive Navigation Bar:
/// - Floating frosted glass capsule with smooth sliding indicator, subtle specular borders,
///   and restrained transitions across Android and iOS while honoring platform-specific insets.
class Bottomnavigation extends StatelessWidget {
  static const double iosBarHeight = 60.0;
  static const double androidBarHeight = 60.0;
  static const double barHeight = 60.0; // fallback legacy constant
  static const double bodyBottomSpacing = 8.0;

  final int activeIndex;
  final double? progressOffset;
  final ValueChanged<int>? onChanged;
  final String? profileImageUrl;

  const Bottomnavigation({
    super.key,
    this.activeIndex = -1,
    this.progressOffset,
    this.onChanged,
    this.profileImageUrl,
  });

  /// Check if the platform is iOS / macOS
  static bool get isIOS => !kIsWeb && (Platform.isIOS || Platform.isMacOS);

  static bool isIOSPlatform([BuildContext? context]) {
    if (kIsWeb) return false;
    if (context != null) {
      final platform = Theme.of(context).platform;
      return platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
    }
    return Platform.isIOS || Platform.isMacOS;
  }

  static double overlayHeight(BuildContext context) {
    final bottomPadding = MediaQuery.viewPaddingOf(context).bottom;
    final isIos = isIOSPlatform(context);
    final barH = isIos ? iosBarHeight : androidBarHeight;
    final effectiveBottom = bottomPadding > 0 ? bottomPadding : 12.0;
    return barH + effectiveBottom + 12.0;
  }

  static double recommendedBodyBottomPadding(BuildContext context) {
    final bottomPadding = MediaQuery.viewPaddingOf(context).bottom;
    final isIos = isIOSPlatform(context);
    final barH = isIos ? iosBarHeight : androidBarHeight;
    final effectiveBottom = bottomPadding > 0 ? bottomPadding : 12.0;
    return barH + effectiveBottom + 10.0;
  }

  @override
  Widget build(BuildContext context) {
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    final scope = _BottomNavScope.maybeOf(context);
    final selectedIndex =
        scope != null ? (scope.currentIndex - 1) : activeIndex;
    final isStoriesTab = selectedIndex == VisibleTabIndex.stories;
    final isDark = isDarkTheme || isStoriesTab;
    final isIos = isIOSPlatform(context);

    // Both iOS and Android use the premium floating frosted-glass capsule navigation.
    if (isIos) {
      return _buildIOSNavBar(context, selectedIndex, isDark);
    } else {
      return _buildAndroidFloatingNavBar(context, selectedIndex, isDark);
    }
  }

  // ==========================================
  // iOS Floating Frosted Glass Capsule Navigation
  // ==========================================
  Widget _buildIOSNavBar(BuildContext context, int selectedIndex, bool isDark) {
    final bottomPadding = MediaQuery.viewPaddingOf(context).bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final double effectiveOffset = progressOffset ??
        (selectedIndex >= 0 ? selectedIndex.toDouble() : 0.0);
    final bool showPill =
        (selectedIndex >= 0 && selectedIndex < 4) || progressOffset != null;
    final clampedIndex = selectedIndex.clamp(0, 3);

    final double floatingBarHeight =
        iosBarHeight + (bottomPadding > 0 ? bottomPadding : 12) + 12;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: SizedBox(
        height: floatingBarHeight,
        child: Material(
          type: MaterialType.transparency,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                bottomPadding > 0 ? bottomPadding : 12,
              ),
              child: GlassmorphicContainer(
                height: iosBarHeight,
                borderRadius: 28,
                isDarkOverride: isDark,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final double segmentWidth = constraints.maxWidth / 4;

                    return Stack(
                      children: [
                        // Sliding Glass Pill Background Indicator
                        if (showPill)
                          progressOffset != null
                              ? Positioned(
                                  left: effectiveOffset * segmentWidth,
                                  width: segmentWidth,
                                  top: 4,
                                  bottom: 4,
                                  child: _buildPillIndicator(isDark),
                                )
                              : AnimatedPositioned(
                                  duration: reduceMotion
                                      ? Duration.zero
                                      : const Duration(milliseconds: 200),
                                  curve: Curves.easeOutCubic,
                                  left: clampedIndex * segmentWidth,
                                  width: segmentWidth,
                                  top: 4,
                                  bottom: 4,
                                  child: _buildPillIndicator(isDark),
                                ),

                        // Nav Tab Items
                        Row(
                          children: [
                            // _iosItem(
                            //   context: context,
                            //   selectedIndex: selectedIndex,
                            //   destinationIndex: 0,
                            //   label: 'Home',
                            //   isDark: isDark,
                            //   activeWidget: SvgPicture.asset(
                            //     'assets/images/home_filled.svg',
                            //     width: 22,
                            //     height: 22,
                            //   ),
                            //   inactiveWidget: SvgPicture.asset(
                            //     'assets/images/Vector.svg',
                            //     width: 22,
                            //     height: 22,
                            //   ),
                            // ),
                            _iosItem(
                              context: context,
                              selectedIndex: selectedIndex,
                              destinationIndex: VisibleTabIndex.klik,
                              label: 'Klik',
                              isDark: isDark,
                              activeWidget: KlikNavIcon(
                                selected: selectedIndex == VisibleTabIndex.klik,
                                isDark: isDark,
                                size: 24,
                              ),
                              inactiveWidget: KlikNavIcon(
                                selected: false,
                                isDark: isDark,
                                size: 24,
                              ),
                            ),
                            _iosItem(
                              context: context,
                              selectedIndex: selectedIndex,
                              destinationIndex: VisibleTabIndex.discover,
                              label: 'Discover',
                              isDark: isDark,
                              activeWidget: SvgPicture.asset(
                                'assets/images/discover_filled.svg',
                                width: 22,
                                height: 22,
                              ),
                              inactiveWidget: SvgPicture.asset(
                                'assets/images/discover_icon.svg',
                                width: 22,
                                height: 22,
                              ),
                            ),
                            _iosItem(
                              context: context,
                              selectedIndex: selectedIndex,
                              destinationIndex: VisibleTabIndex.stories,
                              label: 'Stories',
                              isDark: isDark,
                              activeWidget: SvgPicture.asset(
                                'assets/images/stories_filled.svg',
                                width: 22,
                                height: 22,
                              ),
                              inactiveWidget: SvgPicture.asset(
                                'assets/images/stories_icon.svg',
                                width: 22,
                                height: 22,
                              ),
                            ),
                            _iosItem(
                              context: context,
                              selectedIndex: selectedIndex,
                              destinationIndex: VisibleTabIndex.profile,
                              label: 'Profile',
                              isDark: isDark,
                              activeWidget: SvgPicture.asset(
                                'assets/images/profile_filled.svg',
                                width: 22,
                                height: 22,
                              ),
                              inactiveWidget: SvgPicture.asset(
                                'assets/images/profile_icon.svg',
                                width: 22,
                                height: 22,
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPillIndicator(bool isDark) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF3A3F4A).withValues(alpha: 0.70)
            : Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.85),
          width: 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.25)
                : Colors.black.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
    );
  }

  Widget _iosItem({
    required BuildContext context,
    required int selectedIndex,
    required int destinationIndex,
    required String label,
    required Widget activeWidget,
    required Widget inactiveWidget,
    required bool isDark,
  }) {
    return Expanded(
      child: NavItem(
        label: label,
        active: selectedIndex == destinationIndex,
        activeIndex: selectedIndex,
        destinationIndex: destinationIndex,
        activeWidget: activeWidget,
        inactiveWidget: inactiveWidget,
        onTap: onChanged,
        isDarkOverride: isDark,
      ),
    );
  }

  // ==========================================
  // Android: Floating Frosted Glass Capsule Navigation
  // ==========================================
  Widget _buildAndroidFloatingNavBar(
      BuildContext context, int selectedIndex, bool isDark) {
    final bottomPadding = MediaQuery.viewPaddingOf(context).bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final double effectiveOffset = progressOffset ??
        (selectedIndex >= 0 ? selectedIndex.toDouble() : 0.0);
    final bool showPill =
        (selectedIndex >= 0 && selectedIndex < 4) || progressOffset != null;
    final clampedIndex = selectedIndex.clamp(0, 3);

    final double floatingBarHeight =
        androidBarHeight + (bottomPadding > 0 ? bottomPadding : 12) + 12;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: SizedBox(
        height: floatingBarHeight,
        child: Material(
          type: MaterialType.transparency,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                bottomPadding > 0 ? bottomPadding : 12,
              ),
              child: GlassmorphicContainer(
                height: androidBarHeight,
                borderRadius: 28,
                isDarkOverride: isDark,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final double segmentWidth = constraints.maxWidth / 4;

                    return Stack(
                      children: [
                        // Sliding Glass Pill Background Indicator
                        if (showPill)
                          (progressOffset != null && !reduceMotion)
                              ? Positioned(
                                  left: effectiveOffset * segmentWidth,
                                  width: segmentWidth,
                                  top: 4,
                                  bottom: 4,
                                  child: _buildPillIndicator(isDark),
                                )
                              : AnimatedPositioned(
                                  duration: reduceMotion
                                      ? Duration.zero
                                      : const Duration(milliseconds: 200),
                                  curve: Curves.easeOutCubic,
                                  left: clampedIndex * segmentWidth,
                                  width: segmentWidth,
                                  top: 4,
                                  bottom: 4,
                                  child: _buildPillIndicator(isDark),
                                ),

                        // Nav Tab Items
                        Row(
                          children: [
                            // _androidItem(
                            //   context: context,
                            //   selectedIndex: selectedIndex,
                            //   destinationIndex: 0,
                            //   label: 'Home',
                            //   isDark: isDark,
                            //   activeWidget: SvgPicture.asset(
                            //     'assets/images/home_filled.svg',
                            //     width: 22,
                            //     height: 22,
                            //   ),
                            //   inactiveWidget: SvgPicture.asset(
                            //     'assets/images/Vector.svg',
                            //     width: 22,
                            //     height: 22,
                            //   ),
                            // ),
                            _androidItem(
                              context: context,
                              selectedIndex: selectedIndex,
                              destinationIndex: VisibleTabIndex.klik,
                              label: 'Klik',
                              isDark: isDark,
                              activeWidget: KlikNavIcon(
                                selected: selectedIndex == VisibleTabIndex.klik,
                                isDark: isDark,
                                size: 24,
                              ),
                              inactiveWidget: KlikNavIcon(
                                selected: false,
                                isDark: isDark,
                                size: 24,
                              ),
                            ),
                            _androidItem(
                              context: context,
                              selectedIndex: selectedIndex,
                              destinationIndex: VisibleTabIndex.discover,
                              label: 'Discover',
                              isDark: isDark,
                              activeWidget: SvgPicture.asset(
                                'assets/images/discover_filled.svg',
                                width: 22,
                                height: 22,
                              ),
                              inactiveWidget: SvgPicture.asset(
                                'assets/images/discover_icon.svg',
                                width: 22,
                                height: 22,
                              ),
                            ),
                            _androidItem(
                              context: context,
                              selectedIndex: selectedIndex,
                              destinationIndex: VisibleTabIndex.stories,
                              label: 'Stories',
                              isDark: isDark,
                              activeWidget: SvgPicture.asset(
                                'assets/images/stories_filled.svg',
                                width: 22,
                                height: 22,
                              ),
                              inactiveWidget: SvgPicture.asset(
                                'assets/images/stories_icon.svg',
                                width: 22,
                                height: 22,
                              ),
                            ),
                            _androidItem(
                              context: context,
                              selectedIndex: selectedIndex,
                              destinationIndex: VisibleTabIndex.profile,
                              label: 'Profile',
                              isDark: isDark,
                              activeWidget: SvgPicture.asset(
                                'assets/images/profile_filled.svg',
                                width: 22,
                                height: 22,
                              ),
                              inactiveWidget: SvgPicture.asset(
                                'assets/images/profile_icon.svg',
                                width: 22,
                                height: 22,
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _androidItem({
    required BuildContext context,
    required int selectedIndex,
    required int destinationIndex,
    required String label,
    required Widget activeWidget,
    required Widget inactiveWidget,
    required bool isDark,
  }) {
    return Expanded(
      child: NavItem(
        label: label,
        active: selectedIndex == destinationIndex,
        activeIndex: selectedIndex,
        destinationIndex: destinationIndex,
        activeWidget: activeWidget,
        inactiveWidget: inactiveWidget,
        onTap: onChanged,
        isDarkOverride: isDark,
      ),
    );
  }

  // ==========================================================
  // Legacy Android: Material 3 Navigation Bar (retained for compatibility)
  // ==========================================================
  @Deprecated('Use _buildAndroidFloatingNavBar instead')
  Widget _buildAndroidMaterial3NavBar(
      BuildContext context, int selectedIndex, bool isDark) {
    final clampedIndex = selectedIndex.clamp(0, 3);

    final backgroundColor = isDark
        ? const Color(0xFF191C20)
        : const Color(0xFFF1F4F9);

    final activeColor = isDark
        ? const Color(0xFFE2E8F0)
        : const Color(0xFF0F172A);

    final inactiveColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);

    final pillColor = isDark
        ? const Color(0xFF334155) // M3 SecondaryContainer dark
        : const Color(0xFFE2E8F0); // M3 SecondaryContainer light

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          height: androidBarHeight,
          backgroundColor: backgroundColor,
          indicatorColor: pillColor,
          elevation: isDark ? 4 : 2,
          surfaceTintColor: Colors.transparent,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final isSelected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 11,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              letterSpacing: 0.2,
              color: isSelected ? activeColor : inactiveColor,
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final isSelected = states.contains(WidgetState.selected);
            return IconThemeData(
              size: 22,
              color: isSelected ? activeColor : inactiveColor,
            );
          }),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: backgroundColor,
            border: Border(
              top: BorderSide(
                color: isDark
                    ? Colors.white.withOpacity(0.08)
                    : Colors.black.withOpacity(0.06),
                width: 1,
              ),
            ),
          ),
          child: NavigationBar(
            height: androidBarHeight,
            selectedIndex: clampedIndex,
            onDestinationSelected: (index) {
              if (index == selectedIndex) return;
              HapticFeedback.lightImpact();
              if (onChanged != null) {
                onChanged!(index);
              } else {
                navigateToBottomNavTab(
                  context,
                  currentIndex: activeIndex,
                  targetIndex: index,
                );
              }
            },
            destinations: [
              // NavigationDestination(
              //   icon: ColorFiltered(
              //     colorFilter: ColorFilter.mode(inactiveColor, BlendMode.srcIn),
              //     child: SvgPicture.asset(
              //       'assets/images/Vector.svg',
              //       width: 22,
              //       height: 22,
              //     ),
              //   ),
              //   selectedIcon: ColorFiltered(
              //     colorFilter: ColorFilter.mode(activeColor, BlendMode.srcIn),
              //     child: SvgPicture.asset(
              //       'assets/images/home_filled.svg',
              //       width: 22,
              //       height: 22,
              //     ),
              //   ),
              //   label: 'Home',
              // ),
              NavigationDestination(
                icon: KlikNavIcon(
                  selected: false,
                  isDark: isDark,
                  size: 24,
                ),
                selectedIcon: KlikNavIcon(
                  selected: true,
                  isDark: isDark,
                  size: 24,
                ),
                label: 'Klik',
              ),
              NavigationDestination(
                icon: ColorFiltered(
                  colorFilter: ColorFilter.mode(inactiveColor, BlendMode.srcIn),
                  child: SvgPicture.asset(
                    'assets/images/discover_icon.svg',
                    width: 22,
                    height: 22,
                  ),
                ),
                selectedIcon: ColorFiltered(
                  colorFilter: ColorFilter.mode(activeColor, BlendMode.srcIn),
                  child: SvgPicture.asset(
                    'assets/images/discover_filled.svg',
                    width: 22,
                    height: 22,
                  ),
                ),
                label: 'Discover',
              ),
              NavigationDestination(
                icon: ColorFiltered(
                  colorFilter: ColorFilter.mode(inactiveColor, BlendMode.srcIn),
                  child: SvgPicture.asset(
                    'assets/images/stories_icon.svg',
                    width: 22,
                    height: 22,
                  ),
                ),
                selectedIcon: ColorFiltered(
                  colorFilter: ColorFilter.mode(activeColor, BlendMode.srcIn),
                  child: SvgPicture.asset(
                    'assets/images/stories_filled.svg',
                    width: 22,
                    height: 22,
                  ),
                ),
                label: 'Stories',
              ),
              NavigationDestination(
                icon: ColorFiltered(
                  colorFilter: ColorFilter.mode(inactiveColor, BlendMode.srcIn),
                  child: SvgPicture.asset(
                    'assets/images/profile_icon.svg',
                    width: 22,
                    height: 22,
                  ),
                ),
                selectedIcon: ColorFiltered(
                  colorFilter: ColorFilter.mode(activeColor, BlendMode.srcIn),
                  child: SvgPicture.asset(
                    'assets/images/profile_filled.svg',
                    width: 22,
                    height: 22,
                  ),
                ),
                label: 'Profile',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Animated icon for the Klik destination that triggers a single shutter-click animation
/// upon selection instead of continuously looping Lottie in the background.
class KlikNavIcon extends StatefulWidget {
  final bool selected;
  final bool isDark;
  final double size;

  const KlikNavIcon({
    super.key,
    required this.selected,
    required this.isDark,
    this.size = 24,
  });

  @override
  State<KlikNavIcon> createState() => _KlikNavIconState();
}

class _KlikNavIconState extends State<KlikNavIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    PerfProbe.markOnce('bottom_nav_ready');
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    if (widget.selected) {
      _controller.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(KlikNavIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected) {
      if (mounted) {
        final reduceMotion =
            MediaQuery.maybeDisableAnimationsOf(context) ?? false;
        if (reduceMotion) {
          _controller.value = 1.0;
        } else {
          _controller.forward(from: 0.0);
        }
      }
    } else if (!widget.selected && oldWidget.selected) {
      _controller.reset();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Lottie.asset(
        'shutter-lens.json',
        controller: _controller,
        fit: BoxFit.contain,
        repeat: false,
        errorBuilder: (context, error, stackTrace) => Icon(
          Icons.camera_alt_rounded,
          size: widget.size,
          color: widget.selected
              ? (widget.isDark ? Colors.white : const Color(0xFF0F172A))
              : const Color(0xFF64748B),
        ),
      ),
    );
  }
}

/// Material 3 Tab Destination Item (retained for backward compatibility)
class AndroidM3NavItem extends StatelessWidget {
  final String label;
  final bool active;
  final int activeIndex;
  final int destinationIndex;
  final Widget activeWidget;
  final Widget inactiveWidget;
  final ValueChanged<int>? onTap;
  final bool isDark;

  const AndroidM3NavItem({
    super.key,
    required this.label,
    required this.active,
    required this.activeIndex,
    required this.destinationIndex,
    required this.activeWidget,
    required this.inactiveWidget,
    this.onTap,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final activeIconColor = isDark
        ? const Color(0xFFE2E8F0)
        : const Color(0xFF0F172A);

    final inactiveIconColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);

    final pillColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);

    Widget iconDisplay = active ? activeWidget : inactiveWidget;

    if (label != 'Klik') {
      iconDisplay = ColorFiltered(
        colorFilter: ColorFilter.mode(
          active ? activeIconColor : inactiveIconColor,
          BlendMode.srcIn,
        ),
        child: iconDisplay,
      );
    }

    return Semantics(
      selected: active,
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (active) return;
            HapticFeedback.lightImpact();
            if (onTap != null) {
              onTap!(destinationIndex);
            } else {
              navigateToBottomNavTab(
                context,
                currentIndex: activeIndex,
                targetIndex: destinationIndex,
              );
            }
          },
          borderRadius: BorderRadius.circular(16),
          splashColor:
              (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
          highlightColor:
              (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                width: active ? 56 : 38,
                height: 32,
                decoration: BoxDecoration(
                  color: active ? pillColor : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  child: SizedBox(
                    width: label == 'Klik' ? 26 : 22,
                    height: label == 'Klik' ? 26 : 22,
                    child: Center(child: iconDisplay),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  letterSpacing: 0.2,
                  color: active ? activeIconColor : inactiveIconColor,
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS Tab Destination Item
class NavItem extends StatelessWidget {
  final String label;
  final bool active;
  final int activeIndex;
  final int destinationIndex;
  final Widget activeWidget;
  final Widget inactiveWidget;
  final ValueChanged<int>? onTap;
  final bool? isDarkOverride;

  const NavItem({
    super.key,
    required this.label,
    this.active = false,
    required this.activeIndex,
    required this.destinationIndex,
    required this.activeWidget,
    required this.inactiveWidget,
    this.onTap,
    this.isDarkOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isDark =
        isDarkOverride ?? (Theme.of(context).brightness == Brightness.dark);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final activeColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final inactiveColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    Widget iconDisplay = active ? activeWidget : inactiveWidget;

    if (label != 'Klik') {
      iconDisplay = ColorFiltered(
        colorFilter: ColorFilter.mode(
          active ? activeColor : inactiveColor,
          BlendMode.srcIn,
        ),
        child: iconDisplay,
      );
    }

    final content = Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 22,
            width: 22,
            child: Center(child: iconDisplay),
          ),
          const SizedBox(height: 3),
          AnimatedDefaultTextStyle(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            style: TextStyle(
              fontSize: 10,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              letterSpacing: -0.1,
              color: active ? activeColor : inactiveColor,
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    return Semantics(
      selected: active,
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (active) return;
          _triggerNavTabHaptic();
          if (onTap != null) {
            onTap!(destinationIndex);
          } else {
            navigateToBottomNavTab(
              context,
              currentIndex: activeIndex,
              targetIndex: destinationIndex,
            );
          }
        },
        child: content,
      ),
    );
  }
}

class GlassmorphicContainer extends StatelessWidget {
  final double? width;
  final double height;
  final Widget child;
  final double borderRadius;
  final bool? isDarkOverride;

  const GlassmorphicContainer({
    super.key,
    this.width,
    required this.height,
    required this.child,
    this.borderRadius = 28,
    this.isDarkOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isDark =
        isDarkOverride ?? (Theme.of(context).brightness == Brightness.dark);

    final navBgColor = isDark
        ? const Color(0xFF1C1D22).withValues(alpha: 0.75)
        : const Color(0xFFF6F8FA).withValues(alpha: 0.80);

    final specularBorder = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.08);

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: navBgColor,
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: specularBorder,
              width: 0.6,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.05),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class BottomNavSafeBody extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final bool top;
  final bool left;
  final bool right;
  final double extraBottomPadding;
  final bool extend;

  const BottomNavSafeBody({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.top = true,
    this.left = true,
    this.right = true,
    this.extraBottomPadding = 0,
    this.extend = false,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: top,
      left: left,
      right: right,
      bottom: false,
      maintainBottomViewPadding: true,
      child: Padding(
        padding: padding.copyWith(
          bottom: extend
              ? padding.bottom
              : padding.bottom +
                  Bottomnavigation.recommendedBodyBottomPadding(context) +
                  extraBottomPadding,
        ),
        child: child,
      ),
    );
  }
}

class BottomNavSwipeContainer extends StatelessWidget {
  final int activeIndex;
  final Widget child;

  const BottomNavSwipeContainer({
    super.key,
    required this.activeIndex,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => child;
}

class KeepAliveWrapper extends StatefulWidget {
  final Widget child;
  final bool keepAlive;
  const KeepAliveWrapper({
    super.key,
    required this.child,
    this.keepAlive = true,
  });

  @override
  State<KeepAliveWrapper> createState() => _KeepAliveWrapperState();
}

class _KeepAliveWrapperState extends State<KeepAliveWrapper>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.keepAlive;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Alternate floating nav bar implementation (retained for backward compatibility)
class CustomFloatingNavBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onItemTapped;

  const CustomFloatingNavBar({
    super.key,
    required this.selectedIndex,
    required this.onItemTapped,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        selectedIndex == VisibleTabIndex.stories;

    final navBgColor = isDark
        ? const Color(0xFF14161C).withValues(alpha: 0.75)
        : const Color(0xFFF5F7FA).withValues(alpha: 0.88);

    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);

    const activePillColor = Colors.white;
    const activeTextColor = Color(0xFF111827);
    final inactiveIconColor =
        isDark ? const Color(0xFFD1D5DB) : const Color(0xFF6B7280);

    final items = [
      _FloatingNavItemData(icon: Icons.home_rounded, label: 'Home'),
      _FloatingNavItemData(icon: Icons.camera_alt_outlined, label: 'Klik'),
      _FloatingNavItemData(icon: Icons.search_rounded, label: 'Discover'),
      _FloatingNavItemData(
          icon: Icons.play_circle_fill_rounded, label: 'Stories'),
      _FloatingNavItemData(
          icon: Icons.person_outline_rounded, label: 'Profile'),
    ];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12, left: 20, right: 20),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(40),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              height: 60,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: navBgColor,
                borderRadius: BorderRadius.circular(40),
                border: Border.all(color: borderColor, width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.08),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: List.generate(items.length, (index) {
                  final isSelected = selectedIndex == index;
                  final item = items[index];

                  return GestureDetector(
                    onTap: () => onItemTapped(index),
                    behavior: HitTestBehavior.opaque,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      padding: EdgeInsets.symmetric(
                        horizontal: isSelected ? 16 : 10,
                        vertical: 8,
                      ),
                      decoration: isSelected
                          ? BoxDecoration(
                              color: activePillColor,
                              borderRadius: BorderRadius.circular(30),
                              boxShadow: [
                                BoxShadow(
                                  color: activePillColor.withValues(alpha: 0.25),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            )
                          : const BoxDecoration(),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.icon,
                            size: 20,
                            color: isSelected
                                ? activeTextColor
                                : inactiveIconColor,
                          ),
                          if (isSelected) ...[
                            const SizedBox(width: 6),
                            Text(
                              item.label,
                              style: const TextStyle(
                                color: activeTextColor,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingNavItemData {
  final IconData icon;
  final String label;

  _FloatingNavItemData({required this.icon, required this.label});
}
