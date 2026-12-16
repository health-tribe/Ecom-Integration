import 'package:flutter/material.dart';

enum CommunitySlideDirection { fromLeft, fromRight }

Route<T> buildCommunitySlideRoute<T>(
  Widget page, {
  required CommunitySlideDirection direction,
}) {
  final beginOffset = direction == CommunitySlideDirection.fromRight
      ? const Offset(1, 0)
      : const Offset(-1, 0);
  final outgoingOffset = direction == CommunitySlideDirection.fromRight
      ? const Offset(-0.08, 0)
      : const Offset(0.08, 0);

  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final incomingSlide = Tween<Offset>(
        begin: beginOffset,
        end: Offset.zero,
      ).animate(
        CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
      );

      final incomingFade = Tween<double>(begin: 0.9, end: 1).animate(
        CurvedAnimation(parent: animation, curve: Curves.easeOut),
      );

      final outgoingSlide = Tween<Offset>(
        begin: Offset.zero,
        end: outgoingOffset,
      ).animate(
        CurvedAnimation(parent: secondaryAnimation, curve: Curves.easeOutCubic),
      );

      return FadeTransition(
        opacity: incomingFade,
        child: SlideTransition(
          position: incomingSlide,
          child: SlideTransition(
            position: outgoingSlide,
            child: child,
          ),
        ),
      );
    },
  );
}
