import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:upgrader/upgrader.dart';

class CustomUpdateDialog extends StatefulWidget {
  final Upgrader? upgrader;
  final VoidCallback? onUpdate;
  final VoidCallback? onDismiss;
  final String title;
  final String message;
  final String updateButtonText;
  final String notNowButtonText;
  final bool isForced;

  const CustomUpdateDialog({
    super.key,
    this.upgrader,
    this.onUpdate,
    this.onDismiss,
    this.title = "There's a new update!",
    this.message =
        "We added lots of new interesting features and performance improvements to make your Health Tribe experience as smooth as possible.",
    this.updateButtonText = "Update now",
    this.notNowButtonText = "Not now",
    this.isForced = false,
  });

  /// Ultra-smooth entrance with spring physics & animated backdrop blur
  static Future<void> show(
    BuildContext context, {
    Upgrader? upgrader,
    VoidCallback? onUpdate,
    VoidCallback? onDismiss,
    bool isForced = false,
    String? message,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: !isForced,
      barrierLabel: "UpdateDialog",
      barrierColor: Colors.black.withOpacity(0.4),
      transitionDuration: const Duration(milliseconds: 380),
      pageBuilder: (ctx, anim1, anim2) {
        return WillPopScope(
          onWillPop: () async => !isForced,
          child: Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            elevation: 0,
            child: CustomUpdateDialog(
              upgrader: upgrader,
              onUpdate: onUpdate,
              onDismiss: onDismiss,
              isForced: isForced,
              message: message ??
                  "We added lots of new interesting features and performance improvements to make your Health Tribe experience as smooth as possible.",
            ),
          ),
        );
      },
      transitionBuilder: (ctx, anim, secondaryAnim, child) {
        final curvedAnim = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );

        final blurValue = anim.value * 6.0;

        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurValue, sigmaY: blurValue),
          child: FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.88, end: 1.0).animate(curvedAnim),
              child: child,
            ),
          ),
        );
      },
    );
  }

  @override
  State<CustomUpdateDialog> createState() => _CustomUpdateDialogState();
}

class _CustomUpdateDialogState extends State<CustomUpdateDialog>
    with SingleTickerProviderStateMixin {
  late AnimationController _logoAnimController;
  late Animation<double> _logoScaleAnim;

  @override
  void initState() {
    super.initState();
    _logoAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );

    _logoScaleAnim = CurvedAnimation(
      parent: _logoAnimController,
      curve: Curves.elasticOut,
    );

    _logoAnimController.forward();
  }

  @override
  void dispose() {
    _logoAnimController.dispose();
    super.dispose();
  }

  void _handleUpdate() {
    HapticFeedback.mediumImpact();
    if (widget.onUpdate != null) {
      widget.onUpdate!();
    } else if (widget.upgrader != null) {
      widget.upgrader!.sendUserToAppStore();
    }
    if (!widget.isForced) {
      Navigator.of(context, rootNavigator: true).pop();
    }
  }

  void _handleDismiss() {
    HapticFeedback.lightImpact();
    if (widget.onDismiss != null) {
      widget.onDismiss!();
    } else if (widget.upgrader != null) {
      widget.upgrader!.saveLastAlerted();
    }
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Stack(
        children: [
          // Content Column
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Animated Logo with subtle elastic bounce
                ScaleTransition(
                  scale: _logoScaleAnim,
                  child: Container(
                    width: 78,
                    height: 78,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: SvgPicture.asset(
                        'assets/images/health-tribe-logo.svg',
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 22),

                // Title
                Text(
                  widget.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 12),

                // Description Body
                Text(
                  widget.message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14.5,
                    height: 1.45,
                    fontWeight: FontWeight.w400,
                    color: Color(0xFF6B7280),
                  ),
                ),
                const SizedBox(height: 26),

                // Smooth Spring-Bouncing Update Button (Clean flat style)
                _SpringButton(
                  onPressed: _handleUpdate,
                  child: Container(
                    width: double.infinity,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF14AE5C), // Brand Green
                      borderRadius: BorderRadius.circular(26),
                    ),
                    child: Text(
                      widget.updateButtonText,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                ),

                // Not Now Button
                if (!widget.isForced) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 42,
                    child: TextButton(
                      onPressed: _handleDismiss,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF6B7280),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(21),
                        ),
                      ),
                      child: Text(
                        widget.notNowButtonText,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Clean Close (X) Button placed neatly inside top-right corner
          if (!widget.isForced)
            Positioned(
              top: 16,
              right: 16,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _handleDismiss,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: const BoxDecoration(
                      color: Color(0xFFF3F4F6),
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: Color(0xFF6B7280),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Spring interactive button with press micro-animation & tactile feedback
class _SpringButton extends StatefulWidget {
  final Widget child;
  final VoidCallback onPressed;

  const _SpringButton({
    required this.child,
    required this.onPressed,
  });

  @override
  State<_SpringButton> createState() => _SpringButtonState();
}

class _SpringButtonState extends State<_SpringButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 100),
      reverseDuration: const Duration(milliseconds: 150),
    );

    _scaleAnimation = Tween<double>(begin: 1.0, end: 0.96).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onTapDown(TapDownDetails details) {
    _controller.forward();
  }

  void _onTapUp(TapUpDetails details) {
    _controller.reverse();
    widget.onPressed();
  }

  void _onTapCancel() {
    _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: _onTapDown,
      onTapUp: _onTapUp,
      onTapCancel: _onTapCancel,
      behavior: HitTestBehavior.opaque,
      child: ScaleTransition(
        scale: _scaleAnimation,
        child: widget.child,
      ),
    );
  }
}

/// A wrapper widget that checks for app updates and shows the custom UI dialog
class HealthTribeUpgradeGate extends StatefulWidget {
  final Widget child;
  final Upgrader? upgrader;
  final bool debugDisplayAlways;
  final bool isForced;

  const HealthTribeUpgradeGate({
    super.key,
    required this.child,
    this.upgrader,
    this.debugDisplayAlways = false,
    this.isForced = false,
  });

  @override
  State<HealthTribeUpgradeGate> createState() => _HealthTribeUpgradeGateState();
}

class _HealthTribeUpgradeGateState extends State<HealthTribeUpgradeGate> {
  late final Upgrader _upgrader;
  bool _dialogShown = false;

  @override
  void initState() {
    super.initState();
    _upgrader = widget.upgrader ??
        Upgrader(
          durationUntilAlertAgain: const Duration(days: 1),
        );
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkUpdate());
  }

  Future<void> _checkUpdate() async {
    if (!mounted || _dialogShown) return;

    await _upgrader.initialize();
    if (!mounted) return;

    final shouldShow = widget.debugDisplayAlways || _upgrader.shouldDisplayUpgrade();
    if (shouldShow) {
      _dialogShown = true;
      final releaseNotes = _upgrader.releaseNotes;
      final effectiveMessage = (releaseNotes != null && releaseNotes.trim().isNotEmpty)
          ? releaseNotes.trim()
          : null;

      if (mounted) {
        CustomUpdateDialog.show(
          context,
          upgrader: _upgrader,
          onUpdate: () => _upgrader.sendUserToAppStore(),
          onDismiss: () => _upgrader.saveLastAlerted(),
          isForced: widget.isForced,
          message: effectiveMessage,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
