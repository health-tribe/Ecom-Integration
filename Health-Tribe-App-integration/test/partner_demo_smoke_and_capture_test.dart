import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/demo/partner_demo_seeder.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _capturePng(
  WidgetTester tester,
  GlobalKey key,
  String outPath,
) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return;
    final file = File(outPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempHiveDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempHiveDir = await Directory.systemTemp.createTemp('ht_partner_demo_');
    Hive.init(tempHiveDir.path);
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tempHiveDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempHiveDir.existsSync()) {
      await tempHiveDir.delete(recursive: true);
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    NutritionService.skipLocalDbInTests = true;
  });

  test('PartnerDemoSeeder idempotently seeds saved meals & general outdoor runs', () async {
    await PartnerDemoSeeder.ensureSeeded(PartnerDemoSeeder.partnerDemoUserId);
    final meals = await SavedMealsService.listSavedMeals(
      accountId: PartnerDemoSeeder.partnerDemoUserId,
    );
    expect(meals.length, 3);
    expect(
      meals.map((m) => m.name).toList(),
      containsAll(<String>[
        'Morning Masala Oats + 2 Boiled Eggs',
        'Post-Run FORME BCAA + Protein Bar',
        'Filter Coffee (Low Sugar)',
      ]),
    );

    final runs = await RunChallengeStore(
      PartnerDemoSeeder.partnerDemoUserId,
    ).loadActivityHistory();
    expect(runs.length, 2);
    expect(runs.first.meters, 4820);

    // Calling again is a strict no-op (no duplicates)
    await PartnerDemoSeeder.ensureSeeded(PartnerDemoSeeder.partnerDemoUserId);
    final mealsAgain = await SavedMealsService.listSavedMeals(
      accountId: PartnerDemoSeeder.partnerDemoUserId,
    );
    expect(mealsAgain.length, 3);
  });

  testWidgets('YAP conversational sheet displays YAP badge and tagline cleanly at 390x844',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final key = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: RepaintBoundary(
            key: key,
            child: const VoiceLoggingSheet(
              captureMode: CaptureMode.nutrition,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('YAP'), findsOneWidget);
    expect(find.text('KliK it. YAP it. Track it.'), findsOneWidget);
    expect(find.text('Tap mic to YAP'), findsOneWidget);

    await _capturePng(
      tester,
      key,
      'test/goldens/partner_demo/01_yap_voice_sheet.png',
    );
  });
}
