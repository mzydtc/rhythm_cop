import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../models/metronome_settings.dart';
import '../models/subdivision.dart';
import '../services/audio_controller.dart';
import 'rhythm_theme.dart';
import 'rhythm_number_field.dart';
import 'rhythm_select.dart';

typedef _ApplySetting = void Function(Future<void> Function());

class AudioStatusBar extends StatelessWidget {
  const AudioStatusBar({
    super.key,
    required this.controller,
    required this.onCalibrate,
  });

  final AudioController controller;
  final VoidCallback onCalibrate;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final device = c.selectedDevice.value;
    final settings = c.metronome.value;

    return ColoredBox(
      color: RhythmColors.surface,
      child: SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: RhythmColors.border)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 2,
                children: [
                  SizedBox(
                    width: 20,
                    height: 28,
                    child: Center(
                      child: Icon(
                        Icons.circle,
                        key: const ValueKey('beat-indicator'),
                        semanticLabel: '节拍灯',
                        size: 10,
                        color: c.beatLit
                            ? RhythmColors.accent
                            : RhythmColors.border,
                      ),
                    ),
                  ),
                  _item(
                    context,
                    'metronome-settings',
                    Icons.timer_outlined,
                    '节拍器',
                    '${settings.bpm.toStringAsFixed(settings.bpm % 1 == 0 ? 0 : 1)} BPM · ${settings.beatsPerBar}/${settings.beatUnit}',
                    (_) => _metronomeControls(),
                    width: 540,
                    locksWithDevice: false,
                  ),
                  _item(
                    context,
                    'audio-device',
                    Icons.settings_input_component,
                    '声卡',
                    '${c.activeSampleRate} Hz · ${c.activeBufferFrames ?? c.bufferSize} 帧 · ${device ?? '未选择'}',
                    _deviceControls,
                    width: 540,
                  ),
                  _item(
                    context,
                    'audio-monitor',
                    Icons.headphones,
                    '监听',
                    c.monitorOn
                        ? '开启 · ${(c.monitorVolume * 100).round()}%'
                        : '关闭',
                    (apply) => [
                      ShadSwitch(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        label: const Text('监听'),
                        enabled: c.transport != null,
                        value: c.monitorOn,
                        onChanged: c.transport == null
                            ? null
                            : (v) => apply(() => c.setMonitor(v)),
                      ),
                      RhythmNumberField(
                        label: '监听音量',
                        value: c.monitorVolume * 100,
                        min: 0,
                        max: 100,
                        unit: '%',
                        onChanged: (v) => c.setMonitorVolume(v / 100),
                      ),
                      const SizedBox(height: 12),
                      _LevelMeter(label: '输入电平', level: c.inputLevel),
                      if (c.outputLevel != null)
                        _LevelMeter(label: '输出电平', level: c.outputLevel!),
                    ],
                    locksWithDevice: false,
                  ),
                  _AudioStatusItem(
                    key: const ValueKey('timing-settings'),
                    icon: LucideIcons.timer,
                    title: '时序',
                    value:
                        '±${settings.toleranceMs.toStringAsFixed(1)} / '
                        '${settings.calibrationMs >= 0 ? '+' : ''}${settings.calibrationMs.toStringAsFixed(1)} ms',
                    onPressed: c.settingsLocked
                        ? null
                        : () => _showTiming(context),
                  ),
                  _AudioStatusItem(
                    key: const ValueKey('detection-gate-settings'),
                    icon: Icons.graphic_eq,
                    title: '检测门限',
                    value: c.detectionGateEnabled
                        ? '${c.detectionGateDb.toStringAsFixed(1)} dBFS'
                        : '关闭',
                    onPressed: c.settingsLocked
                        ? null
                        : () => _showDetectionGate(context),
                  ),
                  SizedBox(
                    width: 208,
                    height: 28,
                    child: _LevelMeter(
                      label: '输入',
                      level: c.inputLevel,
                      compact: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showDetectionGate(BuildContext context) {
    final c = controller;
    var enabled = c.detectionGateEnabled;
    var db = c.detectionGateDb;
    showRhythmDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => ShadDialog(
          title: const Text('检测门限'),
          actions: [
            ShadButton.ghost(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            ShadButton(
              onPressed: () {
                c.updateDetectionGate(enabled: enabled, db: db);
                Navigator.pop(context);
              },
              child: const Text('应用'),
            ),
          ],
          child: SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ShadSwitch(
                  label: const Text('GATE'),
                  value: enabled,
                  onChanged: (value) => setState(() => enabled = value),
                ),
                const SizedBox(height: 12),
                _GateKnob(
                  db: db,
                  onAdjust: enabled
                      ? (delta) => setState(() {
                          db = (db + delta).clamp(
                            AudioController.minDetectionGateDb,
                            AudioController.maxDetectionGateDb,
                          );
                        })
                      : null,
                ),
                const SizedBox(height: 12),
                const Text('上下拖动旋钮。开启后，只有达到门限的音头才会进入检测结果。'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _deviceControls(_ApplySetting apply) {
    final c = controller;
    final device = c.selectedDevice.value;
    final outputCount = math.max(
      0,
      c.outputChannels - c.outputChannelCount + 1,
    );
    return [
      _pair(
        _choice<String>(
          '音频设备',
          device,
          c.devices.value,
          (v) => v,
          (v) => apply(() => c.configureDevice(device: v)),
        ),
        _choice<String>(
          '输出设备',
          c.selectedOutput,
          c.outputDevices,
          (v) => v,
          (v) => apply(() => c.configureDevice(output: v)),
        ),
      ),
      if (device?.contains('WASAPI') ?? false)
        const Text('输入与输出须来自同一声卡', style: _labelStyle),
      _sectionDivider,
      _pair(
        _channels(
          '输入通道',
          device == null ? 0 : c.inputChannelCount,
          c.inputChannel,
          (i) => '输入 ${i + 1}',
          (i) => apply(() => c.configureDevice(input: i)),
        ),
        _channels(
          '输出通道',
          device == null ? 0 : outputCount,
          c.outputChannel,
          (i) => c.outputChannelCount == 1
              ? '输出 ${i + 1}'
              : '输出 ${i + 1} / ${i + 2}',
          (i) => apply(() => c.configureDevice(outputFirst: i)),
        ),
      ),
      _sectionDivider,
      _pair(
        _integerField(
          '采样率',
          c.sampleRate,
          c.supportedRates,
          (v) => apply(() => c.configureDevice(rate: v)),
          unit: 'Hz',
          commitOnSubmit: true,
        ),
        _integerField(
          '缓冲区',
          c.bufferSize,
          [64, 128, 256, 512, 1024, 2048, 4096],
          (v) => apply(() => c.configureDevice(buffer: v)),
          unit: '帧',
          commitOnSubmit: true,
        ),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: ShadButton.outline(
          size: ShadButtonSize.sm,
          onPressed: () => apply(c.refreshDevices),
          leading: const Icon(LucideIcons.refreshCw, size: 14),
          child: const Text('刷新设备列表'),
        ),
      ),
    ];
  }

  List<Widget> _metronomeControls() {
    final c = controller;
    final settings = c.metronome.value;
    final locked = c.settingsLocked;
    return [
      _pair(
        RhythmNumberField(
          label: '主拍音量',
          value: c.clickVolume * 100,
          min: 0,
          max: 100,
          unit: '%',
          onChanged: (v) => c.setClick(volume: v / 100),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ShadSwitch(
              label: const Text('节拍声'),
              value: c.metronomeOn.value,
              onChanged: (v) => c.setClick(sound: v),
            ),
            const SizedBox(height: 8),
            ShadSwitch(
              label: const Text('节拍灯闪光'),
              value: c.flashOn,
              onChanged: (v) => c.setClick(flash: v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _pair(
        ShadSwitch(
          label: const Text('随机空拍'),
          value: c.randomSilenceOn,
          onChanged: (v) => c.setClick(randomSilence: v),
        ),
        _integerField(
          '最大连续空拍',
          c.maxSilentBeats,
          List.generate(AudioController.maxAllowedSilentBeats, (i) => i + 1),
          c.randomSilenceOn ? (v) => c.setClick(silentBeatLimit: v) : null,
        ),
      ),
      _sectionDivider,
      _pair(
        RhythmNumberField(
          label: 'BPM',
          value: settings.bpm,
          min: 40,
          max: 220,
          enabled: !locked,
          style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600),
          onChanged: (v) => c.updateMetronome(bpm: v),
        ),
        _choice<Subdivision>(
          '分割',
          settings.subdivision,
          Subdivision.values,
          (v) => v.label,
          locked ? null : (v) => c.updateMetronome(subdivision: v),
        ),
      ),
      const SizedBox(height: 12),
      _pair(
        _integerField(
          '每小节拍数',
          settings.beatsPerBar,
          [2, 3, 4, 5, 6, 7],
          locked ? null : (v) => c.updateMetronome(beatsPerBar: v),
        ),
        _integerField(
          '拍号分母',
          settings.beatUnit,
          [2, 4, 8],
          locked ? null : (v) => c.updateMetronome(beatUnit: v),
        ),
      ),
    ];
  }

  static const _labelStyle = TextStyle(fontSize: 12, color: RhythmColors.muted);
  static const _sectionDivider = ShadSeparator.horizontal(
    margin: EdgeInsets.symmetric(vertical: 12),
  );

  Widget _pair(Widget left, Widget right) => LayoutBuilder(
    builder: (context, size) => size.maxWidth < 360
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [left, const SizedBox(height: 10), right],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const SizedBox(width: 16),
              Expanded(child: right),
            ],
          ),
  );

  Widget _channels(
    String label,
    int count,
    int selected,
    String Function(int) name,
    ValueChanged<int> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: _labelStyle),
      const SizedBox(height: 5),
      ShadCard(
        padding: const EdgeInsets.all(4),
        height: 108,
        backgroundColor: RhythmColors.waveSurface,
        rowMainAxisSize: MainAxisSize.max,
        columnCrossAxisAlignment: CrossAxisAlignment.stretch,
        child: count == 0
            ? const Padding(padding: EdgeInsets.all(8), child: Text('—'))
            : ListView.builder(
                padding: EdgeInsets.zero,
                itemCount: count,
                itemBuilder: (context, i) => Semantics(
                  selected: i == selected,
                  child: ShadButton.raw(
                    variant: i == selected
                        ? ShadButtonVariant.secondary
                        : ShadButtonVariant.ghost,
                    size: ShadButtonSize.sm,
                    mainAxisAlignment: MainAxisAlignment.start,
                    onPressed: i == selected ? null : () => change(i),
                    leading: Icon(
                      i == selected
                          ? LucideIcons.circleCheck
                          : LucideIcons.circle,
                      size: 14,
                    ),
                    child: Text(name(i)),
                  ),
                ),
              ),
      ),
    ],
  );

  Future<void> _showTiming(BuildContext context) async {
    final c = controller;
    final settings = c.metronome.value;
    final form = GlobalKey<ShadFormState>();
    var tolerance = settings.toleranceMs;
    var offset = settings.calibrationMs;
    final calibrate = await showRhythmDialog<bool>(
      context: context,
      builder: (context) {
        void apply() {
          if (c.settingsLocked || !form.currentState!.validate()) return;
          form.currentState!.save();
          c.updateMetronome(toleranceMs: tolerance, calibrationMs: offset);
          Navigator.pop(context, false);
        }

        return ShadDialog(
          title: const Text('时序设置'),
          actions: [
            ShadButton.ghost(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            ShadButton(onPressed: apply, child: const Text('应用')),
          ],
          child: SizedBox(
            width: 360,
            child: ShadForm(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _timingField(
                    'tolerance',
                    '判定精度',
                    tolerance,
                    2,
                    MetronomeSettings.maxToleranceMs,
                    (value) => tolerance = value,
                    apply,
                  ),
                  const SizedBox(height: 12),
                  _timingField(
                    'offset',
                    '延迟补偿',
                    offset,
                    -250,
                    250,
                    (value) => offset = value,
                    apply,
                  ),
                  _sectionDivider,
                  ShadButton.outline(
                    enabled: c.transport != null && !c.settingsLocked,
                    onPressed: () => Navigator.pop(context, true),
                    leading: const Icon(LucideIcons.timer, size: 15),
                    child: const Text('延迟校准'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (calibrate == true && context.mounted) onCalibrate();
  }

  Widget _timingField(
    String id,
    String label,
    double value,
    int min,
    int max,
    ValueChanged<double> save,
    VoidCallback submit,
  ) => RhythmNumberField(
    key: ValueKey(id),
    label: label,
    value: value,
    min: min.toDouble(),
    max: max.toDouble(),
    unit: 'ms',
    onSaved: save,
    onSubmit: submit,
  );

  Widget _integerField(
    String label,
    int value,
    List<int> allowed,
    ValueChanged<int>? change, {
    String? unit,
    bool commitOnSubmit = false,
  }) {
    final values = allowed.toSet().toList()..sort();
    return RhythmNumberField(
      label: label,
      value: value.toDouble(),
      min: values.isEmpty ? 0 : values.first.toDouble(),
      max: values.isEmpty ? 0 : values.last.toDouble(),
      allowedValues: values,
      enabled: change != null && values.isNotEmpty,
      commitOnSubmit: commitOnSubmit,
      unit: unit,
      onChanged: change == null ? null : (v) => change(v.toInt()),
    );
  }

  Widget _item(
    BuildContext context,
    String id,
    IconData icon,
    String title,
    String value,
    List<Widget> Function(_ApplySetting apply) content, {
    bool locksWithDevice = true,
    double width = 360,
  }) {
    final c = controller;
    return _AudioStatusItem(
      key: ValueKey(id),
      icon: icon,
      title: title,
      value: value,
      onPressed: !locksWithDevice || !c.deviceLocked
          ? () {
              var applying = false;
              showRhythmDialog<void>(
                context: context,
                builder: (context) => StatefulBuilder(
                  builder: (context, setState) => AnimatedBuilder(
                    animation: Listenable.merge([
                      c,
                      c.devices,
                      c.selectedDevice,
                      c.isBusy,
                      c.isCapturing,
                    ]),
                    builder: (context, _) => ShadDialog(
                      title: Text('$title设置'),
                      actions: [
                        ShadButton.ghost(
                          enabled: !applying,
                          onPressed: applying
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('完成'),
                        ),
                      ],
                      child: SizedBox(
                        width: width,
                        child: SingleChildScrollView(
                          child: AbsorbPointer(
                            absorbing:
                                applying || (locksWithDevice && c.deviceLocked),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: content((action) async {
                                if (applying ||
                                    (locksWithDevice && c.deviceLocked)) {
                                  return;
                                }
                                setState(() => applying = true);
                                try {
                                  await action();
                                } finally {
                                  if (context.mounted) {
                                    setState(() => applying = false);
                                  }
                                }
                              }),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }
          : null,
    );
  }

  Widget _choice<T extends Object>(
    String label,
    T? value,
    List<T> values,
    String Function(T) text,
    ValueChanged<T>? change,
  ) {
    final selected = values.contains(value) ? value : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: _labelStyle),
        const SizedBox(height: 5),
        RhythmSelect<T>(
          value: selected,
          options: values,
          label: text,
          onChanged: change,
        ),
      ],
    );
  }
}

class _AudioStatusItem extends StatelessWidget {
  const _AudioStatusItem({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ShadTooltip(
    builder: (_) => Text('$title · $value'),
    child: ShadButton.ghost(
      size: ShadButtonSize.sm,
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      gap: 4,
      enabled: onPressed != null,
      onPressed: onPressed,
      leading: Icon(icon, size: 14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260),
        child: Text(
          '$title · $value',
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
          style: const TextStyle(fontSize: 12),
        ),
      ),
    ),
  );
}

class _LevelMeter extends StatelessWidget {
  const _LevelMeter({
    required this.label,
    required this.level,
    this.compact = false,
  });

  final String label;
  final ValueListenable<double> level;
  final bool compact;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: level,
    builder: (context, value, _) {
      final db = value > 0
          ? 20 * math.log(value) / math.ln10
          : double.negativeInfinity;
      final text = db.isFinite ? '${db.toStringAsFixed(1)} dBFS' : '−∞ dBFS';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Text(label, style: compact ? const TextStyle(fontSize: 12) : null),
            const SizedBox(width: 8),
            Expanded(
              child: ShadProgress(
                value: ((db + 90) / 90).clamp(0.0, 1.0),
                color: value > .95 ? RhythmColors.danger : null,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 82,
              child: Text(
                text,
                textAlign: TextAlign.end,
                style: compact ? const TextStyle(fontSize: 12) : null,
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _GateKnob extends StatelessWidget {
  const _GateKnob({required this.db, required this.onAdjust});

  final double db;
  final ValueChanged<double>? onAdjust;
  static const _min = AudioController.minDetectionGateDb;
  static const _max = AudioController.maxDetectionGateDb;

  @override
  Widget build(BuildContext context) {
    void adjust(double delta) => onAdjust?.call(delta);

    final enabled = onAdjust != null;
    final label = '${db.toStringAsFixed(1)} dBFS';
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => adjust(1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => adjust(-1),
      },
      child: Focus(
        canRequestFocus: enabled,
        child: Builder(
          builder: (context) => Semantics(
            label: '检测门限旋钮',
            value: label,
            enabled: enabled,
            increasedValue: enabled
                ? '${(db + 1).clamp(_min, _max).toStringAsFixed(1)} dBFS'
                : null,
            decreasedValue: enabled
                ? '${(db - 1).clamp(_min, _max).toStringAsFixed(1)} dBFS'
                : null,
            onIncrease: enabled ? () => adjust(1) : null,
            onDecrease: enabled ? () => adjust(-1) : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                MouseRegion(
                  cursor: enabled
                      ? SystemMouseCursors.resizeUpDown
                      : MouseCursor.defer,
                  child: GestureDetector(
                    onTapDown: enabled
                        ? (_) => Focus.of(context).requestFocus()
                        : null,
                    onVerticalDragUpdate: enabled
                        ? (details) => adjust(-details.delta.dy * .5)
                        : null,
                    child: CustomPaint(
                      key: const ValueKey('detection-gate-knob'),
                      size: const Size.square(80),
                      painter: _GateKnobPainter(
                        (db - _min) / (_max - _min),
                        enabled,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(label),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GateKnobPainter extends CustomPainter {
  const _GateKnobPainter(this.fraction, this.enabled);

  final double fraction;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final arc = Rect.fromCircle(center: center, radius: size.width / 2 - 4);
    const start = 3 * math.pi / 4;
    const sweep = 3 * math.pi / 2;
    final angle = start + sweep * fraction;
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = RhythmColors.border;
    final indicator = enabled ? RhythmColors.accent : Colors.grey;
    canvas.drawArc(arc, start, sweep, false, arcPaint);
    canvas.drawArc(
      arc,
      start,
      sweep * fraction,
      false,
      arcPaint..color = indicator,
    );
    canvas.drawCircle(
      center,
      size.width / 2 - 12,
      Paint()..color = RhythmColors.canvas,
    );
    final direction = Offset(math.cos(angle), math.sin(angle));
    canvas.drawLine(
      center + direction * 6,
      center + direction * 26,
      Paint()
        ..color = indicator
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_GateKnobPainter oldDelegate) =>
      oldDelegate.fraction != fraction || oldDelegate.enabled != enabled;
}
