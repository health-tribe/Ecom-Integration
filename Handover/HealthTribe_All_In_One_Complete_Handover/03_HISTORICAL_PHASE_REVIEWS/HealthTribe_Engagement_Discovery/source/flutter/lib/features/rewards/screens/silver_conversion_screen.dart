import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_conversion.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/services/wallet_conversion_service.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/silver_conversion_dial.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/silver_conversion_swipe_confirm.dart';

part 'coin_collection_animation.dart';

class SilverConversionScreen extends ConsumerStatefulWidget {
  const SilverConversionScreen({
    super.key,
    required this.account,
    required this.silverBalance,
  });

  final String account;
  final int silverBalance;

  @override
  ConsumerState<SilverConversionScreen> createState() =>
      _SilverConversionScreenState();
}

class _SilverConversionScreenState
    extends ConsumerState<SilverConversionScreen> {
  WalletConversionRequest? _pending;
  int? _selected;
  String? _message;
  bool _working = false;
  bool _restoring = true;
  bool _storageUnavailable = false;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      final pending = await ref
          .read(walletConversionServiceProvider)
          .pending(widget.account);
      if (mounted) {
        setState(() {
          _pending = pending;
          _storageUnavailable = false;
          _restoring = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _storageUnavailable = true;
          _restoring = false;
          _message =
              'Could not read your saved conversion. Check your wallet before retrying.';
        });
      }
    }
  }

  Future<void> _confirm(WalletConversionOptions? options, int amount) async {
    if (_working ||
        _storageUnavailable ||
        ref.read(walletAccountProvider) != widget.account) {
      return;
    }
    if (_pending == null && (options?.available != true || amount == 0)) return;
    setState(() {
      _working = true;
      _message = null;
    });
    final service = ref.read(walletConversionServiceProvider);
    try {
      final pending = _pending;
      final request = pending ?? await service.preview(amount);
      if (!mounted || ref.read(walletAccountProvider) != widget.account) return;
      if (pending == null &&
          (request.silver != amount ||
              request.rate != options!.rate ||
              request.gold != amount ~/ options.rate ||
              request.currencyVersion != options.currencyVersion ||
              request.policyVersion != options.policyVersion)) {
        ref.invalidate(walletConversionOptionsProvider);
        setState(() {
          _selected = null;
          _message =
              'The rate or limits changed. Review the new terms and swipe again.';
        });
        return;
      }
      final result = await Navigator.of(context).push<_CollectionResult>(
        MaterialPageRoute<_CollectionResult>(
          fullscreenDialog: true,
          builder: (_) => _CoinCollectionScreen(
            request: request,
            canCancel: pending == null,
            submit: () {
              if (!mounted ||
                  ref.read(walletAccountProvider) != widget.account) {
                throw StateError('Wallet account changed.');
              }
              return service.convert(widget.account, request);
            },
          ),
        ),
      );
      if (!mounted || ref.read(walletAccountProvider) != widget.account) return;
      if (result?.receipt case final WalletConversionReceipt receipt) {
        invalidateWalletAfterConversion(ref);
        ref.invalidate(walletConversionOptionsProvider);
        Navigator.of(context).pop(receipt);
      } else if (result?.error != null) {
        final error = result!.error;
        await _restore();
        if (!mounted) return;
        final apiError = error is ApiException ? error : null;
        final status = apiError?.status;
        if (WalletConversionService.isExecutionRejection(status)) {
          ref.invalidate(walletConversionOptionsProvider);
          invalidateWalletAfterConversion(ref);
        }
        final message = switch (status) {
          403 => 'Your wallet account changed. Start a new conversion.',
          409 => apiError!.message,
          422 => 'The conversion request was rejected. Start a new conversion.',
          _ => 'Conversion status could not be confirmed. Retry the saved request.',
        };
        setState(() => _message = message);
      }
    } on ApiException catch (error) {
      if (mounted) {
        ref.invalidate(walletConversionOptionsProvider);
        setState(
          () => _message = error.status == 409
              ? error.message
              : 'Could not check conversion terms. Try again.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Could not start conversion. Try again.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sameAccount = ref.watch(walletAccountProvider) == widget.account;
    final async = ref.watch(walletConversionOptionsProvider);
    final options = sameAccount && !async.isLoading
        ? async.asData?.value
        : null;
    final pending = sameAccount ? _pending : null;
    final canSelect =
        options?.available == true &&
        pending == null &&
        !_restoring &&
        !_storageUnavailable;
    final rate = pending?.rate ?? options?.rate;
    final max = options?.maximum ?? 0;
    final roundedStart = rate == null || rate <= 0
        ? 0
        : (max * .75 / (rate * 10)).floor() * rate * 10;
    final initial = roundedStart > 0 ? roundedStart : options?.minimum ?? 0;
    final amount =
        pending?.silver ??
        (canSelect ? options!.snap(_selected ?? initial) : 0);
    final gold =
        pending?.gold ?? (rate == null || rate <= 0 ? 0 : amount ~/ rate);
    final balanceAsync = ref.watch(walletBalanceProvider);
    final balance = sameAccount && !balanceAsync.isLoading
        ? balanceAsync.asData?.value
        : null;
    final remaining = math.max(
      0,
      (balance?.silver ?? widget.silverBalance) - amount,
    );
    final enabled =
        sameAccount &&
        !_working &&
        !_restoring &&
        !_storageUnavailable &&
        (pending != null || (canSelect && amount > 0));

    return ClubWalletFrame(
      title: 'Convert Silver to Gold',
      bottom: pending == null
          ? SilverConversionSwipeConfirm(
              enabled: enabled,
              onConfirm: () => _confirm(options, amount),
            )
          : ClubMetalButton(
              'Retry saved conversion',
              onTap: enabled ? () => _confirm(options, amount) : null,
            ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            children: [
              if (rate != null)
                Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: clubWalletSlate,
                      border: Border.all(color: clubWalletBorder),
                      borderRadius: BorderRadius.circular(25),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        'Conversion Rate: ${coinNumber(rate)} Silver = 1 Gold Coin',
                        textAlign: TextAlign.center,
                        style: clubWalletBody,
                      ),
                    ),
                  ),
                ),
              if (!sameAccount)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Your wallet account changed. Return to Profile.',
                    style: clubWalletBody,
                  ),
                )
              else if (_restoring || (async.isLoading && pending == null))
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (!canSelect && pending == null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: ClubWalletPanel(
                    child: Column(
                      children: [
                        Text(
                          options?.message ??
                              'Conversion is unavailable right now.',
                          textAlign: TextAlign.center,
                          style: clubWalletBody,
                        ),
                        TextButton(
                          onPressed: () {
                            ref.invalidate(walletConversionOptionsProvider);
                            unawaited(_restore());
                          },
                          child: const Text('Refresh conversion'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                SilverConversionDial(
                  amount: 0,
                  gold: 0,
                  remaining: balance?.silver ?? widget.silverBalance,
                  maximum: options?.maximum ?? 0,
                  step: (rate != null && rate > 0) ? rate : 1,
                  onChange: null,
                ),
              ],
              if (canSelect || pending != null) ...[
                const SizedBox(height: 15),
                Center(
                  child: Text(
                    pending == null
                        ? 'Drag dial to select amount'
                        : 'A previous conversion is awaiting confirmation',
                    style: clubWalletBody,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 4),
                SilverConversionDial(
                  amount: amount,
                  gold: gold,
                  remaining: pending == null ? remaining : null,
                  maximum: pending == null ? max : pending.silver,
                  step: rate ?? 1,
                  onChange: canSelect && !_working
                      ? (raw) => setState(() => _selected = options!.snap(raw))
                      : null,
                ),
                if (canSelect)
                  Row(
                    children: [
                      for (final (index, selection) in [
                        ('25%', options!.snap(max * .25)),
                        ('50%', options.snap(max * .50)),
                        ('75%', options.snap(max * .75)),
                        ('MAX (${coinNumber(max)})', max),
                      ].indexed) ...[
                        if (index > 0) const SizedBox(width: 6),
                        Expanded(
                          child: ChoiceChip(
                            label: Center(
                              widthFactor: 1,
                              child: Text(
                                selection.$1,
                                textAlign: TextAlign.center,
                              ),
                            ),
                            labelPadding: EdgeInsets.zero,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            selected: selection.$2 == amount,
                            onSelected: _working
                                ? null
                                : (_) =>
                                      setState(() => _selected = selection.$2),
                          ),
                        ),
                      ],
                    ],
                  ),
                const SizedBox(height: 12),
                ClubWalletPanel(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Converting\n${coinNumber(amount)} Silver',
                              style: clubWalletBody,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              'Receiving\n+${coinNumber(gold)} Gold',
                              textAlign: TextAlign.end,
                              style: const TextStyle(
                                color: clubWalletGold,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Divider(color: clubWalletBorder),
                      const Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          'Platform fee: 0 Coins',
                          style: clubWalletBody,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_message!, style: clubWalletBody),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
