import 'package:flutter/foundation.dart';

@immutable
class OnsetEvent {
  const OnsetEvent({
    required this.timestampMs,
    required this.deltaMs,
    required this.isOnTime,
  });

  final double timestampMs;
  final double deltaMs;
  final bool isOnTime;
}
