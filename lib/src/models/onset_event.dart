import 'package:flutter/foundation.dart';

/// A detected attack on the uncalibrated capture timeline.
@immutable
class DetectedOnset {
  const DetectedOnset({required this.timestampMs});

  final double timestampMs;
}

enum OnsetKind { attack, missed, extra }

@immutable
class OnsetEvent {
  const OnsetEvent({
    required this.timestampMs,
    required this.deltaMs,
    required this.isOnTime,
    this.kind = OnsetKind.attack,
    this.isMerged = false,
    this.combo = 0,
    double? rawTimestampMs,
    double? targetTimestampMs,
  }) : rawTimestampMs = rawTimestampMs ?? timestampMs,
       targetTimestampMs = targetTimestampMs ?? timestampMs - deltaMs;

  /// Capture time after subtracting the configured input latency.
  final double timestampMs;

  /// Original sample time, or the window close time for a missed attack.
  final double rawTimestampMs;

  final double targetTimestampMs;

  /// Negative means early and positive means late for a matched attack.
  final double deltaMs;
  final OnsetKind kind;
  final bool isOnTime;
  final bool isMerged;
  final int combo;
}
