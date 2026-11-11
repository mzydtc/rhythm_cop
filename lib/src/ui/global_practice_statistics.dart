import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/practice_plan.dart';
import '../models/practice_streak.dart';
import '../services/global_practice_data.dart';
import '../services/practice_log.dart';
import '../services/practice_weekly_achievement.dart';
import 'practice_timing_analysis.dart';
import 'rhythm_theme.dart';

typedef _EntryId = (String, String?);
typedef _DailyTotals = Map<DateTime, Map<GlobalPracticeEntry, _Totals>>;

class GlobalPracticeStatistics extends StatefulWidget {
  const GlobalPracticeStatistics({
    super.key,
    required this.entries,
    required this.scope,
    required this.title,
    this.onScopeDetails,
  });

  final Future<List<GlobalPracticeEntry>> entries;
  final (String?, String?) scope;
  final String title;
  final VoidCallback? onScopeDetails;

  @override
  State<GlobalPracticeStatistics> createState() =>
      _GlobalPracticeStatisticsState();
}

class _GlobalPracticeStatisticsState extends State<GlobalPracticeStatistics> {
  int _days = 30;
  DateTimeRange? _customRange;
  Set<_EntryId>? _selectedEntries;
  DateTime? _selectedDay;
  _Metric _metric = _Metric.duration;

  @override
  void didUpdateWidget(GlobalPracticeStatistics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _selectedEntries = null;
      _selectedDay = null;
    }
  }

  Future<void> _pickRange(
    DateTimeRange range,
    List<GlobalPracticeEntry> entries,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final oldestPreset = DateUtils.addDaysToDate(today, -89);
    var first = range.start.isBefore(oldestPreset) ? range.start : oldestPreset;
    var last = range.end.isAfter(today) ? range.end : today;
    for (final entry in entries) {
      for (final plan
          in entry.weeklyPlan?.agenda.plans ?? const <PracticePlan>[]) {
        if (plan.period == PracticePeriod.week && plan.start.isBefore(first)) {
          first = plan.start;
        }
      }
      for (final session in entry.sessions) {
        final day = DateUtils.dateOnly(session.endedAt.toLocal());
        if (day.isBefore(first)) first = day;
        if (day.isAfter(last)) last = day;
      }
    }
    final selected = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: range,
      helpText: '选择统计日期',
      cancelText: '取消',
      confirmText: '确定',
      saveText: '应用',
    );
    if (!mounted || selected == null) return;
    setState(() {
      _customRange = selected;
      _selectedDay = null;
    });
  }

  Future<void> _pickEntries(List<GlobalPracticeEntry> entries) async {
    final allIds = entries.map((entry) => entry.id).toSet();
    final selected = {...(_selectedEntries?.intersection(allIds) ?? allIds)};
    final result = await showDialog<Set<_EntryId>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('筛选条目'),
          content: SizedBox(
            width: 420,
            height: math.min(entries.length * 64.0, 320.0),
            child: ListView.builder(
              itemCount: entries.length,
              itemBuilder: (context, index) {
                final entry = entries[index];
                return CheckboxListTile(
                  title: Text(entry.label),
                  value: selected.contains(entry.id),
                  onChanged: (checked) => update(() {
                    if (checked == true) {
                      selected.add(entry.id);
                    } else {
                      selected.remove(entry.id);
                    }
                  }),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => update(() => selected.addAll(allIds)),
              child: const Text('全选'),
            ),
            TextButton(
              onPressed: () => update(selected.clear),
              child: const Text('清空'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, selected),
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _selectedEntries = result.length == allIds.length ? null : result;
      _selectedDay = null;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: widget.entries,
    builder: (context, snapshot) => ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
      children: [
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              widget.title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            if (widget.onScopeDetails != null)
              TextButton(
                onPressed: widget.onScopeDetails,
                child: const Text('返回详情'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (snapshot.connectionState != ConnectionState.done)
          const LinearProgressIndicator()
        else if (snapshot.hasError)
          const Text('无法读取练习统计。')
        else if (snapshot.data case final entries?)
          ..._dashboard(context, entries)
        else
          const LinearProgressIndicator(),
      ],
    ),
  );

  List<Widget> _dashboard(
    BuildContext context,
    List<GlobalPracticeEntry> entries,
  ) {
    final today = DateUtils.dateOnly(DateTime.now());
    final range =
        _customRange ??
        DateTimeRange(
          start: DateUtils.addDaysToDate(today, 1 - _days),
          end: today,
        );
    final colors = {
      for (final (index, entry) in entries.indexed)
        entry: _entryColors[index % _entryColors.length],
    };
    final byDay = <DateTime, Map<GlobalPracticeEntry, _Totals>>{};
    final byEntry = <GlobalPracticeEntry, _Totals>{};
    final total = _Totals();
    final sessions = <PracticeSession>[];
    for (final entry in entries) {
      if (_selectedEntries?.contains(entry.id) == false) continue;
      final entryTotal = byEntry[entry] = _Totals();
      for (final session in entry.sessions) {
        final day = DateUtils.dateOnly(session.endedAt.toLocal());
        if (day.isBefore(range.start) || day.isAfter(range.end)) continue;
        sessions.add(session);
        final daily = byDay.putIfAbsent(day, () => {});
        (daily[entry] ??= _Totals()).add(session);
        entryTotal.add(session);
        total.add(session);
      }
    }
    final through = range.end.isBefore(today) ? range.end : today;
    final streak = PracticeStreak.fromDays(
      byDay.keys,
      through: through,
      allowPendingDay: through == today,
    );
    final weekly = weeklyPlanAchievement(
      [for (final entry in byEntry.keys) ?entry.weeklyPlan],
      start: range.start,
      end: range.end,
      today: today,
    );
    final weeklyRate = weekly.plannedDays == 0
        ? '—'
        : '${(100 * weekly.metDays / weekly.plannedDays).toStringAsFixed(1)}%';
    final selectedDay = byDay.containsKey(_selectedDay) ? _selectedDay : null;
    final details = selectedDay == null ? byEntry : byDay[selectedDay];
    final detailRows = (details?.entries.toList() ?? [])
      ..sort((a, b) => b.value.durationMs.compareTo(a.value.durationMs));
    final text = Theme.of(context).textTheme;

    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final days in const [7, 30, 90])
            ChoiceChip(
              label: Text('近 $days 天'),
              selected: _customRange == null && _days == days,
              onSelected: (_) => setState(() {
                _days = days;
                _customRange = null;
                _selectedDay = null;
              }),
            ),
          OutlinedButton.icon(
            onPressed: () => _pickRange(range, entries),
            icon: const Icon(Icons.date_range_outlined, size: 18),
            label: Text(
              _customRange == null
                  ? '自定义日期'
                  : '${practiceDateKey(range.start)} 至 ${practiceDateKey(range.end)}',
            ),
          ),
          OutlinedButton.icon(
            onPressed: entries.isEmpty ? null : () => _pickEntries(entries),
            icon: const Icon(Icons.filter_list, size: 18),
            label: Text(
              _selectedEntries == null
                  ? '筛选条目'
                  : '筛选条目（${byEntry.length}/${entries.length}）',
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Wrap(
            spacing: 24,
            runSpacing: 10,
            children: [
              _SummaryValue('练习时长', _Metric.duration.format(total.minutes)),
              _SummaryValue('练习天数', '${byDay.length} 天'),
              _SummaryValue('练习次数', '${total.count} 次'),
              _SummaryValue('完整小节', '${total.bars} 个'),
              _SummaryValue(
                through == today ? '连续练习天数' : '期末连续练习',
                '${streak.current} 天',
                detail: '范围内最长 ${streak.longest} 天',
              ),
              Tooltip(
                message: '统计所选范围内截至今天的生效周计划。每个项目或条目每天计为一个计划日，时长和准时率均达标后计入达标天数。',
                child: _SummaryValue(
                  '周计划达标率',
                  weeklyRate,
                  detail: weekly.plannedDays == 0
                      ? '无生效周计划'
                      : '达标 ${weekly.metDays} / ${weekly.plannedDays} 个计划日',
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      DefaultTabController(
        length: _Metric.values.length,
        initialIndex: _metric.index,
        child: TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          onTap: (index) => setState(() => _metric = _Metric.values[index]),
          tabs: [for (final metric in _Metric.values) Tab(text: metric.label)],
        ),
      ),
      const SizedBox(height: 12),
      if (byDay.isEmpty)
        Text(
          byEntry.isEmpty && entries.isNotEmpty
              ? '请选择练习条目。'
              : widget.scope.$1 == null
              ? '此筛选范围内暂无练习记录。'
              : '这个范围还没有练习记录。',
        )
      else ...[
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '每日${_metric.label} · ${_metric.unit}',
                  style: text.titleMedium,
                ),
                Text(_metric.description, style: text.bodySmall),
                const SizedBox(height: 12),
                if (byEntry.values.any(
                  (totals) => _metric.value(totals) != null,
                ))
                  _DailyChart(
                    key: ValueKey((range, _metric.grouped)),
                    range: range,
                    days: byDay,
                    colors: colors,
                    metric: _metric,
                    onDay: (day) => setState(() => _selectedDay = day),
                  )
                else
                  const Text('此范围内暂无有效检测数据。'),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final MapEntry(:key, :value) in byEntry.entries)
                      if (value.count > 0 && _metric.value(value) != null)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle, size: 10, color: colors[key]),
                            const SizedBox(width: 4),
                            Flexible(child: Text(key.label)),
                          ],
                        ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      selectedDay == null
                          ? '条目汇总'
                          : '${practiceDateKey(selectedDay)} · 条目明细',
                      style: text.titleMedium,
                    ),
                    if (selectedDay != null)
                      TextButton(
                        onPressed: () => setState(() => _selectedDay = null),
                        child: const Text('返回范围汇总'),
                      ),
                  ],
                ),
                for (final MapEntry(key: entry, value: totals) in detailRows)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.circle, size: 12, color: colors[entry]),
                    title: Text(entry.label),
                    subtitle: Text(_metric.summary(totals)),
                  ),
              ],
            ),
          ),
        ),
        if (_metric == _Metric.accuracy && byEntry.length == 1) ...[
          const SizedBox(height: 12),
          PracticeTimingAnalysis(sessions: sessions),
        ],
      ],
    ];
  }
}

class _SummaryValue extends StatelessWidget {
  const _SummaryValue(this.label, this.value, {this.detail});

  final String label, value;
  final String? detail;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(value, style: Theme.of(context).textTheme.titleLarge),
      if (detail case final text?)
        Text(text, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

enum _Metric {
  duration('时长', '分钟', '按本地结束日期汇总，时长扣除预备拍。'),
  speed('速度', 'BPM', '每个条目取当天各次练习中最高的结束 BPM。'),
  accuracy('精度', '%', '准时击弦数 ÷ 有效击弦数。准时率受速度、细分和容差影响。'),
  count('次数', '次', '按本地结束日期统计练习次数。'),
  bars('小节', '个', '按本地结束日期统计经过的完整小节。');

  const _Metric(this.label, this.unit, this.description);
  final String label, unit, description;
  bool get grouped => this == speed || this == accuracy;

  double? value(_Totals totals) => switch (this) {
    duration => totals.minutes,
    speed => totals.peakEndBpm,
    accuracy => totals.hits == 0 ? null : 100 * totals.onTime / totals.hits,
    count => totals.count.toDouble(),
    bars => totals.bars.toDouble(),
  };

  String format(double value) {
    final number = switch (this) {
      duration when value > 0 && value < 0.1 => '<0.1',
      duration || speed || accuracy => value.toStringAsFixed(1),
      _ => value.toStringAsFixed(0),
    };
    return this == accuracy ? '$number%' : '$number $unit';
  }

  String summary(_Totals totals) {
    final result = value(totals);
    if (result == null) return totals.count == 0 ? '暂无练习' : '暂无有效检测数据';
    if (this == accuracy) return '${format(result)} · ${totals.hits} 次有效击弦';
    return format(result);
  }
}

class _Totals {
  double durationMs = 0;
  int count = 0;
  int bars = 0;
  int hits = 0;
  int onTime = 0;
  double? peakEndBpm;

  double get minutes => durationMs / Duration.millisecondsPerMinute;

  void add(PracticeSession session) {
    durationMs += session.durationMs;
    count++;
    bars += session.bars;
    hits += session.timing?.total ?? 0;
    onTime += session.timing?.onTime ?? 0;
    peakEndBpm = math.max(peakEndBpm ?? 0, session.endBpm);
  }
}

const _entryColors = [
  RhythmColors.wave,
  RhythmColors.waveSecondary,
  RhythmColors.warning,
  RhythmColors.success,
  RhythmColors.danger,
  RhythmColors.accent,
  Color(0xFF846021),
  Color(0xFF9A427D),
];

class _DailyChart extends StatefulWidget {
  const _DailyChart({
    super.key,
    required this.range,
    required this.days,
    required this.colors,
    required this.metric,
    required this.onDay,
  });

  final DateTimeRange range;
  final _DailyTotals days;
  final Map<GlobalPracticeEntry, Color> colors;
  final _Metric metric;
  final ValueChanged<DateTime> onDay;

  @override
  State<_DailyChart> createState() => _DailyChartState();
}

class _DailyChartState extends State<_DailyChart> {
  final _scroll = ScrollController();
  static const _axisWidth = 40.0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final start = widget.range.start;
    final end = widget.range.end;
    // Calendar-day counts stay correct across daylight saving changes.
    final length =
        DateTime.utc(
          end.year,
          end.month,
          end.day,
        ).difference(DateTime.utc(start.year, start.month, start.day)).inDays +
        1;
    final dates = [
      for (var index = 0; index < length; index++)
        DateUtils.addDaysToDate(start, index),
    ];
    final style = Theme.of(context).textTheme.bodySmall;
    final grouped = widget.metric.grouped;
    final dailyEntries = [
      for (final day in dates)
        [
          for (final MapEntry(:key, :value)
              in (widget.days[day] ?? const <GlobalPracticeEntry, _Totals>{})
                  .entries)
            if (widget.metric.value(value) case final amount?)
              (entry: key, amount: amount),
        ],
    ];
    final maxRods = grouped
        ? dailyEntries.fold(
            1,
            (count, entries) => math.max(count, entries.length),
          )
        : 1;
    return LayoutBuilder(
      builder: (context, constraints) {
        final minSlot = math.max(22.0, 10.0 * maxRods + 8);
        final width = math.max(
          constraints.maxWidth,
          _axisWidth + minSlot * length,
        );
        final slot = (width - _axisWidth) / length;
        final titleInterval = (48 / slot).ceil();
        final rodWidth = (slot * .66 / maxRods).clamp(4.0, 34.0);
        var peak = 0.0;
        final groups = <BarChartGroupData>[];
        for (final (index, parts) in dailyEntries.indexed) {
          if (grouped && parts.isNotEmpty) {
            groups.add(
              BarChartGroupData(
                x: index,
                barsSpace: 2,
                barRods: [
                  for (final (:entry, :amount) in parts)
                    BarChartRodData(
                      toY: amount,
                      width: rodWidth,
                      color: widget.colors[entry],
                      borderRadius: BorderRadius.zero,
                    ),
                ],
              ),
            );
            for (final part in parts) {
              peak = math.max(peak, part.amount);
            }
            continue;
          }
          final stacks = <BarChartRodStackItem>[];
          var height = 0.0;
          for (final (:entry, :amount) in parts) {
            final next = height + amount;
            if (next == height) continue;
            stacks.add(
              BarChartRodStackItem(height, next, widget.colors[entry]!),
            );
            height = next;
          }
          peak = math.max(peak, height);
          groups.add(
            BarChartGroupData(
              x: index,
              barRods: [
                BarChartRodData(
                  toY: height,
                  width: rodWidth,
                  borderRadius: BorderRadius.zero,
                  rodStackItems: stacks,
                ),
              ],
            ),
          );
        }
        final interval = widget.metric == _Metric.accuracy
            ? 25.0
            : math.max(1.0, (peak / 4).ceilToDouble());
        return Scrollbar(
          controller: _scroll,
          thumbVisibility: width > constraints.maxWidth,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            reverse: true,
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              width: width,
              height: 226,
              child: BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  minY: 0,
                  maxY: widget.metric == _Metric.accuracy
                      ? 100
                      : math.max(interval, (peak / interval).ceil() * interval),
                  barGroups: groups,
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: interval,
                    getDrawingHorizontalLine: (_) => const FlLine(
                      color: RhythmColors.border,
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: _axisWidth,
                        interval: interval,
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 26,
                        getTitlesWidget: (value, meta) {
                          final index = value.toInt();
                          if ((length - 1 - index) % titleInterval != 0) {
                            return const SizedBox.shrink();
                          }
                          final day = dates[index];
                          return SideTitleWidget(
                            meta: meta,
                            fitInside: SideTitleFitInsideData.fromTitleMeta(
                              meta,
                            ),
                            child: Text(
                              '${day.month}/${day.day}',
                              style: style,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    touchCallback: (event, response) {
                      final index = response?.spot?.touchedBarGroupIndex;
                      if (event is FlTapUpEvent &&
                          index != null &&
                          widget.days.containsKey(dates[index])) {
                        widget.onDay(dates[index]);
                      }
                    },
                    touchTooltipData: BarTouchTooltipData(
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipItem: (group, _, rod, index) {
                        final entries = dailyEntries[group.x];
                        if (entries.isEmpty) return null;
                        final label = grouped
                            ? '${entries[index].entry.label}\n'
                            : '';
                        return BarTooltipItem(
                          '${practiceDateKey(dates[group.x])}\n$label${widget.metric.format(rod.toY)}',
                          const TextStyle(color: Colors.white),
                        );
                      },
                    ),
                  ),
                ),
                duration: Duration.zero,
              ),
            ),
          ),
        );
      },
    );
  }
}
