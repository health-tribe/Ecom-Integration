import '../models/analysis_status.dart';

/// Privacy-safe operational telemetry event.
///
/// Contains ZERO raw customer text, ZERO full OCR output, ZERO raw image bytes,
/// and ZERO sensitive payment/bank/card/medical fields.
class CareTelemetryEvent {
  const CareTelemetryEvent({
    required this.operation,
    required this.status,
    required this.durationMs,
    required this.sessionEpoch,
    required this.fromCache,
    this.degradedCapabilities = const [],
    this.metadata = const {},
  });

  final String operation;
  final AnalysisStatus status;
  final int durationMs;
  final int sessionEpoch;
  final bool fromCache;
  final List<String> degradedCapabilities;
  final Map<String, Object?> metadata;

  Map<String, dynamic> toJson() => {
    'operation': operation,
    'status': status.wireValue,
    'duration_ms': durationMs,
    'session_epoch': sessionEpoch,
    'from_cache': fromCache,
    'degraded_capabilities': degradedCapabilities,
    'metadata': metadata,
  };
}

abstract class CareTelemetrySink {
  void record(CareTelemetryEvent event);
}

class NoOpTelemetrySink implements CareTelemetrySink {
  const NoOpTelemetrySink();

  @override
  void record(CareTelemetryEvent event) {}
}

class InMemoryTelemetrySink implements CareTelemetrySink {
  final List<CareTelemetryEvent> events = [];

  @override
  void record(CareTelemetryEvent event) {
    events.add(event);
  }

  void clear() => events.clear();
}
