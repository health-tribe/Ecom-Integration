import 'package:flutter/material.dart';

enum DeliveryAddressType {
  home('Home', Icons.home_outlined),
  office('Office', Icons.work_outline_rounded);

  const DeliveryAddressType(this.label, this.icon);
  final String label;
  final IconData icon;
}

@immutable
class DeliveryPlace {
  const DeliveryPlace({
    this.pinCode = '',
    this.locality = '',
    this.city = '',
    this.state = '',
    this.latitude,
    this.longitude,
  });

  final String pinCode;
  final String locality;
  final String city;
  final String state;
  final double? latitude;
  final double? longitude;
}

/// Delivery address captured during checkout and attached to checkout sessions
/// and placed orders.
@immutable
class DeliveryAddress {
  const DeliveryAddress({
    this.id,
    this.fullName = '',
    this.mobile = '',
    String? addressLine,
    this.house = '',
    this.street = '',
    this.landmark = '',
    DeliveryPlace? place,
    String pinCode = '',
    String city = '',
    String state = '',
    this.type = DeliveryAddressType.home,
    this.isDefault = false,
  }) : _addressLine = addressLine ?? '',
       _place = place,
       _pinCode = pinCode,
       _city = city,
       _state = state;

  /// Produces a new address from either the saved-address API/Hive format
  /// or the legacy flat address format.
  factory DeliveryAddress.fromJson(Map<String, dynamic> json) {
    final rawHouse = (json['house'] ?? '').toString();
    final rawStreet = (json['street'] ?? '').toString();
    final rawLandmark = (json['landmark'] ?? '').toString();
    final rawLine = (json['address_line'] ?? '').toString();
    final combinedLine = rawLine.isNotEmpty
        ? rawLine
        : [rawHouse, rawStreet].where((s) => s.trim().isNotEmpty).join(', ');

    final pinCode = (json['pin_code'] ?? json['pinCode'] ?? '').toString();
    final locality = (json['locality'] ?? rawStreet).toString();
    final city = (json['city'] ?? '').toString();
    final state = (json['state'] ?? '').toString();

    return DeliveryAddress(
      id: json['id'] as String?,
      fullName: (json['full_name'] ?? '').toString(),
      mobile: (json['mobile'] ?? '').toString(),
      addressLine: combinedLine,
      house: rawHouse,
      street: rawStreet,
      landmark: rawLandmark,
      place: DeliveryPlace(
        pinCode: pinCode,
        locality: locality,
        city: city,
        state: state,
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
      ),
      type: json['type']?.toString().toUpperCase() == 'OFFICE'
          ? DeliveryAddressType.office
          : DeliveryAddressType.home,
      isDefault: json['is_default'] as bool? ?? false,
    );
  }

  /// New addresses have a null ID until the address book assigns one.
  final String? id;
  final String fullName;
  final String mobile;
  final String _addressLine;
  final String house;
  final String street;
  final String landmark;
  final DeliveryPlace? _place;
  final String _pinCode;
  final String _city;
  final String _state;
  final DeliveryAddressType type;
  final bool isDefault;

  String get addressLine {
    if (_addressLine.trim().isNotEmpty) return _addressLine.trim();
    return [house, street]
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join(', ');
  }

  DeliveryPlace get place =>
      _place ??
      DeliveryPlace(
        pinCode: _pinCode,
        locality: street,
        city: _city,
        state: _state,
      );

  String get pinCode => place.pinCode;
  String get city => place.city;
  String get state => place.state;

  String get summary => [
    addressLine,
    if (place.locality.trim().isNotEmpty &&
        !addressLine.toLowerCase().contains(place.locality.trim().toLowerCase()))
      place.locality.trim(),
    place.city.trim(),
    place.state.trim(),
    place.pinCode.trim(),
  ].where((part) => part.isNotEmpty).join(', ');

  String get formattedDisplay {
    if (house.trim().isNotEmpty || street.trim().isNotEmpty) {
      final parts = <String>[
        if (house.trim().isNotEmpty) house.trim(),
        if (street.trim().isNotEmpty) street.trim(),
        if (landmark.trim().isNotEmpty) 'Near ${landmark.trim()}',
        if (city.trim().isNotEmpty && state.trim().isNotEmpty)
          '${city.trim()}, ${state.trim()} - ${pinCode.trim()}'
        else if (city.trim().isNotEmpty)
          '${city.trim()} - ${pinCode.trim()}'
        else if (pinCode.trim().isNotEmpty)
          pinCode.trim(),
      ];
      return parts.join(', ');
    }
    return summary;
  }

  String get shortSummary {
    final area = street.trim().isNotEmpty
        ? street.trim()
        : (place.locality.trim().isNotEmpty
              ? place.locality.trim()
              : (house.trim().isNotEmpty ? house.trim() : addressLine));
    if (city.trim().isNotEmpty && pinCode.trim().isNotEmpty) {
      return '$area, ${city.trim()} - ${pinCode.trim()}';
    }
    return formattedDisplay;
  }

  Map<String, dynamic> toJson() => {
    if (id != null) 'id': id,
    'full_name': fullName,
    'mobile': mobile,
    'address_line': addressLine,
    if (house.trim().isNotEmpty) 'house': house.trim(),
    if (street.trim().isNotEmpty) 'street': street.trim(),
    if (landmark.trim().isNotEmpty) 'landmark': landmark.trim(),
    'pin_code': place.pinCode,
    'locality': place.locality,
    'city': place.city,
    'state': place.state,
    'latitude': place.latitude,
    'longitude': place.longitude,
    'type': type.name.toUpperCase(),
    'is_default': isDefault,
  };
}

@immutable
class DeliveryAddressBook {
  const DeliveryAddressBook({this.addresses = const [], this.selectedId});
  final List<DeliveryAddress> addresses;
  final String? selectedId;
}

/// Persist the selected address against the active cart, independently of
/// which address the shopper marked as their account default.
abstract interface class DeliveryAddressRepository {
  Future<DeliveryAddressBook> load();
  Future<DeliveryAddress> save(DeliveryAddress address);
  Future<void> select(String addressId);
  Future<void> delete(String addressId);
}

@immutable
class DeliveryPinResult {
  const DeliveryPinResult({
    required this.serviceable,
    this.city,
    this.state,
    this.locality,
    this.message,
  });

  final bool serviceable;
  final String? city;
  final String? state;
  final String? locality;
  final String? message;
}

typedef PickDeliveryPlace =
    Future<DeliveryPlace?> Function(
      BuildContext context,
      DeliveryPlace? initial,
    );

/// Connect these callbacks to your actual map, permission and search flows.
/// Returning null means the user cancelled. Manual entry always works.
class DeliveryLocationOptions {
  const DeliveryLocationOptions({
    this.currentLocation,
    this.searchLocation,
    this.pickOnMap,
    this.mapPreview,
    this.lookupPin,
    this.defaultFullName,
    this.defaultMobile,
  });

  final PickDeliveryPlace? currentLocation;
  final PickDeliveryPlace? searchLocation;
  final PickDeliveryPlace? pickOnMap;
  final Widget Function(BuildContext, DeliveryPlace?)? mapPreview;
  final Future<DeliveryPinResult> Function(String pinCode)? lookupPin;
  final String? defaultFullName;
  final String? defaultMobile;
}

/// Return this exception from an adapter to show a user-facing API message.
class DeliveryAddressFailure implements Exception {
  const DeliveryAddressFailure(this.message);
  final String message;
}
