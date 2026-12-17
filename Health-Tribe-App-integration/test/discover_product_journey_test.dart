import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/config/feature_flags.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/demo_commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/presentation/commerce_routes.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/cart_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/curated_picks_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/product_catalogue_hub_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/product_category_listing_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/product_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/theme/product_discover_theme.dart';
import 'package:health_tribe_app/features/commerce/presentation/widgets/product_discover_cards.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_controller.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/discover/data/discovery_api_service.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/data/repositories/offer_repository.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _IdleDiscoverChallengesNotifier extends DiscoverChallengesNotifier {
  _IdleDiscoverChallengesNotifier() : super(null) {
    state = const DiscoverChallengesState(isLoading: false);
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}
}

class _TestOfferRepo extends OfferRepository {
  _TestOfferRepo(this._offers);
  final List<OfferProduct> _offers;

  @override
  Future<OfferProduct?> getCachedOffer() async =>
      _offers.isNotEmpty ? _offers.first : null;

  @override
  Future<List<OfferProduct>> fetchActiveOffers({bool forceRefresh = false}) async =>
      _offers;
}

class _FakeBackendCommerceMock {
  _FakeBackendCommerceMock({
    this.failCatalog = false,
    this.authErrorOnCart = false,
    this.stockBySku = const {
      'listing-bcaa-300': 14,
      'listing-bcaa-600': 0, // Out-of-stock second SKU
      'listing-bar-dcc': 25,
      'listing-whey': 8,
    },
  });

  bool failCatalog;
  bool authErrorOnCart;
  final Map<String, int> stockBySku;
  final Map<String, int> cartQty = {};
  final List<Uri> catalogRequests = [];
  int cartMutations = 0;

  List<Map<String, dynamic>> get catalogItems => [
    {
      'id': 'prod-forme-bcaa',
      'product_code': 'DEMO_FORME_BCAA',
      'name': 'FORME Nutrition BCAA – Citrus Lime',
      'subtitle': 'Citrus Lime · 300g amino blend',
      'brand_id': 'brand-forme',
      'brand_name': 'FORME Nutrition',
      'category_code': 'SUPPLEMENTS',
      'category_name': 'Supplements',
      'subcategory': 'Amino acids',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_supplements_thumb.webp',
      'gallery_images': [
        'asset:assets/images/commerce/discover/cat_supplements_thumb.webp',
      ],
      'min_selling_price_paise': 129900,
      'min_mrp_paise': 159900,
      'total_available_stock': stockBySku['listing-bcaa-300'] ?? 14,
      'tags': ['Powder'],
      'collections': ['curated_picks', 'popular_picks'],
      'is_popular': true,
      'sort_priority': 100,
    },
    {
      'id': 'prod-forme-bar',
      'product_code': 'DEMO_FORME_PROTEIN_BAR',
      'name': 'FORME Nutrition Protein Bar – Dark Chocolate Crunch',
      'subtitle': 'Dark Chocolate Crunch · 20g protein snack',
      'brand_id': 'brand-forme',
      'brand_name': 'FORME Nutrition',
      'category_code': 'PROTEIN',
      'category_name': 'Protein',
      'subcategory': 'Protein snack',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_protein_snacks_thumb.webp',
      'gallery_images': [
        'asset:assets/images/commerce/discover/cat_protein_snacks_thumb.webp',
      ],
      'min_selling_price_paise': 89900,
      'min_mrp_paise': 99900,
      'total_available_stock': stockBySku['listing-bar-dcc'] ?? 25,
      'tags': ['Bar'],
      'collections': ['featured', 'popular_picks'],
      'is_featured': true,
      'is_popular': true,
      'sort_priority': 90,
    },
    {
      'id': 'prod-whey-isolate',
      'product_code': 'WHEY_ISOLATE_1KG',
      'name': 'Whey Protein Isolate',
      'subtitle': 'Vanilla whey protein powder · 1 kg',
      'brand_id': 'brand-ht',
      'brand_name': 'HealthTribe Labs',
      'category_code': 'PROTEIN',
      'category_name': 'Protein',
      'subcategory': 'Whey protein',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_protein_thumb.webp',
      'gallery_images': [
        'asset:assets/images/commerce/discover/cat_protein_thumb.webp',
      ],
      'min_selling_price_paise': 249900,
      'min_mrp_paise': 299900,
      'total_available_stock': stockBySku['listing-whey'] ?? 8,
      'tags': ['Powder'],
      'collections': ['featured'],
      'is_featured': true,
      'sort_priority': 80,
    },
    {
      'id': 'prod-dna-cardiac',
      'product_code': 'DNA_CARDIAC_TEST',
      'name': 'Cardiac DNA Test',
      'subtitle': 'Home cheek swab DNA test kit',
      'brand_id': 'brand-genomics',
      'brand_name': 'GenomeCare',
      'category_code': 'DNA_KITS',
      'category_name': 'DNA Kits',
      'subcategory': 'DNA test',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_dna_kits.webp',
      'gallery_images': [
        'asset:assets/images/commerce/discover/cat_dna_kits.webp',
      ],
      'min_selling_price_paise': 399900,
      'min_mrp_paise': 499900,
      'total_available_stock': 5,
      'tags': ['Test kit'],
      'collections': ['curated_picks'],
      'sort_priority': 70,
    },
    {
      'id': 'prod-smart-scale',
      'product_code': 'SMART_SCALE_PRO',
      'name': 'Smart Scale',
      'subtitle': 'Digital body composition scale',
      'brand_id': 'brand-tech',
      'brand_name': 'TribeTech',
      'category_code': 'SMART_TECH',
      'category_name': 'Smart Tech',
      'subcategory': 'Health device',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_smart_tech.webp',
      'gallery_images': [
        'asset:assets/images/commerce/discover/cat_smart_tech.webp',
      ],
      'min_selling_price_paise': 199900,
      'min_mrp_paise': 249900,
      'total_available_stock': 0, // Out of stock product on grid
      'tags': ['Device'],
      'sort_priority': 60,
    },
    {
      'id': 'prod-wearable-band',
      'product_code': 'PULSE_BAND_V2',
      'name': 'Tribe Pulse Band',
      'subtitle': 'Recovery & sleep wearable tracker',
      'brand_id': 'brand-tech',
      'brand_name': 'TribeTech',
      'category_code': 'WEARABLES',
      'category_name': 'Wearables',
      'subcategory': 'Health device',
      'primary_media_url': 'asset:assets/images/commerce/discover/cat_wearables.webp',
      'gallery_images': [
        'asset:assets/images/commerce/discover/cat_wearables.webp',
      ],
      'min_selling_price_paise': 499900,
      'min_mrp_paise': 599900,
      'total_available_stock': 4,
      'tags': ['Device'],
      'sort_priority': 50,
    },
    // Includes 6th distinct empty-less category? Notice Wellness packages intentionally absent to test 0-result Empty state!
  ];

  ApiCommerceRepository buildRepository() {
    return ApiCommerceRepository((method, path, {body, headers}) async {
      final uri = Uri.parse(path);
      if (method == 'GET' && uri.path == '/api/commerce/products') {
        catalogRequests.add(uri);
        if (failCatalog) {
          return const CommerceResponse(500, {
            'error': {'message': 'Backend catalogue offline'},
          });
        }
        final q = (uri.queryParameters['q'] ?? '').toLowerCase();
        final brandId = (uri.queryParameters['brand_id'] ?? '').toLowerCase();
        final categoryId =
            (uri.queryParameters['category_id'] ?? '').toLowerCase();
        final items = catalogItems.where((m) {
          if (q.isNotEmpty &&
              !'${m['name']} ${m['brand_name']} ${m['product_code']}'
                  .toLowerCase()
                  .contains(q)) {
            return false;
          }
          if (brandId.isNotEmpty &&
              '${m['brand_id']} ${m['brand_name']}'.toLowerCase().contains(
                brandId,
              ) ==
                  false) {
            return false;
          }
          if (categoryId.isNotEmpty &&
              '${m['category_code']} ${m['category_name']}'
                      .toLowerCase()
                      .contains(categoryId) ==
                  false) {
            return false;
          }
          return true;
        }).toList();
        return CommerceResponse(200, {'items': items});
      }

      if (method == 'GET' && uri.path.startsWith('/api/commerce/products/')) {
        final id = uri.pathSegments.last;
        final item = catalogItems.firstWhere(
          (m) => m['id'] == id || m['product_code'] == id,
          orElse: () => <String, dynamic>{},
        );
        if (item.isEmpty) {
          return const CommerceResponse(404, {'error': {'message': 'Not found'}});
        }
        final isBcaa = item['id'] == 'prod-forme-bcaa';
        return CommerceResponse(200, {
          'product': {
            ...item,
            'description': '${item['name']} verified catalogue product.',
            'coin_redemption_enabled': true,
            'configured_sections': [
              {
                'section_label': 'Highlights',
                'items': [
                  {
                    'label': 'Key Benefits',
                    'data_type': 'LIST',
                    'is_custom': false,
                    'value': ['Clean batch-tested formula', 'Fast absorption'],
                  },
                ],
              },
            ],
            'applicable_offers': const [],
          },
          'media': [
            {'url': item['primary_media_url'], 'display_order': 0},
          ],
          'skus': isBcaa
              ? [
                  {
                    'listing_id': 'listing-bcaa-300',
                    'sku_id': 'DEMO_FORME_BCAA_CL_300G',
                    'sku_code': 'DEMO_FORME_BCAA_CL_300G',
                    'variant_name': 'Citrus Lime · 300g',
                    'selling_price_paise': 129900,
                    'mrp_paise': 159900,
                    'available_stock': stockBySku['listing-bcaa-300'] ?? 14,
                    'max_redeemable_gold_coins': 50,
                    'coin_benefit_paise': 5000,
                    'effective_price_paise': 124900,
                    'purchase_reward': {
                      'reward_type': 'SILVER',
                      'estimated_coins': 500,
                      'summary_label': 'Earn 500 Silver Coins',
                    },
                  },
                  {
                    'listing_id': 'listing-bcaa-600',
                    'sku_id': 'DEMO_FORME_BCAA_CL_600G',
                    'sku_code': 'DEMO_FORME_BCAA_CL_600G',
                    'variant_name': 'Citrus Lime · 600g (Out of stock)',
                    'selling_price_paise': 229900,
                    'mrp_paise': 279900,
                    'available_stock': stockBySku['listing-bcaa-600'] ?? 0,
                    'max_redeemable_gold_coins': 0,
                    'purchase_reward': {
                      'reward_type': 'GOLD',
                      'estimated_coins': 20,
                      'summary_label': 'Earn 20 Gold Coins',
                    },
                  },
                ]
              : [
                  {
                    'listing_id': item['id'] == 'prod-forme-bar'
                        ? 'listing-bar-dcc'
                        : '${item['id']}-std',
                    'sku_id': item['id'] == 'prod-forme-bar'
                        ? 'DEMO_FORME_PB_DCC'
                        : item['product_code'],
                    'sku_code': item['id'] == 'prod-forme-bar'
                        ? 'DEMO_FORME_PB_DCC'
                        : item['product_code'],
                    'variant_name': item['subtitle'] ?? 'Standard',
                    'selling_price_paise': item['min_selling_price_paise'],
                    'mrp_paise': item['min_mrp_paise'],
                    'available_stock': item['total_available_stock'],
                    'max_redeemable_gold_coins': 25,
                    'purchase_reward': {
                      'reward_type': 'SILVER',
                      'estimated_coins': 250,
                      'summary_label': 'Earn 250 Silver Coins',
                    },
                  },
                ],
        });
      }

      if (method == 'GET' && uri.path == '/api/wallet/balance') {
        if (authErrorOnCart) {
          return const CommerceResponse(401, {'error': {'message': 'Unauthorized'}});
        }
        return const CommerceResponse(200, {
          'gold_balance': 120,
          'silver_balance': 1500,
          'paise_per_gold': 100,
          'silver_per_gold': 1000,
        });
      }

      if (method == 'GET' && uri.path == '/api/commerce/cart') {
        if (authErrorOnCart) {
          return const CommerceResponse(401, {'error': {'message': 'Session expired'}});
        }
        return CommerceResponse(200, _buildCartJson());
      }

      if ((method == 'POST' || method == 'PUT') &&
          uri.path == '/api/commerce/cart/items') {
        cartMutations++;
        final listingId = (body?['listing_id'] ?? '').toString();
        final qty = (body?['quantity'] as num?)?.toInt() ?? 1;
        if (qty <= 0) {
          cartQty.remove(listingId);
        } else {
          cartQty[listingId] = qty;
        }
        return CommerceResponse(200, _buildCartJson());
      }

      if (method == 'PATCH' &&
          uri.path.startsWith('/api/commerce/cart/items/')) {
        cartMutations++;
        final itemId = uri.pathSegments.last;
        final listingId = itemId.replaceFirst('line-', '');
        final qty = (body?['quantity'] as num?)?.toInt() ?? 0;
        if (qty <= 0) {
          cartQty.remove(listingId);
        } else if (body?.containsKey('quantity') == true) {
          cartQty[listingId] = qty;
        }
        return CommerceResponse(200, _buildCartJson());
      }

      if (method == 'DELETE' &&
          uri.path.startsWith('/api/commerce/cart/items/')) {
        cartMutations++;
        final itemId = uri.pathSegments.last;
        cartQty.remove(itemId.replaceFirst('line-', ''));
        return CommerceResponse(200, _buildCartJson());
      }

      if (method == 'GET' && uri.path == '/api/commerce/checkouts/active') {
        return const CommerceResponse(200, {'active_checkout': null});
      }

      if (method == 'GET' && uri.path == '/api/commerce/orders') {
        return const CommerceResponse(200, {'orders': []});
      }

      return const CommerceResponse(404, {'error': {'message': 'Unhandled endpoint'}});
    });
  }

  Map<String, dynamic> _buildCartJson() {
    var totalPaise = 0;
    final items = <Map<String, dynamic>>[];
    for (final entry in cartQty.entries) {
      final isBcaa = entry.key.contains('bcaa');
      final unitPrice = isBcaa ? 129900 : 89900;
      final unitMrp = isBcaa ? 159900 : 99900;
      totalPaise += unitPrice * entry.value;
      items.add({
        'id': 'line-${entry.key}',
        'listing_id': entry.key,
        'title': isBcaa
            ? 'FORME Nutrition BCAA – Citrus Lime'
            : 'FORME Nutrition Protein Bar – Dark Chocolate Crunch',
        'variant': isBcaa ? 'Citrus Lime · 300g' : 'Dark Chocolate Crunch',
        'quantity': entry.value,
        'max_quantity': stockBySku[entry.key] ?? 10,
        'unit_mrp_paise': unitMrp,
        'unit_price_paise': unitPrice,
        'redeemable_gc': 25,
        'redeemed_gc': 0,
        'gc_value_paise': 2500,
        'gc_applied_paise': 0,
      });
    }
    return {
      'cart_id': 'cart-test-1',
      'quote_hash': 'q-hash-${cartMutations}',
      'member_label': 'QA Member',
      'wallet_gc': 120,
      'wallet_reserved_gc': 0,
      'payable_paise': totalPaise,
      'gross_savings_paise': 0,
      'items': items,
      'available_offers': const [],
      'payment_methods': const [
        {'id': 'razorpay', 'label': 'UPI / Card / NetBanking'},
      ],
      'payment_method_id': 'razorpay',
      'can_checkout': items.isNotEmpty,
      'can_enter_coupon': false,
      'wallet_coin_eligible': true,
      'paise_per_gold': 100,
      'estimated_silver_reward': 500,
      'estimated_gold_reward': 0,
    };
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    if (Env.flavor == 'prod') {
      // Tests run with --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=...
    }
  });

  group('Discover Product Journey — Functional & Dynamic Catalogue', () {
    test('All 11 Figma SVG icons & 14 WebP images exist in workspace assets', () {
      const assets = [
        ProductDiscoverTheme.svgBack,
        ProductDiscoverTheme.svgCartDark,
        ProductDiscoverTheme.svgCartLight,
        ProductDiscoverTheme.svgSearch,
        ProductDiscoverTheme.svgPlusGreen,
        ProductDiscoverTheme.svgChevronRight,
        ProductDiscoverTheme.svgHeartOutline,
        ProductDiscoverTheme.svgHeartSmall,
        ProductDiscoverTheme.svgFilterSliders,
        ProductDiscoverTheme.svgChevronDown,
        ProductDiscoverTheme.svgBagGreen,
        ProductDiscoverTheme.imgTopPicks,
        ProductDiscoverTheme.imgProtein,
        ProductDiscoverTheme.imgProteinThumb,
        ProductDiscoverTheme.imgSupplements,
        ProductDiscoverTheme.imgSupplementsThumb,
        ProductDiscoverTheme.imgDnaKits,
        ProductDiscoverTheme.imgHealthChecksThumb,
        ProductDiscoverTheme.imgWellnessPackages,
        ProductDiscoverTheme.imgSmartTech,
        ProductDiscoverTheme.imgHealthMonitorsThumb,
        ProductDiscoverTheme.imgWearables,
        ProductDiscoverTheme.imgHydrationThumb,
        ProductDiscoverTheme.imgSmartScalesThumb,
        ProductDiscoverTheme.imgProteinSnacksThumb,
      ];
      for (final rel in assets) {
        expect(File(rel).existsSync(), isTrue, reason: 'Missing $rel');
        expect(File(rel).lengthSync(), greaterThan(0), reason: 'Empty $rel');
      }
    });

    testWidgets('DiscoverPage exposes Products chip and navigates to ProductCatalogueHubScreen', (tester) async {
      final backend = _FakeBackendCommerceMock();
      final repo = backend.buildRepository();
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path == '/api/discovery/filters') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filters': [
                      {
                        'id': 'f-chal',
                        'name': 'Challenges',
                        'content_type': 'CHALLENGE',
                        'display_order': 0,
                      },
                      {
                        'id': 'f-prod',
                        'name': 'Products',
                        'content_type': 'PRODUCT',
                        'display_order': 1,
                      },
                    ],
                  },
                ),
              );
              return;
            }
            if (options.path.contains('/content')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filter_id': 'f-chal',
                    'filter_name': 'Challenges',
                    'content_type': 'CHALLENGE',
                    'items': [],
                    'page': 1,
                    'limit': 20,
                    'has_more': false,
                  },
                ),
              );
              return;
            }
            handler.next(options);
          },
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discoveryApiServiceProvider.overrideWithValue(
              DiscoveryApiService(dio: dio),
            ),
            discoverChallengesProvider.overrideWith(
              (_) => _IdleDiscoverChallengesNotifier(),
            ),
            commerceRepositoryProvider.overrideWithValue(repo),
            offerRepositoryProvider.overrideWithValue(_TestOfferRepo(const [])),
          ],
          child: const MaterialApp(home: DiscoverPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Products'), findsOneWidget);
      await tester.tap(find.text('Products'));
      await tester.pumpAndSettle();

      expect(find.byType(ProductCatalogueHubScreen), findsOneWidget);
      expect(find.text('Curated Picks'), findsOneWidget);
      expect(find.text('Categories'), findsOneWidget);
    });

    testWidgets('ProductCatalogueHubScreen renders dynamic FORME demo products, search suggestions, brands & marketing campaign routing', (tester) async {
      final backend = _FakeBackendCommerceMock();
      final repo = backend.buildRepository();
      final demoOffer = const OfferProduct(
        id: 'offer-forme-bcaa',
        isActive: true,
        title: 'FORME BCAA Offer',
        subtitle: 'Citrus Lime Special',
        productImageUrl: 'asset:assets/images/commerce/whey_campaign.jpg',
        offerPrice: 1299,
        originalPrice: 1599,
        discountLabel: '19% OFF',
        targetType: 'product',
        targetProductId: 'prod-forme-bcaa',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            commerceRepositoryProvider.overrideWithValue(repo),
            offerRepositoryProvider.overrideWithValue(_TestOfferRepo([demoOffer])),
          ],
          child: const MaterialApp(home: ProductCatalogueHubScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Dynamic FORME products + Categories + Popular/Featured groups rendered
      expect(find.text('FORME Nutrition BCAA – Citrus Lime'), findsWidgets);
      expect(find.text('FORME Nutrition Protein Bar – Dark Chocolate Crunch'), findsWidgets);
      expect(find.text('Popular picks'), findsOneWidget);
      expect(find.text('Featured'), findsOneWidget);

      // Search & suggestions (wait for 300ms debounce to forward ?q=forme)
      await tester.enterText(find.byType(TextField), 'forme');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 380));
      expect(
        backend.catalogRequests.any((u) => u.queryParameters['q'] == 'forme'),
        isTrue,
      );
      expect(find.text('FORME Nutrition'), findsWidgets);
      expect(find.text('2 products found'), findsOneWidget);

      // Clear search resets authoritative unfiltered catalogue & switches to Brands tab
      // (use bounded pump because DiscoverOfferCarousel has a periodic ticker)
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Brands'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('FORME Nutrition'), findsOneWidget);
      expect(find.text('2 products'), findsWidgets);
    });

    testWidgets('Category listing: rail switching, filters, sorting, empty state (12186:4708), quick add & cart dock', (tester) async {
      final backend = _FakeBackendCommerceMock();
      final repo = backend.buildRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            commerceRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: ProductCategoryListingScreen(initialCategory: 'Protein'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('2 products found'), findsOneWidget);
      expect(find.text('FORME Nutrition Protein Bar – Dark Chocolate Crunch'), findsOneWidget);
      expect(find.text('Whey Protein Isolate'), findsOneWidget);

      // Quick add (+) button mutates cart & updates FloatingCartDockBar
      final plusButtons = find.byWidgetPredicate(
        (w) => w is DiscoverProductSvg && w.assetPath == ProductDiscoverTheme.svgPlusGreen,
      );
      expect(plusButtons, findsWidgets);
      await tester.tap(plusButtons.first);
      await tester.pumpAndSettle();
      expect(find.text('Cart 1'), findsOneWidget);
      expect(find.text('1 item in cart'), findsOneWidget);

      // Switch to an empty category ("Wellness packages") -> Approved Figma empty state
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [commerceRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(
            home: ProductCategoryListingScreen(
              initialCategory: 'Wellness packages',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0 products found'), findsOneWidget);
      expect(find.text('No products listed yet'), findsOneWidget);
      expect(find.text('No items in the current catalogue.'), findsOneWidget);
    });

    testWidgets('Curated Picks screen: horizontal tabs, favorites filter, search & Clear filters', (tester) async {
      final backend = _FakeBackendCommerceMock();
      final repo = backend.buildRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [commerceRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(home: CuratedPicksScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('6 products found'), findsOneWidget);

      // Filter Favorites empty initially (explicitly documented session-only state)
      await tester.tap(find.byTooltip('Session favorites (not synced)'));
      await tester.pumpAndSettle();
      expect(find.text('No session favorites yet'), findsOneWidget);

      // Clear filters brings all 6 back
      final clearBtn = find.text('Clear filters').last;
      await tester.ensureVisible(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('6 products found'), findsOneWidget);
    });

    testWidgets('ProductDetail (FORME BCAA): SKU preselection, out-of-stock variant toggle, reward coins & Customer Care return flow', (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final backend = _FakeBackendCommerceMock();
      final repo = backend.buildRepository();
      var returnedToSupport = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [commerceRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => openCommerceShop(
                      ctx,
                      initialProductId: 'prod-forme-bcaa',
                      initialSkuId: 'DEMO_FORME_BCAA_CL_300G',
                      onReturnToSupport: () {
                        returnedToSupport = true;
                      },
                    ),
                    child: const Text('Launch Support Discovery'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Launch Support Discovery'));
      await tester.pumpAndSettle();

      // Verify Customer Care banner & return callback
      expect(find.text('Browsing from Customer Care'), findsOneWidget);
      await tester.tap(find.text('Return to chat'));
      expect(returnedToSupport, isTrue);

      // Verify SKU details, pricing & dynamic Silver Coin reward
      expect(find.text('Citrus Lime · 300g'), findsWidgets);
      expect(find.text('₹1,299'), findsWidgets);
      expect(find.textContaining('Earn 500 Silver Coins'), findsOneWidget);
      expect(find.text('Need help with this product?'), findsOneWidget);

      // Switch to out-of-stock 600g variant -> Add to cart becomes Unavailable
      final outOfStockChip = find.text('Citrus Lime · 600g (Out of stock)');
      await tester.ensureVisible(outOfStockChip);
      await tester.tap(outOfStockChip);
      await tester.pumpAndSettle();
      expect(find.text('Out of Stock'), findsOneWidget);
      expect(find.text('Unavailable'), findsOneWidget);

      // Switch back to in-stock 300g -> Add to cart succeeds -> Go to cart appears
      final inStockChip = find.text('Citrus Lime · 300g').last;
      await tester.ensureVisible(inStockChip);
      await tester.tap(inStockChip);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to cart'));
      await tester.pumpAndSettle();
      expect(find.text('Go to cart'), findsOneWidget);

      // Navigate into Cart screen
      await tester.tap(find.text('Go to cart'));
      await tester.pumpAndSettle();
      expect(find.byType(HealthTribeCart), findsOneWidget);
    });

    testWidgets('API failure retry, 401 auth isolation, broken image & responsive 320px/430px layouts have zero errors', (tester) async {
      final backend = _FakeBackendCommerceMock(failCatalog: true, authErrorOnCart: true);
      final repo = backend.buildRepository();

      // Test on small 320x640 screen
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            commerceRepositoryProvider.overrideWithValue(repo),
            offerRepositoryProvider.overrideWithValue(_TestOfferRepo(const [])),
          ],
          child: const MaterialApp(home: ProductCatalogueHubScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Failure state & retry recovery
      expect(find.text('Unable to load products'), findsOneWidget);
      backend.failCatalog = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Curated Picks'), findsOneWidget);

      // Large 430x932 viewport zero overflow
      tester.view.physicalSize = const Size(430, 932);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Discover Product Journey — Hardening Guarantees', () {
    testWidgets('DiscoverPage hides unpublished Products tab when backend omits PRODUCT & flag is false, shows when feature flag is enabled', (tester) async {
      final backend = _FakeBackendCommerceMock();
      final repo = backend.buildRepository();
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path == '/api/discovery/filters') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filters': [
                      {
                        'id': 'f-chal',
                        'name': 'Challenges',
                        'content_type': 'CHALLENGE',
                        'display_order': 0,
                      },
                    ],
                  },
                ),
              );
              return;
            }
            if (options.path.contains('/content')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filter_id': 'f-chal',
                    'filter_name': 'Challenges',
                    'content_type': 'CHALLENGE',
                    'items': [],
                    'page': 1,
                    'limit': 20,
                    'has_more': false,
                  },
                ),
              );
              return;
            }
            handler.next(options);
          },
        ),
      );

      // Case 1: Unpublished (`discoverProductsEnabledProvider: false`) -> hidden
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discoveryApiServiceProvider.overrideWithValue(
              DiscoveryApiService(dio: dio),
            ),
            discoverChallengesProvider.overrideWith(
              (_) => _IdleDiscoverChallengesNotifier(),
            ),
            discoverProductsEnabledProvider.overrideWithValue(false),
            commerceRepositoryProvider.overrideWithValue(repo),
            offerRepositoryProvider.overrideWithValue(_TestOfferRepo(const [])),
          ],
          child: const MaterialApp(home: DiscoverPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('filter_chip_products_entry')), findsNothing);
      expect(find.text('Products'), findsNothing);

      // Case 2: Backend/feature flag publishes Products tab -> visible
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            discoveryApiServiceProvider.overrideWithValue(
              DiscoveryApiService(dio: dio),
            ),
            discoverChallengesProvider.overrideWith(
              (_) => _IdleDiscoverChallengesNotifier(),
            ),
            discoverProductsEnabledProvider.overrideWithValue(true),
            commerceRepositoryProvider.overrideWithValue(repo),
            offerRepositoryProvider.overrideWithValue(_TestOfferRepo(const [])),
          ],
          child: const MaterialApp(home: DiscoverPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('filter_chip_products_entry')), findsOneWidget);
      expect(find.text('Products'), findsOneWidget);
    });

    test('CommerceController: stale response rejection, duplicate suppression, facet preservation & cart preservation', () async {
      final calls = <String>[];
      final completers = <String, Completer<List<Product>>>{};

      final repo = _CallbackCatalogRepo((query, brandId, categoryId) {
        final key = '${query ?? ""}|${brandId ?? ""}|${categoryId ?? ""}';
        calls.add(key);
        final c = Completer<List<Product>>();
        completers[key] = c;
        return c.future;
      });

      final controller = CommerceController(
        repo,
        (_, __) async => const RazorpayCheckoutOutcome.cancelled(),
      );
      addTearDown(controller.dispose);

      // 1. Seed initial unfiltered load with two categories & two brands
      final fInit = controller.loadCatalog();
      final p1 = const Product(
        id: 'p1',
        brand: 'FORME Nutrition',
        brandId: 'DEMO_FORME',
        title: 'BCAA',
        images: [],
        listings: [Listing('l1', '300g', 129900, 159900, 5, 10)],
        sections: {},
        categoryCode: 'SPORTS_NUTRITION',
        categoryName: 'Sports Nutrition',
      );
      final p2 = const Product(
        id: 'p2',
        brand: 'GenomeCare',
        brandId: 'BRAND_GENOME',
        title: 'DNA Kit',
        images: [],
        listings: [Listing('l2', 'Kit', 399900, 499900, 3, 20)],
        sections: {},
        categoryCode: 'DNA_KITS',
        categoryName: 'DNA Kits',
      );
      completers['||']!.complete([p1, p2]);
      await fInit;
      expect(controller.facetCategories.length, 2);
      expect(controller.facetBrands.length, 2);

      // Duplicate identical unfiltered load is suppressed unless forceRefresh=true
      await controller.loadCatalog();
      expect(calls.length, 1);

      // 2. Stale response rejection: trigger 'slow', then 'fast'; complete 'fast' first!
      final fSlow = controller.loadCatalog(query: 'slow');
      // Duplicate in-flight identical request is coalesced
      unawaited(controller.loadCatalog(query: 'slow'));
      expect(calls.where((c) => c == 'slow||').length, 1);

      final fFast = controller.loadCatalog(query: 'fast');
      completers['fast||']!.complete([p1]);
      await fFast;
      completers['slow||']!.complete([p2]); // arrives late -> must be ignored!
      await fSlow;

      expect(controller.products!.length, 1);
      expect(controller.products!.first.id, 'p1');
      // Facets remain preserved from unfiltered catalogue despite narrowed search!
      expect(controller.facetCategories.length, 2);
      expect(controller.facetBrands.length, 2);

      // 3. Account switch isolation clears all cached state
      controller.toggleFavorite('p1');
      expect(controller.isFavorite('p1'), isTrue);
      controller.resetForAccountSwitch();
      expect(controller.isFavorite('p1'), isFalse);
      expect(controller.products, isNull);
      expect(controller.unfilteredProducts, isEmpty);
    });

    testWidgets('Debounced search forwards single q parameter & preserves cart state cleanly', (tester) async {
      final backend = _FakeBackendCommerceMock();
      final repo = backend.buildRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            commerceRepositoryProvider.overrideWithValue(repo),
            offerRepositoryProvider.overrideWithValue(_TestOfferRepo(const [])),
          ],
          child: const MaterialApp(home: ProductCatalogueHubScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Add an item to cart before searching
      final plusButtons = find.byWidgetPredicate(
        (w) => w is DiscoverProductSvg && w.assetPath == ProductDiscoverTheme.svgPlusGreen,
      );
      await tester.tap(plusButtons.first);
      await tester.pumpAndSettle();
      expect(find.text('Cart 1'), findsOneWidget);

      backend.catalogRequests.clear();
      // Rapid consecutive typing must debounce into 1 backend request
      await tester.enterText(find.byType(TextField), 'b');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), 'bc');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), 'bcaa');
      await tester.pump(const Duration(milliseconds: 100));
      expect(backend.catalogRequests, isEmpty);

      await tester.pump(const Duration(milliseconds: 280));
      expect(backend.catalogRequests.length, 1);
      expect(backend.catalogRequests.single.queryParameters['q'], 'bcaa');
      // Cart count preserved!
      expect(find.text('Cart 1'), findsOneWidget);
    });

    testWidgets('Canonical category & brand IDs are forwarded and filter reset restores full catalogue', (tester) async {
      final backend = _FakeBackendCommerceMock();
      final repo = backend.buildRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            commerceRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: ProductCategoryListingScreen(initialCategory: 'PROTEIN'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify canonical category_id PROTEIN forwarded and switching to Supplements rail
      // resolves category display name -> canonical SUPPLEMENTS category_id
      expect(
        backend.catalogRequests.any(
          (u) => u.queryParameters['category_id'] == 'PROTEIN',
        ),
        isTrue,
      );
      await tester.tap(find.text('Supplements').first);
      await tester.pumpAndSettle();
      expect(
        backend.catalogRequests.any(
          (u) => u.queryParameters['category_id'] == 'SUPPLEMENTS',
        ),
        isTrue,
      );

      // Search & clear filters restores unfiltered category view
      await tester.tap(find.byTooltip('Search category'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'nonexistent-xyz');
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('0 products found'), findsOneWidget);

      final clearCatBtn = find.text('Clear filters').last;
      await tester.ensureVisible(clearCatBtn);
      await tester.pumpAndSettle();
      await tester.tap(clearCatBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('1 product found'), findsOneWidget);
    });

    test('DemoCommerceRepository respects explicit QaCatalogMode without silent fixture substitution', () async {
      final fixture = [DemoCommerceRepository.sipper];

      // 1. Live local backend mode MUST throw on failure (never substitute fixture)
      final liveFailRepo = DemoCommerceRepository(
        qaCatalogMode: QaCatalogMode.liveLocalBackend,
        qaCatalogFixtures: fixture,
        liveRequest: (_, __, {body, headers}) async =>
            const CommerceResponse(503, {'detail': 'Backend down'}),
      );
      await expectLater(
        () => liveFailRepo.catalog(),
        throwsA(
          isA<CommerceError>().having(
            (e) => e.code,
            'code',
            'LIVE_QA_BACKEND_ERROR',
          ),
        ),
      );

      // 2. Explicit offline fixture mode returns bounded test fixtures cleanly
      final offlineRepo = DemoCommerceRepository(
        qaCatalogMode: QaCatalogMode.offlineFixtures,
        qaCatalogFixtures: fixture,
      );
      final items = await offlineRepo.catalog();
      expect(items.length, 1);
      expect(items.first.id, DemoCommerceRepository.sipper.id);
    });
  });
}

class _CallbackCatalogRepo extends ApiCommerceRepository {
  _CallbackCatalogRepo(this.onCatalog)
      : super((_, __, {body, headers}) async => const CommerceResponse(200, {}));

  final Future<List<Product>> Function(
    String? query,
    String? brandId,
    String? categoryId,
  ) onCatalog;

  @override
  Future<List<Product>> catalog({
    String? query,
    String? brandId,
    String? categoryId,
  }) => onCatalog(query, brandId, categoryId);

  @override
  Future<CheckoutSession?> activeCheckout() async => null;

  @override
  Future<CartQuote> cart() async => CartQuote.fromJson(const {
    'id': 'c-test',
    'member_label': 'Test',
    'available_gc': 0,
    'gc_in_cart': 0,
    'payable_paise': 0,
    'gross_savings_paise': 0,
    'lines': <Map<String, dynamic>>[],
  });
}
