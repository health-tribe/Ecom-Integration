import 'dart:convert';
import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

class StepWidgetStore {
  static const provider = 'com.healthtribe.app.StepChallengeWidgetProvider';
  static const key = 'step_challenge_widget_v1';
  static String? account;
  static String? _last;
  static int _revision = 0;
  static Future<void> _pending = Future.value();
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void setAccount(String? next) {
    if (!supported) return;
    if (next != null && account == next) return;
    account = next;
    _last = null;
    _write({}, ++_revision);
  }

  static void publish(Map<String, dynamic> data) {
    if (!supported || account == null) return;
    final encoded = jsonEncode(data);
    if (encoded == _last) return;
    _last = encoded;
    final revision = ++_revision;
    _write(data, revision);
    unawaited(_loadArtwork(data, revision));
  }

  static Future<void> _loadArtwork(
    Map<String, dynamic> data,
    int revision,
  ) async {
    final updated = Map<String, dynamic>.of(data);
    for (final field in ['image', 'icon']) {
      final url = data[field];
      if (url is! String || Uri.tryParse(url)?.scheme != 'https') continue;
      try {
        final file = await CachedNetworkImageProvider.defaultCacheManager
            .getSingleFile(url);
        if (_revision != revision) return;
        updated['${field}Path'] = file.path;
      } catch (error) {
        debugPrint('Step widget artwork unavailable: $error');
      }
    }
    if (updated.length != data.length) _write(updated, revision);
  }

  static void _write(Map<String, dynamic> data, int revision) {
    _pending = _pending
        .then((_) async {
          if (revision != _revision) return;
          await HomeWidget.saveWidgetData<String>(key, jsonEncode(data));
          await HomeWidget.updateWidget(qualifiedAndroidName: provider);
        })
        .catchError((Object error) {
          if (revision == _revision) _last = null;
          debugPrint('Step widget update failed: $error');
        });
  }
}
