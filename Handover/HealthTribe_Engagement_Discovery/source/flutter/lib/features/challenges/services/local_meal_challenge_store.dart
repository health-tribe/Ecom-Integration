import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LocalMealDay {
  const LocalMealDay({
    required this.date,
    required this.meal,
    required this.foodName,
    required this.itemCount,
    required this.calories,
    required this.mealPhoto,
    this.selfiePhoto,
    this.protein,
    this.carbs,
    this.fat,
    this.fiber,
  });

  final String date;
  final String meal;
  final String foodName;
  final int itemCount;
  final int calories;
  final String mealPhoto;
  final String? selfiePhoto;
  final int? protein;
  final int? carbs;
  final int? fat;
  final int? fiber;

  factory LocalMealDay.fromJson(Map<String, dynamic> json) => LocalMealDay(
    date: json['date'] as String,
    meal: json['meal'] as String,
    foodName: json['food_name'] as String,
    itemCount: json['item_count'] as int,
    calories: json['calories'] as int,
    mealPhoto: json['meal_photo'] as String,
    selfiePhoto: json['selfie_photo'] as String?,
    protein: (json['protein'] as num?)?.toInt(),
    carbs: (json['carbs'] as num?)?.toInt(),
    fat: (json['fat'] as num?)?.toInt(),
    fiber: (json['fiber'] as num?)?.toInt(),
  );

  Map<String, dynamic> toJson() => {
    'date': date,
    'meal': meal,
    'food_name': foodName,
    'item_count': itemCount,
    'calories': calories,
    'meal_photo': mealPhoto,
    'selfie_photo': selfiePhoto,
    if (protein != null) 'protein': protein,
    if (carbs != null) 'carbs': carbs,
    if (fat != null) 'fat': fat,
    if (fiber != null) 'fiber': fiber,
  };

  LocalMealDay withSelfie(String photo) => LocalMealDay(
    date: date,
    meal: meal,
    foodName: foodName,
    itemCount: itemCount,
    calories: calories,
    mealPhoto: mealPhoto,
    selfiePhoto: photo,
    protein: protein,
    carbs: carbs,
    fat: fat,
    fiber: fiber,
  );
}

class LocalMealChallengeProgress {
  const LocalMealChallengeProgress({this.joined = false, this.days = const []});

  static const duration = 30;
  static const mealCoins = 2;
  static const mealPoints = 50;
  static const selfieCoins = 3;
  static const selfieCashback = 50;
  static const completionCashback = 200;
  static const cashbackLimit = 500;

  final bool joined;
  final List<LocalMealDay> days;

  bool get complete => days.length >= duration;
  int get selfieCount => days.where((day) => day.selfiePhoto != null).length;
  int get goldCoins => days.length * mealCoins + selfieCount * selfieCoins;
  int get baseCashback => complete ? completionCashback : 0;
  int get earnedSelfieCashback => (selfieCount * selfieCashback)
      .clamp(0, cashbackLimit - completionCashback)
      .toInt();
  int get availableCashback =>
      complete ? baseCashback + earnedSelfieCashback : 0;

  int selfieCashbackForDay(int index) {
    if (days[index].selfiePhoto == null) return 0;
    final earlierSelfies = days
        .take(index)
        .where((day) => day.selfiePhoto != null)
        .length;
    final remaining =
        cashbackLimit - completionCashback - earlierSelfies * selfieCashback;
    return remaining.clamp(0, selfieCashback).toInt();
  }

  bool loggedOn(DateTime date) => days.any((day) => day.date == dateKey(date));

  static String dateKey(DateTime date) => DateTime(
    date.year,
    date.month,
    date.day,
  ).toIso8601String().split('T').first;

  factory LocalMealChallengeProgress.fromJson(Map<String, dynamic> json) =>
      LocalMealChallengeProgress(
        joined: json['joined'] == true,
        days: List.unmodifiable(
          (json['days'] as List).cast<Map<String, dynamic>>().map(
            LocalMealDay.fromJson,
          ),
        ),
      );

  Map<String, dynamic> toJson() => {
    'joined': joined,
    'days': days.map((day) => day.toJson()).toList(growable: false),
  };
}

/// Keeps the walkthrough separate from official enrollments and the wallet.
class LocalMealChallengeStore {
  LocalMealChallengeStore(
    String accountId, {
    Future<Directory> Function() supportDirectory =
        getApplicationSupportDirectory,
  }) : _key = 'local_meal_challenge_v1_${Uri.encodeComponent(accountId)}',
       _supportDirectory = supportDirectory;

  static final Map<String, Future<void>> _writes = {};
  final String _key;
  final Future<Directory> Function() _supportDirectory;

  Future<LocalMealChallengeProgress> load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key);
    if (saved == null) return const LocalMealChallengeProgress();
    try {
      final progress = LocalMealChallengeProgress.fromJson(
        jsonDecode(saved) as Map<String, dynamic>,
      );
      final dates = <String>{};
      if ((!progress.joined && progress.days.isNotEmpty) ||
          progress.days.length > LocalMealChallengeProgress.duration ||
          progress.days.any((day) {
            final date = DateTime.tryParse(day.date);
            return date == null ||
                LocalMealChallengeProgress.dateKey(date) != day.date ||
                !dates.add(day.date);
          })) {
        throw const FormatException('Invalid meal history');
      }
      return progress;
    } on TypeError {
      throw const FormatException('Invalid saved meal data');
    }
  }

  Future<LocalMealChallengeProgress> join() => _write((progress) async {
    if (progress.joined) return progress;
    return const LocalMealChallengeProgress(joined: true);
  });

  Future<LocalMealChallengeProgress> saveMeal({
    required File photo,
    required DateTime date,
    required String meal,
    required String foodName,
    required int itemCount,
    required int calories,
    int? protein,
    int? carbs,
    int? fat,
    int? fiber,
  }) => _write((progress) async {
    if (!progress.joined || progress.complete || progress.loggedOn(date)) {
      throw StateError(
        'Today’s meal has already been logged or is unavailable.',
      );
    }
    if (itemCount < 1 || meal.trim().isEmpty || foodName.trim().isEmpty ||
        [calories, protein, carbs, fat, fiber].any((n) => n != null && n < 0)) {
      throw ArgumentError('Invalid meal details');
    }
    final day = LocalMealDay(
      date: LocalMealChallengeProgress.dateKey(date),
      meal: meal,
      foodName: foodName,
      itemCount: itemCount,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      fiber: fiber,
      mealPhoto: await _copyPhoto(photo, 'meal_${progress.days.length + 1}'),
    );
    return LocalMealChallengeProgress(
      joined: true,
      days: List.unmodifiable([...progress.days, day]),
    );
  });

  Future<LocalMealChallengeProgress> saveSelfie(int dayIndex, File photo) =>
      _write((progress) async {
        if (!progress.joined || dayIndex < 0 || dayIndex >= progress.days.length) {
          throw StateError('The selected meal is unavailable.');
        }
        final days = [...progress.days];
        final day = days[dayIndex];
        if (day.selfiePhoto != null) return progress;
        days[dayIndex] = day.withSelfie(
          await _copyPhoto(photo, 'selfie_${dayIndex + 1}'),
        );
        return LocalMealChallengeProgress(
          joined: true,
          days: List.unmodifiable(days),
        );
      });

  Future<String> _copyPhoto(File photo, String name) async {
    final support = await _supportDirectory();
    final folder = await Directory(
      path.join(support.path, 'meal_challenges', _key),
    ).create(recursive: true);
    final copy = await photo.copy(path.join(folder.path, name));
    return copy.path;
  }

  Future<LocalMealChallengeProgress> _write(
    Future<LocalMealChallengeProgress> Function(LocalMealChallengeProgress)
    update,
  ) async {
    final prior = _writes[_key] ?? Future<void>.value();
    final done = Completer<void>();
    _writes[_key] = done.future;
    await prior;
    try {
      final updated = await update(await load());
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_key, jsonEncode(updated.toJson()))) {
        throw StateError('Could not save challenge progress.');
      }
      return updated;
    } finally {
      done.complete();
      if (identical(_writes[_key], done.future)) _writes.remove(_key);
    }
  }
}
