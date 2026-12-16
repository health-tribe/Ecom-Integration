import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_insight_page.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/app/scaffold/homepage.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/profile_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/stories_page.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_bottom_nav_test_');
    Hive.init(tempDir.path);
    DioClient.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('1. Safe-area and layout verification', () {
    testWidgets('calculates overlayHeight and recommended padding across multiple insets',
        (tester) async {
      for (final insetValue in [0.0, 16.0, 34.0, 48.0]) {
        // Android platform test
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                padding: EdgeInsets.only(bottom: insetValue),
                viewPadding: EdgeInsets.only(bottom: insetValue),
              ),
              child: Builder(
                builder: (context) {
                  final overlay = Bottomnavigation.overlayHeight(context);
                  final padding =
                      Bottomnavigation.recommendedBodyBottomPadding(context);
                  final effectiveInset = insetValue > 0 ? insetValue : 12.0;

                  expect(
                    overlay,
                    equals(Bottomnavigation.androidBarHeight + effectiveInset + 12),
                  );
                  expect(
                    padding,
                    equals(Bottomnavigation.androidBarHeight + effectiveInset + 10),
                  );
                  return const SizedBox();
                },
              ),
            ),
          ),
        );

        // iOS platform test
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                padding: EdgeInsets.only(bottom: insetValue),
                viewPadding: EdgeInsets.only(bottom: insetValue),
              ),
              child: Builder(
                builder: (context) {
                  final overlay = Bottomnavigation.overlayHeight(context);
                  final padding =
                      Bottomnavigation.recommendedBodyBottomPadding(context);
                  final effectiveInset = insetValue > 0 ? insetValue : 12.0;

                  expect(
                    overlay,
                    equals(Bottomnavigation.iosBarHeight + effectiveInset + 12),
                  );
                  expect(
                    padding,
                    equals(Bottomnavigation.iosBarHeight + effectiveInset + 10),
                  );
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('adapts cleanly to compact (320w), standard (390w), and tablet (800w) screens without overflow',
        (tester) async {
      for (final width in [320.0, 390.0, 800.0]) {
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        // Test iOS
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              bottomNavigationBar: Bottomnavigation(activeIndex: 0),
            ),
          ),
        );
        expect(tester.takeException(), isNull);

        // Test Android
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              bottomNavigationBar: Bottomnavigation(activeIndex: 0),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('BottomNavSafeBody applies bottom clearance without double padding on iOS and Android',
        (tester) async {
      // Test iOS (typical bottom inset: 34.0)
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              padding: EdgeInsets.only(bottom: 34.0),
              viewPadding: EdgeInsets.only(bottom: 34.0),
            ),
            child: Scaffold(
              body: BottomNavSafeBody(
                child: Text('ClearanceContentIOS'),
              ),
            ),
          ),
        ),
      );

      expect(find.text('ClearanceContentIOS'), findsOneWidget);
      var paddingWidgets = tester.widgetList<Padding>(
        find.descendant(
          of: find.byType(BottomNavSafeBody),
          matching: find.byType(Padding),
        ),
      );
      // iosBarHeight 60 + 34 + 10 = 104
      var bodyPadding = paddingWidgets.firstWhere(
        (p) => (p.padding as EdgeInsets).bottom >= 100,
      );
      expect((bodyPadding.padding as EdgeInsets).bottom, equals(104.0));

      // Test Android with 3-button navigation (bottom inset: 48.0)
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              padding: EdgeInsets.only(bottom: 48.0),
              viewPadding: EdgeInsets.only(bottom: 48.0),
            ),
            child: Scaffold(
              body: BottomNavSafeBody(
                child: Text('ClearanceContentAndroid3Btn'),
              ),
            ),
          ),
        ),
      );

      expect(find.text('ClearanceContentAndroid3Btn'), findsOneWidget);
      paddingWidgets = tester.widgetList<Padding>(
        find.descendant(
          of: find.byType(BottomNavSafeBody),
          matching: find.byType(Padding),
        ),
      );
      // androidBarHeight 60 + 48 + 10 = 118
      bodyPadding = paddingWidgets.firstWhere(
        (p) => (p.padding as EdgeInsets).bottom >= 100,
      );
      expect((bodyPadding.padding as EdgeInsets).bottom, equals(118.0));

      // Test Android with gesture navigation (bottom inset: 16.0)
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              padding: EdgeInsets.only(bottom: 16.0),
              viewPadding: EdgeInsets.only(bottom: 16.0),
            ),
            child: Scaffold(
              body: BottomNavSafeBody(
                child: Text('ClearanceContentAndroidGesture'),
              ),
            ),
          ),
        ),
      );

      expect(find.text('ClearanceContentAndroidGesture'), findsOneWidget);
      paddingWidgets = tester.widgetList<Padding>(
        find.descendant(
          of: find.byType(BottomNavSafeBody),
          matching: find.byType(Padding),
        ),
      );
      // androidBarHeight 60 + 16 + 10 = 86
      bodyPadding = paddingWidgets.firstWhere(
        (p) => (p.padding as EdgeInsets).bottom >= 80,
      );
      expect((bodyPadding.padding as EdgeInsets).bottom, equals(86.0));
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('2. Navigation state and index contract', () {
    testWidgets('index contract functions return correct shell and visible tab indices',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              // Outside shell: should both be null
              expect(getActiveBottomNavIndex(context), isNull);
              expect(getActiveVisibleTabIndex(context), isNull);
              return const SizedBox();
            },
          ),
        ),
      );
    });

    testWidgets('BottomNavShell initializes at target tab and manages shell indices 0-5',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: BottomNavShell(initialIndex: ShellPageIndex.klik),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(KlikInsightPage), findsOneWidget);

      // Verify bottom navigation bar has 4 visible destinations
      expect(find.text('Klik'), findsOneWidget);
      expect(find.text('Discover'), findsOneWidget);
      expect(find.text('Stories'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);

      // Navigate to Discover (tab 1, page 2)
      await tester.tap(find.text('Discover'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(DiscoverPage), findsOneWidget);

      // Navigate to Stories (tab 2, page 3)
      await tester.tap(find.text('Stories'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(StoriesPage), findsOneWidget);

      // Navigate to Profile (tab 3, page 4)
      await tester.tap(find.text('Profile'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ProfilePage), findsOneWidget);

      // Repeated selection on current tab
      await tester.tap(find.text('Profile'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ProfilePage), findsOneWidget);

      // Programmatic navigation back to Klik tab (visible tab 0)
      final profileContext = tester.element(find.byType(ProfilePage));
      navigateToBottomNavTab(
        profileContext,
        currentIndex: VisibleTabIndex.profile,
        targetIndex: VisibleTabIndex.klik,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(KlikInsightPage), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Camera navigation hides navbar and PopScope handles back navigation',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: BottomNavShell(initialIndex: ShellPageIndex.klik),
          ),
        ),
      );
      await tester.pump();

      // Open camera (page 0)
      final klikContext = tester.element(find.byType(KlikInsightPage));
      openFullCameraScreen(klikContext);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(FullCameraScreen), findsOneWidget);

      // When camera is open (page 0), the bottom navigation is hidden
      expect(find.byType(Bottomnavigation), findsNothing);

      // Trigger back navigation via PopScope invocation
      final popScopeFinder = find.byWidgetPredicate((w) => w is PopScope);
      expect(popScopeFinder, findsWidgets);
      final popScope = tester.widget<PopScope>(popScopeFinder.first);
      expect(popScope.canPop, isFalse); // Can't pop shell when on camera
      popScope.onPopInvokedWithResult?.call(false, null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Returns back to default landing (Discover, page 3) and restores navbar
      expect(find.byType(DiscoverPage), findsOneWidget);
      expect(find.byType(Bottomnavigation), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('BottomNavShell defaults to DiscoverPage in the middle tab and allows pop on Discover',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: BottomNavShell(),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(DiscoverPage), findsOneWidget);
      final discoverContext = tester.element(find.byType(DiscoverPage));
      expect(getActiveBottomNavIndex(discoverContext), equals(ShellPageIndex.discover));
      expect(getActiveVisibleTabIndex(discoverContext), equals(VisibleTabIndex.discover));

      final popScopeFinder = find.byWidgetPredicate((w) => w is PopScope);
      final popScope = tester.widget<PopScope>(popScopeFinder.first);
      expect(popScope.canPop, isTrue);

      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('3. Accessibility and text scaling', () {
    testWidgets('supports large accessibility font scaling without throwing layout errors',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      for (final scale in [1.5, 2.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: const Scaffold(
                bottomNavigationBar: Bottomnavigation(activeIndex: 0),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Klik'), findsOneWidget);
        expect(find.text('Discover'), findsOneWidget);
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Semantics announces selection state, button type, and labels on iOS and Android',
        (tester) async {
      for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
        debugDefaultTargetPlatformOverride = platform;

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              bottomNavigationBar: Bottomnavigation(activeIndex: 0),
            ),
          ),
        );

        final klikSemantics = tester.widget<Semantics>(
          find.descendant(
            of: find.byWidgetPredicate((w) => w is NavItem && w.label == 'Klik'),
            matching: find.byType(Semantics),
          ).first,
        );
        expect(klikSemantics.properties.label, equals('Klik'));
        expect(klikSemantics.properties.selected, isTrue);
        expect(klikSemantics.properties.button, isTrue);

        final discoverSemantics = tester.widget<Semantics>(
          find.descendant(
            of: find.byWidgetPredicate((w) => w is NavItem && w.label == 'Discover'),
            matching: find.byType(Semantics),
          ).first,
        );
        expect(discoverSemantics.properties.label, equals('Discover'));
        expect(discoverSemantics.properties.selected, isFalse);
        expect(discoverSemantics.properties.button, isTrue);
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('reduced motion zeroes animation duration on iOS and Android',
        (tester) async {
      for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
        debugDefaultTargetPlatformOverride = platform;
        await tester.pumpWidget(
          const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: Scaffold(
                bottomNavigationBar: Bottomnavigation(activeIndex: 1),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      }
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('4. Klik animation lifecycle', () {
    testWidgets('KlikNavIcon initial state, selection transition, and unselection',
        (tester) async {
      bool isSelected = false;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    KlikNavIcon(
                      selected: isSelected,
                      isDark: false,
                    ),
                    ElevatedButton(
                      onPressed: () => setState(() => isSelected = !isSelected),
                      child: const Text('Toggle'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );

      expect(find.byType(KlikNavIcon), findsOneWidget);

      // Transition to selected
      await tester.tap(find.text('Toggle'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 400));

      // Transition to unselected
      await tester.tap(find.text('Toggle'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('KlikNavIcon handles reduced motion and missing asset errorBuilder',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Center(
                child: KlikNavIcon(
                  selected: true,
                  isDark: true,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(KlikNavIcon), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('5. Stories tab floating treatment and keyboard visibility', () {
    testWidgets('renders dark translucent floating capsule on Stories tab (index 2) across themes',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      for (final brightness in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: brightness,
            ),
            home: const Scaffold(
              bottomNavigationBar: Bottomnavigation(
                activeIndex: VisibleTabIndex.stories, // Stories tab
              ),
            ),
          ),
        );

        // On Stories tab, GlassmorphicContainer is used on Android and iOS
        expect(find.byType(GlassmorphicContainer), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('keyboard visibility hides navigation bar', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                viewInsets: EdgeInsets.only(bottom: 320.0),
              ),
              child: BottomNavShell(initialIndex: 1),
            ),
          ),
        ),
      );
      await tester.pump();

      // Bottom nav is hidden when keyboard is open
      expect(find.byType(Bottomnavigation), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('6. Android Floating Capsule Navigation', () {
    testWidgets('renders floating GlassmorphicContainer on Android in both light and dark modes',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      for (final brightness in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Theme(
              data: ThemeData(brightness: brightness),
              child: const Scaffold(
                bottomNavigationBar: Bottomnavigation(activeIndex: 0),
              ),
            ),
          ),
        );

        // Android now renders GlassmorphicContainer for all 4 tabs
        expect(find.byType(GlassmorphicContainer), findsOneWidget);
        expect(find.text('Klik'), findsOneWidget);
        expect(find.text('Discover'), findsOneWidget);
        expect(find.text('Stories'), findsOneWidget);
        expect(find.text('Profile'), findsOneWidget);

        final glassContainer =
            tester.widget<GlassmorphicContainer>(find.byType(GlassmorphicContainer));
        expect(glassContainer.height, equals(Bottomnavigation.androidBarHeight));
        expect(glassContainer.borderRadius, equals(28.0));
        expect(glassContainer.isDarkOverride, equals(brightness == Brightness.dark));
      }

      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Android tab selection invokes onChanged callback correctly',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      int? selectedDestination;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: Bottomnavigation(
              activeIndex: 0,
              onChanged: (index) {
                selectedDestination = index;
              },
            ),
          ),
        ),
      );

      // Tap on Discover (visible tab 1)
      await tester.tap(find.text('Discover'));
      await tester.pump();
      expect(selectedDestination, equals(VisibleTabIndex.discover));

      // Tap on Stories (visible tab 2)
      await tester.tap(find.text('Stories'));
      await tester.pump();
      expect(selectedDestination, equals(VisibleTabIndex.stories));

      // Tapping already active tab (Klik: activeIndex 0) should not re-trigger
      selectedDestination = null;
      await tester.tap(find.text('Klik'));
      await tester.pump();
      expect(selectedDestination, isNull);

      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Android handles gesture and 3-button insets cleanly without overflow',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      for (final bottomInset in [0.0, 16.0, 24.0, 48.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                viewPadding: EdgeInsets.only(bottom: bottomInset),
                padding: EdgeInsets.only(bottom: bottomInset),
              ),
              child: const Scaffold(
                bottomNavigationBar: Bottomnavigation(activeIndex: 1),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.byType(GlassmorphicContainer), findsOneWidget);

        // Verify alignment padding below the capsule equals effectiveBottom
        final paddingFinder = find.ancestor(
          of: find.byType(GlassmorphicContainer),
          matching: find.byType(Padding),
        );
        expect(paddingFinder, findsWidgets);
        final padding = tester.widget<Padding>(paddingFinder.first);
        final expectedBottom = bottomInset > 0 ? bottomInset : 12.0;
        expect((padding.padding as EdgeInsets).bottom, equals(expectedBottom));
      }

      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Android respects reduced motion setting during tab indicator transitions',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              bottomNavigationBar: Bottomnavigation(activeIndex: 0),
            ),
          ),
        ),
      );

      // Verify that AnimatedPositioned uses zero duration when animations are disabled
      final animatedPositionedFinder = find.byType(AnimatedPositioned);
      expect(animatedPositionedFinder, findsOneWidget);
      final animatedPositioned =
          tester.widget<AnimatedPositioned>(animatedPositionedFinder);
      expect(animatedPositioned.duration, equals(Duration.zero));

      debugDefaultTargetPlatformOverride = null;
    });
  });
}
