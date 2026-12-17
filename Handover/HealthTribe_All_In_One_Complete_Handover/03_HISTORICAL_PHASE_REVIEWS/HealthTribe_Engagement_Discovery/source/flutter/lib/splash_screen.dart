import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  // App brand green color palette
  static const Color _brandGreen = Color(0xFF14AE5C);
  static const Color _brandGreenLight = Color(0xFF1AC86A);
  static const Color _brandGreenDark = Color(0xFF0F944D);

  static const Duration _revealDuration = Duration(milliseconds: 300);

  late final AnimationController _controller;
  late final Animation<double> _reveal;
  late final Animation<double> _logoScale;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _glowOpacity;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: _revealDuration,
    );

    _reveal = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );

    _logoScale = Tween<double>(
      begin: 0.90,
      end: 1.0,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Curves.easeOutCubic,
      ),
    );

    _logoOpacity = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
    );

    _glowOpacity = Tween<double>(
      begin: 0.0,
      end: 0.20,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Curves.easeOut,
      ),
    );

    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.white,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: Colors.white,
        body: AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              return Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Colors.white),
                  ClipPath(
                    clipper: CircularRevealClipper(
                      fraction: reduceMotion ? 1.0 : _reveal.value,
                    ),
                    child: Container(
                      decoration: const BoxDecoration(
                        color: _brandGreen,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            _brandGreenLight,
                            _brandGreen,
                            _brandGreenDark,
                          ],
                        ),
                      ),
                      child: SafeArea(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Opacity(
                              opacity: reduceMotion ? 0.20 : _glowOpacity.value,
                              child: Container(
                                width: 300,
                                height: 300,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: RadialGradient(
                                    colors: [
                                      Colors.white.withValues(alpha: 0.28),
                                      Colors.white.withValues(alpha: 0.0),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Opacity(
                              opacity: reduceMotion ? 1.0 : _logoOpacity.value,
                              child: Transform.scale(
                                scale: reduceMotion ? 1.0 : _logoScale.value,
                                child: const _BrandIdentity(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
  }
}

class _BrandIdentity extends StatelessWidget {
  const _BrandIdentity();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.asset(
          'assets/images/splash_logo.svg',
          width: 140,
          fit: BoxFit.contain,
          colorFilter: const ColorFilter.mode(
            Colors.white,
            BlendMode.srcIn,
          ),
        ),
        const SizedBox(height: 22),
        const Text(
          'Health Tribe',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            fontSize: 30,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.8,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'YOUR JOURNEY. YOUR TRIBE.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.88),
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 2.4,
          ),
        ),
      ],
    );
  }
}

class CircularRevealClipper extends CustomClipper<Path> {
  final double fraction;

  const CircularRevealClipper({
    required this.fraction,
  });

  @override
  Path getClip(Size size) {
    final center = Offset(
      size.width / 2,
      size.height / 2,
    );

    final maxRadius = math.sqrt(
      math.pow(size.width / 2, 2) + math.pow(size.height / 2, 2),
    );

    final path = Path();

    if (fraction <= 0) return path;

    path.addOval(
      Rect.fromCircle(
        center: center,
        radius: maxRadius * fraction,
      ),
    );

    return path;
  }

  @override
  bool shouldReclip(covariant CircularRevealClipper oldClipper) {
    return oldClipper.fraction != fraction;
  }
}
