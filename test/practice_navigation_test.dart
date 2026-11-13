import 'support/fake_cloud.dart';
import 'dart:io';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/models/generated_practice_plan.dart';
import 'package:beatpeck/src/models/metronome_settings.dart';
import 'package:beatpeck/src/models/practice_plan.dart';
import 'package:beatpeck/src/models/subdivision.dart';
import 'package:beatpeck/src/services/audio_controller.dart';
import 'package:beatpeck/src/services/practice_log.dart';
import 'package:beatpeck/src/services/recording_history.dart';
import 'package:beatpeck/src/services/rhythm_analyzer.dart';
import 'package:beatpeck/src/ui/home_page.dart';
import 'package:beatpeck/src/ui/practice_sidebar.dart';
import 'package:beatpeck/src/ui/practice_tree.dart';
import 'package:beatpeck/src/ui/rhythm_theme.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'support/fake_audio_backend.dart';

const _project = PracticeProject('project-legato', 'Legato', 90, 120);
const _item = PracticeItem('item-shift', '换把');
const _other = PracticeItem('item-triplet', '三连音');

class _Library extends PracticeLog {
  _Library({this.practiceSessions = const [], required this.planPeriod})
    : super(Directory.systemTemp, cloudLibrary: fakeCloud()) {
    final api = cloudLibrary.client as FakeCloudApi;
    api.snapshot['projects'] = [
      {
        'id': _project.id,
        'name': _project.name,
        'currentBpm': 90,
        'targetBpm': 120,
      },
    ];
    api.snapshot['items'] = [
      for (final item in [_item, _other])
        {
          'id': item.id,
          'projectId': _project.id,
          'name': item.name,
          'pinned': item.id == _item.id,
        },
    ];
    for (final item in [_item, _other]) {
      final plan = PracticePlan(
        period: planPeriod,
        date: DateTime.now(),
        dailyMinutes: planPeriod == PracticePeriod.week ? 3 : 10,
        bpm: item.id == _item.id ? 92 : 110,
        method: item.id == _item.id
            ? PracticeMethod.silent
            : PracticeMethod.steady,
        accuracyGoal: 80,
      );
      (api.snapshot['documents']
          as Map<String, dynamic>)['${item.id}/plan-test.json'] = plan
          .toJson();
    }
  }

  final List<PracticeSession> practiceSessions;
  final PracticePeriod planPeriod;
  int treeLoads = 0;
  PracticeProject? moveDestination;

  @override
  Future<List<GeneratedPracticePlan>> generatedPlans() async => [];

  @override
  Future<({List<GeneratedPracticePlan> bundles, Set<String> skipped})>
  generatedPracticeHistory() async =>
      (bundles: <GeneratedPracticePlan>[], skipped: <String>{});

  @override
  Future<void> moveItems(
    List<({PracticeProject project, PracticeItem item})> entries,
    PracticeProject destination,
  ) async {
    moveDestination = destination;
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
  ) async => [];

  @override
  Future<PracticeScoreSelection?> scoreSelection(
    PracticeProject project,
    PracticeItem? item,
  ) async => null;

  @override
  Future<Map<PracticeProject, List<PracticeItem>>> tree() {
    treeLoads++;
    return super.tree();
  }

  @override
  Future<List<PracticeProject>> projects() async => [
    quickStartProject,
    _project,
  ];

  @override
  Future<List<PracticeItem>> items(PracticeProject project) async =>
      project.isQuickStart ? [quickStartItem] : [_item, _other];

  @override
  Future<List<PracticeSession>> sessions(PracticeProject project) async =>
      project.id == _project.id ? practiceSessions : const [];

  @override
  Future<PracticeAgenda> agenda(
    PracticeProject project,
    PracticeItem? item,
  ) async => PracticeAgenda([
    if (item != null && !project.isQuickStart)
      PracticePlan(
        period: planPeriod,
        date: DateTime.now(),
        dailyMinutes: planPeriod == PracticePeriod.week ? 3 : 10,
        bpm: item.id == _item.id ? 92 : 110,
        method: item.id == _item.id
            ? PracticeMethod.silent
            : PracticeMethod.steady,
        accuracyGoal: 80,
      ),
  ], {});
}

class _Controller extends AudioController {
  _Controller(
    FakeAudioBackend backend, {
    List<PracticeSession> sessions = const [],
    PracticePeriod planPeriod = PracticePeriod.day,
  }) : _library = _Library(practiceSessions: sessions, planPeriod: planPeriod),
       super(
         cloudLibrary: fakeCloud(),
         cloudScore: fakeScore(),
         backend: backend,
       );

  final _Library _library;
  int historyLoads = 0;
  RecordingEntry? openedHistory;

  @override
  _Library get practiceLog => _library;

  @override
  Future<List<RecordingEntry>> listHistory() async {
    historyLoads++;
    return [
      RecordingEntry(
        Directory.systemTemp,
        DateTime.now(),
        3200,
        77,
        const TimingStatistics(total: 10, onTime: 9),
        practiceProjectId: _project.id,
        practiceItemId: _item.id,
        practiceLabel: _project.scopeName(_item),
      ),
      RecordingEntry(
        Directory.systemTemp,
        DateTime.now(),
        4000,
        88,
        const TimingStatistics.empty(),
        practiceProjectId: _project.id,
        practiceItemId: _other.id,
        practiceLabel: _project.scopeName(_other),
      ),
      RecordingEntry(
        Directory.systemTemp,
        DateTime.now().subtract(const Duration(minutes: 1)),
        2000,
        78,
        const TimingStatistics.empty(),
        practiceProjectId: 'project-previous',
        practiceItemId: _item.id,
        practiceLabel: '旧项目 / 换把',
      ),
      RecordingEntry(
        Directory.systemTemp,
        DateTime.now(),
        1800,
        65,
        const TimingStatistics.empty(),
      ),
      RecordingEntry(
        Directory.systemTemp,
        DateTime.now(),
        1600,
        66,
        const TimingStatistics.empty(),
        practiceProjectId: quickStartProject.id,
        practiceItemId: quickStartItem.id,
        practiceLabel: quickStartItem.name,
      ),
    ];
  }

  @override
  Future<bool> loadHistory(RecordingEntry entry) async {
    openedHistory = entry;
    return true;
  }
}

void main() {
  testWidgets('global statistics combine entries and filter by date and item', (
    tester,
  ) async {
    final now = DateTime.now();
    PracticeSession session(PracticeItem item, int daysAgo, int minutes) =>
        PracticeSession(
          endedAt: DateTime(now.year, now.month, now.day - daysAgo).toUtc(),
          durationMs: minutes * 60000.0,
          settings: MetronomeSettings(
            bpm: item == _item ? 90 : 110,
            subdivision: Subdivision.quarter,
            toleranceMs: 20,
            calibrationMs: 0,
            beatsPerBar: 4,
            beatUnit: 4,
          ),
          currentBpm: 90,
          targetBpm: 120,
          timing: TimingStatistics(total: 10, onTime: item == _item ? 9 : 8),
          itemId: item.id,
        );

    final backend = FakeAudioBackend();
    final controller = _Controller(
      backend,
      planPeriod: PracticePeriod.week,
      sessions: [
        session(_item, 10, 4),
        session(_item, 0, 2),
        session(_other, 0, 3),
        session(_other, 1, 1),
      ],
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1360, 850);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() async {
      controller.dispose();
      await backend.dispose();
    });
    await tester.pumpWidget(
      ShadApp(
        theme: rhythmComponentTheme,
        materialThemeBuilder: rhythmMaterialTheme,
        home: HomePage(controller: controller),
      ),
    );
    final statisticsMenu = find.widgetWithIcon(IconButton, Icons.insights);
    final menuContext = tester.element(statisticsMenu);
    expect(Theme.of(menuContext).splashFactory, NoSplash.splashFactory);
    expect(
      tester
          .widget<IconButton>(statisticsMenu)
          .style
          ?.foregroundColor
          ?.resolve({}),
      RhythmColors.muted.withValues(alpha: .72),
    );
    await tester.tap(find.byTooltip('统计分析'));
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(statisticsMenu)
          .style
          ?.foregroundColor
          ?.resolve({}),
      RhythmColors.ink,
    );
    await tester.pumpAndSettle();
    expect(find.text('全局统计'), findsWidgets);
    expect(find.byType(BarChart), findsOneWidget);
    expect(find.text('4 次'), findsWidgets);
    expect(find.text('范围内最长 2 天'), findsOneWidget);
    expect(find.text('达标 1 / ${2 * now.weekday} 个计划日'), findsOneWidget);

    await tester.tap(find.text('近 7 天'));
    await tester.pumpAndSettle();
    expect(find.text('3 次'), findsWidgets);
    final chart = find.byType(BarChart);
    BarChartData chartData() => tester.widget<BarChart>(chart).data;
    expect(chartData().barGroups, hasLength(7));
    final combined = chartData().barGroups.last.barRods.single;
    expect(combined.toY, 5);
    expect(combined.rodStackItems, hasLength(2));

    await tester.tap(find.widgetWithText(Tab, '速度'));
    await tester.pumpAndSettle();
    expect(
      chartData().barGroups.last.barRods.map((rod) => rod.toY),
      unorderedEquals([90, 110]),
    );
    await tester.tap(find.widgetWithText(Tab, '精度'));
    await tester.pumpAndSettle();
    expect(
      chartData().barGroups.last.barRods.map((rod) => rod.toY),
      unorderedEquals([90, 80]),
    );
    await tester.tap(find.widgetWithText(Tab, '时长'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(OutlinedButton, '筛选条目'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Legato / 三连音'));
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('1 次'), findsWidgets);
    expect(find.text('范围内最长 1 天'), findsOneWidget);
    expect(find.text('达标 0 / ${now.weekday} 个计划日'), findsOneWidget);
    final filtered = chartData().barGroups.last.barRods.single;
    expect(filtered.toY, 2);
    expect(filtered.rodStackItems, hasLength(1));
    await tester.tap(find.widgetWithText(Tab, '速度'));
    await tester.pumpAndSettle();
    final tree = find.byType(PracticeTree);
    Finder inTree(String label) =>
        find.descendant(of: tree, matching: find.text(label));
    await tester.tap(inTree('Legato'));
    await tester.pumpAndSettle();
    await tester.tap(inTree('三连音'));
    await tester.pumpAndSettle();
    expect(find.text('三连音 · 统计分析'), findsOneWidget);
    expect(chartData().barGroups, hasLength(7));
    expect(chartData().barGroups.last.barRods.single.toY, 110);
    await tester.tap(find.widgetWithText(Tab, '精度'));
    await tester.pumpAndSettle();
    expect(chartData().barGroups.last.barRods.single.toY, 80);
    await tester.tap(inTree('全部'));
    await tester.pumpAndSettle();
    expect(find.text('全局统计'), findsOneWidget);
    expect(
      chartData().barGroups.last.barRods.map((rod) => rod.toY),
      unorderedEquals([90, 80]),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'primary menus and sidebar filters lead to a configured practice',
    (tester) async {
      final backend = FakeAudioBackend();
      final controller = _Controller(backend);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1360, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() async {
        controller.dispose();
        await backend.dispose();
      });
      await tester.pumpWidget(
        ShadApp(
          theme: rhythmComponentTheme,
          materialThemeBuilder: rhythmMaterialTheme,
          home: HomePage(controller: controller),
        ),
      );
      await tester.tap(find.byTooltip('练习'));
      await tester.pumpAndSettle();
      expect(find.text('全部练习'), findsOneWidget);
      expect(find.text('Legato / 换把'), findsOneWidget);
      expect(find.text('Legato / 三连音'), findsOneWidget);
      expect(controller.practiceLog.treeLoads, 1);
      final projectPane = find.byKey(const ValueKey('project-pane'));
      final left = tester.getRect(projectPane);
      await tester.dragFrom(
        left.centerRight + const Offset(5, 0),
        const Offset(55, 0),
      );
      await tester.pumpAndSettle();
      final adjustedLeft = tester.getSize(projectPane).width;
      expect(adjustedLeft, greaterThan(left.width));
      await tester.tap(find.byTooltip('收起项目栏'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('展开项目栏'));
      await tester.pumpAndSettle();
      expect(tester.getSize(projectPane).width, adjustedLeft);
      await tester.tap(find.byTooltip('日历'));
      await tester.pumpAndSettle();
      expect(find.byType(PracticeSidebarCalendar), findsOneWidget);
      await tester.tap(find.byTooltip('今日练习'));
      await tester.pumpAndSettle();
      expect(find.text('Legato / 换把'), findsOneWidget);
      expect(find.text('待练习 · 已练 0.0 分钟'), findsNWidgets(2));
      final now = DateTime.now();
      final anotherDate = DateTime(now.year, now.month, now.day == 1 ? 2 : 1);
      await tester.tap(
        find.descendant(
          of: find.byType(PracticeSidebarCalendar),
          matching: find.text('${anotherDate.day}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('这一天没有排定练习'), findsOneWidget);
      await tester.tap(find.text('回到今天'));
      await tester.pumpAndSettle();
      expect(find.text('Legato / 换把'), findsOneWidget);
      await tester.tap(find.byTooltip('练习'));
      await tester.pumpAndSettle();
      final tree = find.byType(PracticeTree);
      Finder inTree(String label) =>
          find.descendant(of: tree, matching: find.text(label));
      await tester.tap(inTree('Legato'));
      await tester.pumpAndSettle();
      expect(find.text('设置计划'), findsOneWidget);
      expect(find.text('添加练习谱例'), findsNothing);
      expect(find.text('练习条目'), findsOneWidget);
      await tester.tap(inTree('全部'));
      await tester.pumpAndSettle();
      expect(find.text('全部练习'), findsOneWidget);
      expect(find.text('Legato / 三连音'), findsOneWidget);

      await tester.tap(find.byTooltip('看板'));
      await tester.pumpAndSettle();
      final board = find.byType(PracticeBoard);
      final statusFilters = find.byType(PracticeSidebarStatuses);
      Finder inBoard(String label) =>
          find.descendant(of: board, matching: find.text(label));
      Finder inStatusFilters(String label) =>
          find.descendant(of: statusFilters, matching: find.text(label));
      expect(inBoard('进行中 · 2'), findsOneWidget);
      expect(inBoard('已归档 · 0'), findsOneWidget);
      await tester.tap(inStatusFilters('已归档'));
      await tester.pumpAndSettle();
      expect(inBoard('进行中 · 2'), findsNothing);
      expect(inBoard('换把'), findsNothing);
      await tester.tap(inStatusFilters('全部状态'));
      await tester.pumpAndSettle();
      await tester.tap(inBoard('换把'));
      await tester.pumpAndSettle();
      expect(find.text('设置计划'), findsOneWidget);
      expect(find.text('启用练习计划'), findsNothing);
      expect(find.text('练习历史与打卡'), findsNothing);
      await tester.tap(find.byTooltip('历史'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('练习历史与打卡'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(PracticeSidebarCalendar),
          matching: find.text('Legato / 换把'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('换把 · 练习历史'), findsOneWidget);
      expect(find.text('添加练习谱例'), findsNothing);
      await tester.tap(find.text('返回详情'));
      await tester.pumpAndSettle();
      expect(find.text('添加练习谱例'), findsOneWidget);
      await tester.tap(find.text('设置计划'));
      await tester.pumpAndSettle();
      expect(find.text('启用练习计划'), findsOneWidget);
      expect(find.text('单日计划'), findsOneWidget);
      expect(find.text('周计划'), findsOneWidget);
      expect(find.text('月计划'), findsOneWidget);
      expect(find.text('每日练习时长（分钟）'), findsOneWidget);
      expect(find.text('92'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(
        tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
        isFalse,
      );
      await tester.ensureVisible(find.widgetWithText(FilledButton, '进入练习'));
      await tester.tap(find.widgetWithText(FilledButton, '进入练习'));
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);
      expect(controller.practiceProject?.id, _project.id);
      expect(controller.practiceItem?.id, _item.id);
      expect(controller.metronome.value.bpm, 92);
      expect(controller.randomSilenceOn, isTrue);
      expect(controller.isCapturing.value, isFalse);
      await tester.tap(find.text('开始练习'));
      await tester.pumpAndSettle();
      expect(controller.isCapturing.value, isTrue);
      await tester.tap(find.text('停止录制'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(controller.settingsLocked, isFalse);
      controller.unsaved = false;

      await tester.tap(find.byTooltip('今日练习'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入练习队列'));
      await tester.pumpAndSettle();
      expect(find.textContaining('队列 1/2'), findsOneWidget);
      expect(controller.isCapturing.value, isFalse);
      await tester.tap(find.text('开始练习'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('停止录制'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      controller.unsaved = false;
      await tester.tap(find.text('下一项'));
      await tester.pumpAndSettle();
      expect(find.textContaining('队列 2/2'), findsOneWidget);
      expect(controller.practiceItem?.id, _other.id);
      expect(controller.metronome.value.bpm, 110);
      expect(controller.isCapturing.value, isFalse);
      await tester.tap(find.text('开始练习'));
      await tester.pumpAndSettle();
      expect(controller.isCapturing.value, isTrue);
      await tester.tap(find.text('停止录制'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tester.tap(find.text('返回今日练习'));
      await tester.pumpAndSettle();
      expect(find.text('进入练习队列'), findsOneWidget);

      await tester.tap(find.byTooltip('统计分析'));
      await tester.pumpAndSettle();
      expect(find.text('全局统计'), findsOneWidget);
      await tester.tap(find.byTooltip('历史'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<bool>),
          matching: find.text('录音历史'),
        ),
      );
      await tester.pumpAndSettle();
      final recording = find.textContaining('77 BPM');
      final movedItemRecording = find.textContaining('78 BPM');
      final otherRecording = find.textContaining('88 BPM');
      final unlinkedRecording = find.textContaining('65 BPM');
      final recordingsList = find.byKey(
        const ValueKey('recording-history-list'),
      );
      Finder inHistory(String label) =>
          find.descendant(of: recordingsList, matching: find.text(label));
      Finder inHistoryFilters(String label) => find.descendant(
        of: find.byType(PracticeSidebarCalendar),
        matching: find.text(label),
      );
      expect(recording, findsOneWidget);
      expect(inHistory('Legato / 换把'), findsOneWidget);
      expect(inHistory('旧项目 / 换把'), findsNothing);
      expect(inHistory('Legato / 三连音'), findsOneWidget);
      expect(inHistory('未关联条目'), findsNothing);
      expect(inHistory('快速开始'), findsOneWidget);
      await tester.tap(inHistoryFilters('快速开始'));
      await tester.pumpAndSettle();
      expect(unlinkedRecording, findsOneWidget);
      expect(find.textContaining('66 BPM'), findsOneWidget);
      expect(recording, findsNothing);
      await tester.tap(inHistoryFilters('Legato / 换把'));
      await tester.pumpAndSettle();
      expect(recording, findsOneWidget);
      expect(movedItemRecording, findsOneWidget);
      expect(otherRecording, findsNothing);
      expect(unlinkedRecording, findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(PracticeSidebarCalendar),
          matching: find.text('${anotherDate.day}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(recording, findsNothing);
      expect(find.text('当前条目在所选范围内暂无录音'), findsOneWidget);
      await tester.tap(find.text('全部日期'));
      await tester.pumpAndSettle();
      expect(recording, findsOneWidget);
      expect(otherRecording, findsNothing);
      await tester.tap(inHistoryFilters('全部条目'));
      await tester.pumpAndSettle();
      expect(otherRecording, findsOneWidget);
      expect(unlinkedRecording, findsOneWidget);
      await tester.tap(recording);
      await tester.pumpAndSettle();
      expect(controller.openedHistory?.bpm, 77);
      // Each visit refreshes the cloud recording list.
      expect(controller.historyLoads, 2);

      controller.unsaved = false;
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('workspace-navigation')),
          matching: find.byTooltip('快速开始'),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.practiceProject?.id, quickStartProject.id);
      expect(controller.practiceItem?.id, quickStartItem.id);
      expect(controller.isCapturing.value, isFalse);
      expect(find.byKey(const Key('wave-canvas')), findsOneWidget);
      expect(find.text('上传谱面'), findsNothing);
      await tester.tap(find.byTooltip('谱面'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wave-canvas')), findsNothing);
      expect(find.text('上传谱面'), findsOneWidget);
      expect(find.byTooltip('同时显示'), findsNothing);
      await tester.tap(find.byTooltip('波形'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wave-canvas')), findsOneWidget);
      expect(find.text('上传谱面'), findsNothing);
      expect(find.byTooltip('实时练习'), findsNothing);
      await tester.tap(find.byTooltip('练习'));
      await tester.pumpAndSettle();
      await tester.tap(inTree('快速开始'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('练习历史'));
      await tester.pumpAndSettle();
      expect(find.text('快速开始 · 练习历史'), findsOneWidget);
      await tester.tap(inHistoryFilters('Legato / 三连音'));
      await tester.pumpAndSettle();
      expect(find.text('三连音 · 练习历史'), findsOneWidget);
      await tester.tap(find.text('返回详情'));
      await tester.pumpAndSettle();
      await tester.tap(inTree('Legato'));
      await tester.pumpAndSettle();
      final itemRow = tester.getCenter(inTree('换把'));
      await tester.dragFrom(itemRow, Offset(700, 200) - itemRow);
      await tester.pumpAndSettle();
      expect(controller.practiceLog.moveDestination?.id, standalonePractice.id);
      expect(tester.takeException(), isNull);
    },
  );
}
