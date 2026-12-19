import 'support/fake_cloud.dart';
import 'package:beatpeck/src/services/cloud_score.dart';
import 'package:beatpeck/src/services/account_client.dart';
import 'package:beatpeck/src/services/score_loader.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/services/musicxml_score_loader.dart';
import 'package:beatpeck/src/services/practice_log.dart';
import 'package:beatpeck/src/services/score_renderer.dart';
import 'package:beatpeck/src/ui/practice_score.dart';

class _WidgetCloudScore extends CloudScore {
  _WidgetCloudScore() : super(const AccountClient(), () => 'test-token');
  @override
  Future<RhythmScoreDocument> load(
    File file,
  ) async => const MusicXmlScoreCompiler().parse(
    '<score-partwise><part-list><score-part id="P1"><part-name>Test</part-name></score-part></part-list><part id="P1"><measure number="1"><attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes><note><pitch><step>C</step><octave>4</octave></pitch><duration>4</duration></note></measure></part></score-partwise>',
  );
}

class _StoredNotation implements File {
  _StoredNotation(this._file, this.musicXml);

  final File _file;
  String musicXml;

  @override
  File get absolute => _file.absolute;

  @override
  String get path => _file.path;

  @override
  Uri get uri => _file.uri;

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async => musicXml;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ScoreLog extends PracticeLog {
  _ScoreLog() : super(Directory.systemTemp, cloudLibrary: fakeCloud());

  final files = <File>[];
  PracticeScoreSelection? selection;
  ScoreViewSettings? view;

  @override
  ScoreViewSettings? scoreView(PracticeProject project, PracticeItem? item) =>
      view;

  @override
  Future<void> saveScoreView(
    PracticeProject project,
    PracticeItem? item,
    ScoreViewSettings value,
  ) async {
    view = value;
  }

  @override
  Future<List<File>> scorePages(
    PracticeProject project,
    PracticeItem? item,
  ) async => [];

  @override
  Future<List<File>> notationScores(
    PracticeProject project,
    PracticeItem? item,
  ) async => List.of(files);

  @override
  Future<PracticeScoreSelection?> scoreSelection(
    PracticeProject project,
    PracticeItem? item,
  ) async => selection;

  @override
  Future<File> addNotationScore(
    PracticeProject project,
    PracticeItem? item,
    File source,
  ) async {
    final file = File('stored/${source.uri.pathSegments.last}');
    files.add(file);
    return file;
  }

  @override
  Future<File> saveNotationScore(
    PracticeProject project,
    PracticeItem? item, {
    required String fileName,
    required String musicXml,
    File? replace,
  }) async {
    if (replace != null) {
      final file = files.whereType<_StoredNotation>().singleWhere(
        (file) => file.path == replace.path,
      );
      file.musicXml = musicXml;
      return file;
    }
    final file = _StoredNotation(File('stored/$fileName'), musicXml);
    files.add(file);
    return file;
  }

  @override
  Future<void> selectNotationScore(
    PracticeProject project,
    PracticeItem? item, {
    required File? file,
    int trackIndex = 0,
    String? trackName,
    ScoreNotation notation = ScoreNotation.combined,
  }) async {
    selection = file == null
        ? null
        : PracticeScoreSelection(
            file: file,
            trackIndex: trackIndex,
            trackName: trackName,
            notation: notation,
          );
  }
}

class _Renderer implements ScoreRenderer {
  final calls = <(int, ScoreNotation)>[];

  @override
  Future<RenderedScore> render(
    File file, {
    int trackIndex = 0,
    ScoreNotation notation = ScoreNotation.combined,
  }) async {
    if (file.path.contains('invalid')) throw const FormatException('文件已损坏');
    calls.add((trackIndex, notation));
    final height = switch (notation) {
      ScoreNotation.standard => 1.2,
      ScoreNotation.tablature => 2.0,
      ScoreNotation.combined => 1.5,
    };
    return RenderedScore(
      title: '练习',
      tracks: const [
        ScoreRenderTrack(index: 0, name: '主音吉他', hasTab: true),
        ScoreRenderTrack(index: 1, name: '节奏吉他', hasTab: true),
      ],
      pages: List.filled(
        2,
        ScoreRenderPage(
          svg:
              '<svg xmlns="http://www.w3.org/2000/svg" width="1" height="$height">'
              '<rect width="1" height="$height" fill="#ffffff"/></svg>',
          width: 1,
          height: height,
        ),
      ),
      notation: notation,
    );
  }
}

Widget _scorePage(
  _ScoreLog log,
  _Renderer renderer, {
  ValueNotifier<bool>? recording,
}) => MaterialApp(
  home: Scaffold(
    body: PracticeScore(
      cloudScore: _WidgetCloudScore(),
      log: log,
      project: const PracticeProject('project', 'Project', 90, 120),
      item: const PracticeItem('item', 'Item'),
      editable: true,
      renderer: renderer,
      recording: recording,
    ),
  ),
);

void main() {
  testWidgets('quick start accepts a dropped notation file', (tester) async {
    final log = _ScoreLog();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PracticeScore(
            cloudScore: _WidgetCloudScore(),
            log: log,
            project: quickStartProject,
            item: quickStartItem,
            editable: true,
            showDropHint: true,
            renderer: _Renderer(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('上传谱面'), findsOneWidget);
    expect(find.text('也可将谱例文件拖到这里'), findsOneWidget);
    await tester
        .state<PracticeScoreState>(find.byType(PracticeScore))
        .importDroppedFile('incoming/quick.gp5');
    await tester.pumpAndSettle();
    expect(log.files.single.path, endsWith('quick.gp5'));
    expect(find.byTooltip('替换谱例'), findsOneWidget);
  });

  testWidgets(
    'replaces one score and switches its practice track and notation',
    (tester) async {
      const channel = MethodChannel('plugins.flutter.io/file_selector');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var input = 'incoming/lesson.GP5';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openFile');
        expect((call.arguments as Map)['multiple'], isFalse);
        final groups = (call.arguments as Map)['acceptedTypeGroups'] as List;
        expect(
          (groups.first as Map)['extensions'],
          containsAll(['gp', 'gp5', 'musicxml', 'mxl']),
        );
        return [input];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final log = _ScoreLog();
      final renderer = _Renderer();
      final recording = ValueNotifier(false);
      addTearDown(recording.dispose);
      await tester.pumpWidget(_scorePage(log, renderer, recording: recording));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加谱例'));
      await tester.pumpAndSettle();
      expect(log.files.single.path, endsWith('lesson.GP5'));
      expect(log.selection?.trackName, '主音吉他');
      expect(find.byType(DropdownButton<String>), findsNothing);
      expect(find.byType(DropdownButton<ScoreNotation>), findsNothing);
      expect(find.text('五线谱 + 六线谱'), findsNothing);
      expect(find.byTooltip('五线谱 + 六线谱'), findsOneWidget);
      expect(find.byType(SegmentedButton<ScoreNotation>), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.tooltip == '五线谱 + 六线谱' &&
              widget.isSelected == true,
        ),
        findsOneWidget,
      );
      expect(
        tester.getCenter(find.byTooltip('替换谱例')).dx,
        lessThan(tester.getCenter(find.byTooltip('适应整页')).dx),
      );

      final preview = find.byType(ListView);
      final firstPage = find.byWidgetPredicate(
        (widget) => widget is SvgPicture && widget.semanticsLabel == '练习 第 1 页',
      );
      final viewport = tester.getSize(preview);
      expect(tester.getSize(firstPage).height, viewport.height);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(preview),
          scrollDelta: Offset(0, viewport.height + 12),
        ),
      );
      await tester.pumpAndSettle();
      final secondPage = find.byWidgetPredicate(
        (widget) => widget is SvgPicture && widget.semanticsLabel == '练习 第 2 页',
      );
      expect(tester.getTopLeft(secondPage).dy, tester.getTopLeft(preview).dy);

      void expectSecondPageInView() {
        final center = tester.getCenter(preview).dy;
        final page = tester.getRect(secondPage);
        expect(center, inInclusiveRange(page.top, page.bottom));
      }

      await tester.tap(find.byTooltip('适应宽度'));
      await tester.pumpAndSettle();
      expectSecondPageInView();
      expect(tester.getSize(secondPage).width, viewport.width);

      await tester.tap(find.byTooltip('放大谱面'));
      await tester.pumpAndSettle();
      expectSecondPageInView();
      expect(
        tester.getSize(secondPage).width,
        closeTo(viewport.width * 1.25, .01),
      );
      Future<void> scrollPreview(double delta) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(preview),
            scrollDelta: Offset(0, delta),
          ),
        );
        await tester.pumpAndSettle();
      }

      await scrollPreview(-10000);
      expect(tester.getTopLeft(firstPage).dy, tester.getTopLeft(preview).dy);
      await scrollPreview(10000);
      expectSecondPageInView();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      recording.value = true;
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.tooltip == '放大谱面' &&
              widget.onPressed == null,
        ),
        findsOneWidget,
      );
      await scrollPreview(-120);
      expect(
        tester.getSize(secondPage).width,
        closeTo(viewport.width * 1.25, .01),
      );
      recording.value = false;
      await tester.pump();
      await scrollPreview(-120);
      expectSecondPageInView();
      expect(
        tester.getSize(secondPage).width,
        closeTo(viewport.width * 1.5625, .01),
      );
      await scrollPreview(120);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(
        tester.getSize(secondPage).width,
        closeTo(viewport.width * 1.25, .01),
      );

      await tester.tap(find.byTooltip('缩小谱面'));
      await tester.pumpAndSettle();
      expectSecondPageInView();
      expect(tester.getSize(secondPage).width, closeTo(viewport.width, .01));

      await tester.tap(find.byTooltip('切换轨道 · 主音吉他'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem<int> && widget.value == 1,
        ),
      );
      await tester.pumpAndSettle();
      expect(log.selection?.trackIndex, 1);
      expect(log.selection?.trackName, '节奏吉他');

      await tester.tap(find.byTooltip('六线谱'));
      await tester.pumpAndSettle();
      expectSecondPageInView();
      expect(renderer.calls.last, (1, ScoreNotation.tablature));
      expect(log.selection?.trackIndex, 1);
      expect(log.selection?.notation, ScoreNotation.tablature);

      await tester.tap(find.byTooltip('五线谱'));
      await tester.pumpAndSettle();
      expectSecondPageInView();
      expect(renderer.calls.last, (1, ScoreNotation.standard));

      await tester.tap(find.byTooltip('适应整页'));
      await tester.pumpAndSettle();
      expectSecondPageInView();
      expect(
        tester.getRect(secondPage).top,
        closeTo(tester.getRect(preview).top, .01),
      );
      expect(tester.getSize(secondPage).height, closeTo(viewport.height, .01));

      await tester.tap(find.byTooltip('缩小谱面'));
      await tester.pumpAndSettle();
      expectSecondPageInView();
      expect(
        tester.getSize(secondPage).height,
        closeTo(viewport.height / 1.25, .01),
      );

      await tester.tap(find.byTooltip('适应整页'));
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(1500, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(firstPage).dy, tester.getTopLeft(secondPage).dy);
      expect(
        tester.getTopRight(firstPage).dx,
        lessThan(tester.getTopLeft(secondPage).dx),
      );
      await tester.binding.setSurfaceSize(null);
      await tester.pumpAndSettle();

      input = 'incoming/invalid.mxl';
      await tester.tap(find.byTooltip('替换谱例'));
      await tester.pumpAndSettle();
      expect(find.text('导入失败：文件已损坏'), findsOneWidget);
      expect(log.selection?.file.path, endsWith('lesson.GP5'));
      expect(log.selection?.trackIndex, 1);

      input = 'incoming/replacement.gp';
      await tester.tap(find.byTooltip('替换谱例'));
      await tester.pumpAndSettle();
      expect(log.selection?.file.path, endsWith('replacement.gp'));
      expect(log.selection?.trackIndex, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_scorePage(log, renderer));
      await tester.pumpAndSettle();
      expect(renderer.calls.last, (0, ScoreNotation.standard));
      expect(find.byType(DropdownButton<String>), findsNothing);
      expect(find.byTooltip('替换谱例'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('authors and reopens the same MusicXML practice score', (
    tester,
  ) async {
    final log = _ScoreLog();
    final renderer = _Renderer();
    const compiler = MusicXmlScoreCompiler();
    final add = find.byKey(const ValueKey('rhythm-editor-add-event'));
    final save = find.byKey(const ValueKey('rhythm-editor-save'));

    await tester.pumpWidget(_scorePage(log, renderer));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新建节奏'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    final selected = log.selection!.file;
    expect(log.files.single.path, selected.path);
    expect(selected.path, endsWith('.musicxml'));
    expect(log.selection!.trackIndex, 0);
    expect(log.selection!.notation, ScoreNotation.standard);
    final authored = compiler.parse(await selected.readAsString()).track(null);
    expect(authored.score.attacks, [(numerator: 0, denominator: 1)]);
    expect(authored.score.duration, (numerator: 4, denominator: 1));
    expect(renderer.calls.last, (0, ScoreNotation.standard));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_scorePage(log, renderer));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑节奏'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(log.files.single.path, selected.path);
    expect(log.selection!.file.path, selected.path);
    final revised = compiler.parse(await selected.readAsString()).track(null);
    expect(revised.score.attacks, [
      (numerator: 0, denominator: 1),
      (numerator: 1, denominator: 1),
    ]);
    expect(revised.score.duration, authored.score.duration);
    expect(tester.takeException(), isNull);
  });
}
