import 'package:flutter/material.dart';

import '../services/practice_log.dart';
import 'practice_month_calendar.dart';

class PracticeSidebarCalendar extends StatelessWidget {
  const PracticeSidebarCalendar({
    super.key,
    required this.date,
    required this.onDate,
    this.onClear,
    this.trailing = const [],
  });

  final DateTime? date;
  final ValueChanged<DateTime>? onDate;
  final VoidCallback? onClear;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    children: [
      if (onClear != null)
        ListTile(
          dense: true,
          title: const Text('全部日期'),
          selected: date == null,
          onTap: onClear,
        ),
      PracticeMonthCalendar(date: date, onDate: onDate, compact: true),
      TextButton(
        onPressed: onDate == null
            ? null
            : () => onDate!(DateUtils.dateOnly(DateTime.now())),
        child: const Text('回到今天'),
      ),
      ...trailing,
    ],
  );
}

class PracticeSidebarStatuses extends StatelessWidget {
  const PracticeSidebarStatuses({
    super.key,
    required this.entries,
    required this.selected,
    required this.onSelect,
  });

  final Future<List<PracticeStatusEntry>> entries;
  final PracticeItemStatus? selected;
  final ValueChanged<PracticeItemStatus?> onSelect;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: entries,
    builder: (context, snapshot) => ListView(
      children: [
        ListTile(
          dense: true,
          title: const Text('全部状态'),
          selected: selected == null,
          onTap: () => onSelect(null),
        ),
        for (final status in PracticeItemStatus.values)
          ListTile(
            dense: true,
            title: Text(status.label),
            trailing: snapshot.data == null
                ? null
                : Text(
                    '${snapshot.data!.where((entry) => entry.status == status).length}',
                  ),
            selected: selected == status,
            onTap: () => onSelect(status),
          ),
      ],
    ),
  );
}

class PracticeBoard extends StatelessWidget {
  const PracticeBoard({
    super.key,
    required this.entries,
    required this.status,
    required this.onSelect,
  });

  final Future<List<PracticeStatusEntry>> entries;
  final PracticeItemStatus? status;
  final void Function(PracticeProject, PracticeItem) onSelect;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: entries,
    builder: (context, snapshot) {
      final items = snapshot.data;
      final statuses = status == null ? PracticeItemStatus.values : [status!];
      return LayoutBuilder(
        builder: (context, constraints) {
          const padding = 20.0;
          const spacing = 12.0;
          final available = constraints.maxWidth - 2 * padding;
          final columns = ((available + spacing) / (188 + spacing))
              .floor()
              .clamp(1, statuses.length);
          final width = (available - (columns - 1) * spacing) / columns;
          return ListView(
            padding: const EdgeInsets.all(padding),
            children: [
              Text('练习看板', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              if (snapshot.hasError)
                const Text('无法读取条目状态')
              else if (items == null)
                const LinearProgressIndicator()
              else
                Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final status in statuses)
                      SizedBox(
                        width: width,
                        child: _column(context, status, items),
                      ),
                  ],
                ),
            ],
          );
        },
      );
    },
  );

  Widget _column(
    BuildContext context,
    PracticeItemStatus status,
    List<PracticeStatusEntry> entries,
  ) {
    final items = entries.where((entry) => entry.status == status).toList();
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            dense: true,
            title: Text(
              '${status.label} · ${items.length}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          const Divider(height: 1),
          if (items.isEmpty)
            const Padding(padding: EdgeInsets.all(16), child: Text('暂无条目')),
          for (final entry in items)
            ListTile(
              dense: true,
              title: Text(entry.item.name),
              subtitle: entry.project.hasProjectLabel
                  ? Text(entry.project.name)
                  : null,
              onTap: () => onSelect(entry.project, entry.item),
            ),
        ],
      ),
    );
  }
}
