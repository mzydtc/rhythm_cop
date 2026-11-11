import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../services/global_practice_data.dart';
import '../services/practice_log.dart';
import '../services/silent_practice_analysis.dart';

class SilentPracticeChart extends StatelessWidget {
  const SilentPracticeChart({
    super.key,
    required this.entries,
    required this.colors,
  });

  final Map<GlobalPracticeEntry, List<PracticeSession>> entries;
  final Map<GlobalPracticeEntry, Color> colors;

  @override
  Widget build(BuildContext context) {
    final results = {
      for (final MapEntry(:key, :value) in entries.entries)
        key: SilentPracticeAnalysis(value),
    };
    final series = [
      for (final MapEntry(key: entry, value: result) in results.entries)
        (
          entry: entry,
          spots: [
            for (final MapEntry(key: beats, value: sample)
                in result.byLength.entries)
              if (sample.recoverySamples > 0)
                FlSpot(
                  beats.toDouble(),
                  sample.recoveryAbsoluteMs / sample.recoverySamples,
                ),
          ]..sort((a, b) => a.x.compareTo(b.x)),
        ),
    ].where((row) => row.spots.isNotEmpty).toList();
    final spots = series.expand((row) => row.spots);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('空拍与回拍', style: Theme.of(context).textTheme.titleMedium),
            const Text('横轴为连续静音拍数，纵轴为恢复有声后的首拍绝对偏差（ms）。只纳入有已知起止边界的静音段。'),
            const SizedBox(height: 12),
            if (spots.isEmpty)
              const Text('此范围内暂无可比较的回拍数据。')
            else
              SizedBox(
                height: 200,
                child: LineChart(
                  LineChartData(
                    minX: spots.map((s) => s.x).reduce(math.min) - .5,
                    maxX: spots.map((s) => s.x).reduce(math.max) + .5,
                    minY: 0,
                    maxY: math.max(
                      10,
                      spots.map((s) => s.y).reduce(math.max) * 1.1,
                    ),
                    borderData: FlBorderData(show: false),
                    gridData: const FlGridData(drawVerticalLine: false),
                    titlesData: const FlTitlesData(
                      topTitles: AxisTitles(),
                      rightTitles: AxisTitles(),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 40,
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 22,
                          interval: 1,
                          minIncluded: false,
                          maxIncluded: false,
                        ),
                      ),
                    ),
                    lineBarsData: [
                      for (final row in series)
                        LineChartBarData(
                          spots: row.spots,
                          color: Colors.transparent,
                          dotData: FlDotData(
                            getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                              color: colors[row.entry]!,
                              radius: 4,
                            ),
                          ),
                        ),
                    ],
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        fitInsideHorizontally: true,
                        fitInsideVertically: true,
                        getTooltipItems: (spots) => [
                          for (final spot in spots)
                            LineTooltipItem(
                              '${series[spot.barIndex].entry.label}\n${spot.y.toStringAsFixed(1)} ms',
                              const TextStyle(color: Colors.white),
                            ),
                        ],
                      ),
                    ),
                  ),
                  duration: Duration.zero,
                ),
              ),
            for (final MapEntry(key: entry, value: result) in results.entries)
              ListTile(
                dense: true,
                leading: Icon(Icons.circle, size: 12, color: colors[entry]),
                title: Text(entry.label),
                subtitle: Text(
                  [
                    if (result.missingRounds > 0)
                      '${result.missingRounds} 轮缺少实际声响记录',
                    if (result.audibleSamples > 0)
                      '有声平均绝对偏差 ${(result.audibleAbsoluteMs / result.audibleSamples).toStringAsFixed(1)} ms（${result.audibleSamples} 个）',
                    if (result.silentSamples > 0)
                      '空拍平均绝对偏差 ${(result.silentAbsoluteMs / result.silentSamples).toStringAsFixed(1)} ms（${result.silentSamples} 个）',
                    if (result.byLength.isEmpty) '暂无完整静音段',
                    for (final MapEntry(key: length, value: s)
                        in result.byLength.entries)
                      '$length 拍静音 · ${s.segments} 段 · 首拍有样本 ${s.recoverySamples} 段'
                          '${s.driftSamples == 0 ? '' : ' · 平均漂移 ${(s.driftMs / s.driftSamples).toStringAsFixed(1)} ms（${s.driftSamples} 段）'}'
                          '${s.recovered == 0 ? '' : ' · 平均 ${(s.beatsToRecover / s.recovered).toStringAsFixed(1)} 拍内首次准时（${s.recovered} 段）'}',
                  ].join('\n'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
