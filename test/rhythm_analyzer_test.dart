import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/rhythm_analyzer.dart';

const settings = MetronomeSettings(
  bpm: 120,
  subdivision: Subdivision.quarter,
  toleranceMs: 10,
  calibrationMs: 0,
  beatsPerBar: 4,
  beatUnit: 4,
);

void main() {
  test('silence creates no events, errors or denominator entries', () {
    final analyzer = RhythmAnalyzer(settings: settings);
    expect(analyzer.recentOnsets, isEmpty);
    expect(analyzer.statistics.total, 0);
    expect(analyzer.statistics.accuracyPercent, 0);
    analyzer.updateSettings(settings.copyWith(calibrationMs: 20));
    expect(analyzer.statistics.total, 0);
  });

  test('nearest grid classifies early, on time and late independently', () {
    final analyzer = RhythmAnalyzer(settings: settings);
    final early = analyzer.addOnset(475);
    final onTime = analyzer.addOnset(505);
    final late = analyzer.addOnset(525);
    expect(early.deltaMs, -25);
    expect(early.targetTimestampMs, 500);
    expect(early.isOnTime, isFalse);
    expect(onTime.isOnTime, isTrue);
    expect(late.deltaMs, 25);
    expect(late.isOnTime, isFalse);
    expect(analyzer.statistics.total, 3);
    expect(analyzer.statistics.onTime, 1);
    expect(analyzer.statistics.early, 1);
    expect(analyzer.statistics.late, 1);
    expect(analyzer.statistics.accuracyPercent, closeTo(100 / 3, 1e-8));
  });

  test(
    'tolerance includes both exact boundaries and rejects values beyond',
    () {
      final analyzer = RhythmAnalyzer(settings: settings);
      expect(analyzer.addOnset(490).isOnTime, isTrue);
      expect(analyzer.addOnset(510).isOnTime, isTrue);
      expect(analyzer.addOnset(489.999).isOnTime, isFalse);
      expect(analyzer.addOnset(510.001).isOnTime, isFalse);
    },
  );

  test('positive latency compensation subtracts from the original time', () {
    final analyzer = RhythmAnalyzer(
      settings: settings.copyWith(calibrationMs: 20),
    );
    final event = analyzer.addOnset(520);
    expect(event.rawTimestampMs, 520);
    expect(event.timestampMs, 500);
    expect(event.targetTimestampMs, 500);
    expect(event.deltaMs, 0);
    expect(event.isOnTime, isTrue);
  });

  test(
    'negative calibration shifts attacks later and never adds negative targets',
    () {
      final analyzer = RhythmAnalyzer(
        settings: settings.copyWith(calibrationMs: -20),
      );
      expect(analyzer.addOnset(480).deltaMs, 0);
      analyzer.updateSettings(settings.copyWith(calibrationMs: 20));
      final first = analyzer.addOnset(5);
      expect(first.timestampMs, -15);
      expect(first.targetTimestampMs, 0);
      expect(first.deltaMs, -15);
      expect(first.isOnTime, isFalse);
    },
  );

  test(
    'first sound and later sounds after a long rest preserve capture phase',
    () {
      final analyzer = RhythmAnalyzer(settings: settings);
      final first = analyzer.addOnset(140);
      expect(first.deltaMs, 140);
      expect(first.isOnTime, isFalse);
      final afterRest = analyzer.addOnset(100025);
      expect(afterRest.targetTimestampMs, 100000);
      expect(afterRest.deltaMs, 25);
      expect(analyzer.statistics.total, 2);
    },
  );

  test('BPM, beat unit and subdivision use the same interval as the grid', () {
    final analyzer = RhythmAnalyzer(
      settings: settings.copyWith(
        bpm: 100,
        beatUnit: 8,
        subdivision: Subdivision.eighth,
      ),
    );
    expect(settings.copyWith(bpm: 100, beatUnit: 8).beatDurationMs, 300);
    expect(analyzer.addOnset(450).targetTimestampMs, 450);
    expect(analyzer.addOnset(450).isOnTime, isTrue);
    analyzer.updateSettings(settings.copyWith(beatsPerBar: 3));
    expect(analyzer.addOnset(1500).deltaMs, 0);
  });

  test(
    'triplets and sextuplets divide a beat into three and six equal parts',
    () {
      for (final subdivision in [Subdivision.triplet, Subdivision.sextuplet]) {
        final configured = settings.copyWith(
          subdivision: subdivision,
          toleranceMs: 0,
        );
        final analyzer = RhythmAnalyzer(settings: configured);
        final count = subdivision == Subdivision.triplet ? 3 : 6;
        for (var i = 0; i <= count; i++) {
          expect(analyzer.addOnset(i * 500 / count).isOnTime, isTrue);
        }
        expect(configured.subdivisionDurationMs, closeTo(500 / count, 1e-8));
      }
    },
  );

  test(
    'setting changes re-score original times without accumulating compensation',
    () {
      final analyzer = RhythmAnalyzer(settings: settings);
      analyzer.addOnset(520);
      expect(analyzer.statistics.late, 1);
      analyzer.updateSettings(settings.copyWith(toleranceMs: 25));
      expect(analyzer.statistics.onTime, 1);
      analyzer.updateSettings(settings.copyWith(calibrationMs: 20));
      expect(analyzer.recentOnsets.single.timestampMs, 500);
      analyzer.updateSettings(settings.copyWith(calibrationMs: 20));
      expect(analyzer.recentOnsets.single.timestampMs, 500);
      expect(analyzer.recentOnsets.single.rawTimestampMs, 520);
      analyzer.updateSettings(settings.copyWith(bpm: 60));
      expect(analyzer.statistics.early, 1);
      expect(analyzer.recentOnsets.single.deltaMs, -480);
      expect(analyzer.statistics.total, 1);
    },
  );

  test(
    'session statistics include more than the two hundred displayed events',
    () {
      final analyzer = RhythmAnalyzer(settings: settings);
      for (var i = 0; i < 250; i++) {
        analyzer.addOnset(i * 500 + 20);
      }
      expect(analyzer.recentOnsets, hasLength(200));
      expect(analyzer.recentOnsets.first.rawTimestampMs, 25020);
      expect(analyzer.statistics.total, 250);
      expect(analyzer.statistics.late, 250);
      analyzer.updateSettings(settings.copyWith(calibrationMs: 20));
      expect(analyzer.statistics.total, 250);
      expect(analyzer.statistics.onTime, 250);
      expect(analyzer.statistics.accuracyPercent, 100);
      expect(analyzer.recentOnsets, hasLength(200));
    },
  );

  test(
    'reset clears the complete session and recent cache while retaining settings',
    () {
      final analyzer = RhythmAnalyzer(
        settings: settings.copyWith(calibrationMs: 20),
      );
      analyzer.addOnset(520);
      analyzer.reset();
      expect(analyzer.recentOnsets, isEmpty);
      expect(analyzer.statistics.total, 0);
      expect(analyzer.statistics.accuracyPercent, 0);
      expect(analyzer.addOnset(520).deltaMs, 0);
      expect(analyzer.statistics.total, 1);
    },
  );

  test(
    'legacy onset construction retains sensible raw and target defaults',
    () {
      const event = OnsetEvent(timestampMs: 520, deltaMs: 20, isOnTime: false);
      expect(event.rawTimestampMs, 520);
      expect(event.targetTimestampMs, 500);
    },
  );

  test(
    'invalid times and invalid settings are rejected without altering results',
    () {
      final analyzer = RhythmAnalyzer(settings: settings);
      expect(() => analyzer.addOnset(double.nan), throwsArgumentError);
      expect(() => analyzer.addOnset(-1), throwsArgumentError);
      expect(
        () => analyzer.updateSettings(settings.copyWith(bpm: 0)),
        throwsArgumentError,
      );
      expect(
        () => analyzer.updateSettings(settings.copyWith(toleranceMs: -1)),
        throwsArgumentError,
      );
      expect(analyzer.statistics.total, 0);
      expect(analyzer.addOnset(500).isOnTime, isTrue);
    },
  );
}
