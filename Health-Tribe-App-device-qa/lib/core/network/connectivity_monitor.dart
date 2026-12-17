import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Observes coarse OS network availability as a synchronization trigger.
///
/// Network availability is only a hint to attempt synchronization; actual API
/// reachability is always determined by authenticated requests to [ApiClient].
abstract interface class ConnectivityMonitor {
  Stream<bool> get onConnectivityChanged;
  Future<bool> hasConnection();
  void dispose();
}

class PlatformConnectivityMonitor implements ConnectivityMonitor {
  PlatformConnectivityMonitor({
    EventChannel? eventChannel,
    MethodChannel? methodChannel,
  }) : _eventChannel =
           eventChannel ?? const EventChannel('com.healthtribe.app/connectivity'),
       _methodChannel =
           methodChannel ??
           const MethodChannel('com.healthtribe.app/connectivity_check');

  final EventChannel _eventChannel;
  final MethodChannel _methodChannel;

  Stream<bool>? _broadcast;

  @override
  Stream<bool> get onConnectivityChanged {
    if (kIsWeb) return const Stream<bool>.empty();
    return _broadcast ??= _eventChannel
        .receiveBroadcastStream()
        .map((event) => event == true)
        .handleError((Object _) {}, test: (_) => true)
        .asBroadcastStream();
  }

  @override
  Future<bool> hasConnection() async {
    if (kIsWeb) return true;
    try {
      final result = await _methodChannel.invokeMethod<bool>('hasConnection');
      return result ?? true;
    } on MissingPluginException {
      // Headless unit tests and unsupported platforms have no native handler.
      return true;
    } on PlatformException {
      return true;
    }
  }

  @override
  void dispose() {}
}

final connectivityMonitorProvider = Provider<ConnectivityMonitor>((ref) {
  final monitor = PlatformConnectivityMonitor();
  ref.onDispose(monitor.dispose);
  return monitor;
});
