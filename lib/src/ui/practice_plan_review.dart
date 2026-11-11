import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/practice_plan.dart';
import '../services/global_practice_data.dart';
import '../services/practice_plan_execution.dart';
import '../services/practice_quality.dart';
import '../services/practice_recommendation_report.dart';
import '../services/practice_weekly_achievement.dart';

class PracticePlanReview extends StatelessWidget {
  const PracticePlanReview({
    super.key,
    required this.entries,
    required this.range,
    required this.today,
    this.generatedHistory,
  });

  final Iterable<GlobalPracticeEntry> entries;
  final DateTimeRange range;
  final DateTime today;
  final Future<GeneratedPracticeHistory>? generatedHistory;

  @override
  Widget build(BuildContext context) {
    final outcomes = [
      for (final entry in entries)
        (
          entry: entry,
          counts: weeklyPlanOutcomes(
            [?entry.weeklyPlan],
            start: range.start,
            end: range.end,
            today: today,
          ),
        ),
    ];
    final active = outcomes.where((row) => row.counts.isNotEmpty).toList();

    final groups = [
      for (final (index, row) in active.indexed)
        BarChartGroupData(x: index, barRods: [_rod(row.counts)]),
    ];
    final interval = math
        .max(
          1,
          (groups.fold(
                    0.0,
                    (max, group) => math.max(max, group.barRods.single.toY),
                  ) /
                  4)
              .ceil(),
        )
        .toDouble();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('周计划复盘 · 计划日', style: Theme.of(context).textTheme.titleMedium),
            const Text('按对应日期的计划版本计算。历史无版本记录时使用可读计划，单日计划覆盖的日期从周统计中排除。'),
            const SizedBox(height: 12),
            if (active.isEmpty)
              const Text('所选条目在此日期范围内无生效周计划。')
            else
              LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: math.max(constraints.maxWidth, 76.0 * active.length),
                    height: 200,
                    child: BarChart(
                      BarChartData(
                        minY: 0,
                        barGroups: groups,
                        borderData: FlBorderData(show: false),
                        gridData: const FlGridData(drawVerticalLine: false),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(),
                          rightTitles: const AxisTitles(),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 40,
                              interval: interval,
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 25,
                              getTitlesWidget: (value, meta) => SideTitleWidget(
                                meta: meta,
                                child: Text('${value.toInt() + 1}'),
                              ),
                            ),
                          ),
                        ),
                        barTouchData: BarTouchData(
                          touchTooltipData: BarTouchTooltipData(
                            fitInsideHorizontally: true,
                            fitInsideVertically: true,
                            getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                              '${active[group.x].entry.label}\n${rod.toY.toInt()} 个计划日',
                              const TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                      duration: Duration.zero,
                    ),
                  ),
                ),
              ),
            Wrap(
              spacing: 12,
              children: [
                for (final reason in PracticePlanOutcome.values)
                  if (active.any((row) => row.counts.containsKey(reason)))
                    Text(
                      '● ${reason.label}',
                      style: TextStyle(color: _colors[reason.index]),
                    ),
              ],
            ),
            for (final (index, row) in active.indexed)
              ListTile(
                dense: true,
                title: Text('${index + 1}. ${row.entry.label}'),
                subtitle: Text(
                  [
                    for (final reason in PracticePlanOutcome.values)
                      if (row.counts[reason] case final days?)
                        '${reason.label} $days 天',
                  ].join(' · '),
                ),
              ),
            for (final row in outcomes.where(
              (row) => row.counts.isEmpty && active.isNotEmpty,
            ))
              ListTile(
                dense: true,
                title: Text(row.entry.label),
                subtitle: const Text('无生效周计划'),
              ),
            for (final entry in entries) ..._executionRows(entry),
            if (generatedHistory != null)
              FutureBuilder(
                future: generatedHistory,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Text('无法读取计划推荐记录。');
                  }
                  final history = snapshot.data;
                  if (history == null) return const LinearProgressIndicator();
                  return _recommendations(context, history);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _recommendations(
    BuildContext context,
    GeneratedPracticeHistory history,
  ) {
    final results = [
      for (final entry in entries)
        (
          entry: entry,
          report: PracticeRecommendationReport(
            entry,
            history,
            start: range.start,
            end: range.end,
            today: today,
          ),
        ),
    ].where((row) => row.report.accepted + row.report.omitted > 0);
    return ExpansionTile(
      title: const Text('计划推荐表现'),
      subtitle: const Text('按已确认草案和关联轮次计算'),
      children: [
        if (results.isEmpty) const ListTile(title: Text('此范围内暂无已确认的推荐任务。')),
        for (final (:entry, :report) in results)
          ListTile(
            title: Text(entry.label),
            subtitle: Text(
              [
                '采纳 ${report.accepted} 项 · 修改 ${report.edited} 项 · 从草案移除 ${report.omitted} 项',
                '完成 ${report.completed} · 已开始 ${report.started} · 未开始 ${report.notStarted} · 跳过 ${report.skipped} · 待执行 ${report.scheduled} · 改练 ${report.changed}',
                '计划 ${report.plannedMinutes} 分钟 · 实练 ${report.actualMinutes.toStringAsFixed(1)} 分钟',
                if (report.nextDayTests > 0)
                  '隔日复测 ${report.nextDayPassed}/${report.nextDayTests} 轮达标'
                else
                  '暂无同条件隔日复测',
                if (report.reachedGoal)
                  '达到目标 BPM 用了 ${report.roundsBeforeGoal} 轮测评'
                else if (report.roundsBeforeGoal > 0)
                  '已测评 ${report.roundsBeforeGoal} 轮，目标 BPM 待验证',
                '连续降档 ${report.repeatedBackoffs} 次',
              ].join('\n'),
            ),
          ),
      ],
    );
  }

  Iterable<Widget> _executionRows(GlobalPracticeEntry entry) sync* {
    final reports = PracticePlanExecution(
      entry.sessions.where((session) {
        final day = practiceSessionDay(session);
        return !day.isBefore(range.start) && !day.isAfter(range.end);
      }),
    ).tasks.toList();
    if (reports.isEmpty) return;
    yield ExpansionTile(
      title: Text('${entry.label} · 任务执行'),
      subtitle: Text('${reports.length} 个有计划快照的任务日'),
      children: [
        for (final task in reports)
          ListTile(
            title: Text(
              '${practiceDateKey(task.date)} · ${task.plan.method.label} · ${task.report.canCheckIn ? '已达标' : '未达标'}',
            ),
            subtitle: Text(
              '计划 ${task.plan.dailyMinutes} 分钟 · 实练 ${(task.report.durationMs / 60000).toStringAsFixed(1)} 分钟'
              '\n计划 ${task.plan.bpm} BPM · 实际最高 ${task.peakBpm.toStringAsFixed(1)} BPM · ${task.report.sessions.length} 轮'
              '\n${task.changedRounds > 0 ? '改练 ${task.changedRounds} 轮 · ' : ''}'
              '准时率 ${task.report.accuracy?.toStringAsFixed(1) ?? '缺数据'} · 目标 ${task.plan.accuracyGoal}%',
            ),
          ),
      ],
    );
  }

  BarChartRodData _rod(Map<PracticePlanOutcome, int> counts) {
    var height = 0.0;
    final stacks = <BarChartRodStackItem>[];
    for (final reason in PracticePlanOutcome.values) {
      if (counts[reason] case final days?) {
        stacks.add(
          BarChartRodStackItem(height, height + days, _colors[reason.index]),
        );
        height += days;
      }
    }
    return BarChartRodData(
      toY: height,
      width: 22,
      borderRadius: BorderRadius.zero,
      rodStackItems: stacks,
    );
  }

  static const _colors = [
    Color(0xff26734b),
    Color(0xff575e6a),
    Color(0xff4f567e),
    Color(0xff9b5d19),
    Color(0xff7134a0),
    Color(0xffab3c3c),
    Color(0xff326997),
    Color(0xff735840),
  ];
}
