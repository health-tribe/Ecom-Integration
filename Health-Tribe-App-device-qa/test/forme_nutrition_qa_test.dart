import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
// ignore: implementation_imports
import 'package:google_fonts/src/google_fonts_base.dart' as gf_base;
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/demo_commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/product_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/shop_screen.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/customer_support/data/demo_care_repository.dart';
import 'package:health_tribe_app/features/customer_support/domain/models/care_models.dart';
import 'package:health_tribe_app/features/customer_support/presentation/customer_care_page.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/presentation/widgets/discover_offer_card.dart';

class _FakeAuthNotifier extends AuthController {
  _FakeAuthNotifier(this._initial);
  final AuthState _initial;

  @override
  AuthState build() => _initial;
}

class _FormeQaCommerceRepository extends DemoCommerceRepository {
  static const Product formeBcaa = Product(
    id: 'DEMO_FORME_BCAA',
    brand: 'FORME Nutrition',
    title: 'FORME Nutrition BCAA – Citrus Lime',
    images: [
      'asset:assets/images/commerce/forme_bcaa_product.webp',
      'asset:assets/images/commerce/forme_bcaa_campaign.webp',
    ],
    listings: [
      Listing(
        'DEMO_FORME_BCAA_CL_300G',
        'Citrus Lime · 300 g (30 Servings)',
        119900,
        149900,
        100,
        50,
        skuId: 'DEMO_FORME_BCAA_CL_300G',
        stockDisplayStatus: 'IN_STOCK',
        coinBenefitPaise: 5000,
        effectivePricePaise: 114900,
        purchaseReward: PurchaseRewardInfo(
          rewardType: 'GOLD',
          estimatedCoins: 20,
          summaryLabel: 'Earn 20 Gold Coins',
        ),
        skuDetails: {
          'Flavour': 'Citrus Lime',
          'Pack size': '300 g',
          'Servings': '30',
        },
      ),
    ],
    sections: {
      'Description':
          'Citrus lime flavoured amino acid supplement in a 300 g pack.',
      'Key details':
          'Sports Nutrition · BCAA / Amino Acids · Citrus Lime · 300 g · 30 servings',
    },
    rating: 4.8,
    ratingCount: 42,
    memberBadge: 'LOCAL QA',
  );

  static const Product formeProteinBar = Product(
    id: 'DEMO_FORME_PROTEIN_BAR',
    brand: 'FORME Nutrition',
    title: 'FORME Nutrition Protein Bar – Dark Chocolate Crunch',
    images: [
      'asset:assets/images/commerce/forme_protein_bar_product.webp',
      'asset:assets/images/commerce/forme_protein_bar_campaign.webp',
    ],
    listings: [
      Listing(
        'DEMO_FORME_PB_DCC',
        'Dark Chocolate Crunch · Single bar',
        11900,
        14900,
        200,
        10,
        skuId: 'DEMO_FORME_PB_DCC',
        stockDisplayStatus: 'IN_STOCK',
        coinBenefitPaise: 1000,
        effectivePricePaise: 10900,
        purchaseReward: PurchaseRewardInfo(
          rewardType: 'GOLD',
          estimatedCoins: 5,
          summaryLabel: 'Earn 5 Gold Coins',
        ),
        skuDetails: {
          'Flavour': 'Dark Chocolate Crunch',
          'Pack configuration': 'Single bar',
        },
      ),
    ],
    sections: {
      'Description':
          'Dark chocolate flavoured protein bar with a crunchy centre.',
      'Key details':
          'Healthy Snacks · Protein Bars · Chocolate Protein Bar · Dark Chocolate Crunch · Single bar',
    },
    rating: 4.7,
    ratingCount: 64,
    memberBadge: 'LOCAL QA',
  );

  static final List<Product> _items = [formeBcaa, formeProteinBar];

  @override
  Future<List<Product>> catalog({
    String? query,
    String? brandId,
    String? categoryId,
  }) async {
    var result = _items;
    if (brandId != null && brandId.trim().isNotEmpty) {
      final b = brandId.trim().toLowerCase();
      result = result
          .where((p) => p.brand.toLowerCase().contains(b) || b == 'demo_forme')
          .toList();
    }
    final q = (query ?? '').trim().toLowerCase();
    if (q.isEmpty) return result;
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    return result.where((p) {
      final hay = [
        p.id,
        p.title,
        p.brand,
        ...p.listings.map((l) => l.variant),
        ...p.listings.map((l) => l.skuId ?? ''),
        ...p.sections.values,
      ].join(' ').toLowerCase();
      return tokens.every(hay.contains);
    }).toList();
  }

  @override
  Future<Product> product(String id) async {
    for (final p in _items) {
      if (p.id == id) return p;
    }
    return formeBcaa;
  }
}

class _MergedAssetManifest implements AssetManifest {
  _MergedAssetManifest(this._inner, this._extraKeys);
  final AssetManifest _inner;
  final List<String> _extraKeys;

  @override
  List<String> listAssets() => [..._inner.listAssets(), ..._extraKeys];

  @override
  List<AssetMetadata>? getAssetVariants(String key) {
    if (_extraKeys.contains(key)) {
      return [AssetMetadata(key: key, targetDevicePixelRatio: null, main: true)];
    }
    return _inner.getAssetVariants(key);
  }
}

Future<void> _loadReadableFonts() async {
  const fontDir =
      '/Users/nirmalapanchole/development/flutter/bin/cache/artifacts/material_fonts';
  final reg = File('$fontDir/Roboto-Regular.ttf');
  final med = File('$fontDir/Roboto-Medium.ttf');
  final bold = File('$fontDir/Roboto-Bold.ttf');
  final black = File('$fontDir/Roboto-Black.ttf');
  final icons = File('$fontDir/MaterialIcons-Regular.otf');

  Future<void> loadIntoFamily(String family, List<File> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      if (f.existsSync()) {
        loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
      }
    }
    await loader.load();
  }

  await loadIntoFamily('Roboto', [reg, med, bold, black]);
  await loadIntoFamily('MaterialIcons', [icons]);

  final realManifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  const dmFontAssets = <String>[
    'google_fonts/DMSans-Regular.ttf',
    'google_fonts/DMSans-Medium.ttf',
    'google_fonts/DMSans-SemiBold.ttf',
    'google_fonts/DMSans-Bold.ttf',
    'google_fonts/DMSans-ExtraBold.ttf',
  ];
  gf_base.assetManifest = _MergedAssetManifest(realManifest, dmFontAssets);

  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('flutter/assets', (ByteData? message) async {
    if (message == null) return null;
    final key = Uri.decodeFull(
      utf8.decode(message.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes)),
    );
    if (key.startsWith('google_fonts/DMSans-')) {
      final File fontFile = key.contains('ExtraBold')
          ? black
          : key.contains('Bold')
              ? bold
              : key.contains('Medium') || key.contains('SemiBold')
                  ? med
                  : reg;
      final bytes = fontFile.readAsBytesSync();
      return ByteData.sublistView(Uint8List.fromList(bytes));
    }
    final local = File(key);
    if (local.existsSync()) {
      return ByteData.sublistView(Uint8List.fromList(local.readAsBytesSync()));
    }
    final unitAsset = File('build/unit_test_assets/$key');
    if (unitAsset.existsSync()) {
      return ByteData.sublistView(Uint8List.fromList(unitAsset.readAsBytesSync()));
    }
    return null;
  });
}

void _configurePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(860, 1760);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    await _loadReadableFonts();
  });

  test('FORME Nutrition catalog search matches all 8 English QA queries', () async {
    final repo = _FormeQaCommerceRepository();
    final queryExpectations = <String, List<String>>{
      'BCAA': ['DEMO_FORME_BCAA'],
      'Amino acids': ['DEMO_FORME_BCAA'],
      'Citrus lime': ['DEMO_FORME_BCAA'],
      'Protein bar': ['DEMO_FORME_PROTEIN_BAR'],
      'Chocolate protein bar': ['DEMO_FORME_PROTEIN_BAR'],
      'Healthy snacks': ['DEMO_FORME_PROTEIN_BAR'],
      'FORME': ['DEMO_FORME_BCAA', 'DEMO_FORME_PROTEIN_BAR'],
      'FORME Nutrition': ['DEMO_FORME_BCAA', 'DEMO_FORME_PROTEIN_BAR'],
    };
    for (final entry in queryExpectations.entries) {
      final matched = await repo.catalog(query: entry.key);
      expect(
        matched.map((p) => p.id).toList(),
        equals(entry.value),
        reason: 'Catalog query "${entry.key}" mismatch',
      );
    }
  });

  testWidgets('Marketing cards golden renders both FORME WebP banners', (
    tester,
  ) async {
    _configurePhoneViewport(tester);

    const bcaaCampaign = OfferProduct(
      id: 'DEMO_FORME_BCAA_DISCOVERY',
      isActive: true,
      title: 'Fuel Your Next Move',
      subtitle: 'FORME Nutrition BCAA – Citrus Lime',
      brand: 'FORME Nutrition',
      productImageUrl: 'assets/images/commerce/forme_bcaa_campaign.webp',
      offerPrice: 1199,
      originalPrice: 1499,
      discountLabel: '20% OFF',
      ctaText: 'Explore BCAA',
      targetType: 'product',
      targetProductId: 'DEMO_FORME_BCAA',
    );
    const barCampaign = OfferProduct(
      id: 'DEMO_FORME_PROTEIN_BAR_DISCOVERY',
      isActive: true,
      title: 'Make Every Bite Count',
      subtitle: 'FORME Nutrition Protein Bar – Dark Chocolate Crunch',
      brand: 'FORME Nutrition',
      productImageUrl: 'assets/images/commerce/forme_protein_bar_campaign.webp',
      offerPrice: 119,
      originalPrice: 149,
      discountLabel: '20% OFF',
      ctaText: 'Explore Protein Bar',
      targetType: 'product',
      targetProductId: 'DEMO_FORME_PROTEIN_BAR',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: Scaffold(
          backgroundColor: const Color(0xFFF6FBF9),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DiscoverOfferCarousel(
                    offers: const [bcaaCampaign, barCampaign],
                    onOfferTap: (_) {},
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: DiscoverOfferCard(
                      offer: barCampaign,
                      height: 344,
                      onTap: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final cardContext = tester.element(find.byType(Scaffold).first);
    await tester.runAsync(() async {
      await precacheImage(
        const AssetImage('assets/images/commerce/forme_bcaa_campaign.webp'),
        cardContext,
      );
      await precacheImage(
        const AssetImage(
          'assets/images/commerce/forme_protein_bar_campaign.webp',
        ),
        cardContext,
      );
      await GoogleFonts.pendingFonts();
    });
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/forme_marketing_cards.png'),
    );
  });

  testWidgets('CommerceShopScreen renders FORME listings & search filtering', (
    tester,
  ) async {
    _configurePhoneViewport(tester);
    final repo = _FormeQaCommerceRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [commerceRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: const CommerceShopScreen(title: 'FORME Nutrition Catalog'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final shopContext = tester.element(find.byType(CommerceShopScreen));
    await tester.runAsync(() async {
      await precacheImage(
        const AssetImage('assets/images/commerce/forme_bcaa_product.webp'),
        shopContext,
      );
      await precacheImage(
        const AssetImage('assets/images/commerce/forme_protein_bar_product.webp'),
        shopContext,
      );
      await GoogleFonts.pendingFonts();
    });
    await tester.pumpAndSettle();

    expect(find.text('FORME Nutrition BCAA – Citrus Lime'), findsOneWidget);
    expect(
      find.text('FORME Nutrition Protein Bar – Dark Chocolate Crunch'),
      findsOneWidget,
    );
    await expectLater(
      find.byType(CommerceShopScreen),
      matchesGoldenFile('goldens/forme_product_listings.png'),
    );

    await tester.enterText(find.byType(TextField).first, 'Protein bar');
    await tester.pumpAndSettle();
    expect(
      find.text('FORME Nutrition Protein Bar – Dark Chocolate Crunch'),
      findsOneWidget,
    );
    expect(find.text('FORME Nutrition BCAA – Citrus Lime'), findsNothing);
  });

  testWidgets('ProductScreen renders FORME BCAA detail page', (tester) async {
    _configurePhoneViewport(tester);
    final repo = _FormeQaCommerceRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [commerceRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: ProductScreen(
            key: const ValueKey('forme-bcaa-detail'),
            id: 'DEMO_FORME_BCAA',
            openCart: () {},
            openChallenge: (_) {},
            openShop: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('₹1,199', findRichText: true, skipOffstage: false),
      findsAtLeastNWidgets(1),
    );
    await expectLater(
      find.byType(ProductScreen),
      matchesGoldenFile('goldens/forme_product_detail_bcaa.png'),
    );
  });

  testWidgets('ProductScreen renders FORME Protein Bar detail page', (
    tester,
  ) async {
    _configurePhoneViewport(tester);
    final repo = _FormeQaCommerceRepository();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [commerceRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: ProductScreen(
            key: const ValueKey('forme-bar-detail'),
            id: 'DEMO_FORME_PROTEIN_BAR',
            openCart: () {},
            openChallenge: (_) {},
            openShop: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('₹119', findRichText: true, skipOffstage: false),
      findsAtLeastNWidgets(1),
    );
    await expectLater(
      find.byType(ProductScreen),
      matchesGoldenFile('goldens/forme_product_detail_protein_bar.png'),
    );
  });

  testWidgets('Customer Care ML discovery triggers Shop without ticket creation', (
    tester,
  ) async {
    _configurePhoneViewport(tester);

    final sharedMl = SharedMlService(
      sharedFlags: SharedRuntimeFlags.allEnabled,
      languageAdapter: const UnavailableLanguageIdentifierAdapter(),
    );
    addTearDown(sharedMl.dispose);

    const scope = CareScope('cust-forme-qa', 1);
    final currentScope = ValueNotifier<CareScope?>(scope);
    final careRepo = DemoCareRepository();
    final marketplaceOpened = <Map<String, String?>>[];

    final coord = CareIntelligenceCoordinator(
      config: const CareIntelligenceConfig(
        flags: CareIntelligenceFeatureFlags.allEnabled,
      ),
      sharedMlService: sharedMl,
    );
    addTearDown(coord.dispose);
    await coord.setAuthenticatedSession(
      const CareSessionScope(accountId: 'cust-forme-qa', sessionEpoch: 1),
    );

    final bcaaCtrl = CareIntelligenceController(
      coordinator: coord,
      initialScope: const CareSessionScope(
        accountId: 'cust-forme-qa',
        sessionEpoch: 1,
      ),
    );
    final bcaaRes = await bcaaCtrl.analyzeText(
      'BCAA chahiye',
      screenTag: 'chat',
    );
    final bcaaTopIntent =
        bcaaRes?.intentResult?.topRankedCtas().firstOrNull?.intentId;
    bcaaCtrl.dispose();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _FakeAuthNotifier(
              Authenticated(
                userId: 'cust-forme-qa',
                expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
              ),
            ),
          ),
          careIntelligenceFeatureFlagsProvider.overrideWithValue(
            CareIntelligenceFeatureFlags.allEnabled,
          ),
          sharedMlServiceProvider.overrideWith((ref) => sharedMl),
        ],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: CustomerCarePage(
            repository: careRepo,
            scope: scope,
            currentScope: currentScope,
            textTheme: ThemeData(fontFamily: 'Roboto').textTheme,
            intelligenceCoordinator: coord,
            onOpenMarketplace: ({query, brand, category}) async {
              marketplaceOpened.add({
                'query': query,
                'brand': brand,
                'category': category,
              });
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Chat with support'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'Chocolate protein bar dikhao',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(
      find.byType(CareIntelligenceAssistantCard, skipOffstage: false),
      findsOneWidget,
    );
    final exploreBtn = find.text('Explore Products in Shop', skipOffstage: false);
    expect(exploreBtn, findsAtLeastNWidgets(1));

    await expectLater(
      find.byType(CustomerCarePage),
      matchesGoldenFile('goldens/forme_customer_care_discovery.png'),
    );

    await tester.ensureVisible(exploreBtn.first);
    await tester.tap(exploreBtn.first);
    await tester.pumpAndSettle();
    expect(marketplaceOpened, hasLength(1));
    expect(marketplaceOpened.first['query'], 'chocolate protein bar');
    expect(await careRepo.tickets(), isEmpty);

    // ignore: avoid_print
    print(
      'FORME_ML_DISCOVERY_VERIFIED bcaa_chahiye_top_intent=$bcaaTopIntent '
      'choc_bar_opened=${marketplaceOpened.first}',
    );
  });
}
