import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/curated_picks_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/product_catalogue_hub_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/product_category_listing_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/product_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/theme/product_discover_theme.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/data/repositories/offer_repository.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _VisualOfferRepo extends OfferRepository {
  @override
  Future<OfferProduct?> getCachedOffer() async => null;

  @override
  Future<List<OfferProduct>> fetchActiveOffers({bool forceRefresh = false}) async =>
      const [];
}

ApiCommerceRepository _visualMockRepo() {
  final items = [
    {
      'id': 'prod-whey',
      'product_code': 'WHEY_PROTEIN',
      'name': 'Whey Protein',
      'subtitle': 'Vanilla whey protein powder',
      'brand_id': 'brand-ht',
      'brand_name': 'HealthTribe',
      'category_code': 'PROTEIN',
      'category_name': 'Protein',
      'subcategory': 'Whey protein',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_protein_thumb.webp',
      'gallery_images': ['asset:assets/images/commerce/discover/cat_protein_thumb.webp'],
      'min_selling_price_paise': 159900,
      'min_mrp_paise': 199900,
      'total_available_stock': 18,
      'tags': ['Powder'],
      'is_popular': true,
      'is_featured': true,
      'sort_priority': 100,
    },
    {
      'id': 'prod-forme-bcaa',
      'product_code': 'DEMO_FORME_BCAA',
      'name': 'BCAA Amino Powder',
      'subtitle': 'Citrus Lime amino acid powder',
      'brand_id': 'brand-forme',
      'brand_name': 'FORME Nutrition',
      'category_code': 'SUPPLEMENTS',
      'category_name': 'Supplements',
      'subcategory': 'Amino acids',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_supplements_thumb.webp',
      'gallery_images': ['asset:assets/images/commerce/discover/cat_supplements_thumb.webp'],
      'min_selling_price_paise': 129900,
      'min_mrp_paise': 159900,
      'total_available_stock': 12,
      'tags': ['Powder'],
      'is_popular': true,
      'sort_priority': 90,
    },
    {
      'id': 'prod-dna',
      'product_code': 'CARDIAC_DNA',
      'name': 'Cardiac DNA Test',
      'subtitle': 'DNA test kit',
      'brand_id': 'brand-genomics',
      'brand_name': 'GenomeCare',
      'category_code': 'DNA_KITS',
      'category_name': 'DNA Kits',
      'subcategory': 'DNA test',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_dna_kits.webp',
      'gallery_images': ['asset:assets/images/commerce/discover/cat_dna_kits.webp'],
      'min_selling_price_paise': 399900,
      'min_mrp_paise': 499900,
      'total_available_stock': 6,
      'tags': ['Test kit'],
      'is_featured': true,
      'sort_priority': 80,
    },
    {
      'id': 'prod-bar',
      'product_code': 'DEMO_FORME_PROTEIN_BAR',
      'name': 'Protein Bar',
      'subtitle': 'Dark chocolate crunch snack',
      'brand_id': 'brand-forme',
      'brand_name': 'FORME Nutrition',
      'category_code': 'WELLNESS_PACKAGES',
      'category_name': 'Wellness packages',
      'subcategory': 'Protein snack',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_protein_snacks_thumb.webp',
      'gallery_images': ['asset:assets/images/commerce/discover/cat_protein_snacks_thumb.webp'],
      'min_selling_price_paise': 89900,
      'min_mrp_paise': 99900,
      'total_available_stock': 20,
      'tags': ['Bar'],
      'is_popular': true,
      'is_featured': true,
      'sort_priority': 70,
    },
    {
      'id': 'prod-scale',
      'product_code': 'SMART_SCALE',
      'name': 'Smart Scale',
      'subtitle': 'Digital body weight scale',
      'brand_id': 'brand-tech',
      'brand_name': 'TribeTech',
      'category_code': 'SMART_TECH',
      'category_name': 'Smart Tech',
      'subcategory': 'Health device',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_smart_tech.webp',
      'gallery_images': ['asset:assets/images/commerce/discover/cat_smart_tech.webp'],
      'min_selling_price_paise': 249900,
      'min_mrp_paise': 299900,
      'total_available_stock': 8,
      'tags': ['Device'],
      'is_popular': true,
      'sort_priority': 60,
    },
    {
      'id': 'prod-wearable',
      'product_code': 'WEARABLE_BAND',
      'name': 'Recovery Wearable',
      'subtitle': 'Sleep & strain tracker',
      'brand_id': 'brand-tech',
      'brand_name': 'TribeTech',
      'category_code': 'WEARABLES',
      'category_name': 'Wearables',
      'subcategory': 'Health device',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_wearables.webp',
      'gallery_images': ['asset:assets/images/commerce/discover/cat_wearables.webp'],
      'min_selling_price_paise': 499900,
      'min_mrp_paise': 599900,
      'total_available_stock': 9,
      'tags': ['Device'],
      'sort_priority': 50,
    },
  ];

  return ApiCommerceRepository((method, path, {body, headers}) async {
    final uri = Uri.parse(path);
    if (method == 'GET' && uri.path == '/api/commerce/products') {
      return CommerceResponse(200, {'items': items});
    }
    if (method == 'GET' && uri.path.startsWith('/api/commerce/products/')) {
      final id = uri.pathSegments.last;
      final item = items.firstWhere((e) => e['id'] == id, orElse: () => items.first);
      return CommerceResponse(200, {
        'product': {
          ...item,
          'description': 'Clean batch-tested daily nutrition support.',
          'coin_redemption_enabled': true,
          'configured_sections': [
            {
              'section_label': 'Details',
              'items': [
                {
                  'label': 'Highlights',
                  'data_type': 'LIST',
                  'is_custom': false,
                  'value': ['Informed-Sport tested', 'Zero added sugar'],
                },
              ],
            },
          ],
        },
        'media': [
          {'url': item['primary_media_url'], 'display_order': 0},
        ],
        'skus': [
          {
            'listing_id': '${item['id']}-300',
            'sku_id': '${item['product_code']}_300',
            'variant_name': item['subtitle'],
            'selling_price_paise': item['min_selling_price_paise'],
            'mrp_paise': item['min_mrp_paise'],
            'available_stock': item['total_available_stock'],
            'max_redeemable_gold_coins': 50,
            'purchase_reward': {
              'reward_type': 'SILVER',
              'estimated_coins': 500,
              'summary_label': 'Earn 500 Silver Coins',
            },
          },
        ],
      });
    }
    if (method == 'GET' && uri.path == '/api/commerce/cart') {
      return const CommerceResponse(200, {
        'cart_id': 'c-vis',
        'member_label': 'Member',
        'wallet_gc': 100,
        'wallet_reserved_gc': 0,
        'payable_paise': 0,
        'gross_savings_paise': 0,
        'items': [],
        'available_offers': [],
        'payment_methods': [],
        'can_checkout': false,
      });
    }
    return const CommerceResponse(200, {});
  });
}

Future<void> _loadSdkFonts() async {
  const fontDir =
      '/Users/nirmalapanchole/development/flutter/bin/cache/artifacts/material_fonts';
  final regFile = File('$fontDir/Roboto-Regular.ttf');
  final boldFile = File('$fontDir/Roboto-Bold.ttf');
  final iconFile = File('$fontDir/MaterialIcons-Regular.otf');
  if (regFile.existsSync() && boldFile.existsSync()) {
    final regBytes = regFile.readAsBytesSync();
    final boldBytes = boldFile.readAsBytesSync();
    final robotoLoader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(regBytes)))
      ..addFont(Future.value(ByteData.sublistView(boldBytes)));
    await robotoLoader.load();
  }
  if (iconFile.existsSync()) {
    final iconBytes = iconFile.readAsBytesSync();
    final iconLoader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(iconBytes)));
    await iconLoader.load();
  }
}

Future<void> _captureScreen(
  WidgetTester tester,
  GlobalKey key,
  String outFile,
) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    final bytes = byteData!.buffer.asUint8List();
    final file = File(outFile);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
  });
}

void main() {
  const outDir =
      '/Users/nirmalapanchole/.gemini/antigravity/brain/8f8fb55f-33e8-4f34-b0fd-f71d4c65b05b/scratch/rendered_screens';
  final captureEnabled = Platform.environment['CAPTURE_SCREENSHOTS'] == '1';

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    ProductDiscoverTheme.useSystemFallback = true;
    SharedPreferences.setMockInitialValues({});
    await _loadSdkFonts();
  });

  tearDownAll(() {
    ProductDiscoverTheme.useSystemFallback = false;
  });

  testWidgets('Visual capture of Discover Product Journey screens at 390x844', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repo = _visualMockRepo();
    final keyHub = GlobalKey();
    final keyCurated = GlobalKey();
    final keyCategory = GlobalKey();
    final keyEmpty = GlobalKey();
    final keyDetail = GlobalKey();

    Future<void> pumpAndSave(
      Widget screen,
      GlobalKey k,
      String filename, {
      bool tapBrands = false,
      bool skipPrecache = false,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            commerceRepositoryProvider.overrideWithValue(repo),
            offerRepositoryProvider.overrideWithValue(_VisualOfferRepo()),
          ],
          child: RepaintBoundary(
            key: k,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: screen,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (tapBrands) {
        await tester.tap(find.text('Brands'));
        await tester.pumpAndSettle();
      }
      if (!skipPrecache) {
        await tester.runAsync(() async {
          final ctx = k.currentContext;
          if (ctx != null) {
            for (final asset in const [
              'assets/images/commerce/discover/cat_protein.webp',
              'assets/images/commerce/discover/cat_protein_thumb.webp',
              'assets/images/commerce/discover/cat_supplements.webp',
              'assets/images/commerce/discover/cat_supplements_thumb.webp',
              'assets/images/commerce/discover/cat_dna_kits.webp',
              'assets/images/commerce/discover/cat_health_checks_thumb.webp',
              'assets/images/commerce/discover/cat_protein_snacks_thumb.webp',
              'assets/images/commerce/discover/cat_wellness_packages.webp',
              'assets/images/commerce/discover/cat_smart_tech.webp',
              'assets/images/commerce/discover/cat_wearables.webp',
              'assets/images/commerce/discover/cat_top_picks.webp',
            ]) {
              await precacheImage(AssetImage(asset), ctx);
            }
          }
        });
        await tester.pumpAndSettle();
      }
      if (captureEnabled) {
        await _captureScreen(tester, k, '$outDir/$filename');
      }
    }

    await pumpAndSave(
      const ProductCatalogueHubScreen(),
      keyHub,
      '01_product_catalogue_hub.png',
    );
    await pumpAndSave(
      const CuratedPicksScreen(),
      keyCurated,
      '02_curated_picks.png',
    );
    await pumpAndSave(
      const ProductCategoryListingScreen(initialCategory: 'Protein'),
      keyCategory,
      '03_category_listing_protein.png',
    );
    await pumpAndSave(
      const ProductCategoryListingScreen(initialCategory: 'Body Checks'),
      keyEmpty,
      '04_category_empty_state.png',
    );
    final keyBrands = GlobalKey();
    await pumpAndSave(
      const ProductCatalogueHubScreen(),
      keyBrands,
      '06_brand_discovery.png',
      tapBrands: true,
    );
    await pumpAndSave(
      ProductScreen(
        id: 'prod-whey',
        openCart: () {},
        openChallenge: (_) {},
        openShop: () {},
      ),
      keyDetail,
      '05_product_detail.png',
      skipPrecache: true,
    );

    expect(tester.takeException(), isNull);
  });
}
