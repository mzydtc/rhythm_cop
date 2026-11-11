import 'package:flutter/material.dart';

import '../models/practice_plan.dart';
import '../services/practice_log.dart';
import 'practice_month_calendar.dart';

class PracticeCalendar extends StatelessWidget {
  const PracticeCalendar({
    super.key,
    required this.day,
    required this.agenda,
    required this.sessions,
    required this.onDay,
    required this.onEditPlan,
    required this.onCheckIn,
    required this.onApply,
    this.showPlanControls = true,
  });

  final bool showPlanControls;
  final DateTime day;
  final PracticeAgenda agenda;
  final List<PracticeSession> sessions;
  final ValueChanged<DateTime> onDay;
  final ValueChanged<PracticePeriod>? onEditPlan;
  final VoidCallback? onCheckIn;
  final ValueChanged<PracticePlan>? onApply;

  @override
  Widget build(BuildContext context) {
    final daily = <String, List<PracticeSession>>{};
    for (final session in sessions) {
      (daily[practiceDateKey(session.endedAt.toLocal())] ??= []).add(session);
    }
    final dayKey = practiceDateKey(day);
    final plan = agenda.planFor(day);
    final report = PracticeDayReport(daily[dayKey] ?? [], plan);
    final checked = agenda.checkIns.contains(dayKey);
    final accuracy = report.accuracy;
    final seconds = (report.durationMs / 1000).floor();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                PracticeMonthCalendar(
                  date: day,
                  onDate: onDay,
                  practiced: daily.keys.toSet(),
                  checkedIn: agenda.checkIns,
                ),
                const Text('• 已练习   ✓ 已打卡'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (showPlanControls)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final period in PracticePeriod.values)
                OutlinedButton(
                  onPressed: onEditPlan == null
                      ? null
                      : () => onEditPlan!(period),
                  child: Text(
                    '${agenda.plans.any((p) => p.period == period && p.covers(day)) ? '编辑' : '设置'}${period.label}',
                  ),
                ),
            ],
          ),
        const SizedBox(height: 12),
        Text('$dayKey 每日报告', style: Theme.of(context).textTheme.titleLarge),
        if (plan != null) ...[
          Text(
            '${plan.period.label} · 每天 ${plan.dailyMinutes} 分钟 · '
            '${plan.bpm} BPM · ${plan.method.label} · 准时率 ≥ ${plan.accuracyGoal}%',
          ),
          Text(
            '练习量${report.volumeMet ? '已达标' : '待达标'} · 节奏质量${report.qualityMet ? '已达标' : '待达标'}',
          ),
        ] else
          const Text('当天没有计划。设置周计划或月计划后可按目标打卡。'),
        const SizedBox(height: 8),
        Text(
          '${report.sessions.length} 次练习 · ${seconds ~/ 60} 分 ${seconds % 60} 秒 · ${report.bars} 个完整小节',
        ),
        if (accuracy == null)
          const Text('暂无有效击弦数据')
        else
          Text(
            '准时 ${accuracy.toStringAsFixed(1)}% · ${report.hits} 次有效击弦 · 提前 ${report.early} 次 · 滞后 ${report.late} 次',
          ),
        if (report.early != report.late)
          Text(
            report.early > report.late ? '今天超出容差的击弦偏早居多。' : '今天超出容差的击弦偏晚居多。',
          ),
        if (report.sessions.any((s) => s.timing == null))
          const Text('检测不完整的练习计入练习量，节奏质量只汇总有效检测数据。'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: checked || !report.canCheckIn ? null : onCheckIn,
              child: Text(checked ? '已打卡' : '打卡'),
            ),
            if (plan != null && DateUtils.isSameDay(day, DateTime.now()))
              OutlinedButton(
                onPressed: onApply == null ? null : () => onApply!(plan),
                child: const Text('开始今日计划'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        const Text('单日计划优先于周计划，周计划优先于月计划。打卡按本范围的当天时长和有效击弦准时率判定。'),
      ],
    );
  }
}
