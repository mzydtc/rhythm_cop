import 'support/fake_cloud.dart';
import 'dart:io';

import 'package:file/file.dart' as filesystem;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/models/metronome_settings.dart';
import 'package:beatpeck/src/models/practice_plan.dart';
import 'package:beatpeck/src/models/subdivision.dart';
import 'package:beatpeck/src/services/practice_log.dart';
import 'package:beatpeck/src/services/rhythm_analyzer.dart';
import 'package:beatpeck/src/services/score_loader.dart';
import 'package:beatpeck/src/ui/practice_calendar.dart';
import 'package:beatpeck/src/ui/practice_tree.dart';

final _day = DateTime(2026, 11, 10, 12);

PracticePlan _plan(PracticePeriod period, int minutes) => PracticePlan(
  period: period,
  date: _day,
  dailyMinutes: minutes,
  bpm: 100,
  method: PracticeMethod.silent,
  accuracyGoal: 80,
);

PracticeSession _session(
  String? item,
  double duration,
  TimingStatistics? stats, {
  DateTime? day,
}) => PracticeSession(
  endedAt: day ?? _day,
  durationMs: duration,
  settings: const MetronomeSettings(
    bpm: 100,
    subdivision: Subdivision.triplet,
    toleranceMs: 20,
    calibrationMs: 0,
    beatsPerBar: 4,
    beatUnit: 4,
  ),
  currentBpm: 90,
  targetBpm: 120,
  timing: stats,
  itemId: item,
);

void main() {
  test('restores the latest saved score zoom and fit layout', () async {
    final root = await Directory.systemTemp.createTemp('rhythm-score-view-');
    addTearDown(() => root.delete(recursive: true));
    final log = cloudLog(root);
    const latest = (scale: .625, tilePages: true);
    await Future.wait([
      log.saveScoreView(quickStartProject, quickStartItem, (
        scale: 1.25,
        tilePages: false,
      )),
      log.saveScoreView(quickStartProject, quickStartItem, latest),
    ]);
    expect(cloudLog(root).scoreView(quickStartProject, quickStartItem), latest);
    expect(cloudLog(root).scoreView(quickStartProject, null), isNull);
  });

  test(
    'replacing a score with an image selects only the latest image',
    () async {
      final root = await Directory.systemTemp.createTemp('rhythm-score-image-');
      addTearDown(() => root.delete(recursive: true));
      final log = cloudLog(root);
      final project = await log.saveProject(
        name: '练习',
        currentBpm: 80,
        targetBpm: 100,
      );
      final item = await log.saveItem(project, '节奏');
      final directory = await log
          .scoreDirectory(project, item)
          .create(recursive: true);
      final legacy = await File('${directory.path}/1.score').writeAsBytes([1]);
      expect(await log.scorePages(project, item), isEmpty);
      final notation = await log.saveNotationScore(
        project,
        item,
        fileName: '节奏.musicxml',
        musicXml: '<score-partwise/>',
      );
      await log.selectNotationScore(project, item, file: notation);
      expect(
        (await log.scoreSelection(project, item))?.notation,
        ScoreNotation.combined,
      );

      await log.saveImageScore(project, item, [2]);
      final replacement = await log.saveImageScore(project, item, [3]);
      final reopened = cloudLog(root);
      expect(await reopened.scoreSelection(project, item), isNull);
      final page = (await reopened.scorePages(project, item)).single;
      expect(page.absolute.uri, replacement.absolute.uri);
      expect(await page.readAsBytes(), [3]);
      expect(await legacy.readAsBytes(), [1]);

      await reopened.selectNotationScore(project, item, file: notation);
      expect(
        (await reopened.scoreSelection(project, item))?.file.absolute.uri,
        notation.absolute.uri,
      );
    },
  );

  test(
    'saving edited MusicXML preserves the active path and imported scores',
    () async {
      final root = await Directory.systemTemp.createTemp('rhythm-score-edit-');
      addTearDown(() => root.delete(recursive: true));
      final log = cloudLog(root);
      final project = await log.saveProject(
        name: '节奏编辑',
        currentBpm: 80,
        targetBpm: 100,
      );
      final item = await log.saveItem(project, '切分');
      const originalXml = '<score-partwise version="4.0"/>';
      const editedXml =
          '<score-partwise version="4.0"><work/></score-partwise>';
      final saved = await log.saveNotationScore(
        project,
        item,
        fileName: '自定义节奏.musicxml',
        musicXml: originalXml,
      );
      expect(await saved.readAsString(), originalXml);
      await log.selectNotationScore(
        project,
        item,
        file: saved,
        trackName: '自定义节奏',
        notation: ScoreNotation.standard,
      );

      final external = await File(
        '${root.path}/原谱.musicxml',
      ).writeAsString(originalXml);
      final imported = await log.addNotationScore(project, item, external);
      final replacement = await log.saveNotationScore(
        project,
        item,
        fileName: '已重命名.musicxml',
        musicXml: editedXml,
        replace: saved,
      );
      final reopened = cloudLog(root);
      final selection = await reopened.scoreSelection(project, item);
      expect(replacement.absolute.uri, saved.absolute.uri);
      expect(selection?.file.absolute.uri, saved.absolute.uri);
      expect(selection?.trackName, '自定义节奏');
      expect(selection?.notation, ScoreNotation.standard);
      expect(await selection?.file.readAsString(), editedXml);
      expect(await imported.readAsString(), originalXml);
      expect(await reopened.notationScores(project, item), hasLength(2));

      await expectLater(
        log.saveNotationScore(
          project,
          item,
          fileName: '外部.musicxml',
          musicXml: editedXml,
          replace: external,
        ),
        throwsArgumentError,
      );
      expect(await external.readAsString(), originalXml);
      await expectLater(
        log.saveNotationScore(
          project,
          item,
          fileName: '../路径.musicxml',
          musicXml: originalXml,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'publishes prepared notation only after the source and data are ready',
    () async {
      final root = await Directory.systemTemp.createTemp('rhythm-score-prep-');
      addTearDown(() => root.delete(recursive: true));
      final log = cloudLog(Directory('${root.path}/library'));
      final source = await File('${root.path}/练习.gp').writeAsBytes([1, 2]);
      final saved = await log.addPreparedNotationScore(
        quickStartProject,
        quickStartItem,
        source,
        (staged, prepared) async {
          expect(await staged.readAsBytes(), [1, 2]);
          expect(
            await log.notationScores(quickStartProject, quickStartItem),
            isEmpty,
          );
          await prepared.childFile('score.json').writeAsString('{}');
        },
      );
      await log.selectNotationScore(
        quickStartProject,
        quickStartItem,
        file: saved,
      );

      await expectLater(
        log.addPreparedNotationScore(
          quickStartProject,
          quickStartItem,
          source,
          (_, prepared) async {
            await prepared.childFile('partial.json').writeAsString('{}');
            throw const FormatException('preparation failed');
          },
        ),
        throwsFormatException,
      );

      final reopened = cloudLog(log.root);
      final selection = await reopened.scoreSelection(
        quickStartProject,
        quickStartItem,
      );
      expect(selection?.file.absolute.uri, saved.absolute.uri);
      expect(await saved.readAsBytes(), [1, 2]);
      expect(
        await (saved as filesystem.File).parent
            .childDirectory('prepared')
            .childFile('score.json')
            .readAsString(),
        '{}',
      );
      expect(
        await reopened.notationScores(quickStartProject, quickStartItem),
        hasLength(1),
      );
    },
  );

  test('moving items preserves plans, score files and scoped history', () async {
    final root = await Directory.systemTemp.createTemp('rhythm-move-item-');
    addTearDown(() => root.delete(recursive: true));
    final log = cloudLog(root);
    final source = await log.saveProject(
      name: '原项目',
      currentBpm: 80,
      targetBpm: 100,
    );
    final target = await log.saveProject(
      name: '新项目',
      currentBpm: 80,
      targetBpm: 100,
    );
    final item = await log.saveItem(source, '换把');
    final other = await log.saveItem(standalonePractice, '扫弦');
    await log.savePlan(source, item, _plan(PracticePeriod.day, 1));
    await log.record(
      source,
      _session(item.id, 60000, const TimingStatistics(total: 10, onTime: 10)),
    );
    await log.record(source, _session(null, 60000, null));
    await log.checkIn(source, item, _day);
    await log.saveImageScore(source, other, [1, 2, 3]);
    final original = await File(
      '${root.path}/练习.MUSICXML',
    ).writeAsString('<score-partwise/>');
    final imported = await log.addNotationScore(source, item, original);
    await log.selectNotationScore(source, item, file: imported);
    await log.selectNotationScore(
      source,
      item,
      file: imported,
      trackIndex: 1,
      trackName: 'Guitar',
    );

    await log.moveItems([
      (project: source, item: item),
      (project: standalonePractice, item: other),
    ], target);
    expect(await log.items(source), isEmpty);
    expect(
      (await log.items(target)).map((entry) => entry.id),
      unorderedEquals([item.id, other.id]),
    );
    expect((await log.sessions(source)).single.itemId, isNull);
    expect((await log.sessions(target)).single.itemId, item.id);
    expect((await log.agenda(target, item)).planFor(_day)?.dailyMinutes, 1);
    expect(
      (await log.agenda(target, item)).checkIns,
      contains(practiceDateKey(_day)),
    );
    expect(await (await log.scorePages(target, other)).single.readAsBytes(), [
      1,
      2,
      3,
    ]);
    // Cloud score assets follow stable item IDs, independent of project paths.
    expect(
      log.scoreDirectory(source, item).path,
      log.scoreDirectory(target, item).path,
    );
    final reopened = cloudLog(root);
    final moved = (await reopened.notationScores(target, item)).single;
    final selected = await reopened.scoreSelection(target, item);
    expect(moved.uri.pathSegments.last, '练习.MUSICXML');
    expect(await moved.readAsString(), '<score-partwise/>');
    expect(selected?.file.absolute.uri, moved.absolute.uri);
    expect(selected?.trackIndex, 1);
    expect(selected?.trackName, 'Guitar');
    await expectLater(
      log.selectNotationScore(target, item, file: original),
      throwsArgumentError,
    );

    await log.moveItems([(project: target, item: item)], standalonePractice);
    expect((await log.items(standalonePractice)).single.id, item.id);
    expect((await log.sessions(standalonePractice)).single.itemId, item.id);
    expect((await log.items(target)).single.id, other.id);
    expect(
      (await reopened.scoreSelection(standalonePractice, item))?.trackIndex,
      1,
    );
    await reopened.selectNotationScore(standalonePractice, item, file: null);
    expect(await reopened.scoreSelection(standalonePractice, item), isNull);
    expect(
      await reopened.notationScores(standalonePractice, item),
      hasLength(1),
    );
  });

  test(
    'quick start is always available, immutable, plan-free and retains history',
    () async {
      final root = await Directory.systemTemp.createTemp('rhythm-quick-start-');
      addTearDown(() => root.delete(recursive: true));
      final log = cloudLog(Directory('${root.path}/library'));
      expect((await log.projects()).single.id, quickStartProject.id);
      expect((await log.items(quickStartProject)).single.id, quickStartItem.id);
      await expectLater(
        log.saveProject(
          project: quickStartProject,
          name: '改名',
          currentBpm: 90,
          targetBpm: 120,
        ),
        throwsStateError,
      );
      await expectLater(
        log.saveItem(quickStartProject, '改名', item: quickStartItem),
        throwsStateError,
      );
      await expectLater(
        log.purge(quickStartProject, quickStartItem),
        throwsStateError,
      );
      await expectLater(log.purge(quickStartProject, null), throwsStateError);
      await expectLater(
        log.savePlan(
          quickStartProject,
          quickStartItem,
          _plan(PracticePeriod.day, 1),
        ),
        throwsStateError,
      );
      await expectLater(
        log.setPlanEnabled(quickStartProject, quickStartItem, true),
        throwsStateError,
      );
      await log.record(
        quickStartProject,
        _session(
          quickStartItem.id,
          60000,
          const TimingStatistics(total: 10, onTime: 9),
        ),
      );
      final reopened = cloudLog(log.root);
      expect((await reopened.projects()).single.id, quickStartProject.id);
      expect(
        (await reopened.sessions(quickStartProject)).single.itemId,
        quickStartItem.id,
      );
      final agenda = await reopened.agenda(quickStartProject, quickStartItem);
      expect(agenda.enabled, isFalse);
      expect(agenda.plans, isEmpty);
      expect(await reopened.schedule(_day), isEmpty);
    },
  );

  test(
    'archive and trash preserve scope data and exclude it from schedules',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'rhythm-library-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final log = cloudLog(root);
      final project = await log.saveProject(
        name: 'Z',
        currentBpm: 90,
        targetBpm: 120,
      );
      await log.saveProject(name: 'A', currentBpm: 90, targetBpm: 120);
      final pinned = await log.saveProject(
        project: project,
        name: project.name,
        currentBpm: 90,
        targetBpm: 120,
        state: project.state.copyWith(pinned: true),
      );
      expect((await log.projects()).first.id, pinned.id);
      final planned = await log.saveItem(pinned, 'Z 条目');
      final sibling = await log.saveItem(pinned, 'A 条目');
      var item = await log.saveItem(
        pinned,
        'Z 重命名',
        item: planned,
        state: planned.state.copyWith(pinned: true),
      );
      expect(item.id, planned.id);
      expect((await log.items(pinned)).first.id, item.id);
      await log.savePlan(pinned, null, _plan(PracticePeriod.week, 2));
      await log.savePlan(pinned, item, _plan(PracticePeriod.day, 1));
      await log.record(
        pinned,
        _session(
          item.id,
          60000,
          const TimingStatistics(total: 10, onTime: 9, early: 1),
        ),
      );
      await log.record(pinned, _session(sibling.id, 2000, null));
      await log.checkIn(pinned, item, _day);

      final schedule = await log.schedule(_day);
      expect(schedule.map((entry) => entry.item?.id), [null, item.id]);
      expect(schedule.last.status, '已打卡');
      await log.setPlanEnabled(pinned, item, false);
      expect((await log.schedule(_day)).single.item, isNull);
      final paused = await log.agenda(pinned, item);
      expect(paused.enabled, isFalse);
      expect(paused.plans, isNotEmpty);
      expect(paused.checkIns, contains(practiceDateKey(_day)));
      await log.setPlanEnabled(pinned, item, true);
      expect((await log.schedule(_day)).last.item?.id, item.id);
      expect(
        (await log.itemStatuses(_day))
            .where((entry) => !entry.project.isQuickStart)
            .map((entry) => entry.status),
        [PracticeItemStatus.underway, PracticeItemStatus.unplanned],
      );
      await expectLater(log.purge(pinned, item), throwsStateError);

      item = await log.saveItem(
        pinned,
        item.name,
        item: item,
        state: item.state.copyWith(archived: true),
      );
      expect((await log.schedule(_day)).single.item, isNull);
      expect(
        (await log.itemStatuses(_day)).first.status,
        PracticeItemStatus.archived,
      );
      item = await log.saveItem(
        pinned,
        item.name,
        item: item,
        state: item.state.copyWith(deleted: true),
      );
      expect(
        (await log.itemStatuses(
          _day,
        )).where((entry) => !entry.project.isQuickStart).single.item.id,
        sibling.id,
      );
      final restored = await log.saveItem(
        pinned,
        item.name,
        item: item,
        state: item.state.copyWith(deleted: false),
      );
      expect(restored.state.location, PracticeLocation.archive);
      expect((await log.agenda(pinned, restored)).checkIns, {
        practiceDateKey(_day),
      });

      final archivedProject = await log.saveProject(
        project: pinned,
        name: pinned.name,
        currentBpm: 90,
        targetBpm: 120,
        state: pinned.state.copyWith(archived: true),
      );
      expect(await log.schedule(_day), isEmpty);
      expect(
        (await log.itemStatuses(_day))
            .where((entry) => !entry.project.isQuickStart)
            .every((entry) => entry.status == PracticeItemStatus.archived),
        isTrue,
      );
      await log.purge(
        archivedProject,
        await log.saveItem(
          archivedProject,
          restored.name,
          item: restored,
          state: restored.state.copyWith(deleted: true),
        ),
      );
      expect((await log.items(pinned)).single.id, sibling.id);
      expect((await log.sessions(pinned)).single.itemId, sibling.id);
      expect((await log.agenda(pinned, restored)).plans, isEmpty);
      final deletedProject = await log.saveProject(
        project: archivedProject,
        name: archivedProject.name,
        currentBpm: 90,
        targetBpm: 120,
        state: archivedProject.state.copyWith(deleted: true),
      );
      await log.purge(deletedProject, null);
      expect(
        (await log.projects())
            .where((project) => !project.isQuickStart)
            .single
            .name,
        'A',
      );
    },
  );

  testWidgets(
    'project tree offers right-click actions and separates archive and trash',
    (tester) async {
      const project = PracticeProject('project-test', '三连音练习', 90, 120);
      const active = PracticeItem('item-active', '活动条目');
      const archived = PracticeItem(
        'item-archive',
        '归档条目',
        PracticeEntryState(archived: true),
      );
      const deleted = PracticeItem(
        'item-trash',
        '回收条目',
        PracticeEntryState(deleted: true),
      );
      (PracticeTreeAction, PracticeItem?)? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 210,
              child: PracticeTree(
                data: Future.value({
                  project: [active, archived, deleted],
                }),
                projectId: project.id,
                itemId: null,
                onSelect: (_, _) {},
                onAction: (action, _, item) => picked = (action, item),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('活动条目'), findsOneWidget);
      expect(find.text('归档条目'), findsNothing);
      expect(find.text('新建项目'), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('添加')));
      await tester.pumpAndSettle();
      expect(find.text('新建条目'), findsOneWidget);
      await tester.tap(find.text('新建项目'));
      await tester.pumpAndSettle();
      expect(picked, (PracticeTreeAction.addProject, null));
      await mouse.removePointer();
      await tester.tap(
        find.text('活动条目'),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(find.text('添加同级条目').hitTestable(), findsOneWidget);
      expect(find.text('置顶').hitTestable(), findsOneWidget);
      await tester.tap(find.text('置顶'));
      await tester.pumpAndSettle();
      expect(picked, (PracticeTreeAction.pin, active));

      await tester.tap(find.text('归档'));
      await tester.pumpAndSettle();
      expect(find.text('归档条目'), findsOneWidget);
      expect(find.text('活动条目'), findsNothing);
      await tester.tap(find.text('回收站'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理条目'));
      await tester.pump();
      expect(find.text('彻底删除').hitTestable(), findsOneWidget);
      await tester.tap(find.text('恢复'));
      await tester.pumpAndSettle();
      expect(picked, (PracticeTreeAction.restore, deleted));
      expect(tester.takeException(), isNull);
    },
  );

  test('plan precedence, daily totals and check-ins stay scoped', () async {
    final root = await Directory.systemTemp.createTemp('rhythm-practice-test-');
    addTearDown(() => root.delete(recursive: true));
    final log = cloudLog(root);
    final project = await log.saveProject(
      name: '三连音',
      currentBpm: 90,
      targetBpm: 120,
    );
    final first = await log.saveItem(project, '上行');
    final second = await log.saveItem(project, '下行');
    await log.savePlan(project, null, _plan(PracticePeriod.month, 20));
    await log.savePlan(project, null, _plan(PracticePeriod.week, 2));
    await log.savePlan(project, first, _plan(PracticePeriod.week, 1));
    await log.savePlan(project, second, _plan(PracticePeriod.week, 1));

    await log.record(
      project,
      _session(
        first.id,
        60000,
        const TimingStatistics(total: 5, onTime: 4, early: 1),
      ),
    );
    await log.record(
      project,
      _session(
        second.id,
        60000,
        const TimingStatistics(total: 45, onTime: 37, late: 8),
      ),
    );
    await log.record(
      project,
      _session(first.id, 60000, null, day: DateTime(2026, 11, 9, 23, 59)),
    );
    expect((await log.agenda(project, null)).planFor(_day)!.dailyMinutes, 2);
    expect(
      (await log.agenda(
        project,
        null,
      )).planFor(DateTime(2026, 11, 16))!.dailyMinutes,
      20,
    );
    await expectLater(
      log.checkIn(project, first, DateTime(2026, 11, 9)),
      throwsStateError,
    );

    await log.checkIn(project, null, _day);
    await log.checkIn(project, first, _day);
    await log.savePlan(project, null, _plan(PracticePeriod.day, 5));
    final reopened = cloudLog(root);
    expect(
      (await reopened.agenda(project, null)).planFor(_day)!.dailyMinutes,
      5,
    );
    expect((await reopened.agenda(project, null)).checkIns, {'2026-11-10'});
    expect((await reopened.agenda(project, first)).checkIns, {'2026-11-10'});
    expect((await reopened.agenda(project, second)).checkIns, isEmpty);
    final renamed = await reopened.saveItem(project, '上行新名称', item: first);
    expect(renamed.id, first.id);
    expect(
      (await reopened.tree()).entries
          .where((entry) => !entry.key.isQuickStart)
          .single
          .value
          .map((i) => i.name),
      unorderedEquals(['上行新名称', '下行']),
    );
  });

  test('daily quality is weighted by valid attacks rather than sessions', () {
    final report = PracticeDayReport([
      _session(null, 30000, const TimingStatistics(total: 1, onTime: 1)),
      _session(
        null,
        30000,
        const TimingStatistics(total: 9, onTime: 6, late: 3),
      ),
      _session(null, 30000, null),
    ], _plan(PracticePeriod.week, 1));
    expect(report.durationMs, 90000);
    expect(report.hits, 10);
    expect(report.accuracy, 70);
    expect(report.volumeMet, isTrue);
    expect(report.canCheckIn, isFalse);
  });

  testWidgets('calendar shows the report and enables a qualifying check-in', (
    tester,
  ) async {
    var checked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PracticeCalendar(
              day: _day,
              agenda: PracticeAgenda([_plan(PracticePeriod.week, 1)], {}),
              sessions: [
                _session(
                  null,
                  60000,
                  const TimingStatistics(total: 10, onTime: 9, early: 1),
                ),
              ],
              onDay: (_) {},
              onEditPlan: (_) {},
              onCheckIn: () => checked = true,
              onApply: null,
            ),
          ),
        ),
      ),
    );
    expect(find.text('2026-11-10 每日报告'), findsOneWidget);
    expect(find.textContaining('准时 90.0%'), findsOneWidget);
    await tester.ensureVisible(find.text('打卡'));
    await tester.tap(find.text('打卡'));
    expect(checked, isTrue);
    expect(tester.takeException(), isNull);
  });
}
