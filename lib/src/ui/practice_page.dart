import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../services/audio_controller.dart';
import '../services/practice_log.dart';
import 'rhythm_theme.dart';

class PracticePage extends StatefulWidget {
  const PracticePage({super.key, required this.controller});

  final AudioController controller;

  @override
  State<PracticePage> createState() => _PracticePageState();
}

class _PracticePageState extends State<PracticePage> {
  PracticeLog get _log => widget.controller.practiceLog;
  late Future<List<PracticeProject>> _projects = _log.projects();
  PracticeProject? _viewed;
  Future<List<PracticeSession>>? _sessions;
  bool _saving = false;
  String? _saveError;

  void _view(PracticeProject project) {
    _viewed = project;
    _sessions = _log.sessions(project);
  }

  Future<void> _edit([PracticeProject? project]) async {
    final form = GlobalKey<FormState>();
    var name = project?.name ?? '';
    var current = project?.currentBpm ?? 80;
    var target = project?.targetBpm ?? 100;

    Widget bpm(String label, int initial, ValueChanged<int> save) =>
        TextFormField(
          initialValue: '$initial',
          decoration: InputDecoration(labelText: label, suffixText: 'BPM'),
          keyboardType: TextInputType.number,
          validator: (value) {
            final speed = int.tryParse(value?.trim() ?? '');
            return speed == null || speed <= 0 || speed > 999
                ? '请输入 1–999 的整数'
                : null;
          },
          onSaved: (value) => save(int.parse(value!.trim())),
        );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(project == null ? '新建练习项目' : '编辑练习项目'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 360,
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    initialValue: name,
                    autofocus: true,
                    maxLength: 60,
                    decoration: const InputDecoration(
                      labelText: '项目名称',
                      hintText: '例如 Legato 练习 A',
                    ),
                    validator: (value) =>
                        (value?.trim() ?? '').isEmpty ? '请输入项目名称' : null,
                    onSaved: (value) => name = value!.trim(),
                  ),
                  bpm('当前机能速度', current, (value) => current = value),
                  bpm('目标速度', target, (value) => target = value),
                ],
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
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.pop(context, true);
            },
            child: const Text('保存项目'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final saved = await _log.saveProject(
        project: project,
        name: name,
        currentBpm: current,
        targetBpm: target,
      );
      if (!mounted) return;
      if (project == null ||
          widget.controller.practiceProject?.id == saved.id) {
        widget.controller.selectPracticeProject(saved);
      }
      setState(() {
        _projects = _log.projects();
        _view(saved);
      });
    } catch (error) {
      if (mounted) setState(() => _saveError = '项目保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: RhythmColors.canvas,
    appBar: AppBar(
      title: const Text('练习项目与统计'),
      actions: [
        TextButton.icon(
          onPressed: _saving ? null : () => _edit(),
          icon: const Icon(Icons.add),
          label: const Text('新建项目'),
        ),
        const SizedBox(width: 12),
      ],
    ),
    body: FutureBuilder(
      future: _projects,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('无法读取项目：${snapshot.error}'));
        }
        final projects = snapshot.data;
        if (projects == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final active = widget.controller.practiceProject;
        final project =
            _viewed ??
            projects.where((item) => item.id == active?.id).firstOrNull ??
            projects.firstOrNull;
        if (project != null && _viewed == null) _view(project);
        final isActive = project != null && project.id == active?.id;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (_saving) const LinearProgressIndicator(),
            if (_saveError case final error?)
              Text(error, style: const TextStyle(color: RhythmColors.danger)),
            if (project == null)
              const Text('创建练习项目后，选中它即可记录实时练习并查看进展。')
            else ...[
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownMenu<String>(
                    key: ValueKey(project.id),
                    width: 260,
                    label: const Text('查看项目'),
                    initialSelection: project.id,
                    enabled: !_saving,
                    dropdownMenuEntries: [
                      for (final item in projects)
                        DropdownMenuEntry(value: item.id, label: item.name),
                    ],
                    onSelected: (id) {
                      if (id == null) return;
                      setState(
                        () => _view(projects.firstWhere((p) => p.id == id)),
                      );
                    },
                  ),
                  FilledButton.tonal(
                    onPressed: _saving
                        ? null
                        : () => setState(() {
                            widget.controller.selectPracticeProject(
                              isActive ? null : project,
                            );
                          }),
                    child: Text(isActive ? '取消练习关联' : '设为当前练习'),
                  ),
                  OutlinedButton(
                    onPressed: _saving ? null : () => _edit(project),
                    child: const Text('编辑项目'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('当前练习项目：${active?.name ?? '未选择'}'),
              Text(
                '当前机能 ${project.currentBpm} BPM  ·  目标 ${project.targetBpm} BPM',
              ),
              const Text('实时练习结束后自动记录到当前项目。模拟输入与导入音频不计入。'),
              const SizedBox(height: 16),
              FutureBuilder(
                key: ValueKey(project.id),
                future: _sessions,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Text('无法读取练习统计：${snapshot.error}');
                  }
                  final sessions = snapshot.data;
                  if (sessions == null) return const LinearProgressIndicator();
                  if (sessions.isEmpty) return const Text('这个项目还没有练习记录。');
                  return _PracticeDashboard(sessions: sessions);
                },
              ),
            ],
          ],
        );
      },
    ),
  );
}

class _PracticeDashboard extends StatelessWidget {
  const _PracticeDashboard({required this.sessions});

  final List<PracticeSession> sessions;

  @override
  Widget build(BuildContext context) {
    final recent = sessions.length > 30
        ? sessions.sublist(sessions.length - 30)
        : sessions;
    final totalMs = sessions.fold(0.0, (sum, s) => sum + s.durationMs);
    final bars = sessions.fold(0, (sum, s) => sum + s.bars);
    double? rate(PracticeSession s, int Function(PracticeSession) count) {
      final total = s.timing?.total ?? 0;
      return total == 0 ? null : count(s) * 100 / total;
    }

    final charts = [
      _TrendChart('速度 · BPM', recent, [
        ('节拍器', RhythmColors.wave, (s) => s.settings.bpm),
        ('当前机能', RhythmColors.waveSecondary, (s) => s.currentBpm.toDouble()),
        ('目标', RhythmColors.warning, (s) => s.targetBpm.toDouble()),
      ]),
      _TrendChart('节奏 · %', recent, [
        ('准时', RhythmColors.wave, (s) => rate(s, (s) => s.timing!.onTime)),
        ('提前', RhythmColors.warning, (s) => rate(s, (s) => s.timing!.early)),
        (
          '滞后',
          RhythmColors.waveSecondary,
          (s) => rate(s, (s) => s.timing!.late),
        ),
      ], maxY: 100),
      _TrendChart('练习时长 · 秒', recent, [
        ('时长', RhythmColors.wave, (s) => s.durationMs / 1000),
      ]),
      _TrendChart('完整小节 · 个', recent, [
        ('小节', RhythmColors.waveSecondary, (s) => s.bars.toDouble()),
      ]),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '累计 ${sessions.length} 次  ·  ${_duration(totalMs)}  ·  $bars 个完整小节',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const Text('时长扣除预备拍，小节按经过的完整小节计算。节奏百分比基于检测到的击弦。'),
        const SizedBox(height: 12),
        Text('最近 ${recent.length} 次练习 · 从左到右按练习顺序排列'),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final chart in charts)
                  SizedBox(
                    width: width >= 760 ? (width - 12) / 2 : width,
                    child: chart,
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Text('练习明细', style: Theme.of(context).textTheme.titleLarge),
        for (final session in recent.reversed)
          ListTile(
            title: Text(
              '${_date(session.endedAt)}  ·  ${_duration(session.durationMs)}  ·  ${session.bars} 小节',
            ),
            subtitle: Text(
              '节拍器 ${session.settings.bpm.toStringAsFixed(0)} / 机能 ${session.currentBpm} / 目标 ${session.targetBpm} BPM'
              '\n${session.settings.subdivision.label} · ${session.settings.beatsPerBar}/${session.settings.beatUnit} 拍 · ±${session.settings.toleranceMs.toStringAsFixed(0)} ms'
              '\n${_timing(session)}',
            ),
          ),
      ],
    );
  }

  String _timing(PracticeSession session) {
    final stats = session.timing;
    if (stats == null) return '检测结果不完整';
    if (stats.total == 0) return '未检测到有效击弦';
    return '准时 ${stats.accuracyPercent.toStringAsFixed(1)}%  ·  '
        '提前 ${stats.early} 次  ·  滞后 ${stats.late} 次  ·  最长连击 ${stats.bestCombo}';
  }
}

typedef _Series = (String, Color, double? Function(PracticeSession));

class _TrendChart extends StatelessWidget {
  const _TrendChart(this.title, this.sessions, this.series, {this.maxY});

  final String title;
  final List<PracticeSession> sessions;
  final List<_Series> series;
  final double? maxY;

  @override
  Widget build(BuildContext context) {
    final lines = <LineChartBarData>[];
    var peak = 0.0;
    for (final (_, color, value) in series) {
      final spots = <FlSpot>[];
      for (final (index, session) in sessions.indexed) {
        final y = value(session);
        if (y == null) {
          if (spots.isNotEmpty && spots.last != FlSpot.nullSpot) {
            spots.add(FlSpot.nullSpot);
          }
          continue;
        }
        if (y > peak) peak = y;
        spots.add(FlSpot(index.toDouble(), y));
      }
      if (spots.isEmpty) continue;
      if (spots.last == FlSpot.nullSpot) spots.removeLast();
      lines.add(LineChartBarData(spots: spots, color: color, barWidth: 2));
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            Wrap(
              spacing: 12,
              children: [
                for (final (label, color, _) in series)
                  Text('● $label', style: TextStyle(color: color)),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 150,
              child: lines.isEmpty
                  ? const Center(child: Text('暂无有效检测数据'))
                  : LineChart(
                      LineChartData(
                        minX: sessions.length == 1 ? -1 : 0,
                        maxX: sessions.length == 1
                            ? 1
                            : (sessions.length - 1).toDouble(),
                        minY: 0,
                        maxY: maxY ?? (peak == 0 ? 1 : peak * 1.1),
                        lineBarsData: lines,
                        borderData: FlBorderData(show: false),
                        gridData: const FlGridData(drawVerticalLine: false),
                        titlesData: const FlTitlesData(
                          topTitles: AxisTitles(),
                          rightTitles: AxisTitles(),
                          bottomTitles: AxisTitles(),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 48,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            Row(
              mainAxisAlignment: sessions.length == 1
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.spaceBetween,
              children: [
                Text(_date(sessions.first.endedAt, time: false)),
                if (sessions.length > 1)
                  Text(_date(sessions.last.endedAt, time: false)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _duration(double ms) {
  final seconds = (ms / 1000).round();
  return '${seconds ~/ 60} 分 ${seconds % 60} 秒';
}

String _date(DateTime date, {bool time = true}) {
  final local = date.toLocal();
  final day = '${local.year}/${local.month}/${local.day}';
  if (!time) return day;
  return '$day ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
