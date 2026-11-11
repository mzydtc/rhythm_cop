import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/rhythm_score.dart';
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

RhythmPosition beat(int numerator, [int denominator = 1]) =>
    (numerator: numerator, denominator: denominator);

void main() {
  test('positions use reduced exact fractions', () {
    expect(beat(3, 5) + beat(4, 7), beat(41, 35));
    expect(beat(3, 5) - beat(4, 7), beat(1, 35));
    expect(beat(1, 3).scale(3, 5), beat(1, 5));
    expect(beat(2, 6).compareTo(beat(1, 3)), 0);
    expect(() => beat(1, 0).scale(1), throwsArgumentError);
  });

  test(
    'score snapshots retain pickup, meter changes and fractional tempos',
    () {
      final score = RhythmScore(
        attacks: [beat(0), beat(5, 6)],
        duration: beat(3),
        measures: [
          RhythmMeasure(
            start: beat(0),
            duration: beat(1, 2),
            beats: 4,
            beatUnit: 4,
            number: '0',
          ),
          RhythmMeasure(
            start: beat(1, 2),
            duration: beat(5, 2),
            beats: 5,
            beatUnit: 8,
            number: '1',
            groups: [3, 2],
          ),
        ],
        tempos: [
          RhythmTempo(position: beat(0), bpm: 120),
          RhythmTempo(position: beat(5, 6), bpm: 144),
        ],
      );
      final snapshot = score.toJson();
      expect(snapshot['version'], 2);
      final restored = RhythmScore.fromJson(snapshot);
      expect(restored.toJson(), snapshot);
      expect(restored.measures.last.groups, [3, 2]);
      expect(restored.tempos.last.position, beat(5, 6));

      final legacy = RhythmScore.fromJson({
        'version': 1,
        'attacks': [
          [0, 1],
        ],
        'duration': [1, 1],
        'repeats': 1,
      });
      expect(legacy.measures, isEmpty);
      expect(legacy.tempos, isEmpty);
      expect(legacy.compile(settings, 0).targetsMs, [0]);
    },
  );

  test(
    'score tempo uses practice BPM, fractional changes and repeat resets',
    () {
      final score = RhythmScore(
        attacks: [beat(0), beat(1, 2), beat(3, 2), beat(2)],
        duration: beat(3),
        repeats: 2,
        tempos: [
          RhythmTempo(position: beat(0), bpm: 100),
          RhythmTempo(position: beat(3, 2), bpm: 50),
        ],
      );
      final changes = score.tempoChangesFor(settings, 1500);
      expect(changes.map((change) => change.beat), [4.5, 6, 7.5]);
      expect(changes.map((change) => change.timeMs), [2250, 3750, 4500]);
      expect(changes.map((change) => change.bpm), [60, 120, 60]);
      final timeline = score.compile(settings, 1500);
      expect(timeline.targetsMs, [
        1500,
        1750,
        2250,
        2750,
        3750,
        4000,
        4500,
        5000,
      ]);
      expect(timeline.endMs, 6000);

      final external = settings.copyWith(
        tempoChanges: const [TempoChange(2000, 4, 60)],
      );
      expect(
        score.tempoChangesFor(external, 1500),
        same(external.tempoChanges),
      );
      expect(score.compile(external, 1500).endMs, 7000);
    },
  );

  test('score JSON preserves fractions and full repeat duration', () {
    final score = RhythmScore(
      attacks: [beat(0), beat(1, 3)],
      duration: beat(1),
      repeats: 2,
    );
    final restored = RhythmScore.fromJson(score.toJson());
    final timeline = restored.compile(
      settings.copyWith(
        beatUnit: 8,
        tempoChanges: const [TempoChange(2000, 8, 60)],
      ),
      1500,
    );
    expect(restored.toJson(), score.toJson());
    expect(timeline.targetsMs, [
      1500,
      closeTo(1666.667, .001),
      2000,
      closeTo(2333.333, .001),
    ]);
    expect(timeline.endMs, 3000);
    expect(
      () => RhythmScore(attacks: [beat(1, 2), beat(2, 4)], duration: beat(1)),
      throwsArgumentError,
    );
  });

  test('only written attacks count and omissions do not shift later hits', () {
    final analyzer = RhythmAnalyzer(
      settings: settings,
      practiceStartMs: 2000,
      score: RhythmScore(
        attacks: [beat(0), beat(1, 3), beat(2, 3), beat(3, 2), beat(3)],
        duration: beat(4),
      ),
    );
    for (final raw in [
      1500.0,
      1994.0,
      2160.0,
      2500.0,
      2780.0,
      3501.0,
      4100.0,
    ]) {
      analyzer.processOnset(raw);
    }
    analyzer.finish(4200);

    final events = analyzer.allOnsets;
    expect(events.map((event) => event.kind), [
      OnsetKind.attack,
      OnsetKind.attack,
      OnsetKind.missed,
      OnsetKind.extra,
      OnsetKind.attack,
      OnsetKind.attack,
    ]);
    expect(events.map((event) => event.combo), [1, 2, 0, 0, 0, 1]);
    expect(events[2].targetTimestampMs, closeTo(2333.333, .001));
    expect(events[4].deltaMs, 30);
    expect(analyzer.statistics.total, 6);
    expect(analyzer.statistics.onTime, 3);
    expect(analyzer.statistics.missed, 1);
    expect(analyzer.statistics.extra, 1);
    expect(analyzer.statistics.late, 1);
    expect(analyzer.scoreCorrect, isFalse);
  });

  test('an early candidate cannot take a later on-time hit', () {
    final analyzer = RhythmAnalyzer(
      settings: settings,
      score: RhythmScore(attacks: [beat(1), beat(2)], duration: beat(3)),
    );
    analyzer.processOnset(470);
    analyzer.processOnset(500);
    analyzer.processOnset(970);
    analyzer.finish(1100);
    expect(analyzer.allOnsets.map((event) => event.kind), [
      OnsetKind.extra,
      OnsetKind.attack,
      OnsetKind.attack,
    ]);
    expect(analyzer.allOnsets.last.deltaMs, -30);
    expect(analyzer.statistics.early, 1);
    expect(analyzer.statistics.missed, 0);
  });

  test('overlapping on-time windows preserve the next target', () {
    final analyzer = RhythmAnalyzer(
      settings: settings.copyWith(toleranceMs: 20),
      score: RhythmScore(attacks: [beat(1, 5), beat(1, 4)], duration: beat(1)),
    );
    analyzer.processOnset(115);
    analyzer.processOnset(140);
    analyzer.finish(500);
    expect(analyzer.allOnsets.map((event) => event.targetTimestampMs), [
      100,
      125,
    ]);
    expect(analyzer.statistics.onTime, 2);
    expect(analyzer.combo, 2);
    expect(analyzer.scoreCorrect, isTrue);
  });

  test('two detected attacks cannot both belong to the same target', () {
    final analyzer = RhythmAnalyzer(
      settings: settings.copyWith(toleranceMs: 20),
      score: RhythmScore(attacks: [beat(1)], duration: beat(2)),
    );
    analyzer.processOnset(480);
    analyzer.processOnset(520);
    analyzer.finish(1000);
    expect(analyzer.statistics.onTime, 1);
    expect(analyzer.statistics.extra, 1);
    expect(analyzer.scoreCorrect, isFalse);
  });

  test('silence only passes a passage written entirely as rests', () {
    final rests = RhythmAnalyzer(
      settings: settings,
      score: RhythmScore(attacks: [], duration: beat(1)),
    );
    final notes = RhythmAnalyzer(
      settings: settings,
      score: RhythmScore(attacks: [beat(0), beat(1, 3)], duration: beat(1)),
    );
    rests.finish(500);
    notes.finish(500);
    expect(rests.scoreCorrect, isTrue);
    expect(notes.scoreCorrect, isFalse);
    expect(notes.statistics.missed, 2);
  });

  test('a complete take settles a final window extending past audio end', () {
    final analyzer = RhythmAnalyzer(
      settings: settings.copyWith(toleranceMs: 20),
      score: RhythmScore(attacks: [beat(49, 50)], duration: beat(1)),
    );
    analyzer.finish(500);
    expect(analyzer.statistics.missed, 1);
    expect(analyzer.allOnsets.single.rawTimestampMs, 500);
    expect(analyzer.scoreCorrect, isFalse);
  });

  test('live detector progress settles only closed score windows', () {
    final analyzer = RhythmAnalyzer(
      settings: settings.copyWith(calibrationMs: 12),
      practiceStartMs: 1000,
      score: RhythmScore(
        attacks: [beat(0), beat(1), beat(2), beat(3)],
        duration: beat(4),
      ),
    );
    expect(analyzer.advanceAnalysis(1052), isFalse);
    expect(analyzer.statistics.missed, 0);
    expect(analyzer.advanceAnalysis(1053), isTrue);
    expect(analyzer.allOnsets.single.targetTimestampMs, 1000);
    expect(analyzer.allOnsets.single.kind, OnsetKind.missed);

    analyzer.processOnset(1487);
    expect(analyzer.advanceAnalysis(1553), isTrue);
    expect(analyzer.allOnsets.last.kind, OnsetKind.attack);
    expect(analyzer.allOnsets.last.deltaMs, -25);

    expect(analyzer.advanceAnalysis(2053), isTrue);
    expect(analyzer.advanceAnalysis(2053), isFalse);
    analyzer.finish(2100);
    expect(analyzer.allOnsets.map((event) => event.targetTimestampMs), [
      1000,
      1500,
      2000,
    ]);
    expect(analyzer.statistics.missed, 2);
    expect(
      analyzer.rescored(settings.copyWith(calibrationMs: 12)).statistics.missed,
      2,
    );
  });

  test(
    'early stop only closes reached windows and rescore uses real input',
    () {
      final analyzer = RhythmAnalyzer(
        settings: settings,
        score: RhythmScore(
          attacks: [beat(0), beat(1), beat(2)],
          duration: beat(4),
        ),
      );
      analyzer.processOnset(15);
      analyzer.finish(550);
      analyzer.finish(550);
      expect(analyzer.statistics.missed, 1);
      expect(analyzer.statistics.late, 1);
      expect(analyzer.scoreCorrect, isNull);

      final rescored = analyzer.rescored(settings.copyWith(toleranceMs: 20));
      expect(rescored.statistics.onTime, 1);
      expect(rescored.statistics.missed, 1);
      expect(rescored.statistics.extra, 0);
      expect(rescored.allOnsets.last.rawTimestampMs, 550);
      expect(analyzer.statistics.onTime, 0);
    },
  );
}
