import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import '../widgets/phase_timeline_widget.dart';
import '../widgets/pricing_section_widget.dart';
import '../widgets/faq_section_widget.dart';

// ─────────────────────────────────────────────
//  Design tokens
// ─────────────────────────────────────────────
class _T {
  // Palette — deep forest + warm gold
  static const bg = Color(0xFF0D1117);
  static const surface = Color(0xFF161B22);
  static const surfaceHigh = Color(0xFF1E2530);
  static const border = Color(0xFF2A3140);
  static const gold = Color(0xFFD4A853);
  static const goldLight = Color(0xFFF0C97A);
  static const goldDim = Color(0xFF4A3820);
  static const sage = Color(0xFF3E6B5A);
  static const sageMid = Color(0xFF5A9B7E);
  static const sageLight = Color(0xFF8EC9AB);
  static const textPrimary = Color(0xFFF0EDE8);
  static const textSec = Color(0xFF8B95A4);
  static const textMuted = Color(0xFF4A5568);
  static const coral = Color(0xFFE07B5A);
  static const cardTeal = Color(0xFF132A2A);
  static const cardAmber = Color(0xFF2A1E0A);
  static const cardSage = Color(0xFF122218);
  static const cardIndigo = Color(0xFF131A2E);

  // Gradients
  static LinearGradient get heroGrad => const LinearGradient(
        colors: [Color(0xFF0D2E1E), Color(0xFF1A1200)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
  static LinearGradient get goldGrad => const LinearGradient(
        colors: [Color(0xFFD4A853), Color(0xFFF0C97A)],
      );
  static LinearGradient get progressGrad => const LinearGradient(
        colors: [Color(0xFF3E6B5A), Color(0xFF8EC9AB)],
      );

  // Typography helpers
  static TextStyle display(double size) => TextStyle(
        fontFamily: 'Playfair Display',
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: textPrimary,
        height: 1.1,
      );
  static TextStyle label(double size, {Color? color}) => TextStyle(
        fontFamily: 'DM Sans',
        fontSize: size,
        fontWeight: FontWeight.w500,
        color: color ?? textSec,
        letterSpacing: 0.3,
      );
  static TextStyle mono(double size) => TextStyle(
        fontFamily: 'JetBrains Mono',
        fontSize: size,
        fontWeight: FontWeight.w500,
        color: gold,
        letterSpacing: 0.5,
      );
}

// ─────────────────────────────────────────────
//  Animated orb painter for hero background
// ─────────────────────────────────────────────
class _OrbPainter extends CustomPainter {
  final double t;
  _OrbPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..blendMode = BlendMode.screen;

    void orb(double cx, double cy, double r, Color c, double alpha) {
      paint.shader = RadialGradient(
        colors: [c.withOpacity(alpha), Colors.transparent],
        stops: const [0, 1],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r));
      canvas.drawCircle(Offset(cx, cy), r, paint);
    }

    final w = size.width;
    final h = size.height;
    orb(w * 0.15 + 20 * math.sin(t), h * 0.3 + 15 * math.cos(t), 180,
        const Color(0xFF3E6B5A), 0.35);
    orb(w * 0.85 + 15 * math.cos(t * 0.7), h * 0.55 + 20 * math.sin(t * 0.7),
        140, const Color(0xFFD4A853), 0.25);
    orb(w * 0.5 + 10 * math.sin(t * 1.3), h * 0.7, 120,
        const Color(0xFF1A3A5C), 0.3);
  }

  @override
  bool shouldRepaint(_OrbPainter old) => old.t != t;
}

class _AnimatedOrbs extends StatefulWidget {
  const _AnimatedOrbs();
  @override
  State<_AnimatedOrbs> createState() => _AnimatedOrbsState();
}

class _AnimatedOrbsState extends State<_AnimatedOrbs>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) => CustomPaint(
        painter: _OrbPainter(_ctrl.value * 2 * math.pi),
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Main screen
// ─────────────────────────────────────────────
class ProgramDetailScreen extends ConsumerStatefulWidget {
  final String programId;
  const ProgramDetailScreen({super.key, required this.programId});

  @override
  ConsumerState<ProgramDetailScreen> createState() =>
      _ProgramDetailScreenState();
}

class _ProgramDetailScreenState extends ConsumerState<ProgramDetailScreen>
    with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _program;
  Map<String, dynamic>? _enrollment;
  Map<String, dynamic>? _progress;
  bool _loading = true;
  late AnimationController _fadeCtrl;
  late Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _fadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);
    _load();
  }

  @override
  void dispose() {
    _fadeCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final auth = ref.read(authProvider);
    final futures = <Future<ApiResponse>>[
      ApiService.get('api/programs/detail/${widget.programId}'),
    ];
    if (auth.isLoggedIn) {
      futures.add(
          ApiService.authGet('api/programs/enrollment/${widget.programId}'));
      futures.add(ApiService.authGet(
          'api/programs/progress-summary/${widget.programId}'));
    }
    final results = await Future.wait(futures);
    setState(() {
      _program = results[0].data;
      if (results.length > 1) _enrollment = results[1].data;
      if (results.length > 2) _progress = results[2].data;
      _loading = false;
    });
    _fadeCtrl.forward();
  }

  bool get _isEnrolled =>
      _enrollment != null && _enrollment!['is_paid'] == true;

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (_loading) {
      content = _buildLoader();
    } else if (_program == null) {
      content = _buildEmpty();
    } else {
      final p = _program!;
      final phases = (p['phases'] as List?) ?? [];
      final milestones = (p['milestones'] as List?) ?? [];
      final pricing = (p['pricing'] as List?) ?? [];
      final painPoints = (p['pain_points'] as List?) ?? [];
      final whyItWorks = (p['why_it_works'] as List?) ?? [];
      final faqs = (p['faqs'] as List?) ?? [];
      final experts = (p['experts'] as List?) ?? [];

      content = Theme(
        data: ThemeData.dark(),
        child: Scaffold(
          backgroundColor: _T.bg,
          body: FadeTransition(
            opacity: _fadeAnim,
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                _buildHeroAppBar(p),
                if (_isEnrolled && _progress != null) _buildProgressCard(),
                _buildDivider('ABOUT THIS PROGRAM'),
                if (painPoints.isNotEmpty) _buildPainPoints(painPoints),
                if (whyItWorks.isNotEmpty) _buildWhyItWorks(whyItWorks),
                if (phases.isNotEmpty)
                  SliverToBoxAdapter(
                    child: PhaseTimelineWidget(
                      phases: phases,
                      milestones: milestones,
                      isEnrolled: _isEnrolled,
                    ),
                  ),
                if (experts.isNotEmpty) _buildExperts(experts),
                if (pricing.isNotEmpty && !_isEnrolled)
                  SliverToBoxAdapter(
                    child: PricingSectionWidget(
                      pricing: pricing,
                      program: p,
                      gstPercent:
                          (p['gst_percent'] as num?)?.toDouble() ?? 0,
                    ),
                  ),
                if (faqs.isNotEmpty)
                  SliverToBoxAdapter(child: FaqSectionWidget(faqs: faqs)),
                if (!_isEnrolled) _buildConsultationCTA(context),
                const SliverToBoxAdapter(child: SizedBox(height: 120)),
              ],
            ),
          ),
          bottomNavigationBar: !_isEnrolled ? _buildBottomBar(pricing) : null,
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: content,
    );
  }

  // ── Loader ──
  Widget _buildLoader() {
    return Scaffold(
      backgroundColor: _T.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 40,
              height: 40,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: _T.gold,
              ),
            ),
            const SizedBox(height: 16),
            Text('Loading program…', style: _T.label(13)),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return Scaffold(
      backgroundColor: _T.bg,
      body: Center(
        child: Text('Program not found',
            style: _T.label(16, color: _T.textMuted)),
      ),
    );
  }

  // ── Hero AppBar ──
  Widget _buildHeroAppBar(Map<String, dynamic> p) {
    return SliverAppBar(
      expandedHeight: 340,
      pinned: true,
      stretch: true,
      backgroundColor: _T.bg,
      elevation: 0,
      leading: Padding(
        padding: const EdgeInsets.all(8),
        child: GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.4),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _T.border),
            ),
            child: const Icon(Icons.arrow_back_ios_new_rounded,
                size: 16, color: Colors.white),
          ),
        ),
      ),
      flexibleSpace: FlexibleSpaceBar(
        stretchModes: const [StretchMode.zoomBackground],
        background: Stack(
          fit: StackFit.expand,
          children: [
            // Base gradient
            Container(decoration: BoxDecoration(gradient: _T.heroGrad)),

            // Animated orbs
            const _AnimatedOrbs(),

            // Program image (if any)
            if (p['image_url'] != null)
              Opacity(
                opacity: 0.35,
                child: _buildImage(p['image_url']),
              ),

            // Noise/grain overlay
            Opacity(
              opacity: 0.04,
              child: Image.asset('assets/images/noise.png',
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox()),
            ),

            // Bottom scrim
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.3, 1],
                  colors: [Colors.transparent, _T.bg],
                ),
              ),
            ),

            // Text content
            Positioned(
              bottom: 28,
              left: 24,
              right: 24,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Category pill
                  if (p['category'] != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 5),
                      decoration: BoxDecoration(
                        border: Border.all(color: _T.gold.withOpacity(0.6)),
                        borderRadius: BorderRadius.circular(30),
                        color: _T.gold.withOpacity(0.1),
                      ),
                      child: Text(
                        (p['category'] as String).toUpperCase(),
                        style: _T.mono(10),
                      ),
                    ),
                  Text(p['title'] ?? '', style: _T.display(30)),
                  if (p['subtitle'] != null) ...[
                    const SizedBox(height: 8),
                    Text(p['subtitle'],
                        style: _T.label(15, color: _T.textSec)),
                  ],
                  const SizedBox(height: 16),
                  // Stats row
                  Row(
                    children: [
                      _HeroStat(
                          icon: Icons.access_time_rounded,
                          value: p['duration'] ?? '—'),
                      const SizedBox(width: 20),
                      _HeroStat(
                          icon: Icons.people_outline_rounded,
                          value:
                              '${p['enrolled_count'] ?? '0'} enrolled'),
                      if (p['rating'] != null) ...[
                        const SizedBox(width: 20),
                        _HeroStat(
                          icon: Icons.star_rounded,
                          value: p['rating'].toString(),
                          iconColor: _T.gold,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Section divider ──
  Widget _buildDivider(String label) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        child: Row(
          children: [
            Text(label, style: _T.mono(10)),
            const SizedBox(width: 12),
            Expanded(
              child: Container(height: 1, color: _T.border),
            ),
          ],
        ),
      ),
    );
  }

  // ── Progress card ──
  Widget _buildProgressCard() {
    final pct = (_progress!['percentage'] as num? ?? 0).toDouble();
    final completed = _progress!['completed'] ?? 0;
    final total = _progress!['total'] ?? 0;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: _T.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _T.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Your Journey', style: _T.label(14, color: _T.textPrimary)),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      gradient: _T.goldGrad,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${pct.toInt()}%',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.black,
                        fontFamily: 'DM Sans',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: pct / 100,
                  minHeight: 6,
                  backgroundColor: _T.border,
                  valueColor:
                      AlwaysStoppedAnimation(_T.sageMid),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '$completed of $total sessions completed',
                style: _T.label(12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Pain Points ──
  Widget _buildPainPoints(List painPoints) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            RichText(
              text: TextSpan(children: [
                TextSpan(text: 'Sound ', style: _T.display(26)),
                TextSpan(
                  text: 'Familiar?',
                  style: _T.display(26).copyWith(
                    foreground: Paint()
                      ..shader = _T.goldGrad.createShader(
                          const Rect.fromLTWH(0, 0, 200, 40)),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 16),
            ...painPoints.asMap().entries.map(
              (e) => _PremiumPainCard(
                text: e.value.toString(),
                delay: e.key * 80,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Why It Works ──
  Widget _buildWhyItWorks(List whyItWorks) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RichText(
              text: TextSpan(children: [
                TextSpan(
                  text: 'Why This ',
                  style: _T.display(26),
                ),
                TextSpan(
                  text: 'Works',
                  style: _T.display(26).copyWith(
                    color: _T.sageLight,
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 16),
            ...whyItWorks.asMap().entries.map(
              (e) => _PremiumWhyCard(
                text: e.value.toString(),
                index: e.key,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Experts ──
  Widget _buildExperts(List experts) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your Expert Team', style: _T.display(22)),
            const SizedBox(height: 16),
            SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: experts.length,
                separatorBuilder: (_, __) => const SizedBox(width: 16),
                itemBuilder: (_, i) => _PremiumExpertChip(expert: experts[i]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Consultation CTA ──
  Widget _buildConsultationCTA(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: _T.cardSage,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
                color: _T.sageMid.withOpacity(0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _T.sage.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.calendar_month_outlined,
                        color: _T.sageLight, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Text('Free 1-on-1 Call',
                      style: _T.label(15, color: _T.textPrimary)),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Talk to a specialist. Understand how this program fits your specific health goals.',
                style: _T.label(14),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: _GoldButton(
                  label: 'Book Free Consultation',
                  onTap: () => _showConsultationSheet(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Bottom bar ──
  Widget _buildBottomBar(List pricing) {
    num? minPrice;
    if (pricing.isNotEmpty) {
      minPrice = pricing
          .map((t) => t['price'] as num)
          .reduce((a, b) => a < b ? a : b);
    }
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
        decoration: BoxDecoration(
          color: _T.surface,
          border: Border(top: BorderSide(color: _T.border)),
        ),
        child: Row(
          children: [
            if (minPrice != null)
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Starting from', style: _T.label(11)),
                  const SizedBox(height: 2),
                  RichText(
                    text: TextSpan(children: [
                      TextSpan(text: '₹', style: _T.label(14, color: _T.gold)),
                      TextSpan(
                        text: '$minPrice',
                        style: _T.display(22).copyWith(color: _T.gold),
                      ),
                    ]),
                  ),
                ],
              ),
            const Spacer(),
            _GoldButton(
              label: 'Get Started',
              onTap: () => _showConsultationSheet(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImage(String url) {
    if (url.toLowerCase().endsWith('.svg')) {
      return SvgPicture.network(
        url,
        fit: BoxFit.cover,
        placeholderBuilder: (_) =>
            const Center(child: CircularProgressIndicator()),
      );
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      errorWidget: (_, __, ___) => const SizedBox(),
    );
  }

  void _showConsultationSheet(BuildContext context) {
    final milestones = (_program?['milestones'] as List?) ?? const [];
    final firstMilestone = milestones
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .firstWhere(
          (item) => item['id']?.toString().isNotEmpty ?? false,
          orElse: () => const <String, dynamic>{},
        );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PremiumConsultationSheet(
        programId: widget.programId,
        milestoneId: firstMilestone['id']?.toString(),
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Hero stat pill
// ─────────────────────────────────────────────
class _HeroStat extends StatelessWidget {
  final IconData icon;
  final String value;
  final Color? iconColor;
  const _HeroStat({required this.icon, required this.value, this.iconColor});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: iconColor ?? _T.textSec),
        const SizedBox(width: 5),
        Text(value, style: _T.label(13)),
      ],
    );
  }
}

// ─────────────────────────────────────────────
//  Pain Point Card
// ─────────────────────────────────────────────
class _PremiumPainCard extends StatelessWidget {
  final String text;
  final int delay;
  const _PremiumPainCard({required this.text, required this.delay});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: _T.cardAmber,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _T.gold.withOpacity(0.12)),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: _T.gold.withOpacity(0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Center(
              child: Text('✦', style: TextStyle(fontSize: 14, color: _T.gold)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(text, style: _T.label(14, color: _T.textPrimary)),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Why It Works Card
// ─────────────────────────────────────────────
class _PremiumWhyCard extends StatelessWidget {
  final String text;
  final int index;
  const _PremiumWhyCard({required this.text, required this.index});

  static const _bgs = [
    _T.cardTeal,
    _T.cardIndigo,
    _T.cardSage,
    _T.cardAmber,
  ];
  static const _accents = [
    _T.sageLight,
    Color(0xFF7FA8D4),
    _T.goldLight,
    _T.coral,
  ];

  @override
  Widget build(BuildContext context) {
    final accent = _accents[index % _accents.length];
    final bg = _bgs[index % _bgs.length];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withOpacity(0.15)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Number badge
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              border: Border.all(color: accent.withOpacity(0.5)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Center(
              child: Text(
                '${index + 1}',
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(text, style: _T.label(14, color: _T.textPrimary)),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Expert Chip
// ─────────────────────────────────────────────
class _PremiumExpertChip extends StatelessWidget {
  final Map<String, dynamic> expert;
  const _PremiumExpertChip({required this.expert});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              colors: [_T.sage, _T.gold],
            ),
            boxShadow: [
              BoxShadow(
                color: _T.gold.withOpacity(0.2),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: CircleAvatar(
              backgroundImage: expert['avatar_url'] != null
                  ? CachedNetworkImageProvider(expert['avatar_url'])
                  : null,
              backgroundColor: _T.surfaceHigh,
              child: expert['avatar_url'] == null
                  ? Text(
                      (expert['full_name'] ?? 'E')[0].toUpperCase(),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: _T.textPrimary,
                        fontFamily: 'DM Sans',
                      ),
                    )
                  : null,
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: 80,
          child: Text(
            expert['full_name'] ?? 'Expert',
            textAlign: TextAlign.center,
            style: _T.label(11, color: _T.textSec),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────
//  Gold CTA Button
// ─────────────────────────────────────────────
class _GoldButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _GoldButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        decoration: BoxDecoration(
          gradient: _T.goldGrad,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: _T.gold.withOpacity(0.35),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontFamily: 'DM Sans',
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: Colors.black,
            letterSpacing: 0.3,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Premium Consultation Sheet
// ─────────────────────────────────────────────
class _PremiumConsultationSheet extends ConsumerStatefulWidget {
  final String programId;
  final String? milestoneId;

  const _PremiumConsultationSheet({
    required this.programId,
    this.milestoneId,
  });

  @override
  ConsumerState<_PremiumConsultationSheet> createState() =>
      _PremiumConsultationSheetState();
}

class _PremiumConsultationSheetState
    extends ConsumerState<_PremiumConsultationSheet> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _messageCtrl = TextEditingController();
  bool _sending = false;

  InputDecoration _fieldDeco(String label, IconData icon) => InputDecoration(
        labelText: label,
        labelStyle: _T.label(13),
        prefixIcon: Icon(icon, size: 18, color: _T.textMuted),
        filled: true,
        fillColor: _T.bg,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: _T.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: _T.gold, width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      decoration: BoxDecoration(
        color: _T.surface,
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(top: BorderSide(color: _T.border)),
      ),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: _T.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 24),
            RichText(
              text: TextSpan(children: [
                TextSpan(text: 'Book Free\n', style: _T.display(26)),
                TextSpan(
                  text: 'Consultation',
                  style: _T.display(26).copyWith(color: _T.gold),
                ),
              ]),
            ),
            const SizedBox(height: 6),
            Text('We\'ll reach out within 24 hours.',
                style: _T.label(13)),
            const SizedBox(height: 24),
            TextField(
              controller: _nameCtrl,
              style: _T.label(14, color: _T.textPrimary),
              decoration: _fieldDeco('Full Name *', Icons.person_outline),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _emailCtrl,
              style: _T.label(14, color: _T.textPrimary),
              keyboardType: TextInputType.emailAddress,
              decoration:
                  _fieldDeco('Email *', Icons.mail_outline_rounded),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phoneCtrl,
              style: _T.label(14, color: _T.textPrimary),
              keyboardType: TextInputType.phone,
              decoration:
                  _fieldDeco('Phone', Icons.phone_outlined),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _messageCtrl,
              style: _T.label(14, color: _T.textPrimary),
              maxLines: 3,
              decoration: _fieldDeco(
                  'Anything you\'d like us to know?',
                  Icons.chat_bubble_outline_rounded),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: GestureDetector(
                onTap: _sending ? null : _submit,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  decoration: BoxDecoration(
                    gradient: _sending ? null : _T.goldGrad,
                    color: _sending ? _T.border : null,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: _sending
                        ? null
                        : [
                            BoxShadow(
                              color: _T.gold.withOpacity(0.3),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            )
                          ],
                  ),
                  child: Center(
                    child: _sending
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Submit Request',
                            style: TextStyle(
                              fontFamily: 'DM Sans',
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.black,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_nameCtrl.text.isEmpty || _emailCtrl.text.isEmpty) return;
    setState(() => _sending = true);
    final auth = ref.read(authProvider);

    ApiResponse? res;
    if (auth.isLoggedIn &&
        widget.milestoneId != null &&
        widget.milestoneId!.isNotEmpty) {
      final expertRequestRes = await ApiService.authPost(
        'api/programs/request-expert',
        body: {
          'program_id': widget.programId,
          'milestone_id': widget.milestoneId,
        },
      );
      if (expertRequestRes.success) {
        res = expertRequestRes;
      }
    }

    res ??= await ApiService.post(
      'api/programs/consultation-request',
      body: {
        'full_name': _nameCtrl.text,
        'email': _emailCtrl.text,
        'phone': _phoneCtrl.text.isNotEmpty ? _phoneCtrl.text : null,
        'program_id': widget.programId,
        'message': _messageCtrl.text.isNotEmpty ? _messageCtrl.text : null,
      },
    );

    setState(() => _sending = false);
    if (res.success && mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: _T.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: _T.sage),
          ),
          content: Row(
            children: [
              Icon(Icons.check_circle_outline, color: _T.sageLight, size: 18),
              const SizedBox(width: 10),
              const Text(
                'We\'ll reach out soon!',
                style: TextStyle(
                  fontFamily: 'DM Sans',
                  color: _T.textPrimary,
                ),
              ),
            ],
          ),
        ),
      );
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(res.error ?? 'Unable to submit your request right now.'),
        ),
      );
    }
  }
}
