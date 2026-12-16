part of 'silver_conversion_screen.dart';

class _CollectionResult {
  const _CollectionResult({this.receipt, this.error});
  final WalletConversionReceipt? receipt;
  final Object? error;
}

class _CoinCollectionScreen extends StatefulWidget {
  const _CoinCollectionScreen({
    required this.request,
    required this.canCancel,
    required this.submit,
  });
  final WalletConversionRequest request;
  final bool canCancel;
  final Future<WalletConversionReceipt> Function() submit;

  @override
  State<_CoinCollectionScreen> createState() => _CoinCollectionScreenState();
}

class _CoinCollectionScreenState extends State<_CoinCollectionScreen>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_collect());
    });
  }

  Future<void> _collect() async {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (!reducedMotion) unawaited(_animation.forward());
    if (widget.canCancel)
      await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    setState(() => _sending = true);
    try {
      final receipt = await widget.submit();
      if (!mounted) return;
      if (!reducedMotion && !_animation.isCompleted)
        await _animation.forward().orCancel;
      if (mounted) _finish(_CollectionResult(receipt: receipt));
    } on TickerCanceled {
      // The route was disposed before the animation could finish.
    } catch (error) {
      if (mounted) _finish(_CollectionResult(error: error));
    }
  }

  void _finish(_CollectionResult result) {
    // Programmatic pop returns the receipt; PopScope blocks user back while posting.
    Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canCancel = widget.canCancel && !_sending;
    return PopScope(
      canPop: canCancel,
      child: Theme(
        data: ThemeData.dark(),
        child: Scaffold(
          backgroundColor: clubWalletCanvas,
          body: SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 16),
                    child: TextButton.icon(
                      onPressed: canCancel
                          ? () => Navigator.of(context).pop()
                          : null,
                      icon: const Icon(Icons.close, size: 18),
                      label: const Text('Cancel'),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Semantics(
                            label: 'Silver coins collecting into Gold',
                            child: _CoinSpiral(animation: _animation),
                          ),
                          const SizedBox(height: 16),
                          const ClubWalletLabel(
                            'COLLECTING COINS…',
                            color: clubWalletInk,
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const RewardCoinImage.gold(width: 32, height: 32),
                              const SizedBox(width: 8),
                              Text(
                                '+${coinNumber(widget.request.gold)}',
                                style: const TextStyle(
                                  color: clubWalletGold,
                                  fontSize: 46,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          const CircularProgressIndicator(
                            strokeWidth: 2,
                            color: clubWalletGold,
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 6,
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Converting ${coinNumber(widget.request.silver)} Silver',
                                style: clubWalletBody,
                              ),
                              const Icon(
                                Icons.arrow_forward_rounded,
                                size: 15,
                                color: clubWalletMuted,
                              ),
                              Text(
                                '${coinNumber(widget.request.gold)} Gold',
                                style: clubWalletBody,
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          const Chip(
                            label: Text('Collecting… (Auto-completing)'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CoinSpiral extends StatelessWidget {
  const _CoinSpiral({required this.animation});
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return SizedBox.square(
      dimension: 260,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final t = reducedMotion ? 1.0 : animation.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              Opacity(
                opacity: (.18 + t * .7).clamp(0.0, 1.0),
                child: const SizedBox.square(
                  dimension: 170,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [Color(0x88FBBF24), Color(0x00FBBF24)],
                      ),
                    ),
                  ),
                ),
              ),
              if (!reducedMotion)
                for (var i = 0; i < 9; i++) _spiralCoin(t, i),
              Transform.scale(
                scale: .78 + t * .22,
                child: const RewardCoinImage.gold(width: 86, height: 86),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _spiralCoin(double progress, int index) {
    final t = ((progress - index * .025) / .78).clamp(0.0, 1.0);
    final angle = index * (math.pi * 2 / 9) + t * 3.5;
    final radius = (1 - Curves.easeIn.transform(t)) * (100 + index % 3 * 7);
    final gold = ((t - .36) * 4).clamp(0.0, 1.0);
    return Transform.translate(
      offset: Offset(math.cos(angle) * radius, math.sin(angle) * radius),
      child: Opacity(
        opacity: (1 - t * t).clamp(0.0, 1.0),
        child: Transform.rotate(
          angle: angle + t,
          child: Stack(
            children: [
              Opacity(
                opacity: 1 - gold,
                child: const RewardCoinImage.silver(width: 27, height: 27),
              ),
              Opacity(
                opacity: gold,
                child: const RewardCoinImage.gold(width: 27, height: 27),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
