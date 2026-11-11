import 'dart:math' as math;
import 'dart:ui';

import '../models/onset_event.dart';
import '../services/rhythm_analyzer.dart';
import 'rhythm_theme.dart';

Color timingMarkColor(OnsetEvent event, double toleranceMs) {
  if (event.isMerged) return RhythmColors.muted;
  if (event.kind == OnsetKind.missed) return const Color(0xFF761B32);
  if (event.kind == OnsetKind.extra) return RhythmColors.danger;
  final deviation = event.deltaMs.abs();
  if (event.isOnTime) {
    final depth = (deviation / math.max(1e-7, toleranceMs)).clamp(0.0, 1.0);
    return Color.lerp(RhythmColors.success, const Color(0xFF084730), depth)!;
  }
  final depth = ((deviation - toleranceMs) / RhythmAnalyzer.offTimeMarginMs)
      .clamp(0.0, 1.0);
  return Color.lerp(const Color(0xFFD56B73), RhythmColors.danger, depth)!;
}
