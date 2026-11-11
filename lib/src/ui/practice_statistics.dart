import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../services/practice_log.dart';
import 'practice_timing_analysis.dart';
import 'rhythm_theme.dart';

class PracticeStatistics extends StatefulWidget {
  const PracticeStatistics({super.key, required this.sessions});

  final List<PracticeSession> sessions;

  @override
  State<PracticeStatistics> createState() => PracticeStatisticsState();
}

class PracticeStatisticsState extends State<PracticeStatistics> {
  int _days = 30;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day - _days + 1);
    final recent = _days == 0
        ? widget.sessions
        : widget.sessions.where((s) => !s.endedAt.isBefore(start)).toList();
    final totalMs = recent.fold(0.0, (sum, s) => sum + s.durationMs);
    final bars = recent.fold(0, (sum, s) => sum + s.bars);
    double? rate(PracticeSession s, int Function(PracticeSession) count) {
      final total = s.timing?.total ?? 0;
      return total == 0 ? null : count(s) * 100 / total;
    }

    final charts = [
      _TrendChart('速度 · BPM', recent, [
        ('节拍器', RhythmColors.wave, (s) => s.settings.bpm),
        if (recent.any((s) => s.endBpm != s.settings.bpm))
          ('结束速度', RhythmColors.accent, (s) => s.endBpm),
      ]),
      _TrendChart('节奏 · %', recent, [
        ('准时', RhythmColors.wave, (s) => rate(s, (s) => s.timing!.onTime)),
        ('提前', RhythmColors.warning, (s) => rate(s, (s) => s.timing!.early)),
        (
          '滞后',
          RhythmColors.waveSecondary,
          (s) => rate(s, (s) => s.timing!.late),
        ),
      ], maxY: 100),
      _TrendChart('练习时长 · 秒', recent, [
        ('时长', RhythmColors.wave, (s) => s.durationMs / 1000),
      ]),
      _TrendChart('完整小节 · 个', recent, [
        ('小节', RhythmColors.waveSecondary, (s) => s.bars.toDouble()),
      ]),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final (days, label) in const [
              (7, '近 7 天'),
              (30, '近 30 天'),
              (0, '全部'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _days == days,
                onSelected: (_) => setState(() {
                  _days = days;
                }),
              ),
          ],
        ),
        Text(
          '本范围 ${recent.length} 次  ·  ${_duration(totalMs)}  ·  $bars 个完整小节',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const Text('时长扣除预备拍，小节按经过的完整小节计算。节奏百分比基于检测到的击弦。'),
        const SizedBox(height: 12),
        if (recent.isEmpty) const Text('此时间范围内暂无练习。'),
        if (recent.isNotEmpty) ...[
          const Text('从左到右按练习顺序排列'),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final chart in charts)
                    SizedBox(
                      width: width >= 760 ? (width - 12) / 2 : width,
                      child: chart,
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          PracticeTimingAnalysis(sessions: recent),
          const SizedBox(height: 16),
        ],
      ],
    );
  }
}

typedef _Series = (String, Color, double? Function(PracticeSession));

class _TrendChart extends StatelessWidget {
  const _TrendChart(this.title, this.sessions, this.series, {this.maxY});

  final String title;
  final List<PracticeSession> sessions;
  final List<_Series> series;
  final double? maxY;

  @override
  Widget build(BuildContext context) {
    final lines = <LineChartBarData>[];
    var peak = 0.0;
    for (final (_, color, value) in series) {
      final spots = <FlSpot>[];
      for (final (index, session) in sessions.indexed) {
        final y = value(session);
        if (y == null) {
          if (spots.isNotEmpty && spots.last != FlSpot.nullSpot) {
            spots.add(FlSpot.nullSpot);
          }
          continue;
        }
        if (y > peak) peak = y;
        spots.add(FlSpot(index.toDouble(), y));
      }
      if (spots.isEmpty) continue;
      if (spots.last == FlSpot.nullSpot) spots.removeLast();
      lines.add(LineChartBarData(spots: spots, color: color, barWidth: 2));
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            Wrap(
              spacing: 12,
              children: [
                for (final (label, color, _) in series)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 10, color: color),
                      const SizedBox(width: 4),
                      Text(label, style: TextStyle(color: color)),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 150,
              child: lines.isEmpty
                  ? const Center(child: Text('暂无有效检测数据'))
                  : LineChart(
                      LineChartData(
                        minX: sessions.length == 1 ? -1 : 0,
                        maxX: sessions.length == 1
                            ? 1
                            : (sessions.length - 1).toDouble(),
                        minY: 0,
                        maxY: maxY ?? (peak == 0 ? 1 : peak * 1.1),
                        lineBarsData: lines,
                        borderData: FlBorderData(show: false),
                        gridData: const FlGridData(drawVerticalLine: false),
                        titlesData: const FlTitlesData(
                          topTitles: AxisTitles(),
                          rightTitles: AxisTitles(),
                          bottomTitles: AxisTitles(),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 48,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            Row(
              mainAxisAlignment: sessions.length == 1
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.spaceBetween,
              children: [
                Text(_date(sessions.first.endedAt, time: false)),
                if (sessions.length > 1)
                  Text(_date(sessions.last.endedAt, time: false)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _duration(double ms) {
  final seconds = (ms / 1000).round();
  return '${seconds ~/ 60} 分 ${seconds % 60} 秒';
}

String _date(DateTime date, {bool time = true}) {
  final local = date.toLocal();
  final day = '${local.year}/${local.month}/${local.day}';
  if (!time) return day;
  return '$day ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
