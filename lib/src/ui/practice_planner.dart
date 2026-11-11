import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/generated_practice_plan.dart';
import '../models/practice_plan.dart';
import '../services/practice_ai_arrangement.dart';
import '../services/practice_plan_generator.dart';

Future<GeneratedPracticePlan?> showPracticePlanner(
  BuildContext context,
  List<PracticePlanSubject> subjects,
) => showDialog<GeneratedPracticePlan>(
  context: context,
  builder: (_) => _PracticePlanner(subjects: subjects),
);

class _PracticePlanner extends StatefulWidget {
  const _PracticePlanner({required this.subjects});

  final List<PracticePlanSubject> subjects;

  @override
  State<_PracticePlanner> createState() => _PracticePlannerState();
}

class _PracticePlannerState extends State<_PracticePlanner> {
  final _today = DateUtils.dateOnly(DateTime.now());
  final _budget = TextEditingController(text: '20');
  final _days = <int>{0};
  late final _subjects = {for (var i = 0; i < widget.subjects.length; i++) i};
  final _minutes = <String, String>{};
  final _speeds = <String, String>{};
  final _included = <String>{};
  final _targets = <int, String>{};
  final _goals = <int, String>{};
  GeneratedPracticePlan? _draft;
  String? _error;
  var _version = 0;
  var _working = false;

  List<DateTime> get _availableDays => [
    for (final offset in (_days.toList()..sort()))
      DateUtils.addDaysToDate(_today, offset),
  ];

  @override
  void dispose() {
    _budget.dispose();
    super.dispose();
  }

  void _setDraft(GeneratedPracticePlan draft) {
    _draft = draft;
    _version++;
    _minutes.clear();
    _speeds.clear();
    _included
      ..clear()
      ..addAll(draft.tasks.map((task) => task.id));
  }

  void _generate() {
    try {
      final draft = generatePracticePlan(
        subjects: _subjects.map((index) {
          final subject = widget.subjects[index];
          final target = int.tryParse(
            _targets[index] ?? '${subject.targetBpm}',
          );
          final goal = int.tryParse(_goals[index] ?? '${subject.accuracyGoal}');
          if (target == null ||
              target < 40 ||
              target > 220 ||
              goal == null ||
              goal < 1 ||
              goal > 100) {
            throw const FormatException('目标速度应为 40–220 BPM，目标准时率应为 1–100%。');
          }
          return (
            entry: subject.entry,
            familiarBpm: subject.familiarBpm,
            targetBpm: target,
            accuracyGoal: goal,
          );
        }),
        availableDays: _availableDays,
        dailyMinutes: int.tryParse(_budget.text.trim()) ?? 0,
      );
      setState(() {
        _error = null;
        _setDraft(draft);
      });
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  GeneratedPracticePlan _editedDraft() {
    final draft = _draft!;
    final tasks = [
      for (final task in draft.tasks)
        if (_included.contains(task.id))
          task.edit(
            minutes: _minutes.containsKey(task.id)
                ? int.tryParse(_minutes[task.id]!.trim()) ?? 0
                : null,
            bpm: _speeds.containsKey(task.id)
                ? int.tryParse(_speeds[task.id]!.trim()) ?? 0
                : null,
          ),
    ];
    final edited = draft.edit(tasks);
    edited.validate();
    return edited;
  }

  void _confirm() {
    try {
      Navigator.pop(context, _editedDraft());
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Future<void> _arrange() async {
    try {
      final arrangement = PracticeAiArrangement(_editedDraft(), _availableDays);
      final credentials = await showDialog<({String key, String model})>(
        context: context,
        builder: (_) => _ConfirmAi(summary: arrangement.summary),
      );
      if (credentials == null || !mounted) return;
      setState(() {
        _working = true;
        _error = null;
      });
      final draft = await arrangement.request(
        apiKey: credentials.key,
        model: credentials.model,
      );
      if (mounted) setState(() => _setDraft(draft));
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = 'AI 草案未应用。 ${error.message}');
    } on Exception {
      if (mounted) setState(() => _error = 'AI 编排暂时不可用。可继续确认本地草案。');
    } on StateError {
      if (mounted) setState(() => _error = 'AI 服务未接受请求。可继续确认本地草案。');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    return AlertDialog(
      title: Text(draft == null ? '生成练习计划' : '核对计划草案'),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_working) const LinearProgressIndicator(),
              if (draft == null) ...[
                TextField(
                  controller: _budget,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '每日可用时长（分钟）'),
                ),
                const SizedBox(height: 12),
                const Text('可练日期'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (var offset = 0; offset < 7; offset++)
                      FilterChip(
                        label: Text(
                          offset == 0
                              ? '今天'
                              : practiceDateKey(
                                  DateUtils.addDaysToDate(_today, offset),
                                ),
                        ),
                        selected: _days.contains(offset),
                        onSelected: (selected) => setState(() {
                          if (selected) {
                            _days.add(offset);
                          } else {
                            _days.remove(offset);
                          }
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('目标条目'),
                for (final (index, subject) in widget.subjects.indexed) ...[
                  CheckboxListTile(
                    dense: true,
                    title: Text(subject.entry.label),
                    subtitle: Text(
                      '目标 ${subject.targetBpm} BPM · 准时率 ${subject.accuracyGoal}%',
                    ),
                    value: _subjects.contains(index),
                    onChanged: (selected) => setState(() {
                      if (selected == true) {
                        _subjects.add(index);
                      } else {
                        _subjects.remove(index);
                      }
                    }),
                  ),
                  if (_subjects.contains(index))
                    Wrap(
                      spacing: 8,
                      children: [
                        SizedBox(
                          width: 120,
                          child: TextFormField(
                            key: ValueKey((index, 'target')),
                            initialValue:
                                _targets[index] ?? '${subject.targetBpm}',
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '目标 BPM',
                            ),
                            onChanged: (value) => _targets[index] = value,
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: TextFormField(
                            key: ValueKey((index, 'goal')),
                            initialValue:
                                _goals[index] ?? '${subject.accuracyGoal}',
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '目标准时率 %',
                            ),
                            onChanged: (value) => _goals[index] = value,
                          ),
                        ),
                      ],
                    ),
                ],
              ] else ...[
                Text(
                  '每日预算 ${draft.dailyMinutes} 分钟 · ${draft.aiArranged ? 'AI 编排' : '规则编排'}',
                ),
                for (final (index, task) in draft.tasks.indexed)
                  _task(draft, task, index),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        if (draft == null)
          FilledButton(onPressed: _generate, child: const Text('生成草案'))
        else ...[
          TextButton(
            onPressed: _working
                ? null
                : () => setState(() {
                    _draft = null;
                    _error = null;
                  }),
            child: const Text('返回设置'),
          ),
          OutlinedButton(
            onPressed: _working ? null : _arrange,
            child: const Text('用 AI 编排'),
          ),
          FilledButton(
            onPressed: _working ? null : _confirm,
            child: const Text('确认并加入日程'),
          ),
        ],
      ],
    );
  }

  Widget _task(
    GeneratedPracticePlan draft,
    PlannedPracticeTask task,
    int index,
  ) {
    final plan = task.plan;
    final label = widget.subjects
        .firstWhere(
          (subject) => subject.entry.id == (task.projectId, task.itemId),
        )
        .entry
        .label;
    void move(int offset) {
      final tasks = [...draft.tasks];
      tasks.removeAt(index);
      tasks.insert(index + offset, task);
      setState(() => _draft = draft.edit(tasks));
    }

    return Card(
      key: ValueKey(task.id),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('$label · ${task.purpose.label}'),
              subtitle: Text(
                '${task.reason} · ${plan.method.label} · 通过 ≥${plan.accuracyGoal}%'
                '${task.fallbackBpm == null ? '' : ' · 回退 ${task.fallbackBpm} BPM'}'
                '${task.followUpOn == null ? '' : ' · 建议复测 ${practiceDateKey(task.followUpOn!)}'}'
                '${plan.firstBar == null ? '' : ' · 第 ${plan.firstBar}–${plan.lastBar} 小节'}',
              ),
              value: _included.contains(task.id),
              onChanged: _working
                  ? null
                  : (selected) => setState(() {
                      if (selected == true) {
                        _included.add(task.id);
                      } else {
                        _included.remove(task.id);
                        _included.removeAll(
                          draft.tasks
                              .where((row) => row.retestOf == task.id)
                              .map((row) => row.id),
                        );
                      }
                    }),
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<DateTime>(
                  value: plan.start,
                  items: [
                    for (final day in _availableDays)
                      DropdownMenuItem(
                        value: day,
                        child: Text(practiceDateKey(day)),
                      ),
                  ],
                  onChanged: _working
                      ? null
                      : (day) {
                          if (day == null) return;
                          setState(
                            () => _draft = draft.edit([
                              for (final other in draft.tasks)
                                other.id == task.id
                                    ? other.edit(date: day)
                                    : other,
                            ]),
                          );
                        },
                ),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    key: ValueKey((task.id, _version, 'minutes')),
                    enabled: !_working,
                    initialValue: _minutes[task.id] ?? '${plan.dailyMinutes}',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '分钟'),
                    onChanged: (text) => _minutes[task.id] = text,
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    key: ValueKey((task.id, _version, 'speed')),
                    enabled: !_working,
                    initialValue: _speeds[task.id] ?? '${plan.bpm}',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'BPM'),
                    onChanged: (text) => _speeds[task.id] = text,
                  ),
                ),
                IconButton(
                  tooltip: '提前任务',
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: _working || index == 0 ? null : () => move(-1),
                ),
                IconButton(
                  tooltip: '延后任务',
                  icon: const Icon(Icons.arrow_downward),
                  onPressed: _working || index == draft.tasks.length - 1
                      ? null
                      : () => move(1),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfirmAi extends StatefulWidget {
  const _ConfirmAi({required this.summary});
  final Map<String, dynamic> summary;

  @override
  State<_ConfirmAi> createState() => _ConfirmAiState();
}

class _ConfirmAiState extends State<_ConfirmAi> {
  final _key = TextEditingController();
  final _model = TextEditingController();

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('确认向 OpenAI 发送摘要'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('摘要只含任务编号、评分目标、速度、时长和证据轮数。密钥仅用于这次请求。'),
            const SizedBox(height: 8),
            SelectableText(
              const JsonEncoder.withIndent('  ').convert(widget.summary),
            ),
            TextField(
              controller: _model,
              decoration: const InputDecoration(labelText: '支持结构化输出的模型名称'),
            ),
            TextField(
              controller: _key,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'OpenAI API 密钥'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, (key: _key.text, model: _model.text.trim())),
        child: const Text('发送并编排'),
      ),
    ],
  );
}
