import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../../customer_support/domain/models/care_models.dart';
import '../../../customer_support/presentation/care_controller.dart';
import '../../../customer_support/presentation/support_navigation.dart';
import '../../data/models/commerce_models.dart';
import '../../data/repositories/commerce_repository.dart';
import '../../providers/commerce_provider.dart';
import '../widgets/commerce_ui.dart';

class ReturnScreen extends StatefulWidget {
  const ReturnScreen({
    super.key,
    required this.repository,
    required this.order,
  });
  final CommerceRepository repository;
  final OrderSummary order;
  @override
  State<ReturnScreen> createState() => _ReturnScreenState();
}

class _ReturnScreenState extends State<ReturnScreen> {
  static const _detailLimit = 500;
  final _details = TextEditingController();
  final _idempotency = <String, String>{};
  List<ReturnOption> _options = [];
  ReturnOption? _selected;
  ReturnKind? _kind;
  Reason? _reason;
  int _quantity = 1;
  bool _loading = false, _sending = false;
  String? _error, _submitError;
  ReturnDraft? _review;
  ReturnReceipt? _receipt;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading || _sending) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final options = await widget.repository.returnOptions(widget.order.id);
      if (!mounted) return;
      setState(() {
        _options = options
            .where(
              (option) =>
                  widget.order.items.any((item) => item.id == option.lineId),
            )
            .toList();
        _select(_options.where((option) => option.available).firstOrNull);
      });
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _error = messageFor(error, 'Couldn’t check return eligibility.'),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _select(ReturnOption? option) {
    _selected = option;
    _kind = option?.kinds.firstOrNull;
    _reason = null;
    _quantity = 1;
  }

  OrderLine _item(String id) =>
      widget.order.items.firstWhere((item) => item.id == id);

  void _continue() {
    final option = _selected;
    final kind = _kind;
    final reason = _reason;
    if (option == null ||
        kind == null ||
        reason == null ||
        _quantity > option.maxQuantity) {
      return;
    }
    setState(() {
      _submitError = null;
      _review = ReturnDraft(
        option.lineId,
        _quantity,
        kind,
        reason,
        _details.text.trim(),
      );
    });
  }

  Future<void> _submit() async {
    final draft = _review;
    if (_sending || draft == null) return;
    final key = _idempotency.putIfAbsent(jsonEncode(draft.toJson()), () {
      final random = Random.secure();
      return 'return-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
    });
    setState(() {
      _sending = true;
      _submitError = null;
    });
    try {
      final result = await widget.repository.submitReturn(
        widget.order.id,
        draft,
        key,
      );
      if (mounted) setState(() => _receipt = result);
    } catch (error) {
      if (mounted) {
        setState(
          () => _submitError = messageFor(
            error,
            'Couldn’t confirm submission. Try again to check the same request.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final receipt = _receipt;
    final review = _review;
    if (receipt != null) {
      return ShopPage(
        title: 'Request submitted',
        body: shopList([
          Panel(
            color: mint,
            border: false,
            child: Column(
              children: [
                const Icon(Icons.check_circle_outline, color: green, size: 48),
                const SizedBox(height: 12),
                Label(
                  receipt.label,
                  size: 23,
                  weight: FontWeight.w800,
                  color: green,
                  align: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Label(
                  'Reference #${receipt.reference}',
                  weight: FontWeight.w700,
                ),
                if (receipt.message != null)
                  Label(
                    receipt.message!,
                    align: TextAlign.center,
                    color: muted,
                  ),
              ],
            ),
          ),
        ]),
        footer: wideButton('Back to order', () => Navigator.pop(context, true)),
      );
    }
    if (review != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_sending) setState(() => _review = null);
        },
        child: ShopPage(
          title: 'Review ${review.kind.label.toLowerCase()}',
          busy: _sending,
          body: shopList([
            _orderCard(_item(review.lineId)),
            const SizedBox(height: 18),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Label(
                    'Request type · ${review.kind.label}',
                    weight: FontWeight.w800,
                  ),
                  const SizedBox(height: 10),
                  Label('Quantity · ${review.quantity}'),
                  const SizedBox(height: 10),
                  Label(review.reason.label),
                  if (review.details.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Label(review.details, color: muted),
                  ],
                ],
              ),
            ),
            if (_submitError != null) ...[
              const SizedBox(height: 12),
              Label(_submitError!, color: gold),
              TextButton(
                onPressed: _sending
                    ? null
                    : () {
                        setState(() => _review = null);
                        _load();
                      },
                child: const Text('Check eligibility again'),
              ),
            ],
          ]),
          footer: wideButton(
            _sending
                ? 'Submitting…'
                : 'Submit ${review.kind.label.toLowerCase()} request',
            _sending ? null : _submit,
          ),
        ),
      );
    }

    final option = _selected;
    return ShopPage(
      title: 'Return or exchange',
      busy: _loading,
      actions: [
        IconButton(
          tooltip: 'Return & cancellation support',
          onPressed: () {
            final line = option != null
                ? _item(option.lineId)
                : (widget.order.items.length == 1
                      ? widget.order.items.first
                      : null);
            final safePartner = widget.order.isMultiPartner
                ? null
                : (line?.partnerId ?? widget.order.partnerId);
            CustomerSupportNavigator.openWithContext(
              context,
              surface: SupportEntrySurface.returnRequest,
              initialScreen: CareScreen.orderHelp,
              entryContext: CareContext(
                entityType: 'ORDER',
                entityId: widget.order.id,
                lineId: option?.lineId ?? line?.id,
                partnerId: safePartner,
                label: 'Order #${widget.order.number}',
                status: widget.order.status,
                metadata: {
                  'order_id': widget.order.id,
                  if (option?.lineId != null || line?.id != null)
                    'order_line_id': option?.lineId ?? line!.id,
                  if (line?.productId != null) 'product_id': line!.productId,
                  if (line?.skuId != null) 'sku_id': line!.skuId,
                  if (line?.brandId != null) 'brand_id': line!.brandId,
                  if (line?.brandName != null) 'brand_name': line!.brandName,
                  if (safePartner != null) 'partner_id': safePartner,
                  if (_receipt?.id != null) 'return_id': _receipt!.id,
                },
              ),
            );
          },
          icon: const Icon(Icons.help_outline_rounded, color: green),
        ),
      ],
      body: shopList([
        if (_error != null) Failure(_error!, _load),
        if (_loading) const Label('Checking return eligibility…', color: muted),
        if (!_loading && _error == null && option == null)
          Panel(
            color: surface,
            child: Label(
              _options
                      .map((option) => option.message)
                      .whereType<String>()
                      .firstOrNull ??
                  'None of the items are eligible for a return or exchange.',
            ),
          ),
        if (option != null && !_loading && _error == null) ...[
          _orderCard(_item(option.lineId)),
          if (_options.where((option) => option.available).length > 1) ...[
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              key: ValueKey(option.lineId),
              initialValue: option.lineId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Item',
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
              items: [
                for (final itemOption in _options.where(
                  (candidate) => candidate.available,
                ))
                  DropdownMenuItem(
                    value: itemOption.lineId,
                    child: Text(
                      '${_item(itemOption.lineId).title} · ${_item(itemOption.lineId).variant}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) => setState(
                () => _select(_options.firstWhere((item) => item.lineId == id)),
              ),
            ),
          ],
          if (option.maxQuantity > 1)
            Row(
              children: [
                const Label('Quantity', weight: FontWeight.w700),
                const Spacer(),
                IconButton(
                  tooltip: 'Decrease return quantity',
                  onPressed: _quantity > 1
                      ? () => setState(() => _quantity--)
                      : null,
                  icon: const Icon(Icons.remove),
                ),
                Label('$_quantity'),
                IconButton(
                  tooltip: 'Increase return quantity',
                  onPressed: _quantity < option.maxQuantity
                      ? () => setState(() => _quantity++)
                      : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          const SizedBox(height: 24),
          const Label(
            'What would you like to do?',
            size: 16,
            weight: FontWeight.w800,
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(14),
            ),
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                for (final kind in option.kinds)
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: _kind == kind ? green : surface,
                        foregroundColor: _kind == kind ? Colors.white : muted,
                        padding: const EdgeInsets.all(12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: () => setState(() => _kind = kind),
                      child: Text(
                        kind.label,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Label('Tell us the reason', size: 16, weight: FontWeight.w800),
          const SizedBox(height: 10),
          const Label(
            'Select the option that best describes the issue.',
            color: muted,
            size: 12,
          ),
          const SizedBox(height: 12),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: lineColor),
            ),
            child: Column(
              children: [
                for (var i = 0; i < option.reasons.length; i++) ...[
                  if (i != 0) const Divider(height: 1, color: lineColor),
                  _reasonRow(option.reasons[i]),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Label(
            'Anything else we should know?',
            size: 16,
            weight: FontWeight.w800,
          ),
          const SizedBox(height: 8),
          const Label('Additional details (optional)', color: muted, size: 12),
          const SizedBox(height: 8),
          TextField(
            controller: _details,
            minLines: 4,
            maxLines: 5,
            maxLength: _detailLimit,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Describe the issue or share more details…',
              hintStyle: const TextStyle(fontSize: 13, color: muted),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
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
          ),
        ],
      ]),
      footer: option == null || _error != null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                wideButton(
                  'Continue with ${_kind?.label.toLowerCase() ?? 'request'}',
                  _reason == null || _loading ? null : _continue,
                ),
                const SizedBox(height: 9),
                const Label(
                  'Review your request in the next step.',
                  color: muted,
                  size: 11,
                ),
              ],
            ),
    );
  }

  Widget _reasonRow(Reason reason) {
    final selected = _reason?.id == reason.id;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? mint : Colors.white,
        child: InkWell(
          onTap: () => setState(() => _reason = reason),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.check_circle_outline_rounded
                      : Icons.circle_outlined,
                  size: 21,
                  color: selected ? green : muted,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Label(
                    reason.label,
                    size: 13,
                    color: selected ? green : ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _orderCard(OrderLine item) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Label('Order #${widget.order.number}', size: 12, color: muted),
        const SizedBox(height: 14),
        ItemRow(item),
      ],
    ),
  );
}
