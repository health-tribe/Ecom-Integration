import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

const clubWalletCanvas = Color(0xFF141519);
const clubWalletSlate = Color(0xFF1E2026);
const clubWalletInset = Color(0xFF16181D);
const clubWalletBorder = Color(0xFF2D3039);
const clubWalletInk = Color(0xFFF5F7FA);
const clubWalletMuted = Color(0xFF9CA3AF);
const clubWalletGold = Color(0xFFFBBF24);
const clubWalletEmerald = Color(0xFF10B981);

const clubSilverGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [
    Color(0xFFD5D9E0),
    Color(0xFFF6F8FA),
    Color(0xFFB8BFC9),
    Color(0xFF9AA2AE),
  ],
  stops: [0, .30, .68, 1],
);
const clubGoldGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFFFDE68A), Color(0xFFF59E0B), Color(0xFFD97706)],
);
const clubWalletBody = TextStyle(
  color: clubWalletMuted,
  fontSize: 13,
  height: 1.4,
);
const clubWalletTitle = TextStyle(
  color: clubWalletInk,
  fontSize: 19,
  fontWeight: FontWeight.w800,
);

final _coinNumber = NumberFormat.decimalPattern('en_IN');
String coinNumber(int value) => _coinNumber.format(value);

class ClubWalletFrame extends StatelessWidget {
  const ClubWalletFrame({
    super.key,
    required this.title,
    required this.body,
    this.bottom,
    this.actions,
  });
  final String title;
  final Widget body;
  final Widget? bottom;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => Theme(
    data: ThemeData.dark(useMaterial3: true).copyWith(
      colorScheme: const ColorScheme.dark(
        primary: clubWalletInk,
        surface: clubWalletSlate,
      ),
      chipTheme: const ChipThemeData(
        shape: StadiumBorder(),
        side: BorderSide(color: clubWalletBorder),
        backgroundColor: clubWalletInset,
        selectedColor: Color(0xFF3A414A),
        showCheckmark: false,
        labelStyle: TextStyle(
          color: clubWalletInk,
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    child: Scaffold(
      backgroundColor: clubWalletCanvas,
      appBar: AppBar(
        backgroundColor: clubWalletCanvas,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 0,
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
        ),
        title: Text(title, style: clubWalletTitle),
        actions: actions,
      ),
      body: SafeArea(top: false, child: body),
      bottomNavigationBar: bottom == null
          ? null
          : SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(20, 8, 20, 14),
              child: bottom!,
            ),
    ),
  );
}

class ClubWalletPanel extends StatelessWidget {
  const ClubWalletPanel({
    super.key,
    required this.child,
    this.gradient,
    this.color = clubWalletSlate,
  });
  final Widget child;
  final Gradient? gradient;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      gradient: gradient,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: clubWalletBorder),
    ),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );
}

class ClubWalletLabel extends StatelessWidget {
  const ClubWalletLabel(this.text, {super.key, this.color = clubWalletMuted});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: color,
      fontSize: 10,
      letterSpacing: 1.2,
      fontWeight: FontWeight.w800,
    ),
  );
}

class ClubMetalButton extends StatelessWidget {
  const ClubMetalButton(
    this.label, {
    super.key,
    required this.onTap,
    this.arrow = false,
  });
  final String label;
  final VoidCallback? onTap;
  final bool arrow;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: Ink(
      decoration: ShapeDecoration(
        gradient: onTap == null ? null : clubSilverGradient,
        color: onTap == null ? clubWalletBorder : null,
        shape: const StadiumBorder(),
      ),
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: onTap == null
                            ? clubWalletMuted
                            : const Color(0xFF111827),
                        fontWeight: FontWeight.w900,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  if (arrow)
                    const Padding(
                      padding: EdgeInsetsDirectional.only(start: 7),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        color: Color(0xFF111827),
                        size: 17,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
