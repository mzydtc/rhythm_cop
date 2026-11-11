import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/rhythm_draft.dart';
import 'package:rhythm_cop/src/models/rhythm_note_edits.dart';
import 'package:rhythm_cop/src/models/rhythm_score.dart';
import 'package:rhythm_cop/src/services/musicxml_score_loader.dart';
import 'package:rhythm_cop/src/services/rhythm_draft_codec.dart';

const _note = RhythmDraftEvent(kind: RhythmEventKind.attack);
const _tied = RhythmDraftEvent(kind: RhythmEventKind.tie);
const _rest = RhythmDraftEvent(kind: RhythmEventKind.rest);
const _eighth = RhythmDraftEvent(
  kind: RhythmEventKind.attack,
  value: RhythmNoteValue.eighth,
);
const _eighthRest = RhythmDraftEvent(
  kind: RhythmEventKind.rest,
  value: RhythmNoteValue.eighth,
);

RhythmPosition _beat(int numerator, [int denominator = 1]) =>
    (numerator: numerator, denominator: denominator);

RhythmScore _compile(List<RhythmDraftEvent> events) {
  final draft = RhythmDraft(
    title: '图形节奏编辑',
    bars: [
      RhythmDraftBar(voices: [events]),
    ],
  );
  final musicXml = const RhythmDraftCodec().encode(draft);
  return const MusicXmlScoreCompiler().parse(musicXml).track(null).score;
}

void main() {
  test(
    'tying a selected range preserves times and removes the extra attacks',
    () {
      const fractional = RhythmDraftEvent(
        kind: RhythmEventKind.attack,
        customDuration: (numerator: 1, denominator: 3),
      );
      final initial = [_note, fractional, _eighth, _note];
      final tied = toggleRhythmTie(initial, 0, 2);
      expect(tied.map((event) => event.kind), [
        RhythmEventKind.attack,
        RhythmEventKind.tie,
        RhythmEventKind.tie,
        RhythmEventKind.attack,
      ]);
      expect(tied[1].customDuration, _beat(1, 3));
      expect(_compile(tied).attacks, [_beat(0), _beat(11, 6)]);

      final restored = toggleRhythmTie(tied, 0, 2);
      expect(_compile(restored).attacks, _compile(initial).attacks);
      expect(initial[1].kind, RhythmEventKind.attack);
    },
  );

  test('one selected note toggles only the tie to the next note', () {
    final initial = [_note, _tied, _note, _tied];
    final tied = toggleRhythmTie(initial, 1, 1);
    expect(tied.map((event) => event.kind), [
      RhythmEventKind.attack,
      RhythmEventKind.tie,
      RhythmEventKind.tie,
      RhythmEventKind.tie,
    ]);
    expect(_compile(tied).attacks, [_beat(0)]);
    expect(
      toggleRhythmTie(tied, 1, 1).map((event) => event.kind),
      initial.map((event) => event.kind),
    );
    expect(() => toggleRhythmTie([_note, _rest], 0, 0), throwsFormatException);
    expect(() => toggleRhythmTie(initial, 3, 3), throwsFormatException);
    expect(() => toggleRhythmTie(initial, -1, 2), throwsFormatException);
  });

  test(
    'applying a tuplet retains rests and compiles exact attack positions',
    () {
      final initial = [_eighth, _eighthRest, _eighth, _note];
      final group = applyRhythmTuplet(initial, 0, 2, actual: 3, normal: 2);
      expect(
        group.take(3).map((event) => event.duration),
        List.filled(3, _beat(1, 3)),
      );
      expect(_compile(group).attacks, [_beat(0), _beat(2, 3), _beat(1)]);
      expect(
        _compile(clearRhythmTuplet(group, 0, 2)).attacks,
        _compile(initial).attacks,
      );
    },
  );

  test('rejects a mismatched group or an explicit duration', () {
    const fractional = RhythmDraftEvent(
      kind: RhythmEventKind.attack,
      value: RhythmNoteValue.eighth,
      customDuration: (numerator: 5, denominator: 12),
    );
    expect(
      () => applyRhythmTuplet([_eighth, _eighth], 0, 1, actual: 3, normal: 2),
      throwsFormatException,
    );
    expect(
      () => applyRhythmTuplet([_eighth, _note], 0, 1, actual: 2, normal: 3),
      throwsFormatException,
    );
    expect(
      () =>
          applyRhythmTuplet([_eighth, fractional], 0, 1, actual: 2, normal: 3),
      throwsFormatException,
    );
    expect(clearRhythmTuplet([fractional], 0, 0).single.duration, _beat(5, 12));
  });
}
