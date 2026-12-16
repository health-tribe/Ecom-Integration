import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _ch = MethodChannel('app.healthtribe/privacy');

/// Emits every time the user screenshots a screen. Log it for audit on
/// screens that show other members' data.
final screenshotEventProvider = StreamProvider<void>((ref) {
  final controller = StreamController<void>();
  _ch.setMethodCallHandler((call) async {
    if (call.method == 'screenshotTaken') {
      controller.add(null);
    }
  });
  ref.onDispose(() {
    controller.close();
  });
  return controller.stream;
});
