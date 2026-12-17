import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/current_location_service.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';

import '../../data/models/cart_quote.dart';
import '../../data/models/commerce_models.dart';
import '../../data/models/delivery_address.dart';
import '../../providers/commerce_provider.dart';
import '../widgets/checkout_address_picker.dart';
import '../widgets/commerce_format.dart';
import '../widgets/commerce_ui.dart';

const _ink = ink,
    _muted = muted,
    _green = green,
    _mint = mint,
    _divider = lineColor,
    _gold = gold;

class HealthTribeCart extends ConsumerStatefulWidget {
  const HealthTribeCart({
    super.key,
    required this.onContinueShopping,
    required this.onCheckoutSession,
  });

  final VoidCallback onContinueShopping;
  final void Function(CheckoutSession) onCheckoutSession;

  @override
  ConsumerState<HealthTribeCart> createState() => _HealthTribeCartState();
}

class _HealthTribeCartState extends ConsumerState<HealthTribeCart> {
  CommerceController get _controller => ref.read(commerceControllerProvider);
  CartQuote? get _quote => ref.read(commerceControllerProvider).quote;
  bool get _busy => ref.read(commerceControllerProvider).locked;

  Future<void> _update(CartAction action) => _controller.updateCart(action);

  Future<void> _choosePayment(CartQuote quote) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('Payment method')),
            for (final method in quote.methods)
              ListTile(
                leading: const Icon(Icons.credit_card_outlined),
                title: Text(method.label),
                trailing: method.id == quote.paymentMethodId
                    ? const Icon(Icons.check_circle, color: _green)
                    : null,
                onTap: () => Navigator.pop(context, method.id),
              ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null || selected == quote.paymentMethodId) {
      return;
    }
    await _update(CartAction('set_payment', id: selected));
  }

  Future<void> _enterCoupon() async {
    var entered = '';
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enter coupon code'),
        content: TextField(
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Coupon code'),
          onChanged: (value) => entered = value,
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, entered),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    final normalized = code?.trim();
    if (mounted && normalized != null && normalized.isNotEmpty) {
      await _update(CartAction('apply_coupon_code', id: normalized));
    }
  }

  static final _pinDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );

  Future<DeliveryPinResult> _lookupIndianPinCode(String pinCode) async {
    try {
      final response = await _pinDio.get<dynamic>(
        'https://api.postalpincode.in/pincode/$pinCode',
      );
      final data = response.data;
      if (data is List && data.isNotEmpty && data.first is Map) {
        final entry = Map<String, dynamic>.from(data.first as Map);
        final status = entry['Status']?.toString();
        final postOffices = entry['PostOffice'];
        if (status == 'Success' &&
            postOffices is List &&
            postOffices.isNotEmpty &&
            postOffices.first is Map) {
          final office = Map<String, dynamic>.from(postOffices.first as Map);
          final city = (office['District'] ?? '').toString().trim();
          final state = (office['State'] ?? '').toString().trim();
          final block = (office['Block'] ?? '').toString().trim();
          final name = (office['Name'] ?? '').toString().trim();
          final locality = block.isNotEmpty && block != 'NA' ? block : name;
          return DeliveryPinResult(
            serviceable: true,
            city: city,
            state: state,
            locality: locality,
            message: city.isNotEmpty && state.isNotEmpty
                ? 'PIN code found · $city, $state (delivery availability confirmed at checkout)'
                : 'PIN code found (delivery availability confirmed at checkout).',
          );
        }
        return const DeliveryPinResult(
          serviceable: false,
          message: 'PIN code not recognized. Please enter a valid 6-digit Indian PIN code.',
        );
      }
    } catch (_) {
      // Allow manual city/state entry if offline or lookup times out.
    }
    return const DeliveryPinResult(
      serviceable: true,
      message: 'Could not auto-fill city/state. Please enter manually.',
    );
  }

  DeliveryLocationOptions get _locationOptions {
    final auth = ref.read(authProvider);
    return DeliveryLocationOptions(
      defaultFullName: auth.hasProfileName ? auth.profileName : null,
      defaultMobile: auth.phoneNumber,
      lookupPin: _lookupIndianPinCode,
      currentLocation: (ctx, __) async {
      final result = await CurrentLocationService.loadCurrentPlacemarkDetailed();
      if (result.status == LocationLookupStatus.serviceDisabled) {
        if (ctx.mounted) {
          await showDialog<void>(
            context: ctx,
            builder: (dialogContext) => AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title: Text(
                'Turn on location',
                style: GoogleFonts.dmSans(
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              content: Text(
                'Your device location is turned off. Please turn on location services to use your current location.',
                style: GoogleFonts.dmSans(color: _muted, fontSize: 13.5),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    'Cancel',
                    style: GoogleFonts.dmSans(color: _muted),
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    Navigator.pop(dialogContext);
                    await CurrentLocationService.openLocationSettings();
                  },
                  child: Text(
                    'Turn On',
                    style: GoogleFonts.dmSans(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          );
        }
        return null;
      }

      if (result.status == LocationLookupStatus.permissionDeniedForever) {
        if (ctx.mounted) {
          await showDialog<void>(
            context: ctx,
            builder: (dialogContext) => AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title: Text(
                'Location permission needed',
                style: GoogleFonts.dmSans(
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              content: Text(
                'Location access is disabled. Open app settings to turn on location permission.',
                style: GoogleFonts.dmSans(color: _muted, fontSize: 13.5),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    'Cancel',
                    style: GoogleFonts.dmSans(color: _muted),
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    Navigator.pop(dialogContext);
                    await CurrentLocationService.openAppSettings();
                  },
                  child: Text(
                    'Open Settings',
                    style: GoogleFonts.dmSans(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          );
        }
        return null;
      }

      if (result.status == LocationLookupStatus.permissionDenied) {
        throw const DeliveryAddressFailure(
          'Please turn on location and allow location access to auto-fill your address.',
        );
      }

      final placemark = result.placemark;
      if (placemark == null) {
        throw const DeliveryAddressFailure(
          'Couldn’t get your location. Please enter the address manually.',
        );
      }

      final locality = [placemark.thoroughfare, placemark.subLocality]
          .whereType<String>()
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .toSet()
          .join(', ');
      return DeliveryPlace(
        pinCode: (placemark.postalCode ?? '').trim(),
        locality: locality,
        city: (placemark.locality ?? '').trim(),
        state: (placemark.administrativeArea ?? '').trim(),
      );
    },
    );
  }

  Future<void> _onAddressSelected(DeliveryAddress selected) async {
    await ref.read(deliveryAddressProvider.notifier).save(selected);
    await _controller.refreshCart();
  }

  Future<void> _pay() async {
    final openSession = _controller.session;
    if (openSession != null && openSession.isOpen) {
      widget.onCheckoutSession(openSession);
      return;
    }
    var address = ref.read(deliveryAddressProvider);
    if (address == null) {
      address = await showDeliveryAddressPicker(
        context,
        repository: ref.read(deliveryAddressRepositoryProvider),
        locations: _locationOptions,
      );
      if (!mounted || address == null) return;
      await _onAddressSelected(address);
      if (!mounted) return;
    }
    final session = await _controller.pay(context: context);
    if (!mounted) return;
    if (session != null) {
      widget.onCheckoutSession(session);
      return;
    }
    if (_controller.priceChangedRequiresConfirm && _controller.quote != null) {
      final updatedPayable = money(_controller.quote!.payablePaise);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Bill updated'),
          content: Text(
            'Prices, discounts, or benefits changed. Updated payable amount is $updatedPayable. Confirm to proceed with checkout?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Review bill'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Confirm & proceed'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      _controller.acknowledgePriceChange();
      if (confirmed == true) {
        await _pay();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(commerceControllerProvider);
    final address = ref.watch(deliveryAddressProvider);
    final quote = controller.quote;
    final activePayment = controller.session;
    final error = controller.error;

    return Scaffold(
      backgroundColor: const Color(0xfffdfefd),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              children: [
                _header(quote, address),
                // Keep layout steady when a price or selection is changing.
                SizedBox(
                  height: 2,
                  child: controller.busy
                      ? const LinearProgressIndicator(color: _green)
                      : null,
                ),
                if (error != null && quote != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: _Label(error, color: _muted),
                  ),
                Expanded(child: _body(quote, error, address)),
                if (activePayment != null && activePayment.isOpen)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: wideButton(
                      'View active checkout',
                      () => widget.onCheckoutSession(activePayment),
                    ),
                  )
                else if (quote != null && quote.lines.isNotEmpty)
                  _payment(quote),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(CartQuote? quote, DeliveryAddress? address) {
    final count = quote?.itemCount;
    final hasAddress = address != null;
    final topLabel = !hasAddress
        ? 'Select delivery address'
        : address.fullName.trim().isNotEmpty
        ? '${address.fullName.trim()} (${address.place.pinCode})'
        : 'Deliver to (${address.place.pinCode})';
    final subLabel = !hasAddress
        ? 'Add or choose delivery address'
        : [
            address.addressLine,
            if (address.place.locality.trim().isNotEmpty &&
                !address.addressLine.toLowerCase().contains(
                  address.place.locality.trim().toLowerCase(),
                ))
              address.place.locality.trim(),
          ].where((part) => part.isNotEmpty).join(', ');

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 20, 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _divider)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () async {
              if (Navigator.canPop(context)) {
                await Navigator.maybePop(context);
              } else {
                widget.onContinueShopping();
              }
            },
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 18,
              color: _ink,
            ),
          ),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: _busy
                  ? null
                  : () async {
                      final picked = await showDeliveryAddressPicker(
                        context,
                        repository: ref.read(deliveryAddressRepositoryProvider),
                        locations: _locationOptions,
                      );
                      if (mounted && picked != null) {
                        await _onAddressSelected(picked);
                      }
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            topLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: _ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: _ink,
                        ),
                      ],
                    ),
                    Text(
                      subLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        color: _muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            _Label('$count ${count == 1 ? 'item' : 'items'}', color: _muted),
          ],
        ],
      ),
    );
  }

  Widget _body(CartQuote? quote, String? error, DeliveryAddress? address) {
    if (quote == null) {
      if (error == null) return const SizedBox.shrink();
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Label(error),
            TextButton(
              onPressed: _controller.refreshCart,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (quote.lines.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _Label(
              'Your cart is empty',
              size: 18,
              weight: FontWeight.w700,
            ),
            TextButton(
              onPressed: () => widget.onContinueShopping(),
              child: const Text('Continue shopping'),
            ),
          ],
        ),
      );
    }

    return ListView(
      key: const PageStorageKey('health-tribe-cart'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      children: [
        if (quote.member.trim().isNotEmpty) ...[
          _memberCard(quote),
          const SizedBox(height: 12),
        ] else if (quote.walletCoinEligible ||
            quote.walletGc > 0 ||
            quote.coinDisabledReason != null ||
            quote.lines.any(
              (l) => l.redeemableGc > 0 || l.redeemedGc > 0 || l.gcReason != null,
            )) ...[
          _walletCard(quote),
          const SizedBox(height: 12),
        ],
        if (quote.estimatedSilverReward > 0 || quote.estimatedGoldReward > 0) ...[
          _purchaseRewardsCard(quote),
          const SizedBox(height: 12),
        ],
        for (final notice in quote.notices)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _Label(notice, color: _muted),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              const Expanded(
                child: _Label(
                  'Items in your cart',
                  size: 16,
                  weight: FontWeight.w800,
                ),
              ),
              TextButton(
                onPressed: () => widget.onContinueShopping(),
                child: const Text(
                  'Continue shopping',
                  style: TextStyle(color: _green),
                ),
              ),
            ],
          ),
        ),
        for (var i = 0; i < quote.lines.length; i++) ...[
          if (i > 0) const Divider(height: 1, color: _divider),
          _cartLine(quote.lines[i]),
        ],
        if (quote.coupons.isNotEmpty ||
            quote.canEnterCoupon ||
            quote.extras.isNotEmpty) ...[
          const SizedBox(height: 14),
          const _Label('Offers & rewards', size: 17, weight: FontWeight.w800),
          const SizedBox(height: 10),
          if (quote.coupons.isNotEmpty || quote.canEnterCoupon)
            _offers(
              title: 'Partner brand coupons',
              leadingWidget: SvgPicture.asset(
                'assets/images/golden_verified.svg',
                width: 26,
                height: 26,
              ),
              offers: quote.coupons,
              canEnterCode: quote.canEnterCoupon,
            ),
          if ((quote.coupons.isNotEmpty || quote.canEnterCoupon) &&
              quote.extras.isNotEmpty)
            const SizedBox(height: 10),
          if (quote.extras.isNotEmpty)
            _offers(
              title: 'Health Tribe extras',
              leadingWidget: SvgPicture.asset(
                'assets/images/silver_gifts.svg',
                width: 26,
                height: 26,
              ),
              offers: quote.extras,
              extra: true,
            ),
        ],
        const SizedBox(height: 14),
        _bill(quote),
        if (quote.grossSavingsPaise > 0) ...[
          const SizedBox(height: 14),
          _savings(quote),
        ],
      ],
    );
  }

  Widget _purchaseRewardsCard(CartQuote quote) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: _mint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Label(
            'Purchase rewards on this order',
            size: 13,
            color: _green,
            weight: FontWeight.w800,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              if (quote.estimatedSilverReward > 0)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const RewardCoinImage.silver(width: 18, height: 18),
                    const SizedBox(width: 6),
                    _Label(
                      'Earn ${indianDigits(quote.estimatedSilverReward)} Silver Coins',
                      size: 13,
                      color: _green,
                      weight: FontWeight.w700,
                    ),
                  ],
                ),
              if (quote.estimatedGoldReward > 0)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const RewardCoinImage.gold(width: 18, height: 18),
                    const SizedBox(width: 6),
                    _Label(
                      'Earn ${indianDigits(quote.estimatedGoldReward)} Gold Coins',
                      size: 13,
                      color: _green,
                      weight: FontWeight.w700,
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 4),
          const _Label(
            'Credited after delivery and return window',
            size: 11,
            color: _muted,
          ),
        ],
      ),
    );
  }

  Widget _walletCard(CartQuote quote) {
    final appliedPaise = quote.walletReservedGc * quote.paisePerGold;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: const Color(0x66E5C16E)),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff151105), Color(0xff392e13), Color(0xff100c03)],
          stops: [0, .37, 1],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SvgPicture.asset(
                'assets/images/Gold_coin.svg',
                width: 26,
                height: 26,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _Label(
                      'Gold Coin Wallet',
                      size: 14,
                      color: Colors.white,
                      weight: FontWeight.w800,
                    ),
                    _Label(
                      '1 GC = ${money(quote.paisePerGold)} redemption value',
                      size: 11,
                      color: const Color(0xffffecc9),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _Label(
                    '${indianDigits(quote.walletGc)} GC',
                    size: 18,
                    color: Colors.white,
                    weight: FontWeight.w800,
                  ),
                  const _Label(
                    'Available balance',
                    color: Color(0xffffecc9),
                    size: 11,
                  ),
                ],
              ),
            ],
          ),
          if (quote.walletReservedGc > 0 || quote.coinDisabledReason != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                if (quote.coinDisabledReason != null)
                  Expanded(
                    child: _Label(
                      quote.coinDisabledReason!,
                      size: 12,
                      color: const Color(0xffffecc9),
                    ),
                  )
                else
                  const Spacer(),
                if (quote.walletReservedGc > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: const Color(0xFFE9C76A).withValues(alpha: 0.25),
                        width: 1,
                      ),
                      color: const Color(0xFFFFF6D8).withValues(alpha: 0.1),
                    ),
                    child: _Label(
                      '${indianDigits(quote.walletReservedGc)} GC applied (−${money(appliedPaise)})',
                      color: const Color(0xffffecc9),
                      size: 12,
                      weight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _memberCard(CartQuote quote) {
    final points = quote.basePoints + quote.bonusPoints;
    final pointsNote = quote.bonusPoints > 0
        ? '${quote.basePoints} base + ${quote.bonusPoints} Health Tribe bonus'
        : 'With this purchase';
    final memberParts = quote.member.trim().split(RegExp(r'\s+'));
    final memberTier = memberParts.isNotEmpty ? memberParts.first : 'BLACK';
    final memberSubtitle = memberParts.length > 1
        ? memberParts.sublist(1).join(' ')
        : 'PREMIUM MEMBER';

    return Container(
      constraints: const BoxConstraints(minHeight: 184),
      padding: const EdgeInsets.fromLTRB(19, 21, 19, 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: const Color(0x66E5C16E)),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff151105), Color(0xff392e13), Color(0xff100c03)],
          stops: [0, .37, 1],
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: const Color(0xFFE9C76A).withValues(alpha: 0.20),
                      width: 1,
                    ),
                    color: const Color(0xFFFFF6D8).withValues(alpha: 0.08),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SvgPicture.asset(
                        'assets/images/golden_crown.svg',
                        width: 28,
                        height: 28,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Label(
                              memberTier,
                              size: 18,
                              color: Colors.white,
                              weight: FontWeight.w800,
                            ),
                            _Label(
                              memberSubtitle,
                              size: 11,
                              color: const Color(0xffffecc9),
                              weight: FontWeight.w700,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _Label(
                    '${indianDigits(quote.walletGc)} GC',
                    size: 18,
                    color: Colors.white,
                    weight: FontWeight.w800,
                  ),
                  const _Label(
                    'Available balance',
                    color: Color(0xffffecc9),
                    size: 11,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SvgPicture.asset(
                'assets/images/Gold_coin.svg',
                width: 28,
                height: 28,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Label(
                      'Earn ${indianDigits(points)} Gold Points',
                      size: 16,
                      color: Colors.white,
                      weight: FontWeight.w800,
                    ),
                    _Label(
                      pointsNote,
                      size: 12,
                      color: const Color(0xffffecc9),
                    ),
                  ],
                ),
              ),
              if (quote.walletReservedGc > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: const Color(0xFFE9C76A).withValues(alpha: 0.20),
                      width: 1,
                    ),
                    color: const Color(0xFFFFF6D8).withValues(alpha: 0.08),
                  ),
                  child: _Label(
                    '${indianDigits(quote.walletReservedGc)} GC saving',
                    color: const Color(0xffffecc9),
                    size: 12,
                    weight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cartLine(CartLine line) {
    final redeeming = line.redeemedGc > 0;
    final canRedeem =
        redeeming || (line.redeemableGc > 0 && line.gcReason == null);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _productImage(line),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Label(line.title, size: 15, weight: FontWeight.w800),
                    _Label(line.variant, size: 12, color: _muted),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 9,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _Label(
                          money(line.pricePaise),
                          size: 16,
                          weight: FontWeight.w800,
                        ),
                        if (line.mrpPaise > line.pricePaise)
                          _Label(
                            money(line.mrpPaise),
                            size: 12,
                            color: _muted,
                            strike: true,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: const Color(0xfff4f7f5),
                        border: Border.all(color: _divider),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _quantityButton(
                              line,
                              line.quantity - 1,
                              Icons.remove,
                              line.quantity == 1
                                  ? 'Remove ${line.variant}'
                                  : 'Decrease ${line.variant} quantity',
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: _Label(
                                '${line.quantity}',
                                weight: FontWeight.w700,
                              ),
                            ),
                            _quantityButton(
                              line,
                              line.quantity + 1,
                              Icons.add,
                              'Increase ${line.variant} quantity',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (line.rewardCoins > 0) ...[
            const SizedBox(height: 8),
            StatusPill(
              'Earn ${indianDigits(line.rewardCoins)} ${line.rewardType == 'GOLD' ? 'Gold' : 'Silver'} Coins',
              leading: line.rewardType == 'GOLD'
                  ? const RewardCoinImage.gold(width: 14, height: 14)
                  : const RewardCoinImage.silver(width: 14, height: 14),
            ),
          ],
          if (line.redeemableGc > 0 || redeeming || line.gcReason != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: redeeming
                      ? _mint
                      : (!canRedeem ? const Color(0xfff4f7f5) : null),
                  gradient: redeeming || !canRedeem
                      ? null
                      : const LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            Color(0xFFC6A447),
                            Color(0xFFD1B055),
                            Color(0xFFBDA255),
                            Color(0xFFFFF6D8),
                            Color(0xFFE9C76A),
                            Color(0xFF997B28),
                          ],
                          stops: [0.0, 0.23, 0.40, 0.57, 0.82, 1.0],
                        ),
                  border: redeeming
                      ? null
                      : Border.all(
                          color: canRedeem
                              ? const Color(0xFFF0DFA1)
                              : _divider,
                          width: 1,
                        ),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                child: Semantics(
                  checked: redeeming,
                  hint: redeeming
                      ? 'Tap to remove coin redemption'
                      : 'Tap to use coins on this item',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(32),
                    onTap: !canRedeem || _busy
                        ? null
                        : () => _update(
                            CartAction(
                              'set_gc',
                              id: line.id,
                              selected: !redeeming,
                            ),
                          ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 36),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: redeeming
                              ? MainAxisSize.max
                              : MainAxisSize.min,
                          children: [
                            if (redeeming) ...[
                              const Icon(
                                Icons.check_circle_outline_rounded,
                                color: _green,
                                size: 18,
                              ),
                              const SizedBox(width: 6),
                              SvgPicture.asset(
                                'assets/images/Gold_coin.svg',
                                width: 16,
                                height: 16,
                              ),
                              const SizedBox(width: 6),
                            ] else ...[
                              Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: const Color(0xFF4A3006),
                                    width: 2.2,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Flexible(
                              fit: redeeming ? FlexFit.tight : FlexFit.loose,
                              child: line.gcReason != null
                                  ? _Label(
                                      line.gcReason!,
                                      color: redeeming
                                          ? _green
                                          : const Color(0xFF1A160B),
                                    )
                                  : redeeming
                                  ? _Label(
                                      '${indianDigits(line.redeemedGc)} GC applied',
                                      color: _green,
                                    )
                                  : Text.rich(
                                      TextSpan(
                                        style: GoogleFonts.dmSans(
                                          fontSize: 13.5,
                                          color: const Color(0xFF1A160B),
                                          height: 1.2,
                                        ),
                                        children: [
                                          TextSpan(
                                            text:
                                                '${indianDigits(line.redeemableGc)} GC ',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const TextSpan(
                                            text: 'available',
                                            style: TextStyle(
                                              fontWeight: FontWeight.w400,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                            ),
                            if (redeeming)
                              _Label(
                                money(-line.gcAppliedPaise),
                                color: _green,
                                weight: FontWeight.w800,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _quantityButton(
    CartLine line,
    int quantity,
    IconData icon,
    String label,
  ) {
    final canAdjust =
        !_busy &&
        quantity >= 0 &&
        (quantity < line.quantity || quantity <= line.maxQuantity);
    return IconButton(
      tooltip: label,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
      iconSize: 16,
      onPressed: canAdjust
          ? () => _update(
              CartAction('set_quantity', id: line.id, quantity: quantity),
            )
          : null,
      icon: Icon(icon),
    );
  }

  Widget _productImage(CartLine line) {
    return Container(
      width: 72,
      height: 90,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _mint,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _divider),
      ),
      child: ShopImage(line.imageUrl, fit: BoxFit.contain),
    );
  }

  Widget _offers({
    required String title,
    required Widget leadingWidget,
    required List<CartOffer> offers,
    bool extra = false,
    bool canEnterCode = false,
  }) {
    CartOffer? active;
    for (final offer in offers) {
      if (offer.selected) active = offer;
    }
    final subtitle =
        active?.subtitle ??
        (extra ? 'Choose one benefit' : 'View available coupons');
    return Panel(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        key: PageStorageKey(title),
        initiallyExpanded: true,
        tilePadding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: _muted,
        collapsedIconColor: _muted,
        leading: leadingWidget,
        title: _Label(title, size: 15, weight: FontWeight.w800),
        subtitle: _Label(
          subtitle,
          color: active == null ? _muted : _green,
          size: 12,
        ),
        children: [
          const Divider(color: _divider, height: 1),
          const SizedBox(height: 12),
        if (extra)
          const Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: _Label(
                'Choose your Health Tribe benefit',
                size: 12,
                color: _muted,
              ),
            ),
          ),
        for (final offer in offers)
          ListTile(
            minTileHeight: 44,
            visualDensity: VisualDensity.compact,
            contentPadding: EdgeInsets.zero,
            leading: extra
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        offer.selected
                            ? Icons.check_circle_outline
                            : Icons.radio_button_unchecked,
                        size: 19,
                        color: offer.selected ? _green : _muted,
                      ),
                      const SizedBox(width: 8),
                      SvgPicture.asset(
                        offer.kind == 'BONUS_POINTS'
                            ? 'assets/images/silver_trophy.svg'
                            : 'assets/images/extra_coins.svg',
                        width: 22,
                        height: 22,
                      ),
                    ],
                  )
                : null,
            title: _Label(
              offer.title,
              weight: extra ? FontWeight.w600 : FontWeight.w800,
              color: offer.selected && extra ? _green : _ink,
            ),
            subtitle: offer.reason != null || (!extra && offer.subtitle != null)
                ? _Label(
                    offer.reason ?? offer.subtitle!,
                    size: 12,
                    color: _muted,
                  )
                : null,
            trailing: offer.selected
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Label(
                        extra
                            ? (offer.kind == 'CASH_DISCOUNT' ? 'Auto-applied' : 'Claimed')
                            : 'Applied',
                        color: _green,
                        size: 12,
                        weight: FontWeight.w800,
                      ),
                      if (!extra) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.close_rounded, size: 14, color: _green),
                      ],
                    ],
                  )
                : offer.eligible
                ? _Label(
                    extra ? 'Claim' : 'Apply',
                    color: _green,
                    size: 12,
                    weight: FontWeight.w800,
                  )
                : null,
            onTap: _busy ||
                    (extra && offer.kind == 'CASH_DISCOUNT') ||
                    (!offer.eligible && !offer.selected)
                ? null
                : () => _update(
                    CartAction(
                      extra ? 'set_extra' : 'set_coupon',
                      id: offer.id,
                      selected: !offer.selected,
                    ),
                  ),
          ),
        if (canEnterCode)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _busy ? null : _enterCoupon,
              child: const Text('Enter a code'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bill(CartQuote quote) {
    return Panel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Label('Bill details', size: 17, weight: FontWeight.w800),
          const SizedBox(height: 12),
          for (var i = 0; i < quote.bill.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _amountRow(quote.bill[i]),
          ],
          const SizedBox(height: 12),
          const Divider(color: _divider, height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(child: _Label('To pay', weight: FontWeight.w800)),
              _Label(
                money(quote.payablePaise),
                size: 18,
                weight: FontWeight.w800,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _savings(CartQuote quote) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _mint,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Column(
        children: [
          Row(
            children: [
              SvgPicture.asset(
                'assets/images/Gold_coin.svg',
                width: 21,
                height: 21,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Label(
                  'You save ${money(quote.grossSavingsPaise)}',
                  size: 17,
                  color: _green,
                  weight: FontWeight.w800,
                ),
              ),
            ],
          ),
          for (final amount in quote.savings) ...[
            const SizedBox(height: 9),
            _amountRow(amount),
          ],
        ],
      ),
    );
  }

  Widget _amountRow(CartAmount amount) {
    final free =
        amount.paise == 0 &&
        ((amount.originalPaise != null && amount.originalPaise! > 0) ||
            amount.label.toLowerCase().contains('delivery'));
    final color = amount.paise < 0 || free ? _green : _ink;
    return Row(
      children: [
        Expanded(child: _Label(amount.label, color: color)),
        if (amount.originalPaise != null &&
            amount.originalPaise! > amount.paise) ...[
          _Label(money(amount.originalPaise!), color: _muted, strike: true),
          const SizedBox(width: 8),
        ],
        _Label(
          free ? 'FREE' : money(amount.paise),
          color: color,
          weight: free ? FontWeight.w800 : FontWeight.w500,
        ),
      ],
    );
  }

  Widget _payment(CartQuote quote) {
    final hasMethods = quote.methods.isNotEmpty;
    final checkoutDisabled = !quote.canCheckout;
    final label = _busy
        ? 'Updating cart…'
        : checkoutDisabled
        ? 'Checkout unavailable'
        : hasMethods
        ? 'Pay ${money(quote.payablePaise)}'
        : 'Checkout';
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: _divider)),
        ),
        padding: const EdgeInsets.fromLTRB(13, 14, 12, 14),
        child: Row(
          children: [
          Expanded(
            flex: 4,
            child: TextButton(
              onPressed: _busy || quote.methods.isEmpty
                  ? null
                  : () => _choosePayment(quote),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
              ),
              child: Row(
                children: [
                  Icon(
                    hasMethods ? Icons.credit_card_outlined : Icons.receipt_long_outlined,
                    color: const Color(0xff205579),
                    size: 20,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Label(
                          hasMethods
                              ? 'PAY USING'
                              : checkoutDisabled
                              ? 'CHECKOUT'
                              : 'TO PAY',
                          color: _muted,
                          size: 9,
                          weight: FontWeight.w700,
                        ),
                        Text(
                          hasMethods
                              ? quote.paymentLabel
                              : checkoutDisabled
                              ? 'Review items'
                              : money(quote.payablePaise),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            color: checkoutDisabled ? _muted : _ink,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasMethods) ...[
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.expand_more_rounded,
                      color: _muted,
                      size: 16,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 30),
          Expanded(
            flex: 6,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              onPressed: !_busy && quote.canCheckout ? _pay : null,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(child: Text(label, textAlign: TextAlign.center)),
                  if (!_busy && !checkoutDisabled) ...[
                    const SizedBox(width: 7),
                    const Icon(Icons.arrow_forward_rounded, size: 17),
                  ],
                ],
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(
    this.value, {
    this.size = 13,
    this.color = _ink,
    this.weight = FontWeight.w500,
    this.strike = false,
  });

  final String value;
  final double size;
  final Color color;
  final FontWeight weight;
  final bool strike;

  @override
  Widget build(BuildContext context) {
    return Text(
      value,
      style: GoogleFonts.dmSans(
        fontSize: size,
        color: color,
        fontWeight: weight,
        decoration: strike ? TextDecoration.lineThrough : null,
      ),
    );
  }
}
