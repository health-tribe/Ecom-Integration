# Health Tribe — Discover Product Navigation Flow

## 1. End-to-End Flow Graph

```mermaid
flowchart TD
    BottomNav["Bottomnavigation -> Discover Tab"] --> DiscoverPage["DiscoverPage (12016:10600)"]
    DiscoverPage -->|"Products chip or backend PRODUCT tab"| Hub["ProductCatalogueHubScreen (12257:5433 / 12263:5003)"]

    Care["CustomerSupportNavigator / ML Intent"] -->|"openCommerceShop(initialQuery / Brand / Category / ProductId / SkuId / onReturnToSupport)"| RouteGate{"Route Parameters"}
    RouteGate -->|"No targeted params"| Hub
    RouteGate -->|"initialCategory or initialBrand"| CatList["ProductCategoryListingScreen (12190:4294 / 12186:*)"]
    RouteGate -->|"initialProductId (+ initialSkuId)"| PDP["ProductScreen (12243:16129 / 12244:*)"]

    Hub -->|"Cart pill"| Cart["HealthTribeCart (12243:15171)"]
    Hub -->|"Brands segment pill"| BrandGrid["Brand Discovery 2-col Grid"]
    BrandGrid -->|"Tap brand tile"| CatList
    Hub -->|"Search / Products pill"| HubFiltered["Live Search / Filtered Catalogue"]
    Hub -->|"See all (Curated / Popular / Featured)"| Curated["CuratedPicksScreen (12180:4294)"]
    Hub -->|"Category Bento Tile / Browse all"| CatList
    Hub -->|"Marketing Banner (offerProvider)"| CampaignRouter{"ProductDiscoverHelpers.resolveOfferDestination"}
    CampaignRouter -->|"Product / SKU"| PDP
    CampaignRouter -->|"Category / Brand"| CatList
    Hub -->|"Tap Product Card"| PDP

    Curated -->|"Tap Product Card"| PDP
    Curated -->|"Filters / Type / Format"| FilterSheet["Bottom Sheet Facet Picker"]
    Curated -->|"FloatingCartDockBar / Cart"| Cart

    CatList -->|"Left Category Rail Switch"| CatList
    CatList -->|"0 items matched"| EmptyState["ProductDiscoveryEmptyState (12186:4708)"]
    EmptyState -->|"Browse all categories"| CatList
    CatList -->|"Tap Product Card"| PDP
    CatList -->|"FloatingCartDockBar / Cart"| Cart

    PDP -->|"Need help with this product?"| Care
    PDP -->|"Return to Care banner"| Care
    PDP -->|"Related Product"| PDP
    PDP -->|"Add to cart -> Go to cart"| Cart
    PDP -->|"Buy now"| Checkout["CheckoutScreen"]
    Cart -->|"Proceed to Checkout"| Checkout
    Checkout -->|"Payment Success"| Orders["OrderConfirmationScreen / OrderHistoryScreen / OrderDetailScreen"]
```

---

## 2. Reusable Route Entry Points (`commerce_routes.dart`)

| Helper | Destination | Supported Deep-Link Parameters |
| :--- | :--- | :--- |
| `openProductCatalogueHub(context)` | `ProductCatalogueHubScreen` | `title`, `initialQuery`, `onReturnToSupport` |
| `openCuratedPicks(context)` | `CuratedPicksScreen` | `title`, `initialCategory`, `onReturnToSupport` |
| `openProductCategory(context)` | `ProductCategoryListingScreen` | `title`, `initialCategory`, `initialBrand`, `initialQuery`, `onReturnToSupport` |
| `openCommerceProduct(context, productId: ...)` | `ProductScreen` | `productId`, `initialSkuId`, `onReturnToSupport` |
| `openCommerceShop(context, ...)` | Unified dispatcher (`CommerceShopScreen` / Hub / Listing / PDP) | `replace`, `title`, `productIds`, `initialQuery`, `initialBrand`, `initialCategory`, `initialProductId`, `initialSkuId`, `onReturnToSupport` |
| `openCommerceCart(context)` | `HealthTribeCart` | Existing cart route |
| `openCommerceOrders(context)` | `OrderHistoryScreen` | Existing orders route |

---

## 3. Navigation Preservations & Back-Stack Rules

1. **Discover Bottom Bar**: `DiscoverPage` remains inside the app shell with `Bottomnavigation`. Pushed commerce routes (`ProductCatalogueHubScreen`, `CuratedPicksScreen`, `ProductCategoryListingScreen`, `ProductScreen`) use standard `Navigator.push` so back navigation returns cleanly step-by-step to Discover or Customer Care.
2. **Customer Care Round-Trip**: Passing `onReturnToSupport` renders `ReturnToCareBanner` consistently across Hub, Category Listing, Curated Picks, and `ProductScreen` without duplicating chat screens.
3. **Cart Reactivity**: `+` quick-add on every card invokes `ProductDiscoverHelpers.quickAddProduct` (calling `CommerceController.addToCart` / quantity update) and updates both the top `Cart <n>` badge and `FloatingCartDockBar` immediately.
