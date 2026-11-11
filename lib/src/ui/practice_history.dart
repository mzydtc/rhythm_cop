import 'package:flutter/material.dart';

import '../services/practice_log.dart';
import 'practice_calendar.dart';
import 'practice_timing_analysis.dart';

class ScopedPracticeHistory extends StatefulWidget {
  const ScopedPracticeHistory({
    super.key,
    required this.log,
    required this.project,
    required this.item,
    required this.day,
    required this.onDay,
    required this.onCheckedIn,
    required this.canEdit,
    required this.onDetails,
  });

  final PracticeLog log;
  final PracticeProject project;
  final PracticeItem? item;
  final DateTime day;
  final ValueChanged<DateTime> onDay;
  final VoidCallback onCheckedIn, onDetails;
  final bool canEdit;

  @override
  State<ScopedPracticeHistory> createState() => _ScopedPracticeHistoryState();
}

class _ScopedPracticeHistoryState extends State<ScopedPracticeHistory> {
  late var _data = _load();
  bool _saving = false;
  String? _error;

  Future<(PracticeAgenda, List<PracticeSession>)> _load() async {
    final project = widget.project;
    final item = widget.item;
    final (agenda, sessions) = await (
      widget.log.agenda(project, item),
      widget.log.sessions(project),
    ).wait;
    return (
      agenda,
      item == null
          ? sessions
          : sessions.where((session) => session.itemId == item.id).toList(),
    );
  }

  Future<void> _checkIn() async {
    if (_saving || !widget.canEdit) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.log.checkIn(widget.project, widget.item, widget.day);
      if (!mounted) return;
      _data = _load();
      widget.onCheckedIn();
    } catch (error) {
      if (mounted) _error = '打卡失败：$error';
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
    children: [
      Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${widget.item?.name ?? widget.project.name} · 练习历史',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          TextButton(onPressed: widget.onDetails, child: const Text('返回详情')),
        ],
      ),
      if (_saving) const LinearProgressIndicator(),
      if (_error case final error?) Text(error),
      FutureBuilder(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Text('无法读取练习记录');
          final data = snapshot.data;
          if (data == null) return const LinearProgressIndicator();
          final (agenda, sessions) = data;
          return PracticeHistory(
            day: widget.day,
            agenda: agenda,
            sessions: sessions,
            onDay: widget.onDay,
            onCheckIn:
                widget.canEdit &&
                    !_saving &&
                    widget.project.state.active &&
                    !widget.project.isQuickStart &&
                    (widget.item?.state.active ?? true)
                ? _checkIn
                : null,
          );
        },
      ),
    ],
  );
}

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
