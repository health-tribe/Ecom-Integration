# Marketplace & Commerce (Cart & Catalog)

- **Repository:** `ApiCommerceRepository` (`lib/features/commerce/data/repositories/commerce_repository.dart`, base `/api/commerce`).
- **Catalog:** `GET /api/commerce/products`, `GET /api/commerce/products/{id}`. No wishlist/saved-products feature exists.
- **Cart Endpoints:** `GET /api/commerce/cart`, `POST /api/commerce/cart/items`, `PATCH /api/commerce/cart/items/{itemId}`, `DELETE /api/commerce/cart/items/{itemId}`, `POST /api/commerce/cart/coupon`, `DELETE /api/commerce/cart/coupon`.
- **Persistence:** Cart is persisted **in the Health Tribe backend** (`GET /api/commerce/cart`), not in local SQLite/Hive.
- **Abandoned Cart Field Audit (`CartQuote`, `lib/features/commerce/data/models/cart_quote.dart:62-119`):**
  - `cartId`: **Synthesized client-side** (`CartQuote.id = 'cart-v${currency_config_version}-${lines.length}'`).
  - `userId`: Not on `CartQuote` (handled by `commerceAccountIdProvider`).
  - `updatedAt` / `createdAt` / `revision`: **MISSING** from `CartQuote` (only `expiresAt` and `quoteHash` exist).
  - `itemCount`: Present (`CartQuote.itemCount` getter).
  - `checkoutId` / `checkoutStatus` / `paymentStatus` / `orderId`: Live on `CheckoutSession` (`commerce_models.dart:333-469`), not on `CartQuote`.
