import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';

/// Fetches and caches the admin-configured active offer product.
class OfferRepository {
  static const String _cacheBox = 'discover_offer_v1';
  static const String _offerCacheKey = 'active_offer';
  static const Duration _cacheTtl = Duration(minutes: 15);

  /// Returns cached offer immediately if valid.
  Future<OfferProduct?> getCachedOffer() async {
    try {
      final cached = await HiveService.instance.getValidCache(_cacheBox, _offerCacheKey);
      if (cached is Map) {
        return OfferProduct.fromJson(Map<String, dynamic>.from(cached));
      }
    } catch (_) {
      // Safe fallback when Hive is not yet initialized (e.g. headless widget tests).
    }
    return null;
  }

  /// Fetches active offers from the admin endpoint (or preview samples if endpoint is not yet set).
  Future<List<OfferProduct>> fetchActiveOffers({bool forceRefresh = false}) async {
    if (ApiConstants.activeOffer.trim().isEmpty) {
      return OfferProduct.previewSamples();
    }
    try {
      final response = await DioClient.instance.dio.get(
        ApiConstants.activeOffer,
        options: Options(
          extra: {
            'useCache': !forceRefresh,
            'cacheTtl': _cacheTtl,
          },
        ),
      );
      final raw = response.data;
      if (raw is Map && raw['offers'] is List) {
        final parsed = <OfferProduct>[];
        for (final item in raw['offers'] as List) {
          if (item is Map) {
            final parsedOffer = OfferProduct.fromJson(Map<String, dynamic>.from(item));
            if (parsedOffer.isCurrentlyEligible) {
              parsed.add(parsedOffer);
            }
          }
        }
        if (parsed.isNotEmpty) {
          await HiveService.instance.putCache(
            _cacheBox,
            _offerCacheKey,
            parsed.first.toJson(),
            ttl: _cacheTtl,
          );
          return parsed;
        }
        await HiveService.instance.putCache(
          _cacheBox,
          _offerCacheKey,
          null,
          ttl: Duration.zero,
        );
        return const [];
      }
    } catch (e) {
      debugPrint('[OfferRepository] Failed to fetch active offers list: $e');
    }

    final single = await fetchActiveOffer(forceRefresh: forceRefresh);
    return (single != null && single.isCurrentlyEligible) ? [single] : const [];
  }

  /// Fetches the active offer from the admin endpoint (or preview sample if endpoint is not yet set).
  Future<OfferProduct?> fetchActiveOffer({bool forceRefresh = false}) async {
    if (ApiConstants.activeOffer.trim().isEmpty) {
      return OfferProduct.previewSample();
    }

    try {
      final response = await DioClient.instance.dio.get(
        ApiConstants.activeOffer,
        options: Options(
          extra: {
            'useCache': !forceRefresh,
            'cacheTtl': _cacheTtl,
          },
        ),
      );

      final raw = response.data;
      Map<String, dynamic>? payload;

      if (raw is Map<String, dynamic>) {
        if (raw['data'] is Map) {
          payload = Map<String, dynamic>.from(raw['data'] as Map);
        } else if (raw['offer'] is Map) {
          payload = Map<String, dynamic>.from(raw['offer'] as Map);
        } else {
          payload = raw;
        }
      } else if (raw is Map) {
        payload = Map<String, dynamic>.from(raw);
      }

      if (payload == null) return null;

      final offer = OfferProduct.fromJson(payload);
      await HiveService.instance.putCache(
        _cacheBox,
        _offerCacheKey,
        offer.toJson(),
        ttl: _cacheTtl,
      );
      return offer;
    } catch (e) {
      debugPrint('[OfferRepository] Failed to fetch active offer: $e');
      return getCachedOffer();
    }
  }
}
