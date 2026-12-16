import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/data/repositories/offer_repository.dart';

class OfferState {
  final List<OfferProduct> offers;
  final int selectedQty;
  final bool isLoading;

  const OfferState({
    this.offers = const [],
    this.selectedQty = 1,
    this.isLoading = false,
  });

  OfferProduct? get offer => offers.isNotEmpty ? offers.first : null;

  /// Visibility is controlled strictly by the admin backend (`is_active`, schedule, and live product eligibility).
  bool get hasActiveAdminOffer => offers.any((o) => o.isCurrentlyEligible);

  OfferState copyWith({
    List<OfferProduct>? offers,
    bool clearOffer = false,
    int? selectedQty,
    bool? isLoading,
  }) {
    return OfferState(
      offers: clearOffer ? const [] : (offers ?? this.offers),
      selectedQty: selectedQty ?? this.selectedQty,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

class OfferNotifier extends StateNotifier<OfferState> {
  final OfferRepository _repository;

  OfferNotifier(this._repository) : super(const OfferState(isLoading: true)) {
    _init();
  }

  Future<void> _init() async {
    final cached = await _repository.getCachedOffer();
    if (mounted && cached != null && cached.isCurrentlyEligible) {
      state = state.copyWith(
        offers: [cached],
        selectedQty: cached.defaultQty,
      );
    }
    await loadOffer();
  }

  Future<void> loadOffer({bool forceRefresh = false}) async {
    if (mounted && state.offers.isEmpty) {
      state = state.copyWith(isLoading: true);
    }

    final fetched = await _repository.fetchActiveOffers(forceRefresh: forceRefresh);
    if (!mounted) return;

    final active = fetched.where((o) => o.isCurrentlyEligible).toList();
    if (active.isEmpty) {
      state = state.copyWith(clearOffer: true, isLoading: false);
      return;
    }

    final first = active.first;
    final validQuantities = first.availableQuantities;
    final nextQty = validQuantities.contains(state.selectedQty)
        ? state.selectedQty
        : first.defaultQty;

    state = state.copyWith(
      offers: active,
      selectedQty: nextQty,
      isLoading: false,
    );
  }

  void selectQty(int qty) {
    if (qty < 1) return;
    state = state.copyWith(selectedQty: qty);
  }
}

final offerRepositoryProvider = Provider<OfferRepository>((ref) {
  return OfferRepository();
});

final offerProvider = StateNotifierProvider<OfferNotifier, OfferState>((ref) {
  return OfferNotifier(ref.read(offerRepositoryProvider));
});
