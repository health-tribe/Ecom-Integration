import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/commerce/data/models/delivery_address.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/delivery_address_repository.dart';

void main() {
  test('ApiDeliveryAddressRepository supports add, edit, select, default, delete, validation errors, and strips id on save', () async {
    final calls = <String>[];
    final stored = <String, Map<String, dynamic>>{};
    String? selectedId;
    String? defaultId;
    DeliveryAddress? notifiedSelected;

    final repo = ApiDeliveryAddressRepository(
      (method, path, {body, headers}) async {
        calls.add('$method $path');

        if (method == 'GET' && path == '/api/commerce/addresses') {
          return CommerceResponse(200, {
            'addresses': stored.values.toList(),
            'selected_id': selectedId,
            'default_id': defaultId,
          });
        }

        if (method == 'POST' && path == '/api/commerce/addresses') {
          expect(body!.containsKey('id'), isFalse);
          if ((body['pin_code'] ?? '').toString() == '000000') {
            return const CommerceResponse(422, {
              'detail': [
                {'msg': 'Value error, Enter a valid 6-digit Indian PIN code'},
              ],
            });
          }
          const id = 'addr-1';
          final row = {
            ...body,
            'id': id,
            'is_default': true,
            'is_selected': true,
          };
          stored[id] = row;
          selectedId = id;
          defaultId = id;
          return CommerceResponse(201, {
            'address': row,
            'selected_id': selectedId,
            'default_id': defaultId,
          });
        }

        if (method == 'PUT' && path == '/api/commerce/addresses/addr-1') {
          expect(body!.containsKey('id'), isFalse);
          final updated = {
            ...body,
            'id': 'addr-1',
            'is_selected': true,
          };
          stored['addr-1'] = updated;
          return CommerceResponse(200, {
            'address': updated,
            'selected_id': selectedId,
            'default_id': defaultId,
          });
        }

        if (method == 'POST' && path == '/api/commerce/addresses/addr-1/select') {
          selectedId = 'addr-1';
          return CommerceResponse(200, {
            'address': stored['addr-1'],
            'selected_id': selectedId,
            'default_id': defaultId,
          });
        }

        if (method == 'POST' && path == '/api/commerce/addresses/addr-1/default') {
          defaultId = 'addr-1';
          stored['addr-1']!['is_default'] = true;
          return CommerceResponse(200, {
            'address': stored['addr-1'],
            'selected_id': selectedId,
            'default_id': defaultId,
          });
        }

        if (method == 'DELETE' && path == '/api/commerce/addresses/addr-1') {
          stored.remove('addr-1');
          selectedId = null;
          defaultId = null;
          return CommerceResponse(200, {
            'deleted': true,
            'id': 'addr-1',
            'selected_id': selectedId,
            'default_id': defaultId,
            'addresses': <Map<String, dynamic>>[],
          });
        }

        return const CommerceResponse(404, {'detail': 'Not found'});
      },
      onSelectedChanged: (addr) async {
        notifiedSelected = addr;
      },
    );

    // 1. Validation error surfaced as DeliveryAddressFailure
    await expectLater(
      repo.save(
        const DeliveryAddress(
          fullName: 'Aarav Sharma',
          mobile: '9876543210',
          addressLine: '42 Palm Grove',
          city: 'Bengaluru',
          state: 'Karnataka',
          pinCode: '000000',
        ),
      ),
      throwsA(
        isA<DeliveryAddressFailure>().having(
          (e) => e.message,
          'message',
          contains('PIN code'),
        ),
      ),
    );

    // 2. Create address (POST)
    final saved = await repo.save(
      const DeliveryAddress(
        fullName: 'Aarav Sharma',
        mobile: '9876543210',
        house: '42 Palm Grove',
        street: 'Indiranagar',
        city: 'Bengaluru',
        state: 'Karnataka',
        pinCode: '560038',
        type: DeliveryAddressType.home,
      ),
    );
    expect(saved.id, 'addr-1');
    expect(notifiedSelected?.id, 'addr-1');

    // 3. Edit address (PUT) + Office type
    final edited = await repo.save(
      const DeliveryAddress(
        id: 'addr-1',
        fullName: 'Aarav Office',
        mobile: '9876543210',
        addressLine: 'Tower B, Bellandur',
        city: 'Bengaluru',
        state: 'Karnataka',
        pinCode: '560103',
        type: DeliveryAddressType.office,
        isDefault: true,
      ),
    );
    expect(edited.type, DeliveryAddressType.office);
    expect(notifiedSelected?.fullName, 'Aarav Office');

    // 4. Load & select & setDefault & delete
    final book = await repo.load();
    expect(book.addresses, hasLength(1));
    expect(book.selectedId, 'addr-1');

    await repo.select('addr-1');
    final def = await repo.setDefault('addr-1');
    expect(def.isDefault, isTrue);

    await repo.delete('addr-1');
    expect(notifiedSelected, isNull);
    expect(calls, containsAll(['POST /api/commerce/addresses', 'PUT /api/commerce/addresses/addr-1', 'POST /api/commerce/addresses/addr-1/select', 'POST /api/commerce/addresses/addr-1/default', 'DELETE /api/commerce/addresses/addr-1']));
  });
}
