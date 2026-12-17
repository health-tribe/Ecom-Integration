import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lottie/lottie.dart';

class BottomControls extends StatefulWidget {
  final bool busy;
  final bool isFullScreen;
  final VoidCallback onMicTap;
  final VoidCallback onCaptureTap;
  final VoidCallback onManualEntryTap;

  const BottomControls({
    super.key,
    required this.busy,
    required this.isFullScreen,
    required this.onMicTap,
    required this.onCaptureTap,
    required this.onManualEntryTap,
  });

  @override
  State<BottomControls> createState() => _BottomControlsState();
}

class _BottomControlsState extends State<BottomControls>
    with SingleTickerProviderStateMixin {
  late AnimationController _shutterController;

  @override
  void initState() {
    super.initState();
    _shutterController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
  }

  @override
  void dispose() {
    _shutterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 160,
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 24),
      decoration: BoxDecoration(
        color: widget.isFullScreen ? Colors.transparent : Colors.white,
        borderRadius: BorderRadius.zero,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: widget.isFullScreen ? Colors.white30 : const Color(0xFFD3D8E0),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _RoundAssetButton(
                asset: 'assets/images/mic.svg',
                onTap: widget.busy ? null : widget.onMicTap,
                isDarkBackground: false,
              ),
              GestureDetector(
                onTap: widget.busy
                    ? null
                    : () {
                        _shutterController.forward(from: 0.0);
                        widget.onCaptureTap();
                      },
                child: Container(
                  width: 86,
                  height: 86,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFE2E8EB),
                      width: 4,
                    ),
                    color: Colors.white,
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 76,
                      height: 76,
                      child: Lottie.asset(
                        'shutter-lens.json',
                        controller: _shutterController,
                        fit: BoxFit.contain,
                        onLoaded: (composition) {
                          _shutterController.duration = composition.duration;
                        },
                      ),
                    ),
                  ),
                ),
              ),
              _RoundAssetButton(
                asset: 'assets/images/klik_plus.svg',
                onTap: widget.busy ? null : widget.onManualEntryTap,
                isDarkBackground: false,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RoundAssetButton extends StatelessWidget {
  final String asset;
  final VoidCallback? onTap;
  final bool isDarkBackground;

  const _RoundAssetButton({
    required this.asset,
    this.onTap,
    required this.isDarkBackground,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: isDarkBackground
                ? Colors.black.withValues(alpha: 0.35)
                : Colors.white,
            shape: BoxShape.circle,
            border: isDarkBackground
                ? Border.all(color: Colors.white24, width: 1)
                : Border.all(color: const Color(0xFFE2E8EB), width: 1),
          ),
          child: Center(
            child: SvgPicture.asset(
              asset,
              width: 22,
              height: 22,
              colorFilter: isDarkBackground
                  ? const ColorFilter.mode(Colors.white, BlendMode.srcIn)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
