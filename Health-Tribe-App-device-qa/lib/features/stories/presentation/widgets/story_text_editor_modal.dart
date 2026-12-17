import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class StoryTextOverlayData {
  String text;
  String fontFamily;
  Color color;
  int backgroundStyle; // 0: None, 1: Solid, 2: Translucent Pill, 3: Inverted, 4: Frosted Fitness Badge
  int textOutlineStyle; // 0: None, 1: Crisp Stroke Outline, 2: Shadow Glow
  bool isBold;
  bool isItalic;
  TextAlign textAlign;
  double fontSize;
  Offset position;
  double scale;
  double rotation;
  String? badgeEmoji;
  Color? badgeAccentColor;

  StoryTextOverlayData({
    required this.text,
    this.fontFamily = 'Inter',
    this.color = Colors.white,
    this.backgroundStyle = 0,
    this.textOutlineStyle = 0,
    this.isBold = true,
    this.isItalic = false,
    this.textAlign = TextAlign.center,
    this.fontSize = 28.0,
    this.position = const Offset(0, 0),
    this.scale = 1.0,
    this.rotation = 0.0,
    this.badgeEmoji,
    this.badgeAccentColor,
  });

  StoryTextOverlayData copyWith({
    String? text,
    String? fontFamily,
    Color? color,
    int? backgroundStyle,
    int? textOutlineStyle,
    bool? isBold,
    bool? isItalic,
    TextAlign? textAlign,
    double? fontSize,
    Offset? position,
    double? scale,
    double? rotation,
    String? badgeEmoji,
    Color? badgeAccentColor,
  }) {
    return StoryTextOverlayData(
      text: text ?? this.text,
      fontFamily: fontFamily ?? this.fontFamily,
      color: color ?? this.color,
      backgroundStyle: backgroundStyle ?? this.backgroundStyle,
      textOutlineStyle: textOutlineStyle ?? this.textOutlineStyle,
      isBold: isBold ?? this.isBold,
      isItalic: isItalic ?? this.isItalic,
      textAlign: textAlign ?? this.textAlign,
      fontSize: fontSize ?? this.fontSize,
      position: position ?? this.position,
      scale: scale ?? this.scale,
      rotation: rotation ?? this.rotation,
      badgeEmoji: badgeEmoji ?? this.badgeEmoji,
      badgeAccentColor: badgeAccentColor ?? this.badgeAccentColor,
    );
  }

  TextStyle getTextStyle({bool isStroke = false, Color? strokeColor}) {
    TextStyle base;
    try {
      switch (fontFamily.toLowerCase()) {
        case 'inter':
          base = GoogleFonts.inter();
          break;
        case 'poppins':
          base = GoogleFonts.poppins();
          break;
        case 'lato':
          base = GoogleFonts.lato();
          break;
        case 'helvetica':
        default:
          base = const TextStyle(fontFamily: 'Helvetica');
      }
    } catch (_) {
      base = const TextStyle(fontFamily: 'Roboto');
    }

    if (isStroke) {
      return base.copyWith(
        fontSize: fontSize,
        fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
        fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
        foreground: Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (fontSize / 7).clamp(2.5, 6.0)
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = strokeColor ?? (color == Colors.black ? Colors.white : Colors.black),
      );
    }

    final textColor = backgroundStyle == 3
        ? (color == Colors.white ? Colors.black : Colors.white)
        : color;

    List<Shadow>? shadows;
    if (textOutlineStyle == 2) {
      shadows = [
        Shadow(
          color: color.withOpacity(0.9),
          blurRadius: 16,
          offset: const Offset(0, 0),
        ),
        Shadow(
          color: Colors.black.withOpacity(0.8),
          blurRadius: 8,
          offset: const Offset(1, 2),
        ),
      ];
    } else if (textOutlineStyle == 0 && backgroundStyle == 0) {
      shadows = [
        Shadow(
          color: Colors.black.withOpacity(0.85),
          blurRadius: 8,
          offset: const Offset(1, 2),
        ),
      ];
    }

    return base.copyWith(
      color: textColor,
      fontSize: fontSize,
      fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
      fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
      shadows: shadows,
    );
  }

  Widget buildRenderWidget() {
    // Rich Frosted Fitness Badge Style (backgroundStyle == 4)
    if (backgroundStyle == 4) {
      final accent = badgeAccentColor ?? const Color(0xFF14AE5C);
      return Transform.rotate(
        angle: rotation,
        child: Transform.scale(
          scale: scale,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xFF18181B).withOpacity(0.84),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: accent.withOpacity(0.55),
                width: 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (badgeEmoji != null && badgeEmoji!.isNotEmpty) ...[
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: accent.withOpacity(0.22),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      badgeEmoji!,
                      style: const TextStyle(fontSize: 15),
                    ),
                  ),
                  const SizedBox(width: 9),
                ],
                Text(
                  text,
                  textAlign: textAlign,
                  style: GoogleFonts.dmSans(
                    color: Colors.white,
                    fontSize: fontSize.clamp(14.0, 22.0),
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final hasOutline = textOutlineStyle == 1;

    Widget textWidget;
    if (hasOutline) {
      textWidget = Stack(
        alignment: Alignment.center,
        children: [
          Text(
            text,
            textAlign: textAlign,
            style: getTextStyle(isStroke: true),
          ),
          Text(
            text,
            textAlign: textAlign,
            style: getTextStyle(isStroke: false),
          ),
        ],
      );
    } else {
      textWidget = Text(
        text,
        textAlign: textAlign,
        style: getTextStyle(isStroke: false),
      );
    }

    Widget content;
    if (backgroundStyle == 0) {
      content = textWidget;
    } else {
      Color bgColor;
      Border? border;
      if (backgroundStyle == 1) {
        bgColor = color == Colors.white
            ? Colors.black.withOpacity(0.85)
            : Colors.white.withOpacity(0.92);
      } else if (backgroundStyle == 2) {
        bgColor = Colors.black.withOpacity(0.55);
        border = Border.all(color: Colors.white.withOpacity(0.2), width: 1);
      } else {
        bgColor = color == Colors.black ? Colors.white : color;
      }

      content = Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(12),
          border: border,
        ),
        child: textWidget,
      );
    }

    return Transform.rotate(
      angle: rotation,
      child: Transform.scale(
        scale: scale,
        child: content,
      ),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'text': text,
      'fontFamily': fontFamily,
      'color': color.value,
      'backgroundStyle': backgroundStyle,
      'textOutlineStyle': textOutlineStyle,
      'isBold': isBold,
      'isItalic': isItalic,
      'textAlign': textAlign.index,
      'fontSize': fontSize,
      'dx': position.dx,
      'dy': position.dy,
      'scale': scale,
      'rotation': rotation,
      if (badgeEmoji != null) 'badgeEmoji': badgeEmoji,
      if (badgeAccentColor != null) 'badgeAccentColor': badgeAccentColor!.value,
    };
  }

  factory StoryTextOverlayData.fromMap(Map<dynamic, dynamic> map) {
    return StoryTextOverlayData(
      text: map['text']?.toString() ?? '',
      fontFamily: map['fontFamily']?.toString() ?? 'Inter',
      color: Color((map['color'] is num) ? (map['color'] as num).toInt() : 0xFFFFFFFF),
      backgroundStyle: (map['backgroundStyle'] is num) ? (map['backgroundStyle'] as num).toInt() : 0,
      textOutlineStyle: (map['textOutlineStyle'] is num) ? (map['textOutlineStyle'] as num).toInt() : 0,
      isBold: map['isBold'] == true,
      isItalic: map['isItalic'] == true,
      textAlign: (map['textAlign'] is int && (map['textAlign'] as int) < TextAlign.values.length)
          ? TextAlign.values[map['textAlign'] as int]
          : TextAlign.center,
      fontSize: (map['fontSize'] is num) ? (map['fontSize'] as num).toDouble() : 28.0,
      position: Offset(
        (map['dx'] is num) ? (map['dx'] as num).toDouble() : 0.0,
        (map['dy'] is num) ? (map['dy'] as num).toDouble() : 0.0,
      ),
      scale: (map['scale'] is num) ? (map['scale'] as num).toDouble() : 1.0,
      rotation: (map['rotation'] is num) ? (map['rotation'] as num).toDouble() : 0.0,
      badgeEmoji: map['badgeEmoji']?.toString(),
      badgeAccentColor: map['badgeAccentColor'] is num
          ? Color((map['badgeAccentColor'] as num).toInt())
          : null,
    );
  }
}

class StoryTextEditorModal extends StatefulWidget {
  final StoryTextOverlayData? initialData;
  final bool isVideo;

  const StoryTextEditorModal({
    super.key,
    this.initialData,
    this.isVideo = true,
  });

  @override
  State<StoryTextEditorModal> createState() => _StoryTextEditorModalState();
}

class _StoryTextEditorModalState extends State<StoryTextEditorModal> {
  late TextEditingController _textController;
  late FocusNode _focusNode;

  late String _selectedFont;
  late Color _selectedColor;
  late int _backgroundStyle; // [Aa] Font style
  late int _textOutlineStyle; // [Aa] text stroke/outline
  late bool _isBold;
  late bool _isItalic;
  late TextAlign _textAlign;
  late double _fontSize;
  bool _showColorPicker = false;

  final List<String> _fonts = [
    'Inter',
    'Helvetica',
    'Poppins',
    'Lato',
  ];

  final List<Color> _paletteColors = [
    Colors.white,
    const Color(0xFFFFEB3B), // Yellow
    const Color(0xFF14AE5C), // Green
    const Color(0xFF00E5FF), // Cyan
    const Color(0xFFFF5252), // Red
    const Color(0xFFFF4081), // Pink
    const Color(0xFFE040FB), // Purple
    const Color(0xFFFF9800), // Orange
    Colors.black,
  ];

  @override
  void initState() {
    super.initState();
    final init = widget.initialData;
    _textController = TextEditingController(text: init?.text ?? '');
    _focusNode = FocusNode();

    _selectedFont = init?.fontFamily ?? 'Inter';
    _selectedColor = init?.color ?? Colors.white;
    _backgroundStyle = init?.backgroundStyle ?? 0;
    _textOutlineStyle = init?.textOutlineStyle ?? 0;
    _isBold = init?.isBold ?? true;
    _isItalic = init?.isItalic ?? false;
    _textAlign = init?.textAlign ?? TextAlign.center;
    _fontSize = init?.fontSize ?? 28.0;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _finishEditing() {
    final text = _textController.text.trim();
    if (text.isEmpty) {
      Navigator.pop(context, null);
      return;
    }

    final overlay = StoryTextOverlayData(
      text: text,
      fontFamily: _selectedFont,
      color: _selectedColor,
      backgroundStyle: _backgroundStyle,
      textOutlineStyle: _textOutlineStyle,
      isBold: _isBold,
      isItalic: _isItalic,
      textAlign: _textAlign,
      fontSize: _fontSize,
      position: widget.initialData?.position ?? const Offset(0, 0),
      scale: widget.initialData?.scale ?? 1.0,
      rotation: widget.initialData?.rotation ?? 0.0,
      badgeEmoji: widget.initialData?.badgeEmoji,
      badgeAccentColor: _backgroundStyle == 4
          ? (_selectedColor == Colors.white || _selectedColor == Colors.black
              ? (widget.initialData?.badgeAccentColor ?? const Color(0xFF14AE5C))
              : _selectedColor)
          : widget.initialData?.badgeAccentColor,
    );

    Navigator.pop(context, overlay);
  }

  StoryTextOverlayData _getCurrentData() {
    return StoryTextOverlayData(
      text: _textController.text.isNotEmpty ? _textController.text : 'Enter your Text...',
      fontFamily: _selectedFont,
      color: _selectedColor,
      backgroundStyle: _backgroundStyle,
      textOutlineStyle: _textOutlineStyle,
      isBold: _isBold,
      isItalic: _isItalic,
      textAlign: _textAlign,
      fontSize: _fontSize,
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final viewInsets = mediaQuery.viewInsets;
    final currentData = _getCurrentData();

    final topPadding = mediaQuery.padding.top + 60.0;
    final double toolbarHeight = _showColorPicker ? 160.0 : 105.0;
    final bottomPadding = (viewInsets.bottom > 0 ? viewInsets.bottom : 20.0) + toolbarHeight;

    return Scaffold(
      backgroundColor: Colors.black.withOpacity(0.68),
      resizeToAvoidBottomInset: false,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finishEditing,
        child: Stack(
          children: [
            // Top Navigation Bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Back Button
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
                        onPressed: _finishEditing,
                      ),

                      // Title: Edit Video / Edit Photo
                      Text(
                        widget.isVideo ? 'Edit Video' : 'Edit Photo',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      // Done Button
                      GestureDetector(
                        onTap: _finishEditing,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                          decoration: BoxDecoration(
                            color: const Color(0xFF14AE5C),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: const Text(
                            'Done',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Vertical Font-Size Slider on Left Edge
            Positioned(
              left: 10,
              top: topPadding + 40,
              bottom: bottomPadding + 40,
              child: GestureDetector(
                onTap: () {}, // Prevent modal dismiss
                child: Center(
                  child: SizedBox(
                    height: 190,
                    width: 34,
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3.5,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                          activeTrackColor: Colors.white,
                          inactiveTrackColor: Colors.white30,
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          value: _fontSize.clamp(16.0, 56.0),
                          min: 16.0,
                          max: 56.0,
                          onChanged: (val) => setState(() => _fontSize = val),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Live Interactive Text Area
            Positioned(
              top: topPadding,
              bottom: bottomPadding,
              left: 0,
              right: 0,
              child: Center(
                child: GestureDetector(
                  onTap: () {}, // Prevent tap from dismissing modal
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 28.0),
                    child: Container(
                      padding: currentData.backgroundStyle > 0
                          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
                          : EdgeInsets.zero,
                      decoration: currentData.backgroundStyle > 0
                          ? BoxDecoration(
                              color: currentData.backgroundStyle == 1
                                  ? (_selectedColor == Colors.white
                                      ? Colors.black.withOpacity(0.85)
                                      : Colors.white.withOpacity(0.92))
                                  : currentData.backgroundStyle == 2
                                      ? Colors.black.withOpacity(0.55)
                                      : (_selectedColor == Colors.black ? Colors.white : _selectedColor),
                              borderRadius: BorderRadius.circular(12),
                              border: currentData.backgroundStyle == 2
                                  ? Border.all(color: Colors.white.withOpacity(0.2), width: 1)
                                  : null,
                            )
                          : null,
                      child: IntrinsicWidth(
                        child: TextField(
                          controller: _textController,
                          focusNode: _focusNode,
                          autofocus: true,
                          maxLines: null,
                          textAlign: _textAlign,
                          cursorColor: _selectedColor == Colors.white ? const Color(0xFFFFEB3B) : _selectedColor,
                          style: currentData.getTextStyle(),
                          decoration: InputDecoration(
                            hintText: 'Enter your Text...',
                            hintStyle: currentData.getTextStyle().copyWith(
                              color: currentData.getTextStyle().color?.withOpacity(0.4) ?? Colors.white38,
                            ),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Controls anchored directly above soft keyboard
            Positioned(
              left: 0,
              right: 0,
              bottom: viewInsets.bottom > 0 ? viewInsets.bottom : 20,
              child: GestureDetector(
                onTap: () {}, // prevent dismiss
                child: Container(
                  color: Colors.transparent,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Optional Color Palette strip
                      if (_showColorPicker)
                        Container(
                          height: 44,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _paletteColors.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 10),
                            itemBuilder: (context, idx) {
                              final color = _paletteColors[idx];
                              final isSelected = _selectedColor == color;
                              return GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _selectedColor = color;
                                  });
                                },
                                child: Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: color,
                                    border: Border.all(
                                      color: isSelected ? const Color(0xFFFFEB3B) : Colors.white54,
                                      width: isSelected ? 3 : 1.2,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),

                      // Row 1: Font Selector Pills (Inter, Helvetica, Poppins, Lato...)
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          scrollDirection: Axis.horizontal,
                          itemCount: _fonts.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final font = _fonts[index];
                            final isSelected = _selectedFont == font;
                            return GestureDetector(
                              onTap: () {
                                setState(() {
                                  _selectedFont = font;
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                                decoration: BoxDecoration(
                                  color: isSelected ? Colors.white : Colors.black.withOpacity(0.4),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: isSelected ? Colors.white : Colors.white38,
                                    width: 1,
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    font,
                                    style: TextStyle(
                                      color: isSelected ? Colors.black : Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),

                      const SizedBox(height: 12),

                      // Row 2: Typography Controls Bar [B] [I] [≡] [Aa (Font style)] [Aa (Text stroke/outline)] [🎨]
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            // 1. Bold Button [B]
                            _buildToolButton(
                              label: 'B',
                              isActive: _isBold,
                              activeColor: const Color(0xFFFFEB3B),
                              onTap: () => setState(() => _isBold = !_isBold),
                            ),

                            // 2. Italic Button [I]
                            _buildToolButton(
                              label: 'I',
                              isItalic: true,
                              isActive: _isItalic,
                              activeColor: const Color(0xFFFFEB3B),
                              onTap: () => setState(() => _isItalic = !_isItalic),
                            ),

                            // 3. Text Alignment [≡]
                            _buildToolButton(
                              icon: _textAlign == TextAlign.left
                                  ? Icons.format_align_left_rounded
                                  : _textAlign == TextAlign.right
                                      ? Icons.format_align_right_rounded
                                      : Icons.format_align_center_rounded,
                              isActive: true,
                              activeColor: Colors.white,
                              iconColor: Colors.black,
                              onTap: () {
                                setState(() {
                                  if (_textAlign == TextAlign.center) {
                                    _textAlign = TextAlign.left;
                                  } else if (_textAlign == TextAlign.left) {
                                    _textAlign = TextAlign.right;
                                  } else {
                                    _textAlign = TextAlign.center;
                                  }
                                });
                              },
                            ),

                            // 4. [Aa] Font style (Background & Highlight style)
                            _buildToolButton(
                              label: 'Aa',
                              isActive: _backgroundStyle > 0,
                              activeColor: const Color(0xFFFFEB3B),
                              iconColor: Colors.black,
                              onTap: () {
                                setState(() {
                                  _backgroundStyle = (_backgroundStyle + 1) % 4;
                                });
                              },
                            ),

                            // 5. [Aa] text stroke/outline
                            _buildStrokeToolButton(
                              isActive: _textOutlineStyle > 0,
                              onTap: () {
                                setState(() {
                                  _textOutlineStyle = (_textOutlineStyle + 1) % 3;
                                });
                              },
                            ),

                            // 6. Color Palette Toggle [🎨]
                            _buildToolButton(
                              icon: Icons.palette_outlined,
                              isActive: _showColorPicker,
                              activeColor: const Color(0xFFFFEB3B),
                              iconColor: Colors.black,
                              onTap: () => setState(() => _showColorPicker = !_showColorPicker),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 10),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolButton({
    String? label,
    IconData? icon,
    bool isItalic = false,
    required bool isActive,
    Color activeColor = const Color(0xFFFFEB3B),
    Color iconColor = Colors.black,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isActive ? activeColor : Colors.white.withOpacity(0.18),
          border: Border.all(
            color: isActive ? activeColor : Colors.white24,
            width: 1,
          ),
        ),
        child: Center(
          child: label != null
              ? Text(
                  label,
                  style: TextStyle(
                    color: isActive ? iconColor : Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
                  ),
                )
              : Icon(
                  icon,
                  color: isActive ? iconColor : Colors.white,
                  size: 20,
                ),
        ),
      ),
    );
  }

  Widget _buildStrokeToolButton({
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isActive ? const Color(0xFFFFEB3B) : Colors.white.withOpacity(0.18),
          border: Border.all(
            color: isActive ? const Color(0xFFFFEB3B) : Colors.white38,
            width: 1.5,
          ),
        ),
        child: Center(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                'Aa',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  foreground: Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = 2.5
                    ..color = isActive ? Colors.black : Colors.white,
                ),
              ),
              Text(
                'Aa',
                style: TextStyle(
                  color: isActive ? const Color(0xFFFFEB3B) : Colors.transparent,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
