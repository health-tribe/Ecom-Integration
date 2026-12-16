import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/commerce_models.dart';
import '../commerce_routes.dart';
import 'product_catalogue_hub_screen.dart';
import 'product_screen.dart';

/// Unified Commerce Shop entry screen routing dynamically to the approved
/// Figma Discover Product Hub (or directly to a Product Detail when [initialProductId] is given).
class CommerceShopScreen extends ConsumerWidget {
  const CommerceShopScreen({
    super.key,
    this.onChallenge,
    this.title,
    this.productIds,
    this.initialQuery,
    this.initialBrand,
    this.initialCategory,
    this.initialProductId,
    this.initialSkuId,
    this.onReturnToSupport,
  });

  final void Function(ChallengeLink challenge)? onChallenge;
  final String? title;
  final List<String>? productIds;
  final String? initialQuery;
  final String? initialBrand;
  final String? initialCategory;
  final String? initialProductId;
  final String? initialSkuId;
  final VoidCallback? onReturnToSupport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (initialProductId != null && initialProductId!.trim().isNotEmpty) {
      return ProductScreen(
        id: initialProductId!.trim(),
        initialSkuId: initialSkuId,
        onReturnToSupport: onReturnToSupport,
        openCart: () => openCommerceCart(context, ref),
        openShop: () => openProductCatalogueHub(
          context,
          ref,
          replace: true,
          onReturnToSupport: onReturnToSupport,
        ),
        openChallenge: (challenge) {
          if (onChallenge != null) {
            onChallenge!(challenge);
            return;
          }
          showDialog<void>(
            context: context,
            builder: (_) => AlertDialog(
              title: Text(challenge.title),
              content: Text(challenge.description),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        },
      );
    }

    return ProductCatalogueHubScreen(
      title: title,
      productIds: productIds,
      initialQuery: initialQuery,
      initialBrand: initialBrand,
      initialCategory: initialCategory,
      onReturnToSupport: onReturnToSupport,
    );
  }
}
