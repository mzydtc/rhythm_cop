import 'package:flutter/material.dart';

import '../models/practice_plan.dart';
import '../services/audio_controller.dart';
import '../services/global_practice_data.dart';
import '../services/practice_log.dart';
import '../services/practice_plan_generator.dart';
import '../services/practice_recommendation_report.dart';
import '../services/recording_history.dart';
import 'global_practice_statistics.dart';
import 'practice_schedule.dart';
import 'practice_planner.dart';

import 'practice_history.dart';
import 'practice_tree.dart';
import 'rhythm_theme.dart';
import 'practice_score.dart';
import 'practice_plan_dialog.dart';

typedef PracticeLaunch = ({
  PracticeProject project,
  PracticeItem? item,
  PracticePlan? plan,
});

class PracticePage extends StatefulWidget {
  const PracticePage({
    super.key,
    required this.controller,
    required this.onStart,
    required this.onLibraryChanged,
    required this.onSelection,
    required this.onItemsMoved,
    this.onOpenRecording,
    this.onOpenSchedule,
    this.onOpenRecordingAt,
  });

  final AudioController controller;
  final ValueChanged<List<PracticeLaunch>> onStart;
  final VoidCallback onLibraryChanged;
  final void Function(List<PracticeItemDrag>, PracticeProject) onItemsMoved;
  final void Function(PracticeProject?, PracticeItem?) onSelection;
  final ValueChanged<RecordingEntry>? onOpenRecording;
  final ValueChanged<DateTime>? onOpenSchedule;
  final void Function(RecordingEntry, double)? onOpenRecordingAt;

  @override
  State<PracticePage> createState() => PracticePageState();
}

typedef _PracticeData = ({
  List<PracticeSession> sessions,
  PracticeAgenda agenda,
  List<PracticeItem> items,
  Map<String, PracticeAgenda> itemAgendas,
});

class PracticePageState extends State<PracticePage> {
  AudioController get _controller => widget.controller;
  PracticeLog get _log => _controller.practiceLog;
  late PracticeProject? _project = _controller.practiceProject;
  late PracticeItem? _item = _controller.practiceItem;
  late Future<_PracticeData>? _data = _load();
  ({
    Future<List<GlobalPracticeEntry>> entries,
    Future<GeneratedPracticeHistory> generatedHistory,
    PracticeProject? project,
    PracticeItem? item,
  })?
  _statistics;
  Future<Map<PracticeProject, List<PracticeItem>>>? _overview;
  PracticeLocation? _overviewLocation;
  bool _saving = false;
  bool _planning = false;
  bool _information = true;
  bool _showSchedule = false;
  DateTime _scheduleDate = DateUtils.dateOnly(DateTime.now());
  late Future<List<PracticeScheduleEntry>> _schedule = _log.schedule(
    _scheduleDate,
  );
  DateTime _day = DateUtils.dateOnly(DateTime.now());
  String? _error;
  Future<_PracticeData>? _load() {
    final project = _project;
    return project == null ? null : _loadScope(project, _item);
  }

  Future<_PracticeData> _loadScope(
    PracticeProject project,
    PracticeItem? item,
  ) async {
    final sessions = await _log.sessions(project);
    final items = await _log.items(project);
    return (
      sessions: item == null
          ? sessions
          : sessions.where((s) => s.itemId == item.id).toList(),
      agenda: await _log.agenda(project, item),
      items: items,
      itemAgendas: {
        if (item == null)
          for (final child in items)
            if (!child.state.deleted)
              child.id: await _log.agenda(project, child),
      },
    );
  }

  void showScope(PracticeProject project, PracticeItem? item, {DateTime? day}) {
    final data = _loadScope(project, item);
    setState(() {
      _project = project;
      _item = item;
      _data = data;
      _overview = null;
      _statistics = null;
      _showSchedule = false;
      _information = true;
      _error = null;
      _day = day ?? DateUtils.dateOnly(DateTime.now());
    });
    widget.onSelection(project, item);
  }

  void showOverview(
    Future<Map<PracticeProject, List<PracticeItem>>> projects,
    PracticeLocation? location,
  ) {
    setState(() {
      _overview = projects;
      _overviewLocation = location;
      _project = null;
      _item = null;
      _data = null;
      _statistics = null;
      _showSchedule = false;
      _error = null;
    });
  }

  void showStatistics() => _showStatistics(
    _project ?? _controller.practiceProject,
    _project == null ? _controller.practiceItem : _item,
  );

  void showScopeStatistics(PracticeProject? project, PracticeItem? item) =>
      _showStatistics(project, item);

  void _showStatistics(PracticeProject? project, PracticeItem? item) {
    final entries = loadGlobalPracticeEntries(
      _log,
      project: project,
      item: item,
    );
    setState(() {
      _statistics = (
        entries: entries,
        generatedHistory: _log.generatedPracticeHistory(),
        project: project,
        item: item,
      );
      if (project != null) {
        _project = project;
        _item = item;
      }
    });
  }

  void showSchedule(DateTime date) {
    final schedule = _log.schedule(date);
    setState(() {
      _error = null;
      _overview = null;
      _statistics = null;
      _schedule = schedule;
      _scheduleDate = date;
      _showSchedule = true;
    });
  }

  void showHistory() {
    final project = _project ?? _controller.practiceProject;
    if (project != null) {
      showScope(project, _project == null ? _controller.practiceItem : _item);
    }
    setState(() {
      _statistics = null;
      _showSchedule = false;
      _information = false;
    });
  }

  void _reloadScope() {
    if (!mounted) return;
    final data = _load();
    setState(() {
      _data = data;
    });
  }

  Future<void> _generatePlan(List<GlobalPracticeEntry> entries) async {
    if (_planning) return;
    setState(() => _planning = true);
    final byId = {for (final entry in entries) entry.id: entry};
    try {
      final subjects = <PracticePlanSubject>[];
      final today = DateTime.now();
      for (final MapEntry(key: project, value: items)
          in (await _log.tree()).entries) {
        if (!project.state.active || project.isQuickStart) continue;
        for (final item in [if (project.hasProjectLabel) null, ...items]) {
          if (item != null && !item.state.active) continue;
          final entry = byId[(project.id, item?.id)];
          if (entry == null) continue;
          final agenda = await _log.agenda(project, item);
          final plan = agenda.enabled ? agenda.planFor(today) : null;
          subjects.add((
            entry: entry,
            familiarBpm: plan?.bpm ?? project.currentBpm,
            targetBpm: plan?.targetBpm ?? project.targetBpm,
            accuracyGoal: plan?.accuracyGoal ?? 90,
          ));
        }
      }
      if (!mounted) return;
      if (subjects.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('所选范围内没有可安排的条目。')));
        return;
      }
      final draft = await showPracticePlanner(context, subjects);
      if (draft == null || !mounted) return;
      await _save(() async {
        await _log.saveGeneratedPlan(draft);
        if (!mounted) return;
        final dates = draft.tasks.map((task) => task.plan.start).toList()
          ..sort();
        (widget.onOpenSchedule ?? showSchedule)(dates.first);
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('无法生成练习计划：$error')));
      }
    } finally {
      if (mounted) setState(() => _planning = false);
    }
  }

  Future<void> _save(Future<void> Function() action) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) widget.onLibraryChanged();
    } catch (error) {
      if (mounted) setState(() => _error = '操作失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editProject([
    PracticeProject? project,
    bool nameOnly = false,
  ]) async {
    var name = project?.name ?? '';
    final confirmed = await _showForm(
      project == null
          ? '新建练习项目'
          : nameOnly
          ? '重命名项目'
          : '编辑练习项目',
      [_nameField('项目名称', name, (value) => name = value)],
    );
    if (!confirmed || !mounted) return;
    await _save(() async {
      final saved = await _log.saveProject(
        project: project,
        name: name,
        currentBpm: project?.currentBpm ?? 80,
        targetBpm: project?.targetBpm ?? 100,
      );
      if (!mounted) return;
      if (_controller.practiceProject?.id == saved.id) {
        _controller.selectPracticeProject(
          saved,
          item: _controller.practiceItem,
        );
      }
      showScope(saved, null);
    });
  }

  Future<void> moveItem(
    PracticeItemDrag source,
    PracticeProject destination,
    PracticeItem? target,
  ) async {
    if (_saving || _controller.settingsLocked) return;
    final groupWith = destination.hasProjectLabel ? null : target;
    if (groupWith == null && source.project.id == destination.id) return;
    await _save(() async {
      final entries = [
        source,
        if (groupWith != null) (project: destination, item: groupWith),
      ];
      var targetProject = destination;
      if (groupWith != null) {
        var name = groupWith.name;
        final confirmed = await _showForm('将两个条目归入新项目', [
          _nameField('项目名称', name, (value) => name = value),
        ]);
        if (!confirmed || !mounted || _controller.settingsLocked) return;
        targetProject = await _log.saveProject(
          name: name,
          currentBpm: 80,
          targetBpm: 100,
        );
      }
      try {
        await _log.moveItems(entries, targetProject);
      } catch (_) {
        if (groupWith != null) {
          await _log.saveProject(
            project: targetProject,
            name: targetProject.name,
            currentBpm: targetProject.currentBpm,
            targetBpm: targetProject.targetBpm,
            state: targetProject.state.copyWith(deleted: true),
          );
        }
        rethrow;
      }
      if (!mounted) return;
      for (final entry in entries) {
        if (_controller.practiceProject?.id == entry.project.id &&
            _controller.practiceItem?.id == entry.item.id) {
          _controller.selectPracticeProject(targetProject, item: entry.item);
        }
      }
      widget.onItemsMoved(entries, targetProject);
      showScope(targetProject, source.item);
      widget.onLibraryChanged();
      final previousProjects = {
        for (final entry in entries)
          if (entry.project.hasProjectLabel &&
              entry.project.id != targetProject.id)
            entry.project.id: entry.project,
      };
      for (final project in previousProjects.values) {
        if ((await _log.items(project)).any((item) => !item.state.deleted) ||
            !mounted) {
          continue;
        }
        final remove = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('移除空项目？'),
            content: Text('「${project.name}」已没有条目，是否移到回收站？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('保留项目'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('移到回收站'),
              ),
            ],
          ),
        );
        if (remove != true) continue;
        if ((await _log.items(project)).any((item) => !item.state.deleted)) {
          continue;
        }
        await _log.saveProject(
          project: project,
          name: project.name,
          currentBpm: project.currentBpm,
          targetBpm: project.targetBpm,
          state: project.state.copyWith(deleted: true),
        );
        if (_controller.practiceProject?.id == project.id) {
          _controller.selectPracticeProject(null);
        }
      }
    });
  }

  Future<void> manage(
    PracticeTreeAction action,
    PracticeProject? project,
    PracticeItem? item,
  ) async {
    if (_saving) return;
    if (action == PracticeTreeAction.addProject) {
      await _editProject();
      return;
    }
    if (action == PracticeTreeAction.addStandalone) {
      await _editItem(standalonePractice);
      return;
    }
    if (project == null) return;
    if (project.isQuickStart) return;
    if (action == PracticeTreeAction.removeFromProject && item != null) {
      await moveItem((project: project, item: item), standalonePractice, null);
      return;
    }
    if (action == PracticeTreeAction.addItem) {
      await _editItem(project);
      return;
    }
    if (action == PracticeTreeAction.rename) {
      if (item == null) {
        await _editProject(project, true);
      } else {
        await _editItem(project, item);
      }
      return;
    }
    if (action == PracticeTreeAction.purge) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('彻底删除？'),
          content: Text('将永久删除「${item?.name ?? project.name}」及其计划、练习记录和打卡。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('彻底删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _save(() async {
        await _log.purge(project, item);
        if (!mounted) return;
        if (item != null && project.hasProjectLabel) {
          showScope(project, null);
        } else {
          setState(() {
            _project = null;
            _item = null;
            _data = null;
            _showSchedule = false;
          });
          widget.onSelection(null, null);
        }
      });
      return;
    }
    final state = item?.state ?? project.state;
    final next = switch (action) {
      PracticeTreeAction.pin => state.copyWith(pinned: !state.pinned),
      PracticeTreeAction.archive => state.copyWith(archived: true),
      PracticeTreeAction.trash => state.copyWith(deleted: true),
      PracticeTreeAction.restore =>
        state.deleted
            ? state.copyWith(deleted: false)
            : state.copyWith(archived: false),
      _ => state,
    };
    await _save(() async {
      final updatedProject = item == null
          ? await _log.saveProject(
              project: project,
              name: project.name,
              currentBpm: project.currentBpm,
              targetBpm: project.targetBpm,
              state: next,
            )
          : project;
      final updatedItem = item == null
          ? null
          : await _log.saveItem(project, item.name, item: item, state: next);
      if (!mounted) return;
      final selectedItem = _controller.practiceItem;
      if (_controller.practiceProject?.id == project.id &&
          (item == null || item.id == selectedItem?.id)) {
        final active =
            updatedProject.state.active && (updatedItem?.state.active ?? true);
        _controller.selectPracticeProject(
          active ? updatedProject : null,
          item: item == null ? selectedItem : updatedItem,
        );
      }
      showScope(updatedProject, updatedItem);
    });
  }

  void _startPlan(
    PracticeProject project,
    PracticeItem? item,
    PracticePlan? plan,
  ) {
    widget.onStart([(project: project, item: item, plan: plan)]);
  }

  Future<void> _editGeneratedTask(PracticeScheduleEntry entry) async {
    final task = entry.generatedTask;
    if (task == null) return;
    var bpm = task.plan.bpm;
    var minutes = task.plan.dailyMinutes;
    Widget field(
      String label,
      int initial,
      int low,
      int high,
      ValueChanged<int> save,
    ) => TextFormField(
      initialValue: '$initial',
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label),
      validator: (text) {
        final value = int.tryParse(text?.trim() ?? '');
        return value == null || value < low || value > high
            ? '请输入 $low–$high 的整数'
            : null;
      },
      onSaved: (text) => save(int.parse(text!.trim())),
    );
    final confirmed = await _showForm('编辑未开始的任务', [
      field('速度（BPM）', bpm, 40, 220, (value) => bpm = value),
      field('时长（分钟）', minutes, 1, 60, (value) => minutes = value),
    ]);
    if (!confirmed || !mounted) return;
    await _save(() async {
      final date = _scheduleDate;
      await _log.updateGeneratedTask(task, minutes: minutes, bpm: bpm);
      if (mounted && _showSchedule && _scheduleDate == date) {
        setState(() => _schedule = _log.schedule(date));
      }
    });
  }

  Future<void> _editItem(PracticeProject project, [PracticeItem? item]) async {
    var name = item?.name ?? '';
    final confirmed = await _showForm(item == null ? '新建练习条目' : '编辑练习条目', [
      _nameField('条目名称', name, (value) => name = value),
    ]);
    if (!confirmed || !mounted) return;
    await _save(() async {
      final saved = await _log.saveItem(project, name, item: item);
      if (!mounted) return;
      if (_controller.practiceProject?.id == project.id &&
          _controller.practiceItem?.id == saved.id) {
        _controller.selectPracticeProject(project, item: saved);
      }
      showScope(project, saved);
    });
  }

  Widget _nameField(String label, String initial, ValueChanged<String> save) =>
      TextFormField(
        initialValue: initial,
        autofocus: true,
        maxLength: 60,
        decoration: InputDecoration(labelText: label),
        validator: (value) => (value?.trim() ?? '').isEmpty ? '请输入名称' : null,
        onSaved: (value) => save(value!.trim()),
      );

  Future<bool> _showForm(
    String title,
    List<Widget> fields, {
    void Function(FormState)? beforeValidate,
  }) async {
    final key = GlobalKey<FormState>();
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 360,
                child: Form(
                  key: key,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: fields,
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  final form = key.currentState!;
                  beforeValidate?.call(form);
                  if (!form.validate()) return;
                  form.save();
                  Navigator.pop(context, true);
                },
                child: const Text('保存'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    if (_statistics case final statistics?) {
      final project = statistics.project;
      final item = statistics.item;
      return GlobalPracticeStatistics(
        entries: statistics.entries,
        generatedHistory: statistics.generatedHistory,
        listRecordings: _controller.listHistory,
        onOpenRecording: widget.onOpenRecording,
        onOpenRecordingAt: widget.onOpenRecordingAt,
        onGeneratePlan: _saving || _planning ? null : _generatePlan,
        scope: (project?.id, item?.id),
        title: project == null
            ? '全局统计'
            : '${item?.name ?? project.name} · 统计分析',
        onScopeDetails: project == null ? null : () => showScope(project, item),
      );
    }
    if (_overview case final projects?) return _overviewPage(projects);
    return _information && !_showSchedule && _project != null
        ? _informationPage()
        : _content();
  }

  Widget _overviewPage(
    Future<Map<PracticeProject, List<PracticeItem>>> projects,
  ) => FutureBuilder(
    future: projects,
    builder: (context, snapshot) {
      final entries = snapshot.data;
      final rows = <Widget>[];
      if (entries != null) {
        for (final MapEntry(key: project, value: items) in entries.entries) {
          if (project.hasProjectLabel) {
            if (_overviewRow(project, null) case final row?) rows.add(row);
          }
          for (final item in items) {
            if (_overviewRow(project, item) case final row?) rows.add(row);
          }
        }
      }
      return ListView(
        key: ValueKey(_overviewLocation),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
        children: [
          Text(switch (_overviewLocation) {
            null => '全部练习',
            PracticeLocation.active => '使用中的练习',
            PracticeLocation.archive => '已归档的练习',
            PracticeLocation.trash => '回收站',
          }, style: Theme.of(context).textTheme.headlineSmall),
          if (_saving) const LinearProgressIndicator(),
          if (_error case final error?)
            Text(error, style: const TextStyle(color: RhythmColors.danger)),
          if (snapshot.hasError)
            const Text('无法读取练习项目')
          else if (entries == null)
            const LinearProgressIndicator()
          else if (rows.isEmpty)
            const Text('这里还没有练习项目或条目。')
          else
            ...rows,
        ],
      );
    },
  );

  Widget? _overviewRow(PracticeProject project, PracticeItem? item) {
    final location = project.state.deleted || item?.state.deleted == true
        ? PracticeLocation.trash
        : project.state.archived || item?.state.archived == true
        ? PracticeLocation.archive
        : PracticeLocation.active;
    if (_overviewLocation != null && _overviewLocation != location) {
      return null;
    }
    return ListTile(
      leading: Icon(
        project.isQuickStart
            ? Icons.bolt
            : item == null
            ? Icons.folder_outlined
            : Icons.music_note,
      ),
      title: Text(project.scopeName(item)),
      subtitle: switch (location) {
        PracticeLocation.active => null,
        PracticeLocation.archive => const Text('已归档'),
        PracticeLocation.trash => const Text('在回收站中'),
      },
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showScope(project, item),
    );
  }

  Future<void> _planSettings(PracticeProject project) async {
    final item = _item;
    try {
      final agenda = await _log.agenda(project, item);
      if (!mounted) return;
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => PracticePlanDialog(
          name: item?.name ?? project.name,
          agenda: agenda,
          onSave: (enabled, plans) async {
            for (final plan in plans) {
              await _log.savePlan(project, item, plan);
            }
            await _log.setPlanEnabled(project, item, enabled);
          },
        ),
      );
      if (saved == true && mounted) {
        _reloadScope();
        widget.onLibraryChanged();
      }
    } catch (error) {
      if (mounted) setState(() => _error = '无法读取练习计划：$error');
    }
  }

  Widget _informationPage() {
    final project = _project!;
    final item = _item;
    final editable = _location == PracticeLocation.active;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _scopeTitle(project, item, editable && !project.isQuickStart),
          if (_saving) const LinearProgressIndicator(),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: RhythmColors.danger)),
          FutureBuilder<_PracticeData>(
            future: _data,
            builder: (context, snapshot) {
              final agenda = snapshot.data?.agenda;
              final plan = agenda?.enabled == true
                  ? agenda?.planFor(DateTime.now())
                  : null;
              return Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          snapshot.hasError
                              ? '无法读取练习计划'
                              : project.isQuickStart
                              ? '按当前节拍器设置直接练习，自动记录历史与统计。'
                              : plan == null
                              ? '今日未设置练习计划'
                              : practicePlanSummary(plan),
                        ),
                        if (editable && !project.isQuickStart)
                          TextButton(
                            onPressed: _saving
                                ? null
                                : () => _planSettings(project),
                            child: const Text('设置计划'),
                          ),
                      ],
                    ),
                  ),
                  if (editable)
                    FilledButton(
                      onPressed: _saving || !snapshot.hasData
                          ? null
                          : () => _startPlan(project, item, plan),
                      child: const Text('开始练习'),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          if (!project.isQuickStart)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: showHistory,
                child: const Text('练习历史与打卡'),
              ),
            ),
          Expanded(
            child: project.isQuickStart
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.bolt, size: 56),
                        const SizedBox(height: 12),
                        const Text('随时开始一段练习'),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 12,
                          children: [
                            OutlinedButton(
                              onPressed: showHistory,
                              child: const Text('练习历史'),
                            ),
                            OutlinedButton(
                              onPressed: showStatistics,
                              child: const Text('统计分析'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                : item == null
                ? _projectItems(project)
                : PracticeScore(
                    key: ValueKey((project.id, item.id)),
                    log: _log,
                    project: project,
                    item: item,
                    editable: editable && !project.isQuickStart,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _projectItems(PracticeProject project) => FutureBuilder<_PracticeData>(
    future: _data,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const Text('无法读取练习条目');
      final data = snapshot.data;
      if (data == null) return const Center(child: CircularProgressIndicator());
      final items = data.items.where((item) => !item.state.deleted).toList();
      final today = DateTime.now();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('练习条目', style: Theme.of(context).textTheme.titleMedium),
          if (items.isEmpty) const Text('还没有练习条目。'),
          Expanded(
            child: ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                final agenda = data.itemAgendas[item.id];
                final archived = project.state.archived || item.state.archived;
                final plan = agenda?.enabled == true
                    ? agenda?.planFor(today)
                    : null;
                return ListTile(
                  title: Text(item.name),
                  subtitle: Text(
                    archived
                        ? '已归档'
                        : plan == null
                        ? '今日无生效计划'
                        : practicePlanSummary(plan),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showScope(project, item),
                );
              },
            ),
          ),
        ],
      );
    },
  );

  PracticeLocation get _location {
    final project = _project;
    final item = _item;
    if (project?.state.deleted == true || item?.state.deleted == true) {
      return PracticeLocation.trash;
    }
    if (project?.state.archived == true || item?.state.archived == true) {
      return PracticeLocation.archive;
    }
    return PracticeLocation.active;
  }

  Widget _content() {
    final project = _project;
    final item = _item;
    final editable = _location == PracticeLocation.active;
    return ListView(
      key: ValueKey((
        _showSchedule,
        _showSchedule ? _scheduleDate : project?.id,
        _showSchedule ? null : item?.id,
      )),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
      children: [
        if (_saving) const LinearProgressIndicator(),
        if (_error case final error?)
          Text(error, style: const TextStyle(color: RhythmColors.danger)),
        if (_showSchedule) ...[
          Text(
            DateUtils.isSameDay(_scheduleDate, DateTime.now())
                ? '今日练习'
                : '练习日程',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(
            practiceDateKey(_scheduleDate),
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: RhythmColors.muted),
          ),
          const SizedBox(height: 14),
          PracticeSchedule(
            entries: _schedule,
            canStart: DateUtils.isSameDay(_scheduleDate, DateTime.now()),
            onView: (entry) =>
                showScope(entry.project, entry.item, day: _scheduleDate),
            onStart: (entry) =>
                _startPlan(entry.project, entry.item, entry.plan),
            onEdit:
                _saving ||
                    _scheduleDate.isBefore(DateUtils.dateOnly(DateTime.now()))
                ? null
                : _editGeneratedTask,
            onSkip: _saving
                ? null
                : (entry) => _save(() async {
                    final date = _scheduleDate;
                    if (entry.generatedTask case final task?) {
                      await _log.setGeneratedTaskSkipped(task, !entry.skipped);
                    } else {
                      await _log.setPlanSkipped(
                        entry.project,
                        entry.item,
                        date,
                        !entry.skipped,
                      );
                    }
                    if (mounted && _showSchedule && _scheduleDate == date) {
                      setState(() => _schedule = _log.schedule(date));
                    }
                  }),
            onStartAll: (entries) => widget.onStart([
              for (final entry in entries)
                (project: entry.project, item: entry.item, plan: entry.plan),
            ]),
          ),
        ] else if (project == null) ...[
          const Text('在左侧选择项目，或先创建一个练习项目。'),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _saving ? null : _editProject,
              icon: const Icon(Icons.add),
              label: const Text('新建项目'),
            ),
          ),
        ] else ...[
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${item?.name ?? project.name} · 练习历史',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              TextButton(
                onPressed: () => showScope(project, item),
                child: const Text('返回详情'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const SizedBox(height: 8),
          if (!editable)
            Text(_location == PracticeLocation.trash ? '在回收站中' : '已归档'),
          const SizedBox(height: 8),
          FutureBuilder(
            key: ValueKey((project.id, item?.id)),
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text('无法读取练习数据：${snapshot.error}');
              final data = snapshot.data;
              if (data == null) return const LinearProgressIndicator();
              return PracticeHistory(
                day: _day,
                agenda: data.agenda,
                sessions: data.sessions,
                onDay: (day) => setState(() => _day = day),
                onCheckIn: _saving || !editable
                    ? null
                    : () => _save(() async {
                        await _log.checkIn(project, item, _day);
                        _reloadScope();
                      }),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _scopeTitle(
    PracticeProject project,
    PracticeItem? item,
    bool editable,
  ) => editable
      ? _EditableItemTitle(
          key: ValueKey((project.id, item?.id)),
          projectName: item == null || !project.hasProjectLabel
              ? null
              : project.name,
          name: item?.name ?? project.name,
          enabled: !_saving,
          onSave: (name) => _save(() async {
            if (item == null) {
              final saved = await _log.saveProject(
                project: project,
                name: name,
                currentBpm: project.currentBpm,
                targetBpm: project.targetBpm,
              );
              if (!mounted) return;
              if (_controller.practiceProject?.id == saved.id) {
                _controller.selectPracticeProject(
                  saved,
                  item: _controller.practiceItem,
                );
              }
              if (_project?.id == project.id && _item == null) {
                showScope(saved, null);
              }
              return;
            }
            final saved = await _log.saveItem(project, name, item: item);
            if (!mounted) return;
            if (_controller.practiceProject?.id == project.id &&
                _controller.practiceItem?.id == saved.id) {
              _controller.selectPracticeProject(project, item: saved);
            }
            if (_project?.id == project.id && _item?.id == item.id) {
              showScope(project, saved);
            }
          }),
        )
      : Text(
          project.scopeName(item),
          style: Theme.of(context).textTheme.headlineSmall,
        );
}

class _EditableItemTitle extends StatefulWidget {
  const _EditableItemTitle({
    super.key,
    required this.projectName,
    required this.name,
    required this.enabled,
    required this.onSave,
  });

  final String? projectName;
  final String name;
  final bool enabled;
  final ValueChanged<String> onSave;

  @override
  State<_EditableItemTitle> createState() => _EditableItemTitleState();
}

class _EditableItemTitleState extends State<_EditableItemTitle> {
  late final _text = TextEditingController(text: widget.name);
  final _focus = FocusNode();
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_commit);
  }

  void _commit() {
    if (_focus.hasFocus || !_editing) return;
    final name = _text.text.trim();
    setState(() => _editing = false);
    if (name.isNotEmpty && name != widget.name) widget.onSave(name);
  }

  @override
  void dispose() {
    _focus.removeListener(_commit);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.headlineSmall;
    return Row(
      children: [
        if (widget.projectName != null)
          Text('${widget.projectName} / ', style: style),
        Flexible(
          child: _editing
              ? ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _text,
                  builder: (context, value, _) {
                    final painter = TextPainter(
                      text: TextSpan(
                        text: value.text.isEmpty ? ' ' : value.text,
                        style: DefaultTextStyle.of(context).style.merge(style),
                      ),
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                      maxLines: 1,
                    )..layout();
                    final width = painter.width + 32;
                    painter.dispose();
                    return SizedBox(
                      width: width,
                      child: TextField(
                        controller: _text,
                        focusNode: _focus,
                        autofocus: true,
                        style: style,
                        decoration: const InputDecoration(isDense: true),
                        onTapOutside: (_) => _focus.unfocus(),
                        onSubmitted: (_) => _focus.unfocus(),
                      ),
                    );
                  },
                )
              : InkWell(
                  onTap: widget.enabled
                      ? () {
                          _text.text = widget.name;
                          _text.selection = TextSelection(
                            baseOffset: 0,
                            extentOffset: _text.text.length,
                          );
                          setState(() => _editing = true);
                        }
                      : null,
                  child: Text(widget.name, style: style),
                ),
        ),
      ],
    );
  }
}
