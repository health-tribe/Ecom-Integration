import '../models/cart_quote.dart';
import '../models/delivery_address.dart';
import 'commerce_repository.dart';

/// FastAPI-backed delivery address repository implementing [DeliveryAddressRepository].
/// Enforces server-side field validation, multi-address Home/Office persistence,
/// default/selected tracking, and cross-device sync scoped to the signed-in user.
class ApiDeliveryAddressRepository implements DeliveryAddressRepository {
  ApiDeliveryAddressRepository(
    this.request, {
    this.onSelectedChanged,
  });

  final CommerceRequest request;
  final Future<void> Function(DeliveryAddress? selected)? onSelectedChanged;

  static const _base = '/api/commerce/addresses';

  String _extractError(CartJson body, String fallback) {
    final err = body['error'];
    if (err is Map &&
        err['message'] is String &&
        (err['message'] as String).trim().isNotEmpty) {
      return (err['message'] as String).trim();
    }
    final detail = body['detail'];
    if (detail is String && detail.trim().isNotEmpty) {
      return detail.trim();
    }
    if (detail is List && detail.isNotEmpty) {
      final first = detail.first;
      if (first is Map && first['msg'] is String) {
        return (first['msg'] as String).trim();
      }
    }
    if (body['message'] is String &&
        (body['message'] as String).trim().isNotEmpty) {
      return (body['message'] as String).trim();
    }
    return fallback;
  }

  Future<CartJson> _call(
    String method,
    String path, {
    CartJson? body,
    String fallbackError = 'Couldn’t update your delivery address. Please try again.',
  }) async {
    try {
      final response = await request(method, path, body: body);
      if (response.status >= 200 && response.status < 300) {
        return response.body;
      }
      throw DeliveryAddressFailure(_extractError(response.body, fallbackError));
    } on DeliveryAddressFailure {
      rethrow;
    } on CommerceError catch (e) {
      throw DeliveryAddressFailure(e.message);
    }
  }

  @override
  Future<DeliveryAddressBook> load() async {
    final data = await _call(
      'GET',
      _base,
      fallbackError: 'Couldn’t load saved addresses.',
    );
    final rawList = (data['addresses'] as List?) ?? const [];
    final addresses = rawList
        .whereType<Map>()
        .map((m) => DeliveryAddress.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
    final selectedId = data['selected_id']?.toString();
    final selected = addresses.where((a) => a.id == selectedId).firstOrNull;
    if (onSelectedChanged != null) {
      await onSelectedChanged!(selected);
    }
    return DeliveryAddressBook(addresses: addresses, selectedId: selectedId);
  }

  @override
  Future<DeliveryAddress> save(DeliveryAddress address) async {
    final payload = Map<String, dynamic>.from(address.toJson())..remove('id');
    final existingId = address.id;
    final data = existingId == null || existingId.trim().isEmpty
        ? await _call(
            'POST',
            _base,
            body: payload,
            fallbackError: 'Couldn’t save delivery address.',
          )
        : await _call(
            'PUT',
            '$_base/${Uri.encodeComponent(existingId)}',
            body: payload,
            fallbackError: 'Couldn’t update delivery address.',
          );
    final rawAddr = data['address'];
    if (rawAddr is! Map) {
      throw const DeliveryAddressFailure('Invalid address response from server.');
    }
    final saved = DeliveryAddress.fromJson(Map<String, dynamic>.from(rawAddr));
    final selectedId = data['selected_id']?.toString();
    if (onSelectedChanged != null && saved.id != null && saved.id == selectedId) {
      await onSelectedChanged!(saved);
    }
    return saved;
  }

  @override
  Future<void> select(String addressId) async {
    final data = await _call(
      'POST',
      '$_base/${Uri.encodeComponent(addressId)}/select',
      fallbackError: 'Couldn’t use this address. Try again.',
    );
    final rawAddr = data['address'];
    if (rawAddr is Map && onSelectedChanged != null) {
      await onSelectedChanged!(
        DeliveryAddress.fromJson(Map<String, dynamic>.from(rawAddr)),
      );
    }
  }

  Future<DeliveryAddress> setDefault(String addressId) async {
    final data = await _call(
      'POST',
      '$_base/${Uri.encodeComponent(addressId)}/default',
      fallbackError: 'Couldn’t update default address. Try again.',
    );
    final rawAddr = data['address'];
    if (rawAddr is! Map) {
      throw const DeliveryAddressFailure('Invalid address response from server.');
    }
    return DeliveryAddress.fromJson(Map<String, dynamic>.from(rawAddr));
  }

  @override
  Future<void> delete(String addressId) async {
    final data = await _call(
      'DELETE',
      '$_base/${Uri.encodeComponent(addressId)}',
      fallbackError: 'Couldn’t delete this address. Try again.',
    );
    if (onSelectedChanged != null) {
      final selectedId = data['selected_id']?.toString();
      final rawList = (data['addresses'] as List?) ?? const [];
      final addresses = rawList
          .whereType<Map>()
          .map((m) => DeliveryAddress.fromJson(Map<String, dynamic>.from(m)))
          .toList(growable: false);
      final selected = addresses.where((a) => a.id == selectedId).firstOrNull;
      await onSelectedChanged!(selected);
    }
  }
}
