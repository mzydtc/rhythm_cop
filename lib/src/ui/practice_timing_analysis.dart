import 'dart:collection';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/metronome_settings.dart';
import '../models/practice_timing.dart';
import '../models/subdivision.dart';
import '../services/practice_log.dart';
import 'rhythm_theme.dart';

typedef _ScoringSettings = (Subdivision, int, int, double);

_ScoringSettings _scoringSettings(MetronomeSettings settings) => (
  settings.subdivision,
  settings.beatsPerBar,
  settings.beatUnit,
  settings.toleranceMs,
);

String _number(double value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');

class PracticeTimingAnalysis extends StatefulWidget {
  const PracticeTimingAnalysis({super.key, required this.sessions});

  final List<PracticeSession> sessions;

  @override
  State<PracticeTimingAnalysis> createState() => _PracticeTimingAnalysisState();
}

class _PracticeTimingAnalysisState extends State<PracticeTimingAnalysis> {
  _ScoringSettings? _condition;
  double? _bpm;

  @override
  Widget build(BuildContext context) {
    final conditions = {
      for (final session in widget.sessions)
        if ((session.timing?.total ?? 0) > 0)
          _scoringSettings(session.settings),
    }.toList();
    final condition = conditions.contains(_condition) ? _condition : null;
    final speeds = SplayTreeMap<double, PracticeTimingBreakdown>();
    var unallocated = 0;
    for (final session in widget.sessions) {
      if (condition != null &&
          _scoringSettings(session.settings) != condition) {
        continue;
      }
      final timing = session.comparableTiming;
      if (timing.isEmpty) unallocated += session.timing?.total ?? 0;
      for (final MapEntry(:key, :value) in timing.entries) {
        (speeds[key] ??= PracticeTimingBreakdown()).add(value);
      }
    }
    final bpm = _bpm != null && speeds.containsKey(_bpm) ? _bpm : null;
    final distribution = PracticeTimingBreakdown();
    for (final MapEntry(:key, :value) in speeds.entries) {
      if (bpm == null || bpm == key) distribution.add(value);
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('BPM 对比', style: Theme.of(context).textTheme.titleLarge),
            const Text('准时率按有效击弦数汇总。自动提速按击弦匹配的拍点所属速度分档。'),
            if (conditions.length > 1) ...[
              const SizedBox(height: 8),
              const Text('评分条件'),
              DropdownButton<int>(
                isExpanded: true,
                value: condition == null
                    ? 0
                    : conditions.indexOf(condition) + 1,
                items: [
                  const DropdownMenuItem(value: 0, child: Text('全部评分条件')),
                  for (final (index, (subdivision, beats, unit, tolerance))
                      in conditions.indexed)
                    DropdownMenuItem(
                      value: index + 1,
                      child: Text(
                        '${subdivision.label} · $beats/$unit 拍 · ±${_number(tolerance)} ms',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    _condition = value == 0 ? null : conditions[value - 1];
                    _bpm = null;
                  });
                },
              ),
              if (condition == null) const Text('选择相同的细分、拍号和容差，可以更直接地比较不同速度。'),
            ],
            if (speeds.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('暂无可按速度统计的有效击弦。'),
              )
            else ...[
              const SizedBox(height: 8),
              const _TempoRow('速度', '准时率', '有效击弦'),
              const Divider(height: 1),
              for (final MapEntry(key: speed, value: result) in speeds.entries)
                InkWell(
                  onTap: () =>
                      setState(() => _bpm = bpm == speed ? null : speed),
                  child: ColoredBox(
                    color: bpm == speed
                        ? RhythmColors.mint
                        : Colors.transparent,
                    child: _TempoRow(
                      '${_number(speed)} BPM',
                      '${result.accuracy!.toStringAsFixed(1)}%',
                      '${result.total} 次',
                      progress: result.onTime / result.total,
                    ),
                  ),
                ),
            ],
            if (unallocated > 0) Text('历史提速记录中有 $unallocated 次击弦缺少分档数据。'),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('节奏偏差分布', style: Theme.of(context).textTheme.titleLarge),
                if (bpm != null)
                  ActionChip(
                    label: Text('${_number(bpm)} BPM · 查看全部速度'),
                    onPressed: () => setState(() => _bpm = null),
                  )
                else if (speeds.isNotEmpty)
                  const Text('全部速度 · 点击上方速度行可单独查看'),
              ],
            ),
            PracticeOffsetDistribution(distribution),
          ],
        ),
      ),
    );
  }
}

class _TempoRow extends StatelessWidget {
  const _TempoRow(this.speed, this.accuracy, this.count, {this.progress});

  final String speed, accuracy, count;
  final double? progress;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    child: Row(
      children: [
        Expanded(flex: 2, child: Text(speed)),
        Expanded(
          flex: 3,
          child: Row(
            children: [
              Text(accuracy),
              if (progress case final value?)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: LinearProgressIndicator(
                      value: value,
                      color: RhythmColors.wave,
                      backgroundColor: RhythmColors.border,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(flex: 2, child: Text(count, textAlign: TextAlign.end)),
      ],
    ),
  );
}

class PracticeOffsetDistribution extends StatelessWidget {
  const PracticeOffsetDistribution(this.data, {super.key});

  final PracticeTimingBreakdown data;
  static const _width = PracticeTimingBreakdown.binWidthMs;
  static const _outer = PracticeTimingBreakdown.outerBin;
  static const _edge = PracticeTimingBreakdown.outerEdgeMs;
  static const _axisWidth = 40.0;

  @override
  Widget build(BuildContext context) {
    final samples = data.offsetCount;
    if (samples == 0) {
      return const Text('暂无毫秒级偏差数据。新录制的练习会自动生成分布。');
    }
    final peak = [
      for (var i = -_outer; i <= _outer; i++) data.countInBin(i),
    ].reduce((a, b) => a > b ? a : b);
    final mean = data.meanMs;
    final exact = samples - data.early - data.late;
    final signed = mean.abs() < .05
        ? '0.0'
        : '${mean > 0 ? '+' : '−'}${mean.abs().toStringAsFixed(1)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            Text('平均偏差 $signed ms'),
            Text('平均偏离 ${data.meanAbsoluteMs.toStringAsFixed(1)} ms'),
            Text('偏早 ${data.early} 次 · 偏晚 ${data.late} 次 · 正好 $exact 次'),
          ],
        ),
        const SizedBox(height: 8),
        Text('每格 $_width ms · 负值偏早，正值偏晚 · 纵轴为击弦数'),
        const SizedBox(height: 8),
        SizedBox(
          height: 120,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final binWidth =
                  (constraints.maxWidth - _axisWidth) / (2 * _outer + 1);
              final rodWidth = (binWidth - 2).clamp(1.0, 24.0);
              return BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  minY: 0,
                  maxY: peak.toDouble(),
                  barGroups: [
                    for (var index = -_outer; index <= _outer; index++)
                      BarChartGroupData(
                        x: index,
                        barRods: [
                          BarChartRodData(
                            toY: data.countInBin(index).toDouble(),
                            width: rodWidth,
                            borderRadius: BorderRadius.zero,
                            color: index < 0
                                ? RhythmColors.waveSecondary
                                : index > 0
                                ? RhythmColors.warning
                                : RhythmColors.wave,
                          ),
                        ],
                      ),
                  ],
                  gridData: const FlGridData(show: false),
                  borderData: FlBorderData(
                    border: const Border(
                      bottom: BorderSide(color: RhythmColors.border),
                    ),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    bottomTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: _axisWidth,
                        interval: peak.toDouble(),
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    touchExtraThreshold: const EdgeInsets.only(top: 120),
                    touchTooltipData: BarTouchTooltipData(
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                        '${_binLabel(group.x)} ms · ${rod.toY.toInt()} 次',
                        const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(left: _axisWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('≤−105'),
              Text('−50'),
              Text('0'),
              Text('+50'),
              Text('≥+105 ms'),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '偏差样本 $samples / ${data.total} 次有效击弦'
          '${samples < data.total ? ' · 部分评分事件缺少匹配偏差' : ''}',
        ),
      ],
    );
  }

  String _binLabel(int index) {
    final center = index * _width;
    return switch (index) {
      final i when i == -_outer => '≤−${_edge.toInt()}',
      _outer => '≥+${_edge.toInt()}',
      _ => '$center ± ${_width ~/ 2}',
    };
  }
}
