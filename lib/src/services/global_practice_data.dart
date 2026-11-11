import '../models/practice_plan.dart';
import 'practice_log.dart';
import 'practice_weekly_achievement.dart';

class GlobalPracticeEntry {
  const GlobalPracticeEntry({
    required this.id,
    required this.label,
    required this.sessions,
    this.weeklyPlan,
  });

  final (String, String?) id;
  final String label;
  final List<PracticeSession> sessions;
  final WeeklyPlanScope? weeklyPlan;
}

Future<List<GlobalPracticeEntry>> loadGlobalPracticeEntries(
  PracticeLog log, {
  PracticeProject? project,
  PracticeItem? item,
}) async {
  final entries = <GlobalPracticeEntry>[];
  final tree = project == null
      ? await log.tree()
      : {
          project: item == null ? await log.items(project) : [item],
        };
  for (final MapEntry(key: project, value: items) in tree.entries) {
    final sessions = await log.sessions(project);
    final projectSessions = <PracticeSession>[];
    final sessionsByItem = <String, List<PracticeSession>>{};
    for (final session in sessions) {
      final itemId =
          session.itemId ?? (project.isQuickStart ? quickStartItem.id : null);
      if (item != null && item.id != itemId) continue;
      if (itemId == null) {
        projectSessions.add(session);
      } else {
        (sessionsByItem[itemId] ??= []).add(session);
      }
    }

    // Project goals use the whole project's practice, as in the daily schedule.
    final projectPlan = item == null && project.hasProjectLabel
        ? await _weeklyPlan(log, project, null, sessions)
        : null;
    if (projectSessions.isNotEmpty || projectPlan != null) {
      entries.add(
        GlobalPracticeEntry(
          id: (project.id, null),
          label: _entryLabel(
            project,
            project.hasProjectLabel ? '${project.name} / 项目级练习' : '独立练习',
          ),
          sessions: projectSessions,
          weeklyPlan: projectPlan,
        ),
      );
    }

    entries.addAll(
      await Future.wait(
        items.map((item) async {
          final itemSessions = sessionsByItem.remove(item.id) ?? const [];
          return GlobalPracticeEntry(
            id: (project.id, item.id),
            label: _entryLabel(project, project.scopeName(item), item: item),
            sessions: itemSessions,
            weeklyPlan: project.isQuickStart
                ? null
                : await _weeklyPlan(log, project, item, itemSessions),
          );
        }),
      ),
    );

    for (final MapEntry(key: itemId, value: sessions)
        in sessionsByItem.entries) {
      final item = PracticeItem(itemId, '未知条目（$itemId）');
      entries.add(
        GlobalPracticeEntry(
          id: (project.id, item.id),
          label: _entryLabel(project, project.scopeName(item)),
          sessions: sessions,
        ),
      );
    }
  }
  return entries;
}

Future<WeeklyPlanScope?> _weeklyPlan(
  PracticeLog log,
  PracticeProject project,
  PracticeItem? item,
  List<PracticeSession> sessions,
) async {
  final agenda = await log.agenda(project, item);
  if (!agenda.enabled ||
      !agenda.plans.any((plan) => plan.period == PracticePeriod.week)) {
    return null;
  }
  return (agenda: agenda, sessions: sessions);
}

String _entryLabel(
  PracticeProject project,
  String label, {
  PracticeItem? item,
}) {
  if (project.state.deleted || item?.state.deleted == true) {
    return '$label（回收站）';
  }
  if (project.state.archived || item?.state.archived == true) {
    return '$label（已归档）';
  }
  return label;
}
