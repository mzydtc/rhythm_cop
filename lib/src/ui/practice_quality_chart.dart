import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/practice_plan.dart';
import '../services/global_practice_data.dart';
import '../services/practice_log.dart';
import '../services/practice_comparison.dart';
import '../services/practice_forecast.dart';
import '../services/practice_quality.dart';
import '../services/practice_speed_assessment.dart';
import '../services/recording_history.dart';
import 'practice_timing_analysis.dart';

typedef _Point = ({
  GlobalPracticeEntry entry,
  double x,
  double? y,
  QualitySample sample,
});

class PracticeQualityChart extends StatelessWidget {
  const PracticeQualityChart({
    super.key,
    required this.range,
    required this.entries,
    required this.colors,
    required this.stability,
    required this.condition,
    required this.method,
    required this.stabilityBpm,
    required this.onCondition,
    required this.onMethod,
    required this.onBpm,
    this.listRecordings,
    this.onOpenRecording,
  });

  final DateTimeRange range;
  final Map<GlobalPracticeEntry, List<PracticeSession>> entries;
  final Map<GlobalPracticeEntry, Color> colors;
  final bool stability;
  final PracticeScoringCondition? condition;
  final String? method;
  final double? stabilityBpm;
  final ValueChanged<PracticeScoringCondition?> onCondition;
  final ValueChanged<String?> onMethod;
  final ValueChanged<double?> onBpm;
  final Future<List<RecordingEntry>> Function()? listRecordings;
  final ValueChanged<RecordingEntry>? onOpenRecording;

  int _dayIndex(DateTime day) => DateTime.utc(day.year, day.month, day.day)
      .difference(
        DateTime.utc(range.start.year, range.start.month, range.start.day),
      )
      .inDays;

  String _xLabel(double x) => stability
      ? practiceDateKey(DateUtils.addDaysToDate(range.start, x.toInt()))
      : '${_number(x)} BPM';

  @override
  Widget build(BuildContext context) {
    final sessions = entries.values.expand((sessions) => sessions);
    final conditions = {?condition, ...sessions.map(scoringCondition)};
    final methods = {
      ?method,
      ...sessions.map((session) => session.method?.name ?? 'unknown'),
    };
    final summaries = {
      for (final MapEntry(:key, :value) in entries.entries)
        key: PracticeQuality(
          value.where(
            (s) =>
                (condition == null || scoringCondition(s) == condition) &&
                matchesPracticeMethod(s, method),
          ),
          stabilityBpm: stabilityBpm,
        ),
    };
    final speeds = {
      ?stabilityBpm,
      for (final summary in summaries.values) ...summary.byBpm.keys,
    }.toList()..sort();
    final points = <_Point>[
      for (final MapEntry(key: entry, value: summary) in summaries.entries)
        if (stability)
          for (final MapEntry(key: day, value: sample) in summary.byDay.entries)
            (
              entry: entry,
              x: _dayIndex(day).toDouble(),
              y: sample.stability.iqr,
              sample: sample,
            )
        else
          for (final MapEntry(key: bpm, value: sample) in summary.byBpm.entries)
            (entry: entry, x: bpm, y: sample.timing.accuracy, sample: sample),
    ]..sort((a, b) => a.x.compareTo(b.x));
    final plotted = points.where((p) => p.y != null).toList();
    final missing = points.where((p) => p.y == null).toList();
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              stability ? '每日稳定性 · 四分位距（ms）' : '速度 × 精度 · 准时率（%）',
              style: text.titleMedium,
            ),
            Text(
              stability
                  ? '四分位距越小，击弦偏差越集中。每日至少需要 ${PracticeStability.minimumOffsets} 个匹配偏差，历史分箱结果为近似值。'
                  : '按实际 BPM 汇总准时数 ÷ 评分数。空心点表示少于 32 个评分事件、3 轮或 2 天。',
            ),
            Wrap(
              spacing: 12,
              children: [
                _filter(
                  '评分条件',
                  condition,
                  conditions,
                  practiceScoringConditionLabel,
                  onCondition,
                ),
                _filter('练习方式', method, methods, practiceMethodLabel, onMethod),
                if (stability)
                  _filter(
                    '速度',
                    stabilityBpm,
                    speeds,
                    (bpm) => '${_number(bpm)} BPM',
                    onBpm,
                  ),
              ],
            ),
            if ((condition == null && conditions.length > 1) ||
                (method == null && methods.length > 1) ||
                (stability && stabilityBpm == null && speeds.length > 1))
              const Text('当前为混合条件概览。可筛选相同条件再比较。'),
            const SizedBox(height: 12),
            if (plotted.isEmpty)
              Text(stability ? '暂无可绘制的稳定性数据。' : '暂无可按 BPM 分档的评分数据。')
            else
              _chart(context, plotted),
            for (final MapEntry(key: entry, value: summary)
                in summaries.entries)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.circle, color: colors[entry], size: 12),
                title: Text(entry.label),
                subtitle: Text(
                  [
                    _coverage(summary),
                    if (!stability) ..._speedEvidence(entry, summary),
                  ].join('\n'),
                ),
                onTap: summary.unallocated.isEmpty
                    ? null
                    : () => _showRounds(
                        context,
                        entry.label,
                        (dialog, recordings) => [
                          for (final s in summary.unallocated)
                            _round(dialog, s, null, recordings[s.recordingId]),
                        ],
                      ),
              ),
            if (!stability)
              for (final MapEntry(key: entry, value: quality)
                  in summaries.entries)
                _comparisons(entry, quality),
            if (missing.isNotEmpty)
              ExpansionTile(
                title: Text('未绘制的日期和条目（${missing.length}）'),
                children: [
                  for (final p in missing)
                    ListTile(
                      title: Text('${_xLabel(p.x)} · ${p.entry.label}'),
                      subtitle: Text(_sampleLabel(p.sample)),
                      onTap: () => _details(context, [p]),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _filter<T>(
    String label,
    T? value,
    Iterable<T> options,
    String Function(T) display,
    ValueChanged<T?> onChanged,
  ) => SizedBox(
    width: 260,
    child: DropdownButton<T>(
      isExpanded: true,
      value: value,
      items: [
        DropdownMenuItem<T>(child: Text('全部$label')),
        for (final option in options)
          DropdownMenuItem(
            value: option,
            child: Text(display(option), overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    ),
  );

  Widget _chart(BuildContext context, List<_Point> points) {
    final series = <GlobalPracticeEntry, List<_Point>>{};
    for (final p in points) {
      (series[p.entry] ??= []).add(p);
    }
    final ordered = series.values.toList();
    final sparsePoints = <(GlobalPracticeEntry, double)>{
      if (!stability)
        for (final p in points)
          if (p.sample.sparse) (p.entry, p.x),
    };
    final connect = stability && entries.length <= 4;
    final lastDay = _dayIndex(range.end).toDouble();
    final first = points.first.x;
    final last = points.last.x;
    final xStep = stability
        ? math.max(1, (lastDay / 5).ceil()).toDouble()
        : math.max(1, ((last - first) / 5).ceil()).toDouble();
    final padding = stability ? .35 : math.max(1.0, (last - first) * .04);
    final chartSpots = [
      for (final group in ordered)
        [
          for (final (index, p) in group.indexed) ...[
            if (connect && index > 0 && p.x - group[index - 1].x > 1)
              FlSpot.nullSpot,
            FlSpot(p.x, p.y!),
          ],
        ],
    ];
    return SizedBox(
      height: 240,
      child: LineChart(
        LineChartData(
          minX: stability ? -padding : first - padding,
          maxX: (stability ? lastDay : last) + padding,
          minY: 0,
          maxY: stability
              ? math.max(10, points.map((p) => p.y!).reduce(math.max) * 1.12)
              : 100,
          borderData: FlBorderData(show: false),
          gridData: const FlGridData(drawVerticalLine: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 40,
                interval: stability ? null : 25,
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 28,
                interval: xStep,
                minIncluded: false,
                maxIncluded: false,
                getTitlesWidget: (value, meta) {
                  final day = DateUtils.addDaysToDate(
                    range.start,
                    value.toInt(),
                  );
                  return SideTitleWidget(
                    meta: meta,
                    fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
                    child: Text(
                      stability ? '${day.month}/${day.day}' : _number(value),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  );
                },
              ),
            ),
          ),
          lineBarsData: [
            for (final (index, group) in ordered.indexed)
              LineChartBarData(
                spots: chartSpots[index],
                color: connect ? colors[group.first.entry] : Colors.transparent,
                barWidth: 2,
                dotData: FlDotData(
                  getDotPainter: (spot, _, _, _) {
                    final color = colors[group.first.entry]!;
                    final sparse = sparsePoints.contains((
                      group.first.entry,
                      spot.x,
                    ));
                    return FlDotCirclePainter(
                      radius: connect ? 4 : 3.5,
                      color: sparse
                          ? Theme.of(context).colorScheme.surface
                          : color,
                      strokeWidth: sparse ? 2 : 0,
                      strokeColor: color,
                    );
                  },
                ),
              ),
          ],
          lineTouchData: LineTouchData(
            distanceCalculator: (a, b) => (a - b).distance,
            touchSpotThreshold: 12,
            touchCallback: (event, response) {
              final touched = response?.lineBarSpots?.firstOrNull;
              if (event is FlTapUpEvent && touched != null) {
                _details(
                  context,
                  points.where((p) => p.x == touched.x).toList(),
                );
              }
            },
            touchTooltipData: LineTouchTooltipData(
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItems: (spots) => [
                for (final (index, spot) in spots.indexed)
                  if (index > 2)
                    null
                  else
                    LineTooltipItem(
                      '${ordered[spot.barIndex].first.entry.label}\n${_xLabel(spot.x)} · ${_number(spot.y)}${stability ? ' ms' : '%'}',
                      const TextStyle(color: Colors.white),
                    ),
              ],
            ),
          ),
        ),
        duration: Duration.zero,
      ),
    );
  }

  Widget _comparisons(GlobalPracticeEntry entry, PracticeQuality quality) {
    final rounds = quality.byBpm.values
        .expand((sample) => sample.rounds.keys)
        .toSet();
    final assessment = PracticeComparisonSummary(rounds);
    final forecast = PracticeForecast(rounds);
    final methods = practiceMethodComparisons(quality).toList();
    return ExpansionTile(
      title: Text('${entry.label} · 测评复盘'),
      children: [
        ListTile(
          title: const Text('日内变化'),
          subtitle: Text(_pairs(assessment.sameDay)),
        ),
        ListTile(
          title: const Text('隔日保持'),
          subtitle: Text(_pairs(assessment.overnight)),
        ),
        ListTile(
          title: const Text('相邻速度迁移'),
          subtitle: Text(
            assessment.adjacentTransfers == 0
                ? '暂无同条件相邻速度测评'
                : '前一档通过后，相邻档 ${assessment.transfersPassed}/${assessment.adjacentTransfers} 次通过',
          ),
        ),
        ListTile(
          title: const Text('下次达标概率'),
          subtitle: Text(
            forecast.results.isEmpty
                ? '同条件跨天测评不足，或按日期留出验证尚未优于基线。'
                : '每档每天取首个合格测评，按日期留出验证，区间为 95% Wilson 区间。',
          ),
        ),
        for (final result in forecast.results)
          ListTile(
            title: Text(
              '目标 ${result.goal}% · ${practiceScoringConditionLabel(result.condition)}',
            ),
            subtitle: Text(
              [
                '留出 ${result.validationDays} 天 / ${result.validationRounds} 轮 · '
                    'Brier ${result.brier.toStringAsFixed(3)}（基线 ${result.baselineBrier.toStringAsFixed(3)}）',
                for (final item in result.forecasts)
                  '${_number(item.bpm)} BPM · ${(item.probability * 100).toStringAsFixed(0)}%'
                      '（${(item.lower * 100).toStringAsFixed(0)}–${(item.upper * 100).toStringAsFixed(0)}%）· ${item.days} 天',
              ].join('\n'),
            ),
          ),
        for (final comparison in methods)
          ListTile(
            title: Text('${_number(comparison.bpm)} BPM · 普通记录练法对比'),
            subtitle: Text(
              [
                practiceScoringConditionLabel(comparison.condition),
                for (final method in comparison.methods)
                  '${method.method.label} ${(100 * method.onTime / method.hits).toStringAsFixed(1)}% · ${method.rounds} 轮 · ${method.hits} 个评分事件',
              ].join('\n'),
            ),
          ),
        for (final MapEntry(key: cohort, value: samples)
            in assessment.methods.entries)
          if (samples.length > 1)
            ListTile(
              title: Text('${_number(cohort.bpm)} BPM · 配对测评练法对比'),
              subtitle: Text(
                [
                  '同评分条件、起点在同一 10 个百分点区间、练习时长在同一 5 分钟区间',
                  for (final MapEntry(key: method, value: sample)
                      in samples.entries)
                    '${method.label} · ${_pairs(sample)}',
                ].join('\n'),
              ),
            ),
      ],
    );
  }

  String _pairs(PracticeAssessmentPairs sample) {
    if (sample.pairs == 0) return '暂无同条件成对测评';
    return '${sample.pairs} 对 · 准时率平均变化 ${(sample.accuracyChange / sample.pairs).toStringAsFixed(1)} 个百分点'
        ' · 两次达标 ${sample.bothPass} 对 · 达标后回落 ${sample.regressions} 对'
        '${sample.offsetPairs == 0 ? '' : ' · 平均绝对偏差变化 ${(sample.absoluteErrorChange / sample.offsetPairs).toStringAsFixed(1)} ms'}';
  }

  Iterable<String> _speedEvidence(
    GlobalPracticeEntry entry,
    PracticeQuality quality,
  ) sync* {
    final goal =
        entry.weeklyPlan?.agenda.planFor(range.end)?.accuracyGoal ?? 90;
    final assessment = PracticeSpeedAssessment(quality, ordinaryGoal: goal);
    if (assessment.verifiedBpm case final verified?) {
      final latest = practiceDateKey(verified.latest.toLocal());
      final relevant =
          quality.byBpm[verified.bpm]!.rounds.keys
              .where(
                (round) =>
                    round.scoringTrace?.assessmentGoal == verified.goal &&
                    scoringCondition(round) == verified.condition,
              )
              .toList()
            ..sort((a, b) => b.endedAt.compareTo(a.endedAt));
      final gap = relevant.first.targetBpm - verified.bpm;
      yield '练稳 ${_number(verified.bpm)} BPM · 目标差 ${_number(gap)} BPM · 最近通过 $latest';
      yield _evidence(verified);
    }
    if (assessment.observedBpm case final observed?) {
      yield '观察到达标 ${_number(observed.bpm)} BPM · ${_evidence(observed)}';
    }
    if (assessment.retestBpm case final retest?) {
      if (assessment.verifiedBpm?.bpm != retest.bpm) {
        yield '候选复测 ${_number(retest.bpm)} BPM · ${_evidence(retest)}';
      }
    } else if (quality.byBpm.isNotEmpty) {
      yield '待测评 · 以熟悉速度录制一轮至少 32 个评分事件的定速练习';
    }
    final speeds = quality.byBpm.keys.toList()..sort();
    for (var i = 1; i < speeds.length; i++) {
      final lower = quality.byBpm[speeds[i - 1]]!;
      final higher = quality.byBpm[speeds[i]]!;
      final conditions = {
        for (final sample in [lower, higher])
          for (final round in sample.rounds.keys)
            (scoringCondition(round), round.method),
      };
      if (conditions.length != 1 || conditions.single.$1.scoreMode == null) {
        continue;
      }
      final delta = higher.timing.accuracy! - lower.timing.accuracy!;
      final lowerSpread = lower.stability.iqr;
      final higherSpread = higher.stability.iqr;
      final lowerP90 = lower.stability.absoluteP90Value;
      final higherP90 = higher.stability.absoluteP90Value;
      final lowerMiss = lower.missPercent;
      final higherMiss = higher.missPercent;
      yield '${_number(speeds[i - 1])} → ${_number(speeds[i])} BPM · 准时率变化 ${delta.toStringAsFixed(1)} 个百分点'
          '${lowerSpread == null || higherSpread == null ? '' : ' · 四分位距变化 ${(higherSpread - lowerSpread).toStringAsFixed(1)} ms'}'
          '${lowerP90 == null || higherP90 == null ? '' : ' · 绝对偏差 P90 变化 ${(higherP90 - lowerP90).toStringAsFixed(1)} ms'}'
          '${lowerMiss == null || higherMiss == null ? '' : ' · 漏弹率变化 ${(higherMiss - lowerMiss).toStringAsFixed(1)} 个百分点'}'
          '${lower.sparse || higher.sparse ? ' · 样本不足' : ''}';
    }
  }

  String _evidence(PracticeTempoEvidence evidence) =>
      '目标 ${evidence.goal}% · ${evidence.rounds} 轮 / ${evidence.days} 天 · ${practiceScoringConditionLabel(evidence.condition)}';

  String _coverage(PracticeQuality summary) {
    final scored = summary.byBpm.values.fold(
      0,
      (sum, s) => sum + s.timing.total,
    );
    final offsets = summary.byBpm.values.fold(
      0,
      (sum, s) => sum + s.timing.offsetCount,
    );
    final legacy = summary.unallocated.length;
    final scoredRounds = summary.byBpm.values
        .expand((s) => s.rounds.keys)
        .toSet();
    final offsetRounds = {
      for (final sample in summary.byBpm.values)
        for (final MapEntry(:key, :value) in sample.rounds.entries)
          if (value.offsetCount > 0) key,
    };
    return [
      if (scored == 0 &&
          legacy == 0 &&
          summary.incomplete == 0 &&
          summary.empty == 0)
        '此筛选范围内无练习',
      if (scoredRounds.isNotEmpty || legacy > 0 || summary.empty > 0)
        '完整检测 ${scoredRounds.length + legacy + summary.empty} 轮',
      if (scored > 0)
        '评分 $scored 次 · 匹配偏差 $offsets 个（${offsetRounds.length} 轮）',
      if (scored > 0 && offsets == 0) '缺少毫秒级偏差',
      if (summary.incomplete > 0) '检测不完整 ${summary.incomplete} 轮',
      if (summary.empty > 0) '无评分事件 ${summary.empty} 轮',
      if (legacy > 0) '旧提速记录 $legacy 轮缺少分档，点击查看整轮成绩',
    ].join(' · ');
  }

  String _sampleLabel(QualitySample sample) {
    final timing = sample.timing;
    final coverage =
        '${timing.total} 个评分事件 · ${sample.rounds.length} 轮 · ${sample.days.length} 天';
    if (!stability) {
      return '${timing.accuracy!.toStringAsFixed(1)}% · $coverage'
          '${sample.sparse ? ' · 样本不足' : ''}';
    }
    final data = sample.stability;
    final counts = '${data.count} 个匹配偏差 · $coverage';
    if (data.count == 0) return '缺少毫秒级偏差 · $counts';
    if (!data.hasEnough) return '样本不足 · $counts';
    final tolerances = sample.rounds.keys
        .map((round) => round.settings.toleranceMs)
        .toSet();
    final outside = tolerances.length == 1
        ? data.outside(tolerances.single)
        : null;
    final outLabel = outside == null
        ? ''
        : '\n偏早超差 ${outside.bounded ? '≥' : ''}${(100 * outside.early / data.count).toStringAsFixed(1)}%'
              ' · 偏晚超差 ${outside.bounded ? '≥' : ''}${(100 * outside.late / data.count).toStringAsFixed(1)}%';
    final iqr = data.iqr;
    final iqrLabel = iqr == null
        ? data.iqrBoundary ?? '四分位数同落尾箱'
        : '${data.isExact ? '' : '约 '}${iqr.toStringAsFixed(1)} ms';
    return '四分位距 $iqrLabel · 中位数 ${data.median} · 绝对偏差 P90 ${data.absoluteP90}'
        '\n平均绝对偏差 ${timing.meanAbsoluteMs.toStringAsFixed(1)} ms · 尾箱 ${data.tailCount}/${data.count} · $counts$outLabel';
  }

  Widget _round(
    BuildContext dialog,
    PracticeSession session,
    double? accuracy,
    RecordingEntry? recording,
  ) => ListTile(
    dense: true,
    title: Text(
      '${session.endedAt.toLocal().toString().substring(0, 16)} · '
      '${(accuracy ?? session.timing!.accuracyPercent).toStringAsFixed(1)}%',
    ),
    subtitle: Text(practiceScoringConditionLabel(scoringCondition(session))),
    trailing: recording == null || onOpenRecording == null
        ? null
        : IconButton(
            tooltip: '打开录音',
            icon: const Icon(Icons.play_arrow),
            onPressed: () {
              Navigator.pop(dialog);
              onOpenRecording!(recording);
            },
          ),
  );

  void _details(BuildContext context, List<_Point> points) {
    _showRounds(
      context,
      _xLabel(points.first.x),
      (dialog, recordings) => [
        for (final p in points) ...[
          ListTile(
            title: Text(p.entry.label),
            subtitle: Text(_sampleLabel(p.sample)),
          ),
          if (p.sample.timing.offsetCount > 0)
            ExpansionTile(
              title: const Text('偏差分布'),
              children: [PracticeOffsetDistribution(p.sample.timing)],
            ),
          for (final MapEntry(key: round, value: result)
              in p.sample.rounds.entries)
            _round(
              dialog,
              round,
              result.accuracy,
              recordings[round.recordingId],
            ),
        ],
      ],
    );
  }

  void _showRounds(
    BuildContext context,
    String title,
    List<Widget> Function(BuildContext, Map<String, RecordingEntry>) rows,
  ) {
    final recordings = onOpenRecording == null ? null : listRecordings?.call();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: FutureBuilder(
            future: recordings,
            builder: (context, snapshot) => ListView(
              shrinkWrap: true,
              children: rows(context, {
                for (final entry in snapshot.data ?? const <RecordingEntry>[])
                  entry.id: entry,
              }),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

String _number(double value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');

String practiceScoringConditionLabel(PracticeScoringCondition condition) =>
    '${condition.subdivision.label} · ${condition.beats}/${condition.unit} 拍 · '
    '±${_number(condition.tolerance)} ms · 补偿 ${_number(condition.calibration)} ms'
    '${condition.scoreMode == true
        ? ' · 谱面 ${_shortId(condition.scoreRevision, 6) ?? '版本未记录'}'
        : condition.scoreMode == false
        ? ' · 网格'
        : ' · 历史模式未记录'}'
    '${condition.inputConfiguration == null ? '' : ' · 输入 ${_shortId(condition.inputConfiguration, 5)}'}';

String? _shortId(String? id, int length) =>
    id == null || id.length <= length ? id : id.substring(0, length);
