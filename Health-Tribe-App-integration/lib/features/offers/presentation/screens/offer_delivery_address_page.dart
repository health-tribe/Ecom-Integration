import 'package:flutter/material.dart';
import 'package:geocoding/geocoding.dart';
import 'package:health_tribe_app/core/services/current_location_service.dart';

class OfferDeliveryAddressPage extends StatefulWidget {
  const OfferDeliveryAddressPage({
    super.key,
    required this.onContinue,
    this.loadLocation = CurrentLocationService.loadCurrentPlacemark,
  });

  final Future<void> Function(BuildContext) onContinue;
  final Future<Placemark?> Function() loadLocation;

  @override
  State<OfferDeliveryAddressPage> createState() =>
      _OfferDeliveryAddressPageState();
}

class _OfferDeliveryAddressPageState extends State<OfferDeliveryAddressPage> {
  final _formKey = GlobalKey<FormState>();
  final _house = TextEditingController();
  final _street = TextEditingController();
  final _pin = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();
  final _landmark = TextEditingController();
  bool _locating = false;
  bool _continuing = false;
  String? _locationMessage;

  @override
  void dispose() {
    for (final controller in [
      _house,
      _street,
      _pin,
      _city,
      _state,
      _landmark,
    ]) {
      controller.dispose();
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
          : 'Check your address and fill in any missing details.';
    });
  }

  void _fillEmpty(TextEditingController field, String? value) {
    if (field.text.trim().isEmpty && value != null) field.text = value.trim();
  }

  Future<void> _continue() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _continuing = true);
    try {
      await widget.onContinue(context);
    } finally {
      if (mounted) setState(() => _continuing = false);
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
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      validator: optional
          ? null
          : validator ??
                (value) => (value?.trim().isEmpty ?? true) ? 'Required' : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Delivery address')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _locating ? null : _fillFromLocation,
                  icon: const Icon(Icons.my_location_outlined),
                  label: Text(
                    _locating
                        ? 'Finding your location…'
                        : 'Use current location',
                  ),
                ),
              ),
              if (_locationMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(_locationMessage!),
                ),
              const SizedBox(height: 8),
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
              const SizedBox(height: 20),
              const Text('Have this address ready for checkout.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _continuing ? null : _continue,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.black,
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Continue to checkout'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
