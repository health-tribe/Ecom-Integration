import 'dart:async';

import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/models/delivery_address.dart';

// CHANGE YOUR UI HERE. The widgets below use these shared tokens.
abstract final class AddressTheme {
  static const accent = Color(0xff0d6b3e);
  static const tint = Color(0xffdff3e7);
  static const background = Color(0xfff5f8f6);
  static const ink = Color(0xff182620);
  static const muted = Color(0xff53665d);
  static const border = Color(0xffdbe7df);
  static const warning = Color(0xff835506);
  static const surface = Colors.white;
  static const gutter = 16.0;
  static const cardRadius = 18.0;
  static const fieldRadius = 12.0;
  static const buttonRadius = 14.0;
}

/// Place this tile by the checkout heading. After [onSelected] is called,
/// set the selected address in parent state and refresh the checkout quote.
class CheckoutAddressTile extends StatelessWidget {
  const CheckoutAddressTile({
    super.key,
    required this.repository,
    required this.onSelected,
    this.selected,
    this.locations = const DeliveryLocationOptions(),
    this.enabled = true,
    this.compact = false,
  });

  final DeliveryAddressRepository repository;
  final DeliveryAddress? selected;
  final ValueChanged<DeliveryAddress> onSelected;
  final DeliveryLocationOptions locations;
  final bool enabled;
  final bool compact;

  Future<void> _openPicker(BuildContext context) async {
    final address = await showDeliveryAddressPicker(
      context,
      repository: repository,
      locations: locations,
    );
    if (context.mounted && address != null) onSelected(address);
  }

  @override
  Widget build(BuildContext context) {
    final current = selected;
    final titleText = current == null
        ? 'Select delivery address'
        : current.fullName.trim().isNotEmpty
        ? 'Deliver to ${current.fullName.trim()} · ${current.place.pinCode}'
        : 'Deliver to ${current.place.pinCode}';
    final subtitleText = current == null
        ? 'Add or choose a saved address'
        : current.summary;

    if (compact) {
      return Material(
        color: AddressTheme.surface,
        child: InkWell(
          onTap: !enabled ? null : () => _openPicker(context),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AddressTheme.border)),
            ),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 16,
                  backgroundColor: AddressTheme.tint,
                  child: Icon(
                    Icons.location_on_outlined,
                    color: AddressTheme.accent,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              titleText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                color: AddressTheme.ink,
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: AddressTheme.accent,
                            size: 18,
                          ),
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitleText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          color: AddressTheme.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: AddressTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AddressTheme.cardRadius),
        side: const BorderSide(color: AddressTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        enabled: enabled,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: const CircleAvatar(
          backgroundColor: AddressTheme.tint,
          child: Icon(Icons.location_on_outlined, color: AddressTheme.accent),
        ),
        title: Text(
          titleText,
          style: GoogleFonts.dmSans(
            color: AddressTheme.ink,
            fontWeight: FontWeight.w800,
            fontSize: 14,
          ),
        ),
        subtitle: Text(
          subtitleText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.dmSans(
            color: AddressTheme.muted,
            fontSize: 12,
          ),
        ),
        trailing: const Icon(Icons.expand_more, color: AddressTheme.accent),
        onTap: !enabled ? null : () => _openPicker(context),
      ),
    );
  }
}

Future<DeliveryAddress?> showDeliveryAddressPicker(
  BuildContext context, {
  required DeliveryAddressRepository repository,
  DeliveryLocationOptions locations = const DeliveryLocationOptions(),
}) => showModalBottomSheet<DeliveryAddress>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  isDismissible: false,
  enableDrag: false,
  backgroundColor: AddressTheme.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  builder: (_) => _AddressPicker(repository: repository, locations: locations),
);

class _AddressPicker extends StatefulWidget {
  const _AddressPicker({required this.repository, required this.locations});
  final DeliveryAddressRepository repository;
  final DeliveryLocationOptions locations;

  @override
  State<_AddressPicker> createState() => _AddressPickerState();
}

class _AddressPickerState extends State<_AddressPicker> {
  static final _validPin = RegExp(r'^[1-9][0-9]{5}$');

  final _pinController = TextEditingController();
  DeliveryAddressBook? _book;
  bool _loading = true;
  bool _working = false;
  bool _checkingPin = false;
  String? _error;
  String? _pinStatus;
  bool _pinWarning = false;
  String? _candidateId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _checkPincode() async {
    final code = _pinController.text.trim();
    if (!_validPin.hasMatch(code)) {
      setState(() {
        _pinStatus = 'Enter a valid 6-digit PIN code.';
        _pinWarning = true;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    final lookup = widget.locations.lookupPin;
    if (lookup == null) {
      setState(() {
        _pinStatus = 'Valid PIN format ($code). Delivery availability confirmed at checkout.';
        _pinWarning = false;
      });
      return;
    }
    setState(() {
      _checkingPin = true;
      _pinStatus = null;
    });
    try {
      final result = await lookup(code);
      if (!mounted) return;
      setState(() {
        _pinStatus =
            result.message ??
            (result.serviceable
                ? 'PIN code found ($code). Delivery availability confirmed at checkout.'
                : 'PIN code $code could not be verified.');
        _pinWarning = !result.serviceable;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _pinStatus = 'Couldn’t check this PIN code.';
          _pinWarning = true;
        });
      }
    } finally {
      if (mounted) setState(() => _checkingPin = false);
    }
  }

  Future<void> _load({String? highlight}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final book = await widget.repository.load();
      if (!mounted) return;
      final preferred = highlight ?? _candidateId ?? book.selectedId;
      setState(() {
        _book = book;
        _candidateId = book.addresses.any((address) => address.id == preferred)
            ? preferred
            : book.selectedId;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Couldn’t load saved addresses.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit({
    DeliveryAddress? address,
    PickDeliveryPlace? locate,
  }) async {
    if (_working || _loading) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final place = locate == null ? null : await locate(context, null);
      if (!mounted || (locate != null && place == null)) return;
      final saved = await Navigator.of(context).push<DeliveryAddress>(
        MaterialPageRoute(
          builder: (_) => DeliveryAddressForm(
            repository: widget.repository,
            initialAddress: address,
            initialPlace: place,
            locations: widget.locations,
          ),
        ),
      );
      if (!mounted || saved == null) return;
      await _load(highlight: saved.id);
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = _message(
            failure,
            'Couldn’t get your location. You can enter the address manually.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _deleteAddress(DeliveryAddress address) async {
    final id = address.id;
    if (_working || _loading || id == null) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await widget.repository.delete(id);
      if (!mounted) return;
      await _load();
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = _message(
            failure,
            'Couldn’t delete this address. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _apply([DeliveryAddress? explicit]) async {
    final candidate =
        explicit ??
        _book?.addresses
            .where((address) => address.id == _candidateId)
            .firstOrNull;
    final id = candidate?.id;
    if (_working || _loading || id == null) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await widget.repository.select(id);
      if (mounted) Navigator.pop(context, candidate);
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = _message(
            failure,
            'Couldn’t use this address. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    final locked = _loading || _working;
    final location = widget.locations;
    return PopScope(
      canPop: !_working,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .78,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                child: Row(
                  children: [
                    const Expanded(
                      child: _Heading('Select Delivery Location', size: 19),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: _working ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (locked || _checkingPin)
                const LinearProgressIndicator(color: AddressTheme.accent),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AddressTheme.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AddressTheme.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _pinController,
                              enabled: !locked && !_checkingPin,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(6),
                              ],
                              style: GoogleFonts.dmSans(
                                color: AddressTheme.ink,
                                fontSize: 14,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Enter Pincode',
                                hintStyle: GoogleFonts.dmSans(
                                  color: AddressTheme.muted,
                                  fontSize: 14,
                                ),
                                border: InputBorder.none,
                                isDense: true,
                              ),
                              onSubmitted: (_) => _checkPincode(),
                            ),
                          ),
                          TextButton(
                            onPressed: locked || _checkingPin
                                ? null
                                : _checkPincode,
                            child: Text(
                              _checkingPin ? 'Checking…' : 'Check Pincode',
                              style: GoogleFonts.dmSans(
                                color: AddressTheme.accent,
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_pinStatus != null) ...[
                      const SizedBox(height: 6),
                      _Hint(_pinStatus!, warning: _pinWarning),
                    ],
                    if (location.currentLocation != null) ...[
                      const SizedBox(height: 8),
                      _LocationRow(
                        icon: Icons.my_location_rounded,
                        label: 'Use my current Location',
                        onTap: locked
                            ? null
                            : () => _edit(locate: location.currentLocation),
                      ),
                    ],
                    if (location.searchLocation != null)
                      _LocationRow(
                        icon: Icons.map_outlined,
                        label: 'Search Location',
                        onTap: locked
                            ? null
                            : () => _edit(locate: location.searchLocation),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Divider(color: AddressTheme.border),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              'Or',
                              style: GoogleFonts.dmSans(
                                color: AddressTheme.ink,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const Expanded(
                            child: Divider(color: AddressTheme.border),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: _Heading('Select Saved Address', size: 16),
                        ),
                        TextButton(
                          onPressed: locked ? null : () => _edit(),
                          style: TextButton.styleFrom(
                            foregroundColor: AddressTheme.accent,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Add New',
                                style: GoogleFonts.dmSans(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(Icons.chevron_right_rounded, size: 18),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_error != null) ...[
                      Text(
                        _error!,
                        style: GoogleFonts.dmSans(color: AddressTheme.warning),
                      ),
                      if (book == null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: locked ? null : () => _load(),
                            child: Text('Retry', style: GoogleFonts.dmSans()),
                          ),
                        ),
                    ],
                    if (book != null && book.addresses.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Text(
                          'Add your first delivery address.',
                          style: GoogleFonts.dmSans(color: AddressTheme.muted),
                        ),
                      ),
                    for (final address
                        in book?.addresses ?? const <DeliveryAddress>[])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _SavedAddressCard(
                          address: address,
                          selected:
                              _candidateId != null &&
                              _candidateId == address.id,
                          active:
                              book?.selectedId != null &&
                              book?.selectedId == address.id,
                          onSelect: locked || address.id == null
                              ? null
                              : () => setState(() => _candidateId = address.id),
                          onDeliverHere: locked || address.id == null
                              ? null
                              : () => _apply(address),
                          onEdit: locked ? null : () => _edit(address: address),
                          onDelete: locked || address.id == null
                              ? null
                              : () => _deleteAddress(address),
                        ),
                      ),
                  ],
                ),
              ),
              if (book != null)
                Material(
                  color: AddressTheme.surface,
                  elevation: 4,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                      child: OutlinedButton.icon(
                        onPressed: locked ? null : () => _edit(),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          foregroundColor: AddressTheme.ink,
                          side: const BorderSide(color: AddressTheme.border),
                        ),
                        icon: const Icon(
                          Icons.add_circle_outline_rounded,
                          size: 20,
                        ),
                        label: Text(
                          'Add New Address',
                          style: GoogleFonts.dmSans(
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocationRow extends StatelessWidget {
  const _LocationRow({required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(10),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, color: AddressTheme.accent, size: 20),
          const SizedBox(width: 10),
          Text(
            label,
            style: GoogleFonts.dmSans(
              color: AddressTheme.accent,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const SizedBox(width: 4),
          const Icon(
            Icons.chevron_right_rounded,
            color: AddressTheme.accent,
            size: 18,
          ),
        ],
      ),
    ),
  );
}

class _SavedAddressCard extends StatelessWidget {
  const _SavedAddressCard({
    required this.address,
    required this.selected,
    required this.active,
    this.onSelect,
    this.onDeliverHere,
    this.onEdit,
    this.onDelete,
  });
  final DeliveryAddress address;
  final bool selected, active;
  final VoidCallback? onSelect, onDeliverHere, onEdit, onDelete;

  @override
  Widget build(BuildContext context) {
    final titleLine = address.fullName.trim().isNotEmpty
        ? '${address.fullName.trim()}, ${address.place.pinCode}'
        : address.place.pinCode;
    final cardAddressLines = [
      address.addressLine,
      if (address.place.locality.trim().isNotEmpty &&
          !address.addressLine.toLowerCase().contains(
            address.place.locality.trim().toLowerCase(),
          ))
        address.place.locality.trim(),
      address.place.city.trim(),
      address.place.state.trim(),
    ].where((part) => part.isNotEmpty).join(', ');

    return Material(
      color: selected
          ? AddressTheme.tint.withValues(alpha: 0.30)
          : AddressTheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: selected ? AddressTheme.accent : AddressTheme.border,
          width: selected ? 1.2 : 1,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 22),
                child: Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked,
                  color: selected ? AddressTheme.accent : AddressTheme.muted,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (active) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AddressTheme.tint,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'CURRENTLY SELECTED',
                          style: GoogleFonts.dmSans(
                            color: AddressTheme.accent,
                            fontWeight: FontWeight.w800,
                            fontSize: 10,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          size: 16,
                          color: AddressTheme.ink,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            titleLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(
                              color: AddressTheme.ink,
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AddressTheme.background,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            address.type.label.toUpperCase(),
                            style: GoogleFonts.dmSans(
                              color: AddressTheme.muted,
                              fontWeight: FontWeight.w700,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      cardAddressLines,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        color: AddressTheme.muted,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                    if (address.mobile.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Mob: ${address.mobile.trim()}',
                        style: GoogleFonts.dmSans(
                          color: AddressTheme.ink,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (active)
                          OutlinedButton(
                            onPressed: null,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              side: const BorderSide(
                                color: AddressTheme.border,
                              ),
                            ),
                            child: Text(
                              'Delivering Here',
                              style: GoogleFonts.dmSans(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                          )
                        else
                          FilledButton(
                            onPressed: onDeliverHere,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              backgroundColor: AddressTheme.accent,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            child: Text(
                              'Deliver Here',
                              style: GoogleFonts.dmSans(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: onEdit,
                          style: TextButton.styleFrom(
                            foregroundColor: AddressTheme.ink,
                            minimumSize: const Size(0, 36),
                          ),
                          child: Text(
                            'Edit',
                            style: GoogleFonts.dmSans(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: onDelete,
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFFFF3B30),
                            minimumSize: const Size(0, 36),
                          ),
                          child: Text(
                            'Delete',
                            style: GoogleFonts.dmSans(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DeliveryAddressForm extends StatefulWidget {
  const DeliveryAddressForm({
    super.key,
    required this.repository,
    this.initialAddress,
    this.initialPlace,
    this.locations = const DeliveryLocationOptions(),
  });

  final DeliveryAddressRepository repository;
  final DeliveryAddress? initialAddress;
  final DeliveryPlace? initialPlace;
  final DeliveryLocationOptions locations;

  @override
  State<DeliveryAddressForm> createState() => _DeliveryAddressFormState();
}

class _DeliveryAddressFormState extends State<DeliveryAddressForm> {
  static final _validPin = RegExp(r'^[1-9][0-9]{5}$');
  static final _validMobile = RegExp(r'^[6-9][0-9]{9}$');

  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _mobile = TextEditingController();
  final _pin = TextEditingController();
  final _line = TextEditingController();
  final _locality = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();

  var _type = DeliveryAddressType.home;
  var _default = false;
  var _saving = false;
  var _locating = false;
  var _checkingPin = false;
  DeliveryPlace? _picked;
  DeliveryPinResult? _pinResult;
  String? _checkedPin, _pinError, _error;
  Timer? _debounce;
  int _lookupVersion = 0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialAddress;
    final place = widget.initialPlace ?? initial?.place;
    _picked = place;
    _name.text = (initial?.fullName.isNotEmpty == true)
        ? initial!.fullName
        : (widget.locations.defaultFullName?.trim() ?? '');
    _line.text = initial?.addressLine ?? '';
    final rawMobile = (initial?.mobile.isNotEmpty == true)
        ? initial!.mobile
        : (widget.locations.defaultMobile ?? '');
    final number = rawMobile.replaceAll(RegExp(r'[^0-9]'), '');
    _mobile.text = number.length == 12 && number.startsWith('91')
        ? number.substring(2)
        : (number.length > 10 ? number.substring(number.length - 10) : number);
    _type = initial?.type ?? DeliveryAddressType.home;
    _default = initial?.isDefault ?? false;
    if (place != null) {
      _pin.text = place.pinCode;
      _locality.text = place.locality;
      _city.text = place.city;
      _state.text = place.state;
    }
    _queuePinCheck();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final controller in [
      _name,
      _mobile,
      _pin,
      _line,
      _locality,
      _city,
      _state,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _locked => _saving || _locating;
  bool get _canSave =>
      !_locked &&
      [
        _name,
        _line,
        _locality,
        _city,
        _state,
      ].every((item) => item.text.trim().isNotEmpty) &&
      _validPin.hasMatch(_pin.text) &&
      _validMobile.hasMatch(_mobile.text) &&
      (widget.locations.lookupPin == null ||
          (!_checkingPin &&
              _checkedPin == _pin.text &&
              _pinResult?.serviceable == true));

  DeliveryPlace get _place {
    final matches = _picked?.pinCode == _pin.text;
    return DeliveryPlace(
      pinCode: _pin.text,
      locality: _locality.text.trim(),
      city: _city.text.trim(),
      state: _state.text.trim(),
      latitude: matches ? _picked?.latitude : null,
      longitude: matches ? _picked?.longitude : null,
    );
  }

  void _pinChanged() {
    if (_picked?.pinCode != _pin.text) _picked = null;
    _queuePinCheck();
  }

  void _queuePinCheck() {
    _debounce?.cancel();
    _lookupVersion++;
    final code = _pin.text;
    final lookup = widget.locations.lookupPin;
    final version = _lookupVersion;
    final ready = lookup != null && _validPin.hasMatch(code);
    setState(() {
      _pinError = null;
      _checkedPin = null;
      _pinResult = null;
      _checkingPin = ready;
    });
    if (ready) {
      _debounce = Timer(const Duration(milliseconds: 280), () async {
        try {
          final result = await lookup(code);
          if (!mounted || version != _lookupVersion) return;
          setState(() {
            _checkedPin = code;
            _pinResult = result;
            if (result.city?.isNotEmpty == true) _city.text = result.city!;
            if (result.state?.isNotEmpty == true) _state.text = result.state!;
            if (_locality.text.trim().isEmpty && result.locality != null) {
              _locality.text = result.locality!;
            }
          });
        } catch (_) {
          if (mounted && version == _lookupVersion) {
            setState(() => _pinError = 'Couldn’t check this PIN code.');
          }
        } finally {
          if (mounted && version == _lookupVersion) {
            setState(() => _checkingPin = false);
          }
        }
      });
    }
  }

  Future<void> _useCurrentLocation() async {
    final locator = widget.locations.currentLocation;
    if (locator == null || _locked) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final point = await locator(context, _place);
      if (!mounted || point == null) return;
      setState(() {
        _picked = point;
        if (point.pinCode.isNotEmpty) _pin.text = point.pinCode;
        if (point.locality.isNotEmpty) _locality.text = point.locality;
        if (point.city.isNotEmpty) _city.text = point.city;
        if (point.state.isNotEmpty) _state.text = point.state;
      });
      _queuePinCheck();
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = _message(
            failure,
            'Couldn’t get your location. Enter the details manually.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _pickMap() async {
    final picker = widget.locations.pickOnMap;
    if (picker == null || _locked) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final point = await picker(context, _place);
      if (!mounted || point == null) return;
      setState(() {
        _picked = point;
        if (point.pinCode.isNotEmpty) _pin.text = point.pinCode;
        if (point.locality.isNotEmpty) _locality.text = point.locality;
        if (point.city.isNotEmpty) _city.text = point.city;
        if (point.state.isNotEmpty) _state.text = point.state;
      });
      _queuePinCheck();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Couldn’t open the map. Enter the details manually.',
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _save() async {
    if (!_canSave || !(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    final address = DeliveryAddress(
      id: widget.initialAddress?.id,
      fullName: _name.text.trim(),
      mobile: _mobile.text,
      addressLine: _line.text.trim(),
      place: _place,
      type: _type,
      isDefault: _default,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.repository.save(address);
      if (mounted) Navigator.pop(context, saved);
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = _message(
            failure,
            'Couldn’t save the address. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.initialAddress != null;
    return PopScope(
      canPop: !_locked,
      child: Scaffold(
        backgroundColor: AddressTheme.background,
        appBar: AppBar(
          backgroundColor: AddressTheme.surface,
          foregroundColor: AddressTheme.ink,
          surfaceTintColor: Colors.transparent,
          title: _Heading(editing ? 'Edit address' : 'Add address'),
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                Expanded(
                  child: Form(
                    key: _form,
                    onChanged: () => setState(() {}),
                    child: ListView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.all(AddressTheme.gutter),
                      children: [
                        _FormCard(
                          title: 'Contact details',
                          children: [
                            _field(
                              _name,
                              'Full name',
                              autofill: const [AutofillHints.name],
                            ),
                            _field(
                              _mobile,
                              'Mobile number',
                              prefix: '+91  ',
                              numeric: 10,
                              autofill: const [
                                AutofillHints.telephoneNumberNational,
                              ],
                              validate: (value) =>
                                  _validMobile.hasMatch(value ?? '')
                                  ? null
                                  : 'Enter a valid 10-digit mobile number.',
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _FormCard(
                          title: 'Address',
                          children: [
                            if (widget.locations.currentLocation != null)
                              InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: _locked ? null : _useCurrentLocation,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.my_location_rounded,
                                        size: 20,
                                        color: AddressTheme.accent,
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        _locating
                                            ? 'Detecting current location…'
                                            : 'Use my current location',
                                        style: GoogleFonts.dmSans(
                                          color: AddressTheme.accent,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: AddressTheme.accent,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (widget.locations.pickOnMap != null ||
                                widget.locations.mapPreview != null)
                              _map(context),
                            _field(
                              _pin,
                              'PIN code',
                              numeric: 6,
                              changed: (_) => _pinChanged(),
                              autofill: const [AutofillHints.postalCode],
                              validate: (value) =>
                                  _validPin.hasMatch(value ?? '')
                                  ? null
                                  : 'Enter a valid six-digit PIN code.',
                            ),
                            if (_checkingPin)
                              const _Hint('Checking PIN code…')
                            else if (_pinError != null)
                              Row(
                                children: [
                                  Expanded(
                                    child: _Hint(_pinError!, warning: true),
                                  ),
                                  TextButton(
                                    onPressed: _locked ? null : _queuePinCheck,
                                    child: Text(
                                      'Retry',
                                      style: GoogleFonts.dmSans(),
                                    ),
                                  ),
                                ],
                              )
                            else if (_pinResult case final result?)
                              _Hint(
                                result.message ??
                                    (result.serviceable
                                        ? 'PIN code verified.'
                                        : 'PIN code could not be verified.'),
                                warning: !result.serviceable,
                              ),
                            _field(
                              _line,
                              'Flat / house number, building and street',
                              multiline: true,
                            ),
                            const _Hint(
                              'Include your flat or house number and building name.',
                            ),
                            _field(_locality, 'Locality / town'),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final city = _field(_city, 'City / district');
                                final state = _field(_state, 'State');
                                return constraints.maxWidth < 280
                                    ? Column(children: [city, state])
                                    : Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(child: city),
                                          const SizedBox(width: 12),
                                          Expanded(child: state),
                                        ],
                                      );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _FormCard(
                          title: 'Address Type',
                          children: [
                            Row(
                              children: [
                                for (final type in DeliveryAddressType.values)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 20),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: _locked
                                          ? null
                                          : () => setState(() => _type = type),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 6,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              _type == type
                                                  ? Icons.radio_button_checked
                                                  : Icons.radio_button_off,
                                              size: 20,
                                              color: _type == type
                                                  ? AddressTheme.accent
                                                  : AddressTheme.muted,
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              type.label,
                                              style: GoogleFonts.dmSans(
                                                fontSize: 14,
                                                fontWeight: _type == type
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                                color: AddressTheme.ink,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              activeColor: AddressTheme.accent,
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text(
                                'Make this as my default address',
                                style: GoogleFonts.dmSans(
                                  color: AddressTheme.ink,
                                  fontSize: 13.5,
                                ),
                              ),
                              value: _default,
                              onChanged: _locked
                                  ? null
                                  : (value) => setState(
                                      () => _default = value ?? false,
                                    ),
                            ),
                          ],
                        ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: _Hint(_error!, warning: true),
                          ),
                      ],
                    ),
                  ),
                ),
                _Footer(
                  secondary: 'Cancel',
                  primary: _saving ? 'Saving…' : 'Save address',
                  onSecondary: _locked ? null : () => Navigator.pop(context),
                  onPrimary: _canSave ? _save : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _map(BuildContext context) {
    final preview = widget.locations.mapPreview;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AddressTheme.fieldRadius),
        child: SizedBox(
          height: 144,
          child: Stack(
            fit: StackFit.expand,
            children: [
              preview?.call(context, _place) ??
                  const ColoredBox(
                    color: AddressTheme.tint,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 30),
                      child: Icon(
                        Icons.location_on_outlined,
                        size: 39,
                        color: AddressTheme.accent,
                      ),
                    ),
                  ),
              if (widget.locations.pickOnMap != null)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: FilledButton.tonalIcon(
                      onPressed: _locked ? null : _pickMap,
                      style: FilledButton.styleFrom(
                        backgroundColor: AddressTheme.surface,
                        foregroundColor: AddressTheme.accent,
                      ),
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: Text(
                        _locating ? 'Opening map…' : 'Edit on map',
                        style: GoogleFonts.dmSans(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int? numeric,
    String? prefix,
    bool multiline = false,
    List<String>? autofill,
    ValueChanged<String>? changed,
    FormFieldValidator<String>? validate,
  }) {
    final radius = BorderRadius.circular(AddressTheme.fieldRadius);
    return Padding(
      padding: const EdgeInsets.only(top: 7, bottom: 7),
      child: TextFormField(
        controller: controller,
        enabled: !_locked,
        style: GoogleFonts.dmSans(color: AddressTheme.ink),
        minLines: multiline ? 2 : 1,
        maxLines: multiline ? 3 : 1,
        keyboardType: numeric != null
            ? TextInputType.number
            : multiline
            ? TextInputType.streetAddress
            : TextInputType.text,
        textInputAction: multiline
            ? TextInputAction.newline
            : TextInputAction.next,
        textCapitalization: numeric != null
            ? TextCapitalization.none
            : TextCapitalization.words,
        autofillHints: autofill,
        onChanged: changed,
        inputFormatters: numeric == null
            ? null
            : [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(numeric),
              ],
        validator:
            validate ??
            (value) => (value ?? '').trim().isEmpty ? 'Required field' : null,
        decoration: InputDecoration(
          label: AutoSizeText(
            '$label *',
            maxLines: 2,
            minFontSize: 10,
            stepGranularity: 0.5,
            style: GoogleFonts.dmSans(color: AddressTheme.muted),
          ),
          prefixText: prefix,
          alignLabelWithHint: multiline,
          border: OutlineInputBorder(borderRadius: radius),
          enabledBorder: OutlineInputBorder(
            borderRadius: radius,
            borderSide: const BorderSide(color: AddressTheme.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: radius,
            borderSide: const BorderSide(
              color: AddressTheme.accent,
              width: 1.6,
            ),
          ),
        ),
      ),
    );
  }
}

class _FormCard extends StatelessWidget {
  const _FormCard({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: AddressTheme.surface,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: AddressTheme.border),
      borderRadius: BorderRadius.circular(AddressTheme.cardRadius),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(AddressTheme.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Heading(title, size: 17),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, {this.size = 21});
  final String title;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      title,
      style: GoogleFonts.dmSans(
        fontWeight: FontWeight.w800,
        color: AddressTheme.ink,
        fontSize: size,
      ),
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.label, {this.active = true});
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: active ? AddressTheme.tint : AddressTheme.background,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: GoogleFonts.dmSans(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: active ? AddressTheme.accent : AddressTheme.muted,
      ),
    ),
  );
}

class _Hint extends StatelessWidget {
  const _Hint(this.message, {this.warning = false});
  final String message;
  final bool warning;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: warning,
    child: Text(
      message,
      style: GoogleFonts.dmSans(
        color: warning ? AddressTheme.warning : AddressTheme.muted,
        fontSize: 12,
      ),
    ),
  );
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.secondary,
    required this.primary,
    this.onSecondary,
    this.onPrimary,
  });

  final String secondary, primary;
  final VoidCallback? onSecondary, onPrimary;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AddressTheme.buttonRadius),
    );
    return Material(
      color: AddressTheme.surface,
      elevation: 4,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onSecondary,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: shape,
                    foregroundColor: AddressTheme.ink,
                    side: const BorderSide(color: AddressTheme.border),
                  ),
                  child: Text(
                    secondary,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.dmSans(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: onPrimary,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: shape,
                    backgroundColor: AddressTheme.accent,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    primary,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.dmSans(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _message(Object failure, String fallback) =>
    failure is DeliveryAddressFailure ? failure.message : fallback;

/// Preview data stays in memory. Create one instance per signed-in account.
class MemoryDeliveryAddressRepository implements DeliveryAddressRepository {
  MemoryDeliveryAddressRepository();

  final _addresses = <String, DeliveryAddress>{};
  int _counter = 0;
  String? _selected;

  @override
  Future<DeliveryAddressBook> load() async => DeliveryAddressBook(
    addresses: List.unmodifiable(_addresses.values),
    selectedId: _selected,
  );

  @override
  Future<DeliveryAddress> save(DeliveryAddress address) async {
    final id = address.id ?? 'address-${++_counter}';
    if (address.isDefault) {
      _addresses.updateAll(
        (_, value) =>
            DeliveryAddress.fromJson({...value.toJson(), 'is_default': false}),
      );
    }
    final saved = DeliveryAddress.fromJson({...address.toJson(), 'id': id});
    _addresses[id] = saved;
    return saved;
  }

  @override
  Future<void> select(String addressId) async {
    if (!_addresses.containsKey(addressId)) {
      throw const DeliveryAddressFailure('That saved address is unavailable.');
    }
    _selected = addressId;
  }

  @override
  Future<void> delete(String addressId) async {
    _addresses.remove(addressId);
    if (_selected == addressId) {
      _selected = _addresses.keys.firstOrNull;
    }
  }
}
