import 'package:flutter/material.dart';

import '../models/practice_plan.dart';
import '../services/practice_log.dart';
import 'practice_schedule.dart';

class PracticePlanDialog extends StatefulWidget {
  const PracticePlanDialog({
    super.key,
    required this.name,
    required this.agenda,
    required this.onSave,
  });

  final String name;
  final PracticeAgenda agenda;
  final Future<void> Function(bool enabled, List<PracticePlan> plans) onSave;

  @override
  State<PracticePlanDialog> createState() => _PracticePlanDialogState();
}

class _PracticePlanDialogState extends State<PracticePlanDialog> {
  final _form = GlobalKey<FormState>();
  final _today = DateUtils.dateOnly(DateTime.now());
  late bool _enabled = widget.agenda.enabled;
  late final _drafts = [
    for (final period in PracticePeriod.values)
      _PlanDraft(
        period,
        _today,
        widget.agenda.plans
            .where((p) => p.period == period && p.covers(_today))
            .firstOrNull,
      ),
  ];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final draft in _drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_enabled, [
        for (final draft in _drafts)
          if (draft.configured) draft.toPlan(),
      ]);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败：$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text('${widget.name} · 练习计划'),
      content: SizedBox(
        width: 1040,
        height: MediaQuery.sizeOf(context).height * .65,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用练习计划'),
                  subtitle: const Text('关闭后保留已保存的计划，练习时使用当前节拍器设置。'),
                  value: _enabled,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _enabled = value),
                ),
                Text('当前日期：${practiceDateKey(_today)} · 单日计划优先于周计划，周计划优先于月计划。'),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth >= 850
                        ? (constraints.maxWidth - 24) / 3
                        : constraints.maxWidth;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final draft in _drafts)
                          SizedBox(width: width, child: _card(draft)),
                      ],
                    );
                  },
                ),
                if (widget.agenda.plans.any((p) => !p.covers(_today))) ...[
                  const SizedBox(height: 16),
                  Text(
                    '其他日期的计划',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final plan
                      in widget.agenda.plans
                          .where((p) => !p.covers(_today))
                          .toList()
                        ..sort((a, b) => b.start.compareTo(a.start)))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(practicePlanSummary(plan)),
                      subtitle: Text(_range(plan.period, plan.start)),
                    ),
                ],
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中…' : '保存计划'),
        ),
      ],
    ),
  );

  Widget _card(_PlanDraft draft) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            draft.period.label,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(_range(draft.period, draft.date)),
          if (!draft.existing)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('设置此计划'),
              value: draft.configured,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => draft.configured = value!),
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('已设置 · 可直接修改'),
            ),
          if (draft.configured) ...[
            _number(draft.minutes, '每日练习时长（分钟）', 1, 1440),
            const SizedBox(height: 12),
            _number(draft.bpm, '起始速度（BPM）', 40, 220),
            const SizedBox(height: 12),
            DropdownButtonFormField<PracticeMethod>(
              initialValue: draft.method,
              decoration: const InputDecoration(labelText: '练习方式'),
              items: [
                for (final method in PracticeMethod.values)
                  DropdownMenuItem(value: method, child: Text(method.label)),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => draft.method = value!),
            ),
            if (draft.method == PracticeMethod.ramp) ...[
              const SizedBox(height: 12),
              _number(
                draft.target,
                '目标速度（BPM）',
                40,
                220,
                validate: (value) =>
                    value <= (int.tryParse(draft.bpm.text.trim()) ?? 0)
                    ? '目标速度须高于起始速度'
                    : null,
              ),
            ],
            const SizedBox(height: 12),
            _number(draft.accuracy, '打卡准时率门槛（%）', 1, 100),
            const SizedBox(height: 12),
            const Text('练习量和准时率均达标后可打卡。'),
          ] else
            const Text('尚未设置。勾选后填写此周期的练习目标。'),
        ],
      ),
    ),
  );

  Widget _number(
    TextEditingController controller,
    String label,
    int min,
    int max, {
    String? Function(int)? validate,
  }) => TextFormField(
    controller: controller,
    enabled: !_saving,
    decoration: InputDecoration(labelText: label),
    keyboardType: TextInputType.number,
    validator: (value) {
      final number = int.tryParse(value?.trim() ?? '');
      if (number == null || number < min || number > max) {
        return '请输入 $min–$max 的整数';
      }
      return validate?.call(number);
    },
  );

  String _range(PracticePeriod period, DateTime date) {
    final start = period.startOf(date);
    final end = switch (period) {
      PracticePeriod.day => start,
      PracticePeriod.week => DateTime(start.year, start.month, start.day + 6),
      PracticePeriod.month => DateTime(start.year, start.month + 1, 0),
    };
    return period == PracticePeriod.day
        ? practiceDateKey(start)
        : '${practiceDateKey(start)} 至 ${practiceDateKey(end)}';
  }
}

class _PlanDraft {
  _PlanDraft(this.period, this.date, PracticePlan? plan)
    : existing = plan != null,
      configured = plan != null,
      method = plan?.method ?? PracticeMethod.steady,
      minutes = TextEditingController(text: '${plan?.dailyMinutes ?? 15}'),
      bpm = TextEditingController(text: '${plan?.bpm ?? 80}'),
      target = TextEditingController(text: '${plan?.targetBpm ?? 120}'),
      accuracy = TextEditingController(text: '${plan?.accuracyGoal ?? 80}');

  final PracticePeriod period;
  final DateTime date;
  final bool existing;
  bool configured;
  PracticeMethod method;
  final TextEditingController minutes, bpm, target, accuracy;

  PracticePlan toPlan() => PracticePlan(
    period: period,
    date: date,
    dailyMinutes: int.parse(minutes.text.trim()),
    bpm: int.parse(bpm.text.trim()),
    targetBpm: int.tryParse(target.text.trim()) ?? 120,
    method: method,
    accuracyGoal: int.parse(accuracy.text.trim()),
  );

  void dispose() {
    for (final controller in [minutes, bpm, target, accuracy]) {
      controller.dispose();
    }
  }
}
