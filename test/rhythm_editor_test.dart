import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/rhythm_draft.dart';
import 'package:rhythm_cop/src/services/musicxml_score_loader.dart';
import 'package:rhythm_cop/src/services/rhythm_draft_codec.dart';
import 'package:rhythm_cop/src/ui/rhythm_editor.dart';

const _addAttack = ValueKey('rhythm-editor-add-event');
const _eighthNote = ValueKey('rhythm-editor-note-eighth');
const _quarterRest = ValueKey('rhythm-editor-rest-quarter');
const _quintuplet = ValueKey('rhythm-editor-quintuplet');
const _customGroup = ValueKey('rhythm-editor-custom-group');
const _multiSelect = ValueKey('rhythm-editor-multi-select');
const _tie = ValueKey('rhythm-editor-tie');
const _applyTuplet = ValueKey('rhythm-editor-apply-tuplet');
const _saveScore = ValueKey('rhythm-editor-save');

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _openEditor(
  WidgetTester tester,
  ValueChanged<RhythmDraft?> onDone, {
  RhythmDraft? initial,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1200, 880);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                onDone(await showRhythmEditor(context, initial: initial)),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final button = find.byKey(key);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Key _note(int index) => ValueKey('rhythm-editor-event-$index');

void main() {
  testWidgets('clicks rhythm patterns in a grouped meter and copies bars', (
    tester,
  ) async {
    RhythmDraft? saved;
    await _openEditor(tester, (draft) => saved = draft);
    expect(find.byType(DropdownButton<RhythmNoteValue>), findsNothing);
    expect(find.byType(DropdownButton<int>), findsNothing);
    await tester.enterText(_field('节奏谱例名称'), '五连音练习');
    await tester.tap(find.widgetWithText(OutlinedButton, '4/4'));
    await tester.pumpAndSettle();
    await tester.enterText(_field('拍号'), '3+2+2/8');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();

    await _tap(tester, _addAttack);
    await _tap(tester, _quintuplet);
    expect(find.byKey(_note(5)), findsOneWidget);
    await _tap(tester, _customGroup);
    expect(find.byType(DropdownButtonFormField<RhythmNoteValue>), findsNothing);
    await tester.tap(find.text('自定义分数'));
    await tester.pumpAndSettle();
    await tester.enterText(_field('时长（四分拍）'), '5/12');
    await tester.tap(find.widgetWithText(FilledButton, '插入'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('添加声部'));
    await tester.pumpAndSettle();
    await _tap(tester, _quarterRest);
    await tester.tap(find.byTooltip('复制小节区间'));
    await tester.pumpAndSettle();
    await tester.enterText(_field('复制次数'), '2');
    await tester.tap(find.widgetWithText(FilledButton, '复制'));
    await tester.pumpAndSettle();

    await _tap(tester, _saveScore);
    expect(saved?.title, '五连音练习');
    expect(saved?.bars.length, 3);
    final bar = saved!.bars.last;
    expect(bar.groups, [3, 2, 2]);
    expect(bar.beatUnit, 8);
    expect(bar.voices.first.length, 7);
    expect(bar.voices.first[5].duration, (numerator: 2, denominator: 5));
    expect(bar.voices.first.last.duration, (numerator: 5, denominator: 12));
    expect(bar.voices.last.single.kind, RhythmEventKind.rest);
  });

  testWidgets('links the selected notes without adding another onset', (
    tester,
  ) async {
    RhythmDraft? saved;
    await _openEditor(tester, (draft) => saved = draft);
    await _tap(tester, _addAttack);
    await _tap(tester, _quarterRest);
    await _tap(tester, _note(0));
    await _tap(tester, _addAttack);
    await _tap(tester, _note(0));
    await _tap(tester, _multiSelect);
    await _tap(tester, _note(1));
    await _tap(tester, _tie);
    await _tap(tester, _saveScore);

    final events = saved!.bars.single.voices.single;
    expect(events.map((event) => event.kind), [
      RhythmEventKind.attack,
      RhythmEventKind.tie,
      RhythmEventKind.rest,
    ]);
    expect(events.map((event) => event.duration), [
      (numerator: 1, denominator: 1),
      (numerator: 1, denominator: 1),
      (numerator: 1, denominator: 1),
    ]);
    final xml = const RhythmDraftCodec().encode(saved!);
    final score = const MusicXmlScoreCompiler().parse(xml).track(null).score;
    expect(score.attacks, [(numerator: 0, denominator: 1)]);
  });

  testWidgets('makes a triplet from three selected eighth notes', (
    tester,
  ) async {
    RhythmDraft? saved;
    await _openEditor(tester, (draft) => saved = draft);
    for (var i = 0; i < 3; i++) {
      await _tap(tester, _eighthNote);
    }
    await _tap(tester, _note(0));
    await _tap(tester, _multiSelect);
    await _tap(tester, _note(2));
    await _tap(tester, _applyTuplet);
    await _tap(tester, _saveScore);

    final events = saved!.bars.single.voices.single;
    expect(events.map((event) => (event.actual, event.normal)), [
      (3, 2),
      (3, 2),
      (3, 2),
    ]);
    final xml = const RhythmDraftCodec().encode(saved!);
    final score = const MusicXmlScoreCompiler().parse(xml).track(null).score;
    expect(score.attacks, [
      (numerator: 0, denominator: 1),
      (numerator: 1, denominator: 3),
      (numerator: 2, denominator: 3),
    ]);
  });

  testWidgets('ties the selected last note across a barline', (tester) async {
    RhythmDraft? saved;
    final initial = RhythmDraft(
      title: '跨小节延音',
      bars: [
        RhythmDraftBar(
          voices: const [
            [
              RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.whole,
              ),
            ],
          ],
        ),
        RhythmDraftBar(
          voices: const [
            [RhythmDraftEvent(kind: RhythmEventKind.attack)],
          ],
        ),
      ],
    );
    await _openEditor(tester, (draft) => saved = draft, initial: initial);
    await _tap(tester, _note(0));
    await _tap(tester, _tie);
    await _tap(tester, _saveScore);

    expect(saved!.bars[1].voices.single.single.kind, RhythmEventKind.tie);
    final xml = const RhythmDraftCodec().encode(saved!);
    final score = const MusicXmlScoreCompiler().parse(xml).track(null).score;
    expect(score.attacks, [(numerator: 0, denominator: 1)]);
  });

  testWidgets('cancel leaves the input draft intact', (tester) async {
    final initial = RhythmDraft.empty();
    var closed = false;
    RhythmDraft? saved;
    await _openEditor(tester, (draft) {
      saved = draft;
      closed = true;
    }, initial: initial);
    await _tap(tester, _addAttack);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(saved, isNull);
    expect(initial.bars.single.voices.single, isEmpty);
  });
}
