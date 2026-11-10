import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/services/calibration.dart';

void main() {
  test('fixed offset is not filtered by the practice tolerance', () {
    final r = Calibration.estimate(
      List.generate(32, (i) => 2400 + i * 600 + 180.0),
    );
    expect(r.offsetMs, 180);
    expect(r.valid, 32);
    expect(r.madMs, 0);
    expect(r.stable, isTrue);
  });
  test('missed beats and extra candidates preserve one-to-one matching', () {
    final values = [
      for (int i = 0; i < 32; i++)
        if (i % 8 != 0) 2400 + i * 600 + 18.0,
      2540.0,
      3180.0,
      14220.0,
    ];
    final r = Calibration.estimate(values);
    expect(r.offsetMs, closeTo(18, 1));
    expect(r.valid, greaterThanOrEqualTo(24));
    expect(r.rejected, greaterThan(0));
  });
  test(
    'no attacks has no invented estimate; low sample count can be applied',
    () {
      expect(Calibration.estimate([]).offsetMs, isNull);
      final r = Calibration.estimate([2420, 3020, 3620]);
      expect(r.offsetMs, 20);
      expect(r.stable, isFalse);
    },
  );
  test('boundary and competing offset modes are explicit warnings', () {
    expect(
      Calibration.estimate(
        List.generate(32, (i) => 2645 + i * 600.0),
      ).atBoundary,
      isTrue,
    );
    final r = Calibration.estimate([
      for (int i = 0; i < 32; i++) ...[2300 + i * 600.0, 2500 + i * 600.0],
    ]);
    expect(r.ambiguous, isTrue);
    expect(r.stable, isFalse);
  });
  test(
    'variable performance reports dispersion instead of false stability',
    () {
      final r = Calibration.estimate(
        List.generate(32, (i) => 2400 + i * 600.0 + (i % 2 == 0 ? -40 : 40)),
      );
      expect(r.stable, isFalse);
    },
  );
  test(
    'out-of-range offsets are not presented as a unique beat-wrapped result',
    () {
      for (final offset in [-400.0, 400.0]) {
        final r = Calibration.estimate(
          List.generate(32, (i) => 2400 + i * 600 + offset),
        );
        expect(r.ambiguous, isTrue);
        expect(r.stable, isFalse);
      }
    },
  );
}
