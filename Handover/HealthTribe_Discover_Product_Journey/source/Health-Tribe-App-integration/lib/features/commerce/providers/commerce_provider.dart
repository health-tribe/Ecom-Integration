import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';

import '../data/models/cart_quote.dart';
import '../data/models/commerce_models.dart';
import '../data/models/delivery_address.dart';
import '../data/repositories/commerce_repository.dart';
import '../data/repositories/delivery_address_repository.dart';
import '../presentation/widgets/razorpay_checkout_page.dart';
import 'commerce_controller.dart';

export 'commerce_controller.dart';

/// Canonical authenticated account identifier for commerce caches, addresses, and cart state.
final commerceAccountIdProvider = Provider<String?>((ref) {
  final auth = ref.watch(authControllerProvider);
  final raw = switch (auth) {
    Authenticated(:final userId) => userId,
    Refreshing(:final userId) => userId,
    LockedBiometric(:final userId) => userId,
    _ => null,
  };
  final normalized = raw?.trim().toLowerCase();
  if (normalized == null || normalized.isEmpty) return null;
  return normalized;
});

/// Persists and manages the authenticated account's selected delivery address.
class DeliveryAddressNotifier extends StateNotifier<DeliveryAddress?> {
  DeliveryAddressNotifier([this._accountId, DeliveryAddressRepository? remoteLoader])
    : _remoteLoader = remoteLoader,
      super(null) {
    if (_accountId != null && _accountId.isNotEmpty) {
      unawaited(_hydrate());
    }
  }

  final String? _accountId;
  final DeliveryAddressRepository? _remoteLoader;
  static const _box = 'commerce_address_v1';
  static const _ttl = Duration(days: 90);

  String? get _scopedKey =>
      (_accountId != null && _accountId.isNotEmpty)
          ? 'delivery_address__$_accountId'
          : null;

  Future<void> _hydrate() async {
    await _loadCached();
    final remote = _remoteLoader;
    if (remote == null || _accountId == null || _accountId.isEmpty) return;
    try {
      final book = await remote.load();
      if (!mounted) return;
      final selected = book.addresses
          .where((a) => a.id == book.selectedId)
          .firstOrNull;
      if (selected != null) {
        await save(selected);
      } else if (book.addresses.isEmpty) {
        await clear();
      }
    } catch (_) {
      // Keep local account-scoped cache when offline or unauthenticated.
    }
  }

  Future<void> _loadCached() async {
    final key = _scopedKey;
    if (key == null) return;
    try {
      final cached = await HiveService.instance.getValidCache(_box, key);
      if (cached is Map && mounted && state == null) {
        state = DeliveryAddress.fromJson(Map<String, dynamic>.from(cached));
      }
    } catch (_) {
      // Ignore cache read failures (e.g., in unit tests without Hive initialized).
    }
  }

  Future<void> save(DeliveryAddress address) async {
    final key = _scopedKey;
    if (key == null) {
      state = address;
      return;
    }
    state = address;
    try {
      await HiveService.instance.putCache(
        _box,
        key,
        address.toJson(),
        ttl: _ttl,
      );
    } catch (_) {
      // Non-fatal if Hive isn't initialized in tests.
    }
  }

  Future<void> clear() async {
    state = null;
    final key = _scopedKey;
    if (key == null) return;
    try {
      await HiveService.instance.putCache(_box, key, null, ttl: Duration.zero);
    } catch (_) {}
  }
}

final deliveryAddressProvider =
    StateNotifierProvider<DeliveryAddressNotifier, DeliveryAddress?>((ref) {
      final accountId = ref.watch(commerceAccountIdProvider);
      final remote = accountId != null && accountId.isNotEmpty
          ? ApiDeliveryAddressRepository(dioCommerceRequest())
          : null;
      return DeliveryAddressNotifier(accountId, remote);
    });

/// Hive-backed saved address book repository scoped strictly by [accountId]
/// so addresses never leak across signed-in accounts on the same device.
class HiveDeliveryAddressRepository implements DeliveryAddressRepository {
  HiveDeliveryAddressRepository(this._notifier, [this._accountId]);

  final DeliveryAddressNotifier _notifier;
  final String? _accountId;

  static const _box = 'commerce_address_v1';
  static const _ttl = Duration(days: 90);

  String? get _scopedBookKey =>
      (_accountId != null && _accountId.isNotEmpty)
          ? 'delivery_address_book__$_accountId'
          : null;

  final Map<String, DeliveryAddress> _memory = {};
  String? _selectedId;
  int _counter = 0;
  bool _loaded = false;

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    final bookKey = _scopedBookKey;
    if (bookKey == null) return;
    try {
      final cachedBook = await HiveService.instance.getValidCache(
        _box,
        bookKey,
      );
      if (cachedBook is Map) {
        final rawList = cachedBook['addresses'];
        if (rawList is List) {
          for (final item in rawList) {
            if (item is Map) {
              final address = DeliveryAddress.fromJson(
                Map<String, dynamic>.from(item),
              );
              final id = address.id ?? 'address-${++_counter}';
              _memory[id] = DeliveryAddress.fromJson({
                ...address.toJson(),
                'id': id,
              });
            }
          }
        }
        final cachedSelected = cachedBook['selected_id']?.toString();
        if (cachedSelected != null && _memory.containsKey(cachedSelected)) {
          _selectedId = cachedSelected;
        }
        _counter = _memory.length;
      }
    } catch (_) {
      // Ignore cache read failures (e.g. unit tests without Hive initialized).
    }
  }

  Future<void> _persist() async {
    final bookKey = _scopedBookKey;
    if (bookKey == null) return;
    try {
      await HiveService.instance.putCache(
        _box,
        bookKey,
        {
          'addresses': _memory.values.map((a) => a.toJson()).toList(),
          'selected_id': _selectedId,
        },
        ttl: _ttl,
      );
    } catch (_) {
      // Non-fatal if Hive isn't initialized in tests.
    }
  }

  @override
  Future<DeliveryAddressBook> load() async {
    await _ensureLoaded();
    return DeliveryAddressBook(
      addresses: List.unmodifiable(_memory.values),
      selectedId: _selectedId,
    );
  }

  @override
  Future<DeliveryAddress> save(DeliveryAddress address) async {
    await _ensureLoaded();
    final id = address.id ?? 'address-${++_counter}';
    if (address.isDefault) {
      _memory.updateAll(
        (_, value) =>
            DeliveryAddress.fromJson({...value.toJson(), 'is_default': false}),
      );
    }
    final saved = DeliveryAddress.fromJson({...address.toJson(), 'id': id});
    _memory[id] = saved;
    if (_selectedId == null || _selectedId == id) {
      _selectedId = id;
      await _notifier.save(saved);
    }
    await _persist();
    return saved;
  }

  @override
  Future<void> select(String addressId) async {
    await _ensureLoaded();
    final selected = _memory[addressId];
    if (selected == null) {
      throw const DeliveryAddressFailure('That saved address is unavailable.');
    }
    _selectedId = addressId;
    await _notifier.save(selected);
    await _persist();
  }

  @override
  Future<void> delete(String addressId) async {
    await _ensureLoaded();
    _memory.remove(addressId);
    if (_selectedId == addressId) {
      _selectedId = _memory.keys.firstOrNull;
      if (_selectedId != null) {
        await _notifier.save(_memory[_selectedId]!);
      } else {
        await _notifier.clear();
      }
    }
    await _persist();
  }
}

final deliveryAddressRepositoryProvider = Provider<DeliveryAddressRepository>((
  ref,
) {
  final accountId = ref.watch(commerceAccountIdProvider);
  final notifier = ref.watch(deliveryAddressProvider.notifier);
  if (accountId == null || accountId.isEmpty) {
    return HiveDeliveryAddressRepository(notifier, accountId);
  }
  return ApiDeliveryAddressRepository(
    dioCommerceRequest(),
    onSelectedChanged: (selected) async {
      if (selected != null) {
        await notifier.save(selected);
      } else {
        await notifier.clear();
      }
    },
  );
});

final commerceRepositoryProvider = Provider<CommerceRepository>((ref) {
  ref.watch(commerceAccountIdProvider);
  return ApiCommerceRepository(dioCommerceRequest());
});

final commerceControllerProvider =
    ChangeNotifierProvider<CommerceController>((ref) {
      ref.watch(commerceAccountIdProvider);
      final repository = ref.watch(commerceRepositoryProvider);
      late final CommerceController controller;
      controller = CommerceController(repository, (session, paymentOrder) async {
        final ctx = controller.paymentContext;
        if (ctx == null || !ctx.mounted) {
          return const RazorpayCheckoutOutcome.pending(
            message: 'Checkout screen unavailable. Refresh to check status.',
          );
        }
        final result = await Navigator.of(ctx).push<RazorpayCheckoutOutcome>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => RazorpayCheckoutPage(
              orderId: (paymentOrder['order_id'] ?? '').toString(),
              amountPaise:
                  (paymentOrder['amount'] as num?)?.toInt() ??
                  session.payablePaise,
              currency: (paymentOrder['currency'] ?? 'INR').toString(),
              keyId: (paymentOrder['key_id'] ?? '').toString(),
              prefillName: session.deliveryAddressName,
              prefillContact: session.deliveryAddressMobile,
            ),
          ),
        );
        return result ?? const RazorpayCheckoutOutcome.cancelled();
      });
      controller.setDeliveryAddress(ref.read(deliveryAddressProvider));
      ref.listen<DeliveryAddress?>(deliveryAddressProvider, (_, next) {
        controller.setDeliveryAddress(next);
      });
      unawaited(controller.initialize());
      ref.onDispose(() => controller.resetForAccountSwitch(notify: false));
      return controller;
    });
