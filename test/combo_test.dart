import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/rhythm_analyzer.dart';

const settings = MetronomeSettings(
  bpm: 100,
  subdivision: Subdivision.quarter,
  toleranceMs: 20,
  calibrationMs: 0,
  beatsPerBar: 4,
  beatUnit: 4,
);
void main() {
  test(
    '32 hits, same-window merges, failure and rest retain the right combo',
    () {
      final a = RhythmAnalyzer(settings: settings);
      for (int i = 0; i < 32; i++) {
        expect(a.addOnset(i * 600.0).combo, i + 1);
        expect(a.addOnset(i * 600.0 + 10).isMerged, isTrue);
      }
      expect(a.statistics.total, 32);
      expect(a.bestCombo, 32);
      expect(a.statistics.lastCombo, 0);
      expect(a.addOnset(32 * 600.0 + 21).combo, 0);
      expect(a.statistics.late, 1);
      expect(a.statistics.lastCombo, 32);
      expect(a.addOnset(600000).combo, 1);
      expect(a.allOnsets.length, 66);
      expect(a.statistics.lastCombo, 32);
      a.addOnset(600621);
      a.addOnset(601221);
      expect(a.statistics.lastCombo, 1);
      expect(a.statistics.bestCombo, 32);

      a.updateSettings(settings.copyWith(toleranceMs: 25));
      expect(a.statistics.lastCombo, 0);
      expect(a.statistics.bestCombo, 36);
      a.reset();
      expect(a.statistics.bestCombo, 0);
    },
  );
  test(
    'compensation at practice start keeps a negative first-beat deviation',
    () {
      final a = RhythmAnalyzer(
        settings: settings.copyWith(calibrationMs: 20),
        practiceStartMs: 2400,
      );
      final first = a.addOnset(2400);
      expect(first.deltaMs, -20);
      expect(first.isOnTime, isTrue);
      expect(first.timestampMs, 2380);
      expect(first.targetTimestampMs, 2400);
    },
  );
  test('all markers remain available beyond the recent display cache', () {
    final a = RhythmAnalyzer(settings: settings);
    for (int i = 0; i < 1000; i++) {
      a.addOnset(i * 600.0);
    }
    expect(a.allOnsets.length, 1000);
    expect(a.recentOnsets.length, 200);
    expect(a.allOnsets.first.rawTimestampMs, 0);
    expect(a.combo, 1000);
  });
  test('a merged hit after a failure does not restore a consumed target', () {
    final a = RhythmAnalyzer(settings: settings);
    a.addOnset(600);
    a.addOnset(621);
    final merged = a.addOnset(615);
    expect(merged.isMerged, isTrue);
    expect(merged.combo, 0);
    expect(a.statistics.total, 2);
  });
}
