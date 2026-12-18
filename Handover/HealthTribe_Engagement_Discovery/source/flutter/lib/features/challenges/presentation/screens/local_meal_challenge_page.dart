import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_hold_to_join.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_offer_summary_card.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_shared_widgets.dart';
import 'package:health_tribe_app/features/challenges/services/local_meal_challenge_store.dart';

import '../../services/klik_meal_widget.dart';
import 'widget_setup_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/post_video_page.dart';

const localMealChallengeCard = DiscoverChallenge(
  localPromotion: LocalChallengePromotion.meal,
  id: 'local_klik_your_meal',
  title: 'KliK Your Meal',
  description: 'Log a meal each day for 30 days.',
  category: 'Nutrition',
  tags: ['Meal', 'KliK', 'Nutrition'],
  duration: '30 days',
  goalValue: '1',
  goalUnit: 'meal',
  goalSuffix: 'per day',
  participantCount: 0,
  assetPath: _mealArtwork,
  cardImageBgColor: '#FFFADF',
);

const _mealArtwork = 'assets/images/klik_challenge.png';
const _mint = Color(0xFFEFFCED);
const _cream = Color(0xFFFFFADF);
const _green = Color(0xFF10AD58);
const _ink = Color(0xFF172820);

class LocalMealChallengePage extends ConsumerStatefulWidget {
  const LocalMealChallengePage({super.key, required this.accountId});
  final String accountId;

  @override
  ConsumerState<LocalMealChallengePage> createState() =>
      _LocalMealChallengePageState();
}

class _LocalMealChallengePageState extends ConsumerState<LocalMealChallengePage>
    with WidgetsBindingObserver {
  late final _store = LocalMealChallengeStore(widget.accountId);
  LocalMealChallengeProgress? _progress;
  bool _loadFailed = false;
  bool _working = false;
  bool _expanded = false;

  bool get _active =>
      mounted && ref.read(walletAccountProvider) == widget.accountId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleMidnight();
    unawaited(_load());
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _active) {
      _scheduleMidnight();
      setState(() {});
      if (!_working && _progress != null) unawaited(_load(refresh: true));
    }
  }

  Timer? _midnight;
  int _loadVersion = 0;
  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = DateTime.now();
    _midnight = Timer(DateTime(now.year, now.month, now.day + 1).difference(now), () {
      if (!_active) return;
      _scheduleMidnight();
      setState(() {});
      if (!_working) unawaited(_load(refresh: true));
    });
  }

  Future<void> _load({bool refresh = false}) async {
    final version = ++_loadVersion;
    try {
      final value = await _store.load();
      if (!_active || version != _loadVersion) return;
      setState(() {
        _loadFailed = false;
        _progress = value;
      });
      if (refresh) {
        unawaited(KlikMealWidget.update(widget.accountId, value));
      } else if (value.days.isNotEmpty) {
        unawaited(_offerWidget(value));
      }
    } catch (_) {
      if (!_active || version != _loadVersion) return;
      if (_progress == null) {
        setState(() => _loadFailed = true);
      } else {
        _message('Could not refresh your meal history.');
      }
    }
  }

  Future<void> _offerWidget(LocalMealChallengeProgress progress) =>
      AddChallengeWidgetPopup.showAfterLocalJoin(
        context,
        accountId: widget.accountId,
        challenge: localMealChallengeCard,
        isActive: () => _active,
        currentValue: progress.days.length.toDouble(),
        currentDay: progress.days.length,
        promptId: 'klik_meal_android_widget_v1',
        statusText: progress.complete
            ? 'Challenge complete'
            : progress.loggedOn(DateTime.now())
            ? 'Today’s meal logged'
            : 'Log one meal today',
      );

  void _message(String text) {
    if (_active) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _join() async {
    if (_working || !_active) return;
    _loadVersion++;
    setState(() => _working = true);
    var joined = false;
    try {
      await showChallengeSealedFlow(
        context: context,
        onJoin: () async {
          try {
            final value = await _store.join();
            if (!_active) return false;
            setState(() => _progress = value);
            joined = true;
            return true;
          } catch (_) {
            _message('Could not start the challenge. Please try again.');
            return false;
          }
        },
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (!joined || !_active) return;
    final openCamera = await _sheet<bool>(context, [
      const _GreenCard('MEAL CHALLENGE', 'KliK Your Meal', 'Challenge joined'),
      const SizedBox(height: 20),
      _heading('Start your first meal'),
      const Text(
        'Take a meal photo and review the AI estimate. After saving, you can save a selfie for a demo bonus.',
      ),
      const SizedBox(height: 20),
      Builder(
        builder: (sheet) =>
            _button('Open KliK camera', () => Navigator.pop(sheet, true)),
      ),
      Builder(
        builder: (sheet) => TextButton(
          onPressed: () => Navigator.pop(sheet),
          child: const Text('Not now'),
        ),
      ),
    ]);
    if (_active && openCamera == true) await _openMeal();
  }

  Future<ChallengeMealReceipt> _saveMeal({
    required File photo,
    required NutritionMealType mealType,
    required String foodName,
    required int itemCount,
    required int calories,
    required int protein,
    required int carbs,
    required int fat,
    required int fiber,
  }) async {
    if (!_active) throw StateError('Your account has changed.');
    _loadVersion++;
    final value = await _store.saveMeal(
      photo: photo,
      date: DateTime.now(),
      meal: mealType.label,
      foodName: foodName,
      itemCount: itemCount,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      fiber: fiber,
    );
    if (!_active) throw StateError('Your account has changed.');
    setState(() => _progress = value);
    unawaited(KlikMealWidget.update(widget.accountId, value));
    return (
      day: value.days.length,
      goldCoins: LocalMealChallengeProgress.mealCoins,
      tribePoints: LocalMealChallengeProgress.mealPoints,
    );
  }

  Future<void> _openMeal() async {
    final progress = _progress!;
    if (_working ||
        !_active ||
        !progress.joined ||
        progress.complete ||
        progress.loggedOn(DateTime.now())) {
      return;
    }
    setState(() => _working = true);
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => FullCameraScreen(
            returnOnMealLogged: true,
            saveChallengeMeal: _saveMeal,
          ),
        ),
      );
      if (!_active || progress.days.length == _progress!.days.length) return;
      final index = _progress!.days.length - 1;
      final takeSelfie = await _sheet<bool>(context, [
        SvgPicture.asset('assets/images/coins_earned.svg', height: 140),
        const SizedBox(height: 16),
        _heading('Demo reward: 2 HT Gold Coins'),
        Text('Day ${index + 1} of 30 logged · +50 TP'),
        const SizedBox(height: 20),
        Builder(
          builder: (sheet) =>
              _button('Take a selfie', () => Navigator.pop(sheet, true)),
        ),
        Builder(
          builder: (sheet) => TextButton(
            onPressed: () => Navigator.pop(sheet),
            child: const Text('Skip selfie'),
          ),
        ),
      ]);
      if (!_active) return;
      if (takeSelfie == true) await _openSelfie(index);
      if (!_active) return;
      if (index == 0) await _offerWidget(_progress!);
      if (_active && _progress!.complete) await _openCompletion();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _openSelfie(int index) async {
    if (!_active || index < 0 || index >= _progress!.days.length ||
        _progress!.days[index].selfiePhoto != null) return;
    _loadVersion++;
    final before = _progress!.earnedSelfieCashback;
    final allowance =
        LocalMealChallengeProgress.cashbackLimit -
        LocalMealChallengeProgress.completionCashback -
        before;
    final bonus = allowance.clamp(0, LocalMealChallengeProgress.selfieCashback);
    final posted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _SelfiePage(
          day: _progress!.days[index],
          number: index + 1,
          bonus: bonus.toInt(),
          onPost: (photo) async {
            if (!_active) throw StateError('Your account has changed.');
            _loadVersion++;
            final value = await _store.saveSelfie(index, photo);
            if (_active) setState(() => _progress = value);
          },
        ),
      ),
    );
    if (posted == true && _active) {
      final earned = _progress!.earnedSelfieCashback - before;
      _message(
        'Selfie saved · +3 HT Gold Coins'
        '${earned > 0 ? ' · +₹$earned cashback' : ''}',
      );
    }
  }

  Future<void> _openDay(int index) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _MealDayPage(
        day: _progress!.days[index],
        number: index + 1,
        selfieCashback: _progress!.selfieCashbackForDay(index),
        origin: ModalRoute.of(context),
      ),
    ),
  );

  Future<void> _openCompletion() => Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => _RewardsPage(
      progress: _progress!,
      origin: ModalRoute.of(context)!,
    )),
  );

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(walletAccountProvider) == widget.accountId;
    final progress = _progress;
    if (!signedIn || progress == null) {
      return _page(
        'Challenge of you',
        headerColor: _cream,
        Center(
          child: !signedIn
              ? const Text('Sign in to view your challenge.')
              : _loadFailed
              ? TextButton(onPressed: _load, child: const Text('Try again'))
              : const CircularProgressIndicator(),
        ),
      );
    }

    final total = progress.days.length;
    final today = LocalMealChallengeProgress.dateKey(DateTime.now());
    final todayIndex = progress.days.indexWhere((day) => day.date == today);
    final nextDay = total + 1;
    final focusDay = todayIndex >= 0 ? todayIndex + 1 : nextDay.clamp(1, 30);
    final firstVisibleDay = 1 + ((focusDay - 1) ~/ 5) * 5;
    final shown = _expanded
        ? List.generate(30, (i) => i + 1)
        : List.generate(5, (i) => firstVisibleDay + i);

    return _page(
      'Challenge of you',
      headerColor: _cream,
      SafeArea(
        top: false,
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            const LocalChallengeHero(
              artworkPath: _mealArtwork,
              title: 'KliK Your Meal',
              description: 'Log a meal each day for 30 days.',
              duration: '30 days',
              goal: '1 meal per day',
              backgroundColor: _cream,
              badgeColor: _green,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 16),
                  ChallengeOfferSummaryCard(
                    toggleButtonKey: const ValueKey('meal_offer_toggle_button'),
                    expandedPanelKey: const ValueKey('meal_offer_expanded_panel'),
                    ctaButtonKey: const ValueKey('meal_offer_cta_button'),
                    data: ChallengeOfferSummaryData.klikMealDemo(
                      ctaLabel: progress.complete
                          ? 'Challenge complete'
                          : !progress.joined
                          ? 'Start challenge'
                          : progress.days.isEmpty
                          ? 'Log first meal'
                          : progress.loggedOn(DateTime.now())
                          ? 'Today’s meal logged'
                          : 'Log today’s meal',
                    ),
                    onCtaPressed: _working
                        ? null
                        : !progress.joined
                        ? _join
                        : (progress.complete ||
                              progress.loggedOn(DateTime.now()))
                        ? null
                        : _openMeal,
                  ),
                  const SizedBox(height: 22),
                  _heading('Your meal timeline'),
                  const SizedBox(height: 6),
                  Text(
                    total == 0
                        ? 'Your logged meals appear here.'
                        : 'Tap a meal photo to see that day’s details.',
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F8FA),
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: Column(
                      children: [
                        for (var start = 0; start < shown.length; start += 5)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final number in shown.skip(start).take(5))
                                Expanded(
                                  child: _DayCell(
                                    number: number,
                                    day: number <= total
                                        ? progress.days[number - 1]
                                        : null,
                                    current: number == nextDay,
                                    onLongPress: !_working && number == todayIndex + 1 &&
                                            progress.days[number - 1].selfiePhoto == null
                                        ? () => _openSelfie(number - 1)
                                        : null,
                                    onTap: number <= total
                                        ? () => _openDay(number - 1)
                                        : number == nextDay && !_working
                                        ? () {
                                            if (!progress.joined) {
                                              _message(
                                                'Hold the button below to join first.',
                                              );
                                            } else if (todayIndex < 0 &&
                                                !progress.complete) {
                                              _openMeal();
                                            }
                                          }
                                        : null,
                                  ),
                                ),
                            ],
                          ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: IconButton(
                            tooltip: _expanded
                                ? 'Collapse timeline'
                                : 'Expand timeline',
                            onPressed: () => setState(() => _expanded = !_expanded),
                            icon: Icon(
                              _expanded ? Icons.expand_less : Icons.expand_more,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (progress.joined) ...[
                    const SizedBox(height: 16),
                    _GreenCard(
                      'CHALLENGE STATUS',
                      '$total / 30 days',
                      '${progress.goldCoins} HT Gold Coins',
                    ),
                    if (!progress.complete && total > 0) ...[
                      const SizedBox(height: 12),
                      _panel(
                        Text(
                          todayIndex >= 0
                              ? 'Today’s meal is logged. Come back tomorrow for Day $nextDay.'
                              : 'Ready for Day $nextDay? Log a meal to continue.',
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      bottom: !progress.joined
          ? ChallengeHoldToJoinButton(
              buttonKey: const ValueKey('local_meal_hold'),
              onHoldComplete: _working ? null : _join,
              label: 'Hold to start challenge',
            )
          : todayIndex >= 0 && !progress.complete
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
              child: _button(
                progress.complete
                    ? 'View challenge results'
                    : total == 0
                    ? 'Log First Meal'
                    : 'Log Next Meal',
                _working
                    ? null
                    : progress.complete
                    ? _openCompletion
                    : _openMeal,
              ),
            ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.number,
    this.day,
    required this.current,
    this.onTap,
    this.onLongPress,
  });

  final int number;
  final LocalMealDay? day;
  final bool current;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final logged = day;
    return InkWell(
      key: ValueKey('local_meal_day_$number'),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          children: [
            SizedBox(
              width: 44,
              height: 65,
              child: logged == null
                  ? SvgPicture.asset(
                      current
                          ? 'assets/images/currentDay_challenge_icon.svg'
                          : 'assets/images/challenge_missed.svg',
                    )
                  : Stack(
                      alignment: Alignment.topCenter,
                      children: [
                        Positioned(
                          bottom: 2,
                          child: _photo(
                            logged.mealPhoto,
                            width: 32,
                            height: 28,
                            radius: 4,
                          ),
                        ),
                        IgnorePointer(
                          child: SvgPicture.string(
                            kChallengeCompletedCharacterSvg,
                            width: 32,
                            height: 63,
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 5),
            Text(
              'Day $number',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelfiePage extends StatefulWidget {
  const _SelfiePage({
    required this.day,
    required this.number,
    required this.bonus,
    required this.onPost,
  });
  final LocalMealDay day;
  final int number;
  final int bonus;
  final Future<void> Function(File) onPost;

  @override
  State<_SelfiePage> createState() => _SelfiePageState();
}

class _SelfiePageState extends State<_SelfiePage> {
  final _picker = ImagePicker();
  File? _image;
  bool _working = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_capture());
    });
  }

  Future<void> _capture() async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      if (!await AppPermissionService.requestCamera()) {
        if (mounted) setState(() => _error = 'Allow camera access in Settings and try again.');
        return;
      }
      if (!mounted) return;
      final image = await _picker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        imageQuality: 85,
      );
      if (mounted && image != null) setState(() => _image = File(image.path));
    } catch (_) {
      if (mounted)
        setState(
          () =>
              _error = 'Camera could not open. Check permission and try again.',
        );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _post(File photo) async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await widget.onPost(photo);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'Could not save your selfie. Please try again.',
        );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = _image;
    final day = widget.day;
    return _page(
      photo == null ? 'KLiK selfie' : 'Review your selfie',
      ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (photo == null) ...[
            _heading('Take a selfie'),
            const Text('Keep your face and meal in frame.'),
            const SizedBox(height: 16),
            _button('Open front camera', _working ? null : _capture),
            TextButton(
              onPressed: _working ? null : () => Navigator.pop(context),
              child: const Text('Skip selfie'),
            ),
          ] else ...[
            Text('DAY ${widget.number} COMPLETE · KLIK YOUR MEAL'),
            const SizedBox(height: 12),
            _photo(photo.path, height: 310),
            const SizedBox(height: 14),
            _panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _heading('Meal summary'),
                  Text(
                    '${day.meal} · ${day.itemCount} items · ${day.calories} kcal',
                  ),
                  const Text('Demo meal reward: 2 HT GC'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _panel(
              Text(
                'Demo rewards for saving your selfie\n'
                '${widget.bonus > 0 ? '+₹${widget.bonus} cashback · ' : ''}+3 HT GC',
              ),
            ),
            const SizedBox(height: 14),
            _button('Save Selfie', _working ? null : () => _post(photo)),
            const SizedBox(height: 8),
            _button('Retake selfie', _working ? null : _capture, outline: true),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(error, style: const TextStyle(color: Colors.redAccent)),
          ],
        ],
      ),
    );
  }
}

class _MealDayPage extends StatelessWidget {
  const _MealDayPage({
    required this.day,
    required this.number,
    required this.selfieCashback,
    this.origin,
  });
  final LocalMealDay day;
  final int number;
  final int selfieCashback;
  final Route<dynamic>? origin;

  @override
  Widget build(BuildContext context) => _page(
    'Previous meals',
    ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('KLIK YOUR MEAL · YOUR PHOTO COLLAGE'),
        const SizedBox(height: 14),
        _panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _heading('Day $number · ${day.meal}'),
              const SizedBox(height: 6),
              Text(
                day.foodName.trim(),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              Text('${day.itemCount} ${day.itemCount == 1 ? 'item' : 'items'}'
                  ' · ${day.calories} kcal estimated'),
              const SizedBox(height: 10),
              if (day.selfiePhoto case final selfie?) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _collagePhoto(
                        context, day.mealPhoto, 'Meal photo', meal: day,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _collagePhoto(context, selfie, 'Meal selfie'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _button('Post', () => _openStoryPost(context, selfie)),
              ] else ...[
                _historyPhoto(context, day.mealPhoto, 'Meal photo', meal: day),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _heading('Demo rewards'),
              const _Amount('Meal tracked', '+2 HT GC · +50 TP'),
              if (day.selfiePhoto != null)
                _Amount(
                  'Selfie saved',
                  '+3 HT GC${selfieCashback > 0 ? ' · +₹$selfieCashback cashback' : ''}',
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _button(
          'Back to challenge',
          () => Navigator.pop(context),
          outline: true,
        ),
      ],
    ),
  );

  Widget _collagePhoto(
    BuildContext context,
    String path,
    String label, {
    LocalMealDay? meal,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label),
      const SizedBox(height: 6),
      _historyPhoto(context, path, label, meal: meal, height: 145),
    ],
  );

  Future<void> _openStoryPost(BuildContext context, String selfie) async {
    try {
      final mealFile = File(day.mealPhoto);
      final selfieFile = File(selfie);
      if (!await mealFile.exists() || !await selfieFile.exists()) {
        throw StateError('A photo is unavailable.');
      }
      if (!context.mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => PostVideoPage(
            mediaFiles: [mealFile, selfieFile],
            isCarousel: true,
            initialCaption: 'Logged ${day.foodName.trim()}! #KliKYourMeal',
            returnToRoute: origin,
          ),
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the Stories post with both photos.')),
      );
    }
  }
}

class _RewardsPage extends StatelessWidget {
  const _RewardsPage({required this.progress, required this.origin, this.cashback = false});
  final Route<dynamic> origin;
  final LocalMealChallengeProgress progress;
  final bool cashback;

  @override
  Widget build(BuildContext context) => _page(
    cashback ? 'Challenge cashback' : 'Challenge complete',
    ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (cashback) ...[
          _heading('₹${progress.availableCashback} brand cashback'),
          const SizedBox(height: 6),
          const Text('Demo cashback cannot be redeemed.'),
        ] else
          const _GreenCard(
            'CHALLENGE COMPLETE',
            '30 / 30 days',
            'All 30 days logged.',
          ),
        const SizedBox(height: 16),
        _panel(
          Column(
            children: [
              _Amount('Challenge completion', '₹${progress.baseCashback}'),
              _Amount('Selfie bonus', '₹${progress.earnedSelfieCashback}'),
              if (cashback)
                _Amount('Available cashback', '₹${progress.availableCashback}')
              else
                _Amount('HT Gold Coins', '${progress.goldCoins} HT GC'),
            ],
          ),
        ),
        if (cashback) ...[
          const SizedBox(height: 14),
          _panel(
            const Text('No redeemable offers in this demo.'),
          ),
        ],
      ],
    ),
    bottom: Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cashback) ...[
            _button(
              'Browse eligible offers',
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => _page(
                    'Eligible offers',
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'No redeemable offers in this demo.',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ] else ...[
            _button(
              'View cashback offer',
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      _RewardsPage(progress: progress, origin: origin, cashback: true),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          _button(cashback ? 'Back to challenge' : 'View meal timeline', () {
            if (cashback) {
              Navigator.of(context).popUntil(
                (route) =>
                    identical(route, origin) ||
                    route.isFirst,
              );
            } else {
              Navigator.pop(context);
            }
          }, outline: true),
        ],
      ),
    ),
  );
}

Widget _page(
  String title,
  Widget content, {
  Widget? bottom,
  Color headerColor = _mint,
}) => Scaffold(
  backgroundColor: _mint,
  appBar: AppBar(
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
    foregroundColor: _ink,
    backgroundColor: headerColor,
    systemOverlayStyle: headerColor == _cream
        ? SystemUiOverlayStyle.dark
        : null,
    scrolledUnderElevation: 0,
  ),
  body: DefaultTextStyle.merge(
    style: const TextStyle(color: _ink),
    child: content,
  ),
  bottomNavigationBar: bottom == null
      ? null
      : SafeArea(top: false, child: bottom),
);

Future<T?> _sheet<T>(BuildContext context, List<Widget> children) =>
    showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (_) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: _ink),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    );

Widget _heading(String text) => Text(
  text,
  style: const TextStyle(
    color: _ink,
    fontSize: 22,
    fontWeight: FontWeight.w800,
  ),
);

Widget _button(String label, VoidCallback? onPressed, {bool outline = false}) =>
    SizedBox(
      width: double.infinity,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: outline ? Colors.white : _green,
          foregroundColor: outline ? _ink : Colors.white,
          minimumSize: const Size(0, 50),
          side: outline ? const BorderSide(color: Color(0xFFD2E3D6)) : null,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
        onPressed: onPressed,
        child: Text(label, textAlign: TextAlign.center),
      ),
    );

Widget _panel(Widget child) => Container(
  padding: const EdgeInsets.all(16),
  decoration: BoxDecoration(
    color: Colors.white,
    border: Border.all(color: const Color(0xFFD2E3D6)),
    borderRadius: BorderRadius.circular(15),
  ),
  child: child,
);

class _MealHistoryMacros extends StatelessWidget {
  const _MealHistoryMacros({required this.day, this.compact = false});

  final LocalMealDay day;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final macros = {
      'Protein': day.protein,
      'Carbs': day.carbs,
      'Fat': day.fat,
      'Fiber': day.fiber,
    };
    if (macros.values.every((value) => value == null)) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Text(
            compact ? 'Macros unavailable' : 'Macros unavailable for this meal',
            style: const TextStyle(color: Colors.white, fontSize: 11),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final labels = ['PRO', 'CARB', 'FAT', 'FIBR'];
    final colors = [
      const Color(0xFFB45400),
      const Color(0xFF08734D),
      const Color(0xFF7939BF),
      const Color(0xFF075CC9),
    ];
    final entries = macros.entries.toList();
    Widget card(int index) {
      final entry = entries[index];
      return Container(
        margin: const EdgeInsets.all(2),
        padding: EdgeInsets.all(compact ? 4 : 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .90),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                compact ? labels[index] : entry.key,
                style: TextStyle(
                  color: colors[index],
                  fontSize: compact ? 9 : 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                entry.value == null ? '—' : '${entry.value} g',
                style: TextStyle(
                  color: _ink,
                  fontSize: compact ? 11 : 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var start = 0; start < 4; start += compact ? 2 : 4)
          Row(
            children: [
              for (var i = start; i < start + (compact ? 2 : 4); i++)
                Expanded(child: card(i)),
            ],
          ),
      ],
    );
  }
}

Widget _historyPhoto(
  BuildContext context,
  String path,
  String label, {
  LocalMealDay? meal,
  double height = 210,
}) {
  final borderRadius = BorderRadius.circular(12);
  return Material(
    borderRadius: borderRadius,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              title: Text(label),
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
            ),
            body: SafeArea(
              child: InteractiveViewer(
                maxScale: 4,
                child: Center(
                  child: _photoWithMacros(
                    Image.file(
                      File(path),
                      fit: BoxFit.contain,
                      semanticLabel: label,
                      errorBuilder: (_, __, ___) => const Text(
                        'Photo unavailable',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                    meal,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      child: Semantics(
        label: 'View $label',
        child: _photoWithMacros(
          _photo(path, height: height),
          meal,
          compact: height < 180,
        ),
      ),
    ),
  );
}

Widget _photoWithMacros(
  Widget photo,
  LocalMealDay? meal, {
  bool compact = false,
}) => Stack(
  alignment: Alignment.bottomCenter,
  children: [
    photo,
    if (meal != null)
      Positioned(
        left: 4,
        right: 4,
        bottom: 6,
        child: _MealHistoryMacros(day: meal, compact: compact),
      ),
  ],
);

Widget _photo(
  String path, {
  double width = double.infinity,
  required double height,
  double radius = 12,
}) => ClipRRect(
  borderRadius: BorderRadius.circular(radius),
  child: Image.file(
    File(path),
    width: width,
    height: height,
    fit: BoxFit.cover,
    errorBuilder: (_, __, ___) => Container(
      color: const Color(0xFFD2E3D6),
      width: width,
      height: height,
      alignment: Alignment.center,
      child: const Icon(Icons.image_outlined),
    ),
  ),
);

class _GreenCard extends StatelessWidget {
  const _GreenCard(this.label, this.title, this.subtitle) : action = null;
  final String label;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _green,
      borderRadius: BorderRadius.circular(16),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: Colors.white),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Text(
            title,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 3),
          Text(subtitle),
          if (action != null) ...[const SizedBox(height: 7), action!],
        ],
      ),
    ),
  );
}

class _Amount extends StatelessWidget {
  const _Amount(this.label, this.amount);
  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: _ink)),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            amount,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: Color(0xFF07512D),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}
