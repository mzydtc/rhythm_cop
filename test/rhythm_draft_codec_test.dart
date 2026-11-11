import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/rhythm_draft.dart';
import 'package:rhythm_cop/src/models/rhythm_score.dart';
import 'package:rhythm_cop/src/services/musicxml_score_loader.dart';
import 'package:rhythm_cop/src/services/rhythm_draft_codec.dart';

const _codec = RhythmDraftCodec();
const _compiler = MusicXmlScoreCompiler();

RhythmPosition _beat(int numerator, [int denominator = 1]) =>
    (numerator: numerator, denominator: denominator);

void main() {
  test('round-trips exact, mixed-meter and multivoice rhythmic material', () {
    final draft = RhythmDraft(
      title: '五 & 七 <混合节奏>',
      bars: [
        RhythmDraftBar(
          groups: [3],
          length: _beat(1),
          bpm: 100,
          voices: [
            [const RhythmDraftEvent(kind: RhythmEventKind.attack)],
            [],
          ],
        ),
        RhythmDraftBar(
          groups: [3, 2, 2],
          beatUnit: 8,
          bpm: 150,
          voices: [
            [
              const RhythmDraftEvent(
                kind: RhythmEventKind.tie,
                value: RhythmNoteValue.eighth,
              ),
              for (var index = 0; index < 7; index++)
                RhythmDraftEvent(
                  kind: index == 1
                      ? RhythmEventKind.rest
                      : RhythmEventKind.attack,
                  value: RhythmNoteValue.eighth,
                  actual: 7,
                  normal: 4,
                ),
              RhythmDraftEvent(
                kind: RhythmEventKind.rest,
                value: RhythmNoteValue.eighth,
                customDuration: _beat(1, 3),
              ),
              const RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.sixteenth,
                dots: 1,
              ),
            ],
            [
              const RhythmDraftEvent(
                kind: RhythmEventKind.rest,
                value: RhythmNoteValue.eighth,
              ),
              const RhythmDraftEvent(kind: RhythmEventKind.attack),
              const RhythmDraftEvent(kind: RhythmEventKind.attack),
            ],
          ],
        ),
      ],
    );
    final xml = _codec.encode(draft);
    expect(xml, contains('五 &amp; 七 &lt;混合节奏'));
    expect(xml, contains('<beats>3+2+2</beats>'));
    expect(xml, contains('<divisions>168</divisions>'));
    expect(xml, contains('<tie type="start"'));
    expect(xml, contains('<tie type="stop"'));
    expect(xml, contains('<tuplet type="start"'));
    expect(xml, contains('<actual-notes>7</actual-notes>'));
    expect(xml, contains('<normal-notes>4</normal-notes>'));
    expect(xml, contains('<backup>'));

    final restored = _codec.tryDecode(xml)!;
    expect(restored.title, draft.title);
    expect(restored.bars.first.length, _beat(1));
    expect(restored.bars.first.voices.last, isEmpty);
    expect(restored.bars.last.voices.first[8].customDuration, _beat(1, 3));
    expect(_codec.encode(restored), xml);

    final score = _compiler.parse(xml).track(null).score;
    expect(score.duration, _beat(9, 2));
    expect(score.measures.last.groups, [3, 2, 2]);
    expect(score.tempos.map((tempo) => tempo.bpm), [100, 150]);
    expect(score.tempos.map((tempo) => tempo.position), [_beat(0), _beat(1)]);
    expect(score.attacks, [
      _beat(0),
      _beat(3, 2),
      _beat(29, 14),
      _beat(33, 14),
      _beat(5, 2),
      _beat(37, 14),
      _beat(41, 14),
      _beat(45, 14),
      _beat(23, 6),
    ]);
  });

  test(
    'preserves empty bar duration and rejects non-editor scores for editing',
    () {
      final xml = _codec.encode(RhythmDraft.empty());
      final decoded = _codec.tryDecode(xml)!;
      expect(decoded.bars.single.voices.single, isEmpty);
      final score = _compiler.parse(xml).track(null).score;
      expect(score.duration, _beat(4));
      expect(score.attacks, isEmpty);
      expect(
        _codec.tryDecode(xml.replaceFirst('Rhythm Cop Rhythm Editor', 'Other')),
        isNull,
      );
      expect(
        () => _codec.tryDecode(
          xml.replaceFirst(
            '<divisions>1</divisions>',
            '<divisions>0</divisions>',
          ),
        ),
        throwsFormatException,
      );
    },
  );

  test('validates overflow and disallows a tie after implicit silence', () {
    final overfull = RhythmDraft(
      title: '溢出',
      bars: [
        RhythmDraftBar(
          groups: [3],
          beatUnit: 8,
          voices: [
            [
              const RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.whole,
              ),
            ],
          ],
        ),
      ],
    );
    expect(
      () => _codec.encode(overfull),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('时值超过小节长度'),
        ),
      ),
    );

    final brokenTie = RhythmDraft(
      title: '断开的延音',
      bars: [
        RhythmDraftBar(
          voices: [
            [const RhythmDraftEvent(kind: RhythmEventKind.attack)],
          ],
        ),
        RhythmDraftBar(
          voices: [
            [const RhythmDraftEvent(kind: RhythmEventKind.tie)],
          ],
        ),
      ],
    );
    expect(
      () => _codec.encode(brokenTie),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('前一个相接的音符'),
        ),
      ),
    );
  });
}
