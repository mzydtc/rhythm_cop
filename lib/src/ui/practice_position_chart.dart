import '../models/onset_event.dart';
import '../models/practice_scoring_trace.dart';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../services/global_practice_data.dart';
import '../services/practice_log.dart';
import '../services/practice_position_analysis.dart';
import '../services/recording_history.dart';
import '../services/practice_passage_transfer.dart';
import '../models/practice_plan.dart';

class PracticePositionChart extends StatelessWidget {
  const PracticePositionChart({
    super.key,
    required this.entries,
    this.listRecordings,
    this.onOpenRecordingAt,
  });

  final Map<GlobalPracticeEntry, List<PracticeSession>> entries;
  final Future<List<RecordingEntry>> Function()? listRecordings;
  final void Function(RecordingEntry, double)? onOpenRecordingAt;

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final MapEntry(:key, :value) in entries.entries)
        (entry: key, result: PracticePositionAnalysis(value)),
    ];
    final cells = [
      for (final (row, data) in rows.indexed)
        for (final MapEntry(key: bar, :value) in data.result.bars.entries)
          (row: row, bar: bar, sample: value),
    ];
    final lastBar = cells.fold(1, (last, cell) => math.max(last, cell.bar));
    final radius = (120 / math.max(10, rows.length)).clamp(4.0, 10.0);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '拍位与段落 · 小节偏差热图',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text('纵轴为条目，横轴为预备拍后的练习小节。颜色越深，平均绝对偏差越大。灰色表示只有漏弹。点击格子查看拍位。'),
            const SizedBox(height: 12),
            if (cells.isEmpty)
              const Text('此范围内没有可定位拍位的评分事件。')
            else
              LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: math.max(constraints.maxWidth, 28.0 * lastBar + 40),
                    height: math.max(120.0, 25.0 * rows.length + 32),
                    child: ScatterChart(
                      ScatterChartData(
                        minX: .5,
                        maxX: lastBar + .5,
                        minY: -.5,
                        maxY: rows.length - .5,
                        borderData: FlBorderData(show: false),
                        gridData: const FlGridData(show: false),
                        scatterSpots: [
                          for (final cell in cells)
                            ScatterSpot(
                              cell.bar.toDouble(),
                              (rows.length - 1 - cell.row).toDouble(),
                              dotPainter: FlDotSquarePainter(
                                size: 2 * radius,
                                color: _color(cell.sample),
                                strokeWidth: 0,
                              ),
                            ),
                        ],
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(),
                          rightTitles: const AxisTitles(),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 24,
                              interval: lastBar > 12 ? 2 : 1,
                              minIncluded: false,
                              maxIncluded: false,
                            ),
                          ),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 34,
                              interval: 1,
                              minIncluded: false,
                              maxIncluded: false,
                              getTitlesWidget: (value, meta) => SideTitleWidget(
                                meta: meta,
                                child: Text('${rows.length - value.toInt()}'),
                              ),
                            ),
                          ),
                        ),
                        scatterTouchData: ScatterTouchData(
                          handleBuiltInTouches: false,
                          touchCallback: (event, response) {
                            final index = response?.touchedSpot?.spotIndex;
                            if (event is! FlTapUpEvent || index == null) return;
                            final cell = cells[index];
                            final row = rows[cell.row];
                            _showBar(context, row.entry, cell.bar, row.result);
                          },
                        ),
                      ),
                      duration: Duration.zero,
                    ),
                  ),
                ),
              ),
            for (final (index, row) in rows.indexed)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${index + 1}. ${row.entry.label}'),
                subtitle: Text(_summary(row.result)),
                onTap: _weakest(row.result) == null
                    ? null
                    : () => _showBar(
                        context,
                        row.entry,
                        _weakest(row.result)!,
                        row.result,
                      ),
              ),
            for (final MapEntry(key: entry, value: sessions) in entries.entries)
              _transfer(entry, sessions),
          ],
        ),
      ),
    );
  }

  Widget _transfer(GlobalPracticeEntry entry, List<PracticeSession> sessions) {
    final latest = sessions
        .map((round) => round.endedAt)
        .fold<DateTime?>(
          null,
          (value, date) => value == null || date.isAfter(value) ? date : value,
        );
    final goal = latest == null
        ? 90
        : entry.weeklyPlan?.agenda.planFor(latest.toLocal())?.accuracyGoal ??
              90;
    final result = PracticePassageTransfer(sessions, defaultGoal: goal);
    final passed = result.transfers
        .where((comparison) => comparison.passed)
        .length;
    return ExpansionTile(
      title: Text('${entry.label} · 段落迁移与复发'),
      subtitle: Text('局部练习接回整段后达标 $passed/${result.transfers.length} 组'),
      children: [
        if (result.transfers.isEmpty)
          const ListTile(title: Text('暂无同谱面、同速度的局部与整段练习对。')),
        for (final comparison in result.transfers)
          ListTile(
            title: Text(
              '第 ${comparison.firstBar}–${comparison.lastBar} 小节 · ${comparison.bpm.toStringAsFixed(0)} BPM',
            ),
            subtitle: Text(
              '${practiceDateKey(comparison.localDate.toLocal())} 局部 ${comparison.localAccuracy.toStringAsFixed(1)}%'
              ' → ${practiceDateKey(comparison.wholeDate.toLocal())} 整段 ${comparison.wholeAccuracy.toStringAsFixed(1)}%'
              ' · ${comparison.passed ? '保持' : '未保持'}',
            ),
          ),
        ListTile(
          title: const Text('弱点复发'),
          subtitle: Text(
            result.recurrenceChecks == 0
                ? '暂无达到样本门槛的连续整段练习'
                : '${result.recurrences.values.fold(0, (sum, count) => sum + count)}/${result.recurrenceChecks} 次达标后回落'
                      '${result.recurrences.isEmpty ? '' : '\n${result.recurrences.entries.map((row) => '第 ${row.key} 小节 ${row.value} 次').join(' · ')}'}',
          ),
        ),
      ],
    );
  }

  Color _color(PracticePositionSample sample) {
    final mean = sample.meanAbsolute;
    if (mean == null) return Colors.grey;
    return Color.lerp(
      const Color(0xffbde9dc),
      const Color(0xff932634),
      (mean / 100).clamp(0.0, 1.0),
    )!;
  }

  String _summary(PracticePositionAnalysis result) => [
    '含拍位 ${result.analyzedRounds} 轮',
    if (_weakest(result) case final bar?) '优先复练第 $bar 小节（点击查看拍位）',
    if (result.legacy > 0) '旧记录缺拍位 ${result.legacy} 轮',
    if (result.incomplete > 0) '检测不完整 ${result.incomplete} 轮',
    if (result.expected > 0)
      '应弹 ${result.expected} · 准时 ${_percent(result.onTime, result.expected)} · 漏弹 ${_percent(result.misses, result.expected)}',
    if (result.expected > 0 || result.extras > 0) '多弹 ${result.extras} 次',
    if (result.analyzedRounds > 0)
      '最长连击 ${result.bestCombo} · 中断 ${result.comboBreaks} 次',
    if (result.driftMs case final drift?)
      '首末有样本小节平均偏差变化 ${drift.toStringAsFixed(1)} ms',
    if (result.intervalErrors > 0)
      '平均相邻间隔误差 ${(result.absoluteIntervalErrorMs / result.intervalErrors).toStringAsFixed(1)} ms（${result.intervalErrors} 对）',
  ].join(' · ');

  int? _weakest(PracticePositionAnalysis result) {
    int? bar;
    var highestMissRate = 0.0;
    var highestError = 0.0;
    for (final MapEntry(:key, :value) in result.bars.entries) {
      if (value.expected < 8) continue;
      final missRate = value.misses / value.expected;
      final error = value.meanAbsolute ?? 0;
      if (missRate > highestMissRate ||
          (missRate == highestMissRate && error > highestError)) {
        bar = key;
        highestMissRate = missRate;
        highestError = error;
      }
    }
    return bar;
  }

  String _percent(int part, int total) =>
      '${(100 * part / total).toStringAsFixed(1)}%';

  void _showBar(
    BuildContext context,
    GlobalPracticeEntry entry,
    int bar,
    PracticePositionAnalysis result,
  ) {
    final beats =
        result.beats.entries.where((row) => row.key.bar == bar).toList()
          ..sort((a, b) => a.key.beat.compareTo(b.key.beat));
    final locations =
        result.locations[bar] ?? const <PracticeSession, double>{};
    final recordings = locations.isEmpty || onOpenRecordingAt == null
        ? null
        : listRecordings?.call();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${entry.label} · 第 $bar 小节'),
        content: SizedBox(
          width: 460,
          child: ListView(
            shrinkWrap: true,
            children: [
              _RoundCharts(sessions: entries[entry]!, bar: bar),
              for (final MapEntry(:key, :value) in beats)
                ListTile(
                  title: Text(
                    '拍位 ${key.beat.toStringAsFixed(2)} · ${value.expected} 个样本',
                  ),
                  subtitle: Text(
                    [
                      if (value.mean case final mean?)
                        '平均偏差 ${mean.toStringAsFixed(1)} ms',
                      '准时 ${value.onTime} · 漏弹 ${value.misses} · 连击中断 ${value.comboBreaks}',
                    ].join(' · '),
                  ),
                ),
              if (recordings != null)
                FutureBuilder(
                  future: recordings,
                  builder: (context, snapshot) {
                    final available = {
                      for (final recording
                          in snapshot.data ?? const <RecordingEntry>[])
                        recording.id: recording,
                    };
                    return Column(
                      children: [
                        for (final MapEntry(key: session, value: position)
                            in locations.entries)
                          if (available[session.recordingId]
                              case final recording?)
                            ListTile(
                              title: Text(
                                practiceDateKey(session.endedAt.toLocal()),
                              ),
                              trailing: TextButton.icon(
                                onPressed: () {
                                  Navigator.pop(context);
                                  onOpenRecordingAt!(recording, position);
                                },
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('定位录音'),
                              ),
                            ),
                      ],
                    );
                  },
                ),
            ],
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

class _RoundCharts extends StatefulWidget {
  const _RoundCharts({required this.sessions, required this.bar});
  final List<PracticeSession> sessions;
  final int bar;
  @override
  State<_RoundCharts> createState() => _RoundChartsState();
}

class _RoundChartsState extends State<_RoundCharts> {
  int selected = 0;

  @override
  Widget build(BuildContext context) {
    final rounds = <List<(double, PracticeScoringEvent)>>[];
    final beats = <double>{};
    final sessions = widget.sessions.toList()
      ..sort((a, b) => a.endedAt.compareTo(b.endedAt));
    for (final session in sessions) {
      var row = <(double, PracticeScoringEvent)>[];
      for (final event
          in session.scoringTrace?.events ?? const <PracticeScoringEvent>[]) {
        if (event.kind == OnsetKind.extra) continue;
        final pos = event.position(session.settings);
        if (pos.bar != widget.bar) {
          row = [];
          continue;
        }
        if (row.isNotEmpty && pos.beat < row.last.$1) row = [];
        if (row.isEmpty) rounds.add(row);
        row.add((pos.beat, event));
        beats.add(pos.beat);
      }
    }
    if (rounds.isEmpty) return const SizedBox.shrink();
    final columns = beats.toList()..sort();
    final points = [
      for (final (beat, event) in rounds[selected])
        event.offsetMs == null
            ? FlSpot.nullSpot
            : FlSpot(beat, event.offsetMs!),
    ];
    final extent = rounds
        .expand((row) => row)
        .fold(10.0, (m, p) => math.max(m, p.$2.offsetMs?.abs() ?? 0));
    String beatLabel(double beat) => double.parse(
      beat.toStringAsFixed(3),
    ).toString().replaceFirst(RegExp(r'\.0$'), '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('逐音偏差折线图 · 毫秒'),
        DropdownButton<int>(
          value: selected,
          items: [
            for (var i = 0; i < rounds.length; i++)
              DropdownMenuItem(value: i, child: Text('第 ${i + 1} 遍')),
          ],
          onChanged: (i) {
            if (i != null) setState(() => selected = i);
          },
        ),
        if (points.any((p) => p != FlSpot.nullSpot))
          SizedBox(
            height: 170,
            child: LineChart(
              LineChartData(
                minX: columns.first,
                maxX: math.max(columns.first + 1, columns.last),
                minY: -extent,
                maxY: extent,
                extraLinesData: ExtraLinesData(
                  horizontalLines: [
                    HorizontalLine(
                      y: 0,
                      color: Theme.of(context).colorScheme.outline,
                      strokeWidth: 1,
                    ),
                  ],
                ),
                titlesData: const FlTitlesData(
                  topTitles: AxisTitles(),
                  rightTitles: AxisTitles(),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(showTitles: true, interval: 1),
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(spots: points, barWidth: 2, isCurved: false),
                ],
              ),
              duration: Duration.zero,
            ),
          )
        else
          const Text('本遍没有匹配的起音'),
        const Text('多轮拍位热力图 · 负值偏早，正值偏晚（ms）'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const FixedColumnWidth(62),
            children: [
              TableRow(
                children: [
                  const Text('遍 / 拍'),
                  for (final beat in columns)
                    Center(child: Text(beatLabel(beat))),
                ],
              ),
              for (final (i, row) in rounds.indexed)
                TableRow(
                  children: [
                    Text('第 ${i + 1} 遍'),
                    ..._cells(row, columns, extent),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Iterable<Widget> _cells(
    List<(double, PracticeScoringEvent)> row,
    List<double> columns,
    double extent,
  ) sync* {
    final groups = <double, List<PracticeScoringEvent>>{};
    for (final (beat, event) in row) {
      (groups[beat] ??= []).add(event);
    }
    for (final beat in columns) {
      final events = groups[beat] ?? [];
      final offsets = events
          .map((e) => e.offsetMs)
          .whereType<double>()
          .toList();
      final mean = offsets.isEmpty
          ? null
          : offsets.reduce((a, b) => a + b) / offsets.length;
      final missed = events.where((e) => e.kind == OnsetKind.missed).length;
      yield Container(
        alignment: Alignment.center,
        color: mean == null
            ? null
            : (mean < 0 ? Colors.blue : Colors.orange).withValues(
                alpha: 0.45 * mean.abs() / extent,
              ),
        child: Text(
          [
            if (mean != null)
              '${mean > 0 ? '+' : ''}${mean.toStringAsFixed(1)}',
            if (missed > 0) '漏×$missed',
            if (events.isEmpty) '—',
          ].join(' '),
        ),
      );
    }
  }
}
