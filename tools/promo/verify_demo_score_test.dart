import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/rhythm_score.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/musicxml_score_loader.dart';
import 'package:rhythm_cop/src/services/rhythm_analyzer.dart';
import 'package:rhythm_cop/src/services/score_loader.dart';

void main() {
  test('demo score loads as four bars and eighteen intended attacks', () async {
    final loader = RhythmScoreLoaders(const [
      MusicXmlScoreLoader(),
    ], compile: const MusicXmlScoreCompiler().parse);
    final document = await loader.load(
      File('docs/promo/assets/scores/punctual_patrol.musicxml'),
    );
    expect(document.title, '准点巡逻 · 四小节节奏练习');
    expect(document.tracks, hasLength(1));
    final score = document.track('P1').score;
    expect(score.measures, hasLength(4));
    expect(
      score.measures.every((bar) => bar.beats == 4 && bar.beatUnit == 4),
      isTrue,
    );
    expect(score.measures.map((bar) => bar.start.asDouble), [0, 4, 8, 12]);
    expect(score.measures.map((bar) => bar.duration.asDouble), [4, 4, 4, 4]);
    expect(score.tempos.single.bpm, 100);
    expect(score.attacks, hasLength(18));
    expect(score.attacks.map((attack) => attack.asDouble), [
      0,
      1,
      2,
      3,
      4,
      4.5,
      5,
      5.5,
      6,
      7,
      8,
      10,
      10.5,
      11,
      12,
      12.5,
      13,
      15,
    ]);
    const settings = MetronomeSettings(
      bpm: 100,
      subdivision: Subdivision.eighth,
      toleranceMs: 20,
      calibrationMs: 0,
      beatsPerBar: 4,
      beatUnit: 4,
    );
    final imported = score.compile(settings, 0);
    expect(imported.endMs, 9600);
    expect(imported.targetsMs, [
      0,
      600,
      1200,
      1800,
      2400,
      2700,
      3000,
      3300,
      3600,
      4200,
      4800,
      6000,
      6300,
      6600,
      7200,
      7500,
      7800,
      9000,
    ]);
    const countInMs = 2400.0;
    final live = score.compile(settings, countInMs);
    expect(live.targetsMs, imported.targetsMs.map((time) => time + countInMs));
    expect(live.endMs, 12000);
    final analyzer = RhythmAnalyzer(
      settings: settings,
      score: score,
      practiceStartMs: countInMs,
    );
    for (final time in live.targetsMs) {
      analyzer.processOnset(time);
    }
    analyzer.finish(live.endMs);
    expect(analyzer.statistics.total, 18);
    expect(analyzer.statistics.onTime, 18);
    expect(analyzer.statistics.missed, 0);
    expect(analyzer.statistics.extra, 0);
    expect(analyzer.scoreCorrect, isTrue);
  });
}
