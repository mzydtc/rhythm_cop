import 'package:flutter/material.dart';

import '../models/practice_plan.dart';
import '../services/practice_log.dart';
import 'rhythm_theme.dart';

String practicePlanSummary(PracticePlan plan) =>
    '${plan.period.label} · ${plan.dailyMinutes} 分钟 · ${plan.bpm}'
    '${plan.method == PracticeMethod.ramp ? ' → ${plan.targetBpm}' : ''} BPM · '
    '${plan.method.label} · 准时率 ≥ ${plan.accuracyGoal}%';

class PracticeSchedule extends StatelessWidget {
  const PracticeSchedule({
    super.key,
    required this.entries,
    required this.onView,
    required this.onStart,
    required this.onStartAll,
    this.onSkip,
    this.onEdit,
    this.canStart = true,
  });

  final Future<List<PracticeScheduleEntry>> entries;
  final ValueChanged<PracticeScheduleEntry> onView, onStart;
  final ValueChanged<List<PracticeScheduleEntry>> onStartAll;
  final ValueChanged<PracticeScheduleEntry>? onSkip;
  final ValueChanged<PracticeScheduleEntry>? onEdit;
  final bool canStart;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: entries,
    builder: (context, snapshot) {
      if (snapshot.hasError) return Text('无法读取今日练习：${snapshot.error}');
      final schedule = snapshot.data;
      if (schedule == null) return const LinearProgressIndicator();
      if (schedule.isEmpty) return const Text('这一天没有排定练习。可以在项目或条目中设置计划。');
      final pending = schedule
          .where((entry) => !entry.achieved && !entry.skipped)
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(
                avatar: const Icon(Icons.checklist, size: 16),
                label: Text(
                  '共 ${schedule.length} 项 · ${schedule.where((entry) => entry.checkedIn).length} 项已打卡',
                ),
                backgroundColor: RhythmColors.glass,
                side: const BorderSide(color: RhythmColors.border),
              ),
              if (canStart)
                FilledButton.icon(
                  onPressed: pending.isEmpty ? null : () => onStartAll(pending),
                  icon: const Icon(Icons.playlist_play),
                  label: const Text('全部开始练习'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          for (final entry in schedule) _entryCard(context, entry),
        ],
      );
    },
  );

  Widget _entryCard(BuildContext context, PracticeScheduleEntry entry) {
    final achieved = entry.achieved;
    final task = entry.generatedTask;
    final fallback = task?.fallbackBpm;
    final text = Theme.of(context).textTheme;
    final details = ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 18,
        backgroundColor: RhythmColors.mint,
        foregroundColor: RhythmColors.accent,
        child: Icon(
          entry.item == null ? Icons.folder_outlined : Icons.music_note,
          size: 18,
        ),
      ),
      title: Text(
        entry.item == null
            ? '${entry.project.name} · 项目计划'
            : entry.project.scopeName(entry.item),
        style: text.titleMedium,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            practicePlanSummary(entry.plan),
            style: text.bodySmall?.copyWith(fontSize: 13),
          ),
          if (entry.generatedTask case final task?)
            Text(
              '${task.purpose.label} · ${task.reason}'
              '${task.plan.firstBar == null ? '' : ' · 第 ${task.plan.firstBar}–${task.plan.lastBar} 小节'}',
            ),
          const SizedBox(height: 3),
          Text(
            '${entry.status} · 已练 ${(entry.report.durationMs / 60000).toStringAsFixed(1)} 分钟',
            style: text.bodySmall?.copyWith(
              color: achieved ? RhythmColors.success : RhythmColors.muted,
            ),
          ),
        ],
      ),
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        TextButton(onPressed: () => onView(entry), child: const Text('查看详情')),
        if (task != null && onEdit != null && entry.report.sessions.isEmpty)
          TextButton(
            onPressed: () => onEdit!(entry),
            child: const Text('编辑任务'),
          ),
        if (canStart &&
            !achieved &&
            onSkip != null &&
            (entry.skipped || entry.report.sessions.isEmpty))
          TextButton(
            onPressed: () => onSkip!(entry),
            child: Text(entry.skipped ? '取消跳过' : '跳过'),
          ),
        if (canStart)
          FilledButton.tonal(
            onPressed: entry.skipped ? null : () => onStart(entry),
            child: const Text('开始计划'),
          ),
        if (canStart &&
            !entry.skipped &&
            !achieved &&
            entry.report.sessions.isNotEmpty &&
            task != null &&
            fallback != null &&
            fallback < entry.plan.bpm)
          TextButton(
            onPressed: () {
              final reduced = task.edit(bpm: fallback);
              onStart(
                PracticeScheduleEntry(
                  entry.project,
                  entry.item,
                  reduced.plan,
                  entry.report,
                  false,
                  generatedTask: reduced,
                ),
              );
            },
            child: Text('回退至 $fallback BPM'),
          ),
      ],
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= 570
              ? Row(
                  children: [
                    Expanded(child: details),
                    const SizedBox(width: 12),
                    actions,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [details, actions],
                ),
        ),
      ),
    );
  }
}
