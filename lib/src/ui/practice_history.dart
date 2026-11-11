import 'package:flutter/material.dart';

import '../services/practice_log.dart';
import 'practice_calendar.dart';
import 'practice_timing_analysis.dart';

class PracticeHistory extends StatelessWidget {
  const PracticeHistory({
    super.key,
    required this.day,
    required this.agenda,
    required this.sessions,
    required this.onDay,
    required this.onCheckIn,
  });

  final DateTime day;
  final PracticeAgenda agenda;
  final List<PracticeSession> sessions;
  final ValueChanged<DateTime> onDay;
  final VoidCallback? onCheckIn;

  @override
  Widget build(BuildContext context) {
    final daily =
        sessions
            .where((s) => DateUtils.isSameDay(s.endedAt.toLocal(), day))
            .toList()
          ..sort((a, b) => b.endedAt.compareTo(a.endedAt));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PracticeCalendar(
          day: day,
          agenda: agenda,
          sessions: sessions,
          onDay: onDay,
          onEditPlan: null,
          showPlanControls: false,
          onCheckIn: onCheckIn,
          onApply: null,
        ),
        const SizedBox(height: 16),
        Text('练习明细', style: Theme.of(context).textTheme.titleLarge),
        if (daily.isEmpty) const Text('当天暂无练习记录。'),
        for (final session in daily)
          ListTile(
            title: Text(
              '${_date(session.endedAt)} · ${(session.durationMs / 60000).toStringAsFixed(1)} 分钟',
            ),
            subtitle: Text(
              '${session.method?.label ?? '自由练习'} · ${session.settings.bpm.toStringAsFixed(0)} BPM · ${session.bars} 小节 · 准时率 ${session.timing?.accuracyPercent.toStringAsFixed(1) ?? '—'}%',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(_date(session.endedAt)),
                content: SizedBox(
                  width: 640,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '${session.settings.beatsPerBar}/${session.settings.beatUnit} 拍 · ${session.settings.subdivision.label} · 容差 ±${session.settings.toleranceMs.toStringAsFixed(0)} ms',
                        ),
                        PracticeTimingAnalysis(sessions: [session]),
                      ],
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
            ),
          ),
      ],
    );
  }

  String _date(DateTime value) {
    final local = value.toLocal();
    return '${local.year}/${local.month}/${local.day} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
}
