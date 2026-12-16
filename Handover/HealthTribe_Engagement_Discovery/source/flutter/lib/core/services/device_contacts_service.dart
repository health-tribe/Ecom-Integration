import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DeviceContact {
  final String displayName;
  final List<String> phones;

  const DeviceContact({
    required this.displayName,
    required this.phones,
  });

  factory DeviceContact.fromMap(Map<dynamic, dynamic> map) {
    final rawPhones = map['phones'];
    final phones = rawPhones is List
        ? rawPhones
              .map((item) => item?.toString().trim() ?? '')
              .where((item) => item.isNotEmpty)
              .toList()
        : const <String>[];

    return DeviceContact(
      displayName: map['displayName']?.toString().trim() ?? '',
      phones: phones,
    );
  }
}

class DeviceContactsService {
  static const MethodChannel _channel = MethodChannel(
    'health_tribe_app/device_contacts',
  );

  const DeviceContactsService._();

  static Future<List<DeviceContact>> getContacts() async {
    if (kIsWeb) return const <DeviceContact>[];

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
        break;
      default:
        return const <DeviceContact>[];
    }

    final rawContacts = await _channel.invokeMethod<List<dynamic>>(
      'getContacts',
    );

    if (rawContacts == null) return const <DeviceContact>[];

    return rawContacts
        .whereType<Map<dynamic, dynamic>>()
        .map(DeviceContact.fromMap)
        .where((contact) => contact.phones.isNotEmpty)
        .toList();
  }
}
