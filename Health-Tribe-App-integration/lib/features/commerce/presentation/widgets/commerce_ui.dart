import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/models/commerce_models.dart';
import '../theme/product_discover_theme.dart';
import 'commerce_format.dart';

const ink = Color(0xff182620);
const muted = Color(0xff53665d);
const green = Color(0xff0d6b3e);
const brightGreen = Color(0xff13ab58);
const mint = Color(0xffdff3e7);
const lineColor = Color(0xffdde8e0);
const surface = Color(0xfff8faf8);
const paleGold = Color(0xfffff6d8);
const gold = Color(0xff946500);

ThemeData commerceTheme() => ThemeData(
  useMaterial3: true,
  fontFamily: GoogleFonts.dmSans().fontFamily,
  colorScheme: ColorScheme.fromSeed(
    seedColor: green,
    primary: green,
    surface: Colors.white,
  ),
  scaffoldBackgroundColor: Colors.white,
  dividerTheme: const DividerThemeData(
    color: lineColor,
    thickness: 1,
    space: 1,
  ),
  textTheme: GoogleFonts.dmSansTextTheme().apply(
    bodyColor: ink,
    displayColor: ink,
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      backgroundColor: green,
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 48),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      foregroundColor: ink,
      side: const BorderSide(color: Color(0xffc9e6d4)),
      minimumSize: const Size(0, 48),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
    ),
  ),
);

class ShopPage extends StatelessWidget {
  const ShopPage({
    super.key,
    required this.title,
    required this.body,
    this.footer,
    this.actions = const [],
    this.refresh,
    this.busy = false,
  });
  final String title;
  final Widget body;
  final Widget? footer;
  final List<Widget> actions;
  final Future<void> Function()? refresh;
  final bool busy;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final content = Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 12, 10),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: Navigator.canPop(context)
                          ? () => Navigator.maybePop(context)
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded, color: ink),
                    ),
                    Expanded(
                      child: Text(
                        title,
                        style: ProductDiscoverTheme.useSystemFallback
                            ? const TextStyle(
                                fontFamily: 'Roboto',
                                fontWeight: FontWeight.w800,
                                fontSize: 23,
                                letterSpacing: -.35,
                                color: ink,
                              )
                            : GoogleFonts.dmSans(
                                fontWeight: FontWeight.w800,
                                fontSize: 23,
                                letterSpacing: -.35,
                                color: ink,
                              ),
                      ),
                    ),
                    ...actions,
                  ],
                ),
              ),
              SizedBox(
                height: 2,
                child: busy
                    ? const LinearProgressIndicator(color: green)
                    : null,
              ),
              Expanded(
                child: refresh == null
                    ? body
                    : RefreshIndicator(onRefresh: refresh!, child: body),
              ),
              if (footer != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: footer,
                ),
            ],
          );
          if (constraints.maxWidth > 600) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: content,
              ),
            );
          }
          return content;
        },
      ),
    ),
  );
}

Widget shopList(List<Widget> children) => ListView(
  physics: const AlwaysScrollableScrollPhysics(),
  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
  children: children,
);

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.color = Colors.white,
    this.border = true,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final Color color;
  final bool border;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Material(
      color: color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: border ? const BorderSide(color: lineColor) : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    ),
  );
}

class Label extends StatelessWidget {
  const Label(
    this.value, {
    super.key,
    this.size = 14,
    this.color = ink,
    this.weight = FontWeight.w500,
    this.align,
  });
  final String value;
  final double size;
  final Color color;
  final FontWeight weight;
  final TextAlign? align;
  @override
  Widget build(BuildContext context) => Text(
    value,
    textAlign: align,
    style: ProductDiscoverTheme.useSystemFallback
        ? TextStyle(
            fontFamily: 'Roboto',
            fontSize: size,
            color: color,
            fontWeight: weight,
            height: 1.35,
          )
        : GoogleFonts.dmSans(
            fontSize: size,
            color: color,
            fontWeight: weight,
            height: 1.35,
          ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill(
    this.label, {
    super.key,
    this.warning = false,
    this.leading,
  });
  final String label;
  final bool warning;
  final Widget? leading;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
    decoration: BoxDecoration(
      color: warning ? paleGold : mint,
      borderRadius: BorderRadius.circular(32),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Label(
            label,
            size: 11,
            color: warning ? gold : green,
            weight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}

class ShopImage extends StatelessWidget {
  const ShopImage(this.source, {super.key, this.fit = BoxFit.cover});
  final String? source;
  final BoxFit fit;
  @override
  Widget build(BuildContext context) {
    const fallback = Center(
      child: Icon(Icons.shopping_bag_outlined, color: green, size: 28),
    );
    final path = source;
    if (path == null || path.isEmpty) return fallback;
    if (path.startsWith('asset:')) {
      return Image.asset(
        path.substring(6),
        fit: fit,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    if (path.startsWith('assets/')) {
      return Image.asset(
        path,
        fit: fit,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return Image.network(path, fit: fit, errorBuilder: (_, _, _) => fallback);
  }
}

class ItemRow extends StatelessWidget {
  const ItemRow(this.item, {super.key});
  final OrderLine item;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 72,
        height: 90,
        decoration: BoxDecoration(
          color: mint,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: lineColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: ShopImage(item.image, fit: BoxFit.contain),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Label(item.title, weight: FontWeight.w800),
            const SizedBox(height: 5),
            Label(item.variant, color: muted, size: 12),
            const SizedBox(height: 5),
            Label('Qty: ${item.quantity}', color: muted, size: 12),
            const SizedBox(height: 3),
            Label(money(item.unitPrice), weight: FontWeight.w800),
          ],
        ),
      ),
    ],
  );
}

class Failure extends StatelessWidget {
  const Failure(this.message, this.retry, {super.key});
  final String message;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => Panel(
    color: surface,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Label(message, color: muted),
        TextButton(onPressed: retry, child: const Text('Retry')),
      ],
    ),
  );
}

Widget wideButton(
  String label,
  VoidCallback? onPressed, {
  bool secondary = false,
}) => SizedBox(
  width: double.infinity,
  child: secondary
      ? OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor: ink,
            side: const BorderSide(color: Color(0xffc9e6d4)),
            minimumSize: const Size(0, 48),
            textStyle: GoogleFonts.dmSans(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
          ),
          child: Text(label),
        )
      : FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: green,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 48),
            textStyle: GoogleFonts.dmSans(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
          ),
          child: Text(label),
        ),
);

Future<T?> shopPush<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

/// Wishlist heart button with a tactile pop-and-settle animation (`1.0 -> 1.28 -> 0.92 -> 1.0`)
/// and smooth SVG crossfade so the active icon settles cleanly at `1.0x`.
class WishlistHeartButton extends StatefulWidget {
  const WishlistHeartButton({
    super.key,
    required this.isFavorite,
    required this.onPressed,
    this.tooltip,
  });

  final bool isFavorite;
  final VoidCallback onPressed;
  final String? tooltip;

  @override
  State<WishlistHeartButton> createState() => _WishlistHeartButtonState();
}

class _WishlistHeartButtonState extends State<WishlistHeartButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  late final Animation<double> _popScale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: 1.28).chain(
        CurveTween(curve: Curves.easeOutCubic),
      ),
      weight: 45,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 1.28, end: 0.92).chain(
        CurveTween(curve: Curves.easeInOut),
      ),
      weight: 30,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 0.92, end: 1.0).chain(
        CurveTween(curve: Curves.easeOut),
      ),
      weight: 25,
    ),
  ]).animate(_controller);

  @override
  void didUpdateWidget(covariant WishlistHeartButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isFavorite != widget.isFavorite) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      tooltip:
          widget.tooltip ??
          (widget.isFavorite ? 'Remove from wishlist' : 'Add to wishlist'),
      onPressed: widget.onPressed,
      style: IconButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: ink,
      ),
      icon: ScaleTransition(
        scale: _popScale,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (child, animation) =>
              FadeTransition(opacity: animation, child: child),
          child: SvgPicture.asset(
            widget.isFavorite
                ? 'assets/images/stories_red_heart.svg'
                : 'assets/images/stories_heart.svg',
            key: ValueKey<bool>(widget.isFavorite),
            colorFilter: widget.isFavorite
                ? null
                : const ColorFilter.mode(ink, BlendMode.srcIn),
            width: 22,
            height: 22,
          ),
        ),
      ),
    );
  }
}
