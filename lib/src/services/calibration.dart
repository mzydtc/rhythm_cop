import 'dart:math' as math;

class CalibrationResult {
  const CalibrationResult({
    this.offsetMs,
    this.madMs = 0,
    this.valid = 0,
    this.rejected = 0,
    this.ambiguous = false,
    this.atBoundary = false,
  });
  final double? offsetMs;
  final double madMs;
  final int valid, rejected;
  final bool ambiguous, atBoundary;
  bool get stable =>
      offsetMs != null &&
      valid >= 24 &&
      madMs <= 15 &&
      !ambiguous &&
      !atBoundary;
}

/// Ordered, one-to-one beat matching. Search is explicitly limited to ±250 ms
/// (less than half the 600 ms beat), so offsets never silently wrap by a beat.
class Calibration {
  static const beatMs = 600.0, count = 32, searchMs = 250.0;
  static double median(List<double> values) {
    final sorted = [...values]..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[mid]
        : (sorted[mid - 1] + sorted[mid]) / 2;
  }

  static CalibrationResult estimate(
    List<double> rawMs, {
    double startMs = 2400,
  }) {
    final candidates =
        rawMs
            .where(
              (v) =>
                  v.isFinite &&
                  v >= startMs - searchMs &&
                  v <= startMs + (count - 1) * beatMs + searchMs,
            )
            .toList()
          ..sort();
    if (candidates.isEmpty) return const CalibrationResult();
    List<double> pair(double offset) {
      final result = <double>[];
      int cursor = 0;
      for (var beat = 0; beat < count; beat++) {
        final target = startMs + beat * beatMs;
        while (cursor < candidates.length &&
            candidates[cursor] < target + offset - 80) {
          cursor++;
        }
        int best = -1;
        double distance = 80;
        for (
          int i = cursor;
          i < candidates.length && candidates[i] <= target + offset + 80;
          i++
        ) {
          final d = (candidates[i] - target - offset).abs();
          if (d < distance) {
            best = i;
            distance = d;
          }
        }
        if (best >= 0) {
          result.add(candidates[best] - target);
          cursor = best + 1;
        }
      }
      return result;
    }

    final hypotheses = <({double offset, List<double> pairs, double mad})>[];
    for (double offset = -searchMs; offset <= searchMs; offset += 5) {
      final pairs = pair(offset);
      if (pairs.isEmpty) continue;
      final center = median(pairs);
      if (center.abs() > searchMs) continue;
      final mad = median(pairs.map((v) => (v - center).abs()).toList());
      hypotheses.add((offset: center, pairs: pairs, mad: mad));
    }
    if (hypotheses.isEmpty) {
      return CalibrationResult(rejected: candidates.length);
    }
    hypotheses.sort((a, b) {
      final n = b.pairs.length.compareTo(a.pairs.length);
      return n != 0 ? n : a.mad.compareTo(b.mad);
    });
    final best = hypotheses.first;
    final cutoff = math.max(20.0, best.mad * 3);
    final valid = best.pairs
        .where((v) => (v - best.offset).abs() <= cutoff)
        .toList();
    if (valid.isEmpty) return CalibrationResult(rejected: candidates.length);
    final center = median(valid);
    final firstCovered = candidates.any(
      (v) => (v - startMs - center).abs() <= 80,
    );
    final lastTarget = startMs + (count - 1) * beatMs;
    final lastCovered = candidates.any(
      (v) => (v - lastTarget - center).abs() <= 80,
    );
    final phaseAmbiguous =
        (!firstCovered && rawMs.any((v) => v > lastTarget + searchMs)) ||
        (!lastCovered && rawMs.any((v) => v < startMs - searchMs));
    return CalibrationResult(
      offsetMs: center,
      valid: valid.length,
      rejected: candidates.length - valid.length,
      madMs: median(valid.map((v) => (v - center).abs()).toList()),
      ambiguous:
          phaseAmbiguous ||
          hypotheses.any(
            (h) =>
                h.pairs.length >= best.pairs.length - 2 &&
                (h.offset - center).abs() > 80 &&
                h.mad <= best.mad + 10,
          ),
      atBoundary: center.abs() >= searchMs - 10,
    );
  }
}
