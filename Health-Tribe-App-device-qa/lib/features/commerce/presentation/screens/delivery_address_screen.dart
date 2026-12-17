import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';
import 'package:health_tribe_app/core/services/current_location_service.dart';

import '../../data/models/delivery_address.dart';
import '../../providers/commerce_provider.dart';
import '../widgets/commerce_ui.dart';

/// Delivery address capture screen for the Commerce checkout flow.
/// Supports auto-filling from the device's current GPS location and persists
/// the address into [deliveryAddressProvider].
class CommerceDeliveryAddressScreen extends ConsumerStatefulWidget {
  const CommerceDeliveryAddressScreen({
    super.key,
    this.ctaLabel = 'Continue to checkout',
    this.onAddressSaved,
    this.loadLocation = CurrentLocationService.loadCurrentPlacemark,
  });

  final String ctaLabel;
  final Future<void> Function(BuildContext context, DeliveryAddress address)?
      onAddressSaved;
  final Future<Placemark?> Function() loadLocation;

  @override
  ConsumerState<CommerceDeliveryAddressScreen> createState() =>
      _CommerceDeliveryAddressScreenState();
}

class _CommerceDeliveryAddressScreenState
    extends ConsumerState<CommerceDeliveryAddressScreen> {
  final _formKey = GlobalKey<FormState>();
  final _house = TextEditingController();
  final _street = TextEditingController();
  final _pin = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();
  final _landmark = TextEditingController();

  bool _locating = false;
  bool _saving = false;
  String? _locationMessage;

  @override
  void initState() {
    super.initState();
    final existing = ref.read(deliveryAddressProvider);
    if (existing != null) {
      _house.text = existing.house;
      _street.text = existing.street;
      _pin.text = existing.pinCode;
      _city.text = existing.city;
      _state.text = existing.state;
      _landmark.text = existing.landmark;
    }
  }

  @override
  void dispose() {
    for (final c in [_house, _street, _pin, _city, _state, _landmark]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _fillFromLocation() async {
    setState(() {
      _locating = true;
      _locationMessage = null;
    });

    final place = await widget.loadLocation();
    if (!mounted) return;

    if (place != null) {
      final area = [place.thoroughfare, place.subLocality]
          .whereType<String>()
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .toSet()
          .join(', ');
      _fillEmpty(_street, area);
      _fillEmpty(_pin, place.postalCode);
      _fillEmpty(_city, place.locality);
      _fillEmpty(_state, place.administrativeArea);
    }

    setState(() {
      _locating = false;
      _locationMessage = place == null
          ? 'Current location unavailable. Enter your address below.'
          : 'Location detected. Review and fill in any missing details.';
    });
  }

  void _fillEmpty(TextEditingController field, String? value) {
    if (field.text.trim().isEmpty && value != null && value.trim().isNotEmpty) {
      field.text = value.trim();
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      var saved = DeliveryAddress(
        house: _house.text.trim(),
        street: _street.text.trim(),
        pinCode: _pin.text.trim(),
        city: _city.text.trim(),
        state: _state.text.trim(),
        landmark: _landmark.text.trim(),
      );
      final auth = ref.read(commerceAccountIdProvider);
      if (auth != null && auth.isNotEmpty) {
        final repo = ref.read(deliveryAddressRepositoryProvider);
        saved = await repo.save(saved);
      }
      await ref.read(deliveryAddressProvider.notifier).save(saved);
      if (!mounted) return;
      if (widget.onAddressSaved != null) {
        await widget.onAddressSaved!(context, saved);
      } else {
        Navigator.of(context).pop(saved);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    TextInputType? keyboardType,
    String? Function(String?)? validator,
    bool optional = false,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textInputAction: optional ? TextInputAction.done : TextInputAction.next,
      textCapitalization: TextCapitalization.words,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: muted, fontSize: 13),
        filled: true,
        fillColor: surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: lineColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: lineColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: green, width: 1.5),
        ),
      ),
      validator: optional
          ? null
          : validator ??
                (value) => (value?.trim().isEmpty ?? true) ? 'Required' : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ShopPage(
      title: 'Delivery address',
      busy: _locating || _saving,
      body: Form(
        key: _formKey,
        child: shopList([
          Panel(
            color: mint,
            border: false,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.my_location_outlined, color: green, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Label(
                    _locating
                        ? 'Finding your current location…'
                        : 'Auto-fill street, city, state & PIN',
                    size: 13,
                    color: green,
                    weight: FontWeight.w700,
                  ),
                ),
                TextButton(
                  onPressed: _locating ? null : _fillFromLocation,
                  child: const Text(
                    'Use GPS',
                    style: TextStyle(color: green, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
          if (_locationMessage != null) ...[
            const SizedBox(height: 10),
            Label(_locationMessage!, size: 12, color: muted),
          ],
          const SizedBox(height: 16),
          _field(_house, 'House / flat number, building'),
          const SizedBox(height: 12),
          _field(_street, 'Street / area'),
          const SizedBox(height: 12),
          _field(
            _pin,
            'PIN code',
            keyboardType: TextInputType.number,
            validator: (value) =>
                RegExp(r'^[0-9]{6}$').hasMatch(value?.trim() ?? '')
                ? null
                : 'Enter a 6-digit PIN code',
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _field(_city, 'City')),
              const SizedBox(width: 12),
              Expanded(child: _field(_state, 'State')),
            ],
          ),
          const SizedBox(height: 12),
          _field(_landmark, 'Landmark (optional)', optional: true),
          const SizedBox(height: 16),
          const Label(
            'Your delivery address is saved for checkout and order tracking.',
            size: 12,
            color: muted,
          ),
        ]),
      ),
      footer: wideButton(
        _saving ? 'Saving…' : widget.ctaLabel,
        _saving ? null : _submit,
      ),
    );
  }
}
