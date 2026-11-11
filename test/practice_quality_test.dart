import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/services/global_practice_data.dart';
import 'package:rhythm_cop/src/services/practice_log.dart';
import 'package:rhythm_cop/src/services/practice_quality.dart';
import 'package:rhythm_cop/src/ui/global_practice_statistics.dart';

void main() {
  final today = DateUtils.dateOnly(DateTime.now());

  PracticeSession oldRound({int? onTime, bool ramp = false}) =>
      PracticeSession.fromJson({
        'endedAt': today.toIso8601String(),
        'durationMs': 4000,
        'bpm': 90,
        'subdivision': 'quarter',
        'toleranceMs': 20,
        'calibrationMs': 0,
        'beatsPerBar': 4,
        'beatUnit': 4,
        'currentBpm': 90,
        'targetBpm': 120,
        if (ramp) 'method': 'ramp',
        if (onTime != null)
          'timing': {
            'total': 4,
            'onTime': onTime,
            'early': 4 - onTime,
            'late': 0,
            'bestCombo': 0,
          },
      });

  test('legacy constant speed keeps 0%; legacy ramp stays unallocated', () {
    final ramp = oldRound(onTime: 2, ramp: true);
    final quality = PracticeQuality([oldRound(onTime: 0), ramp, oldRound()]);
    expect(quality.byBpm[90]!.timing.accuracy, 0);
    expect(quality.byBpm[90]!.sparse, isTrue);
    expect(quality.byDay[today]!.timing.offsetCount, 0);
    expect(quality.unallocated, [ramp]);
    expect(quality.incomplete, 1);
  });

  PracticeSession binnedRound() {
    final data = oldRound(onTime: 4).toJson();
    data['timing'] = {
      'total': 16,
      'onTime': 8,
      'early': 8,
      'late': 0,
      'bestCombo': 8,
    };
    data['timingByBpm'] = {
      '90': {
        'total': 8,
        'onTime': 0,
        'early': 8,
        'late': 0,
        'sumMs': -880,
        'sumAbsoluteMs': 880,
        'bins': {'-11': 8},
      },
      '95': {
        'total': 8,
        'onTime': 8,
        'early': 2,
        'late': 2,
        'sumMs': 0,
        'sumAbsoluteMs': 40,
        'bins': {'-1': 2, '0': 4, '1': 2},
      },
    };
    return PracticeSession.fromJson(data);
  }

  test('stored tempo bins retain counts and tail bounds', () {
    final session = binnedRound();
    final quality = PracticeQuality([session], stabilityBpm: 90);
    expect(quality.byBpm[90]!.timing.accuracy, 0);
    expect(quality.byBpm[95]!.timing.accuracy, 100);
    final tail = PracticeStability(quality.byDay[today]!.timing);
    expect(tail.iqr, isNull);
    expect(tail.median, '≤−105 ms');
    expect(tail.absoluteP90, '≥105 ms');
    expect(tail.tailCount, 8);
    final combined = PracticeStability(
      PracticeQuality([session]).byDay[today]!.timing,
    );
    expect(combined.iqrBoundary, '≥100 ms');
    expect(PracticeStability(quality.byBpm[95]!.timing).iqr, 10);
  });

  testWidgets(
    'quality tabs share a chart and preserve date and tab on scope change',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final a = GlobalPracticeEntry(
        id: ('project', 'a'),
        label: '条目 A',
        sessions: [oldRound(onTime: 0), oldRound(onTime: 1, ramp: true)],
      );
      final b = GlobalPracticeEntry(
        id: ('project', 'b'),
        label: '条目 B',
        sessions: [oldRound(onTime: 4), oldRound()],
      );
      Future<void> render(
        List<GlobalPracticeEntry> entries,
        (String?, String?) scope,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GlobalPracticeStatistics(
                entries: Future.value(entries),
                scope: scope,
                title: '练习统计',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await render([a, b], (null, null));
      await tester.tap(find.text('近 7 天'));
      await tester.tap(find.widgetWithText(Tab, '稳定性'));
      await tester.pumpAndSettle();
      expect(find.text('暂无可绘制的稳定性数据。'), findsOneWidget);
      expect(find.textContaining('旧提速记录 1 轮'), findsOneWidget);
      expect(find.textContaining('检测不完整 1 轮'), findsOneWidget);
      await tester.tap(find.widgetWithText(Tab, '速度 × 精度'));
      await tester.pumpAndSettle();
      final chart = find.byType(LineChart);
      expect(chart, findsOneWidget);
      expect(
        tester
            .widget<LineChart>(chart)
            .data
            .lineBarsData
            .map((line) => line.spots.single.y),
        unorderedEquals([0, 100]),
      );
      await render([a], a.id);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '近 7 天'))
            .selected,
        isTrue,
      );
      expect(
        tester.widget<LineChart>(chart).data.lineBarsData.single.spots.single.y,
        0,
      );
    },
  );
  testWidgets('stability switches to dots for more than four entries', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final entries = [
      for (var i = 0; i < 5; i++)
        GlobalPracticeEntry(
          id: ('project', '$i'),
          label: '条目 $i',
          sessions: [binnedRound()],
        ),
    ];
    Future<void> render(int count) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GlobalPracticeStatistics(
              entries: Future.value(entries.take(count).toList()),
              scope: (null, null),
              title: '统计',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await render(4);
    await tester.tap(find.widgetWithText(Tab, '稳定性'));
    await tester.pumpAndSettle();
    final speed = find.byWidgetPredicate((w) => w is DropdownButton<double>);
    await tester.tap(speed);
    await tester.pumpAndSettle();
    await tester.tap(find.text('95 BPM').last);
    await tester.pumpAndSettle();
    final chart = find.byType(LineChart);
    final lines = tester.widget<LineChart>(chart).data.lineBarsData;
    expect(lines, hasLength(4));
    expect(lines.every((line) => line.color != Colors.transparent), isTrue);
    await render(5);
    final dots = tester.widget<LineChart>(chart).data.lineBarsData;
    expect(dots, hasLength(5));
    expect(dots.every((line) => line.color == Colors.transparent), isTrue);
  });
}
