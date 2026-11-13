import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../models/metronome_settings.dart';
import '../models/metronome_training.dart';
import '../models/subdivision.dart';
import '../services/app_updates.dart';
import '../services/audio_controller.dart';
import '../services/recording_audio.dart';
import '../services/vst3_library.dart';
import 'app_update_dialog.dart';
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
    final clock = c.clockSettings;
    final bpm = clock.bpmAt(c.clockMs);
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Listener(
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent ||
                  event.scrollDelta.dy == 0 ||
                  c.settingsLocked ||
                  c.isPlayback) {
                return;
              }
              GestureBinding.instance.pointerSignalResolver.register(event, (
                _,
              ) {
                final change = event.scrollDelta.dy < 0 ? 1 : -1;
                final value = (c.metronome.value.bpm + change).clamp(
                  40.0,
                  220.0,
                );
                if (value != c.metronome.value.bpm) {
                  c.updateMetronome(bpm: value);
                }
              });
            },
            child: _AudioStatusItem(
              key: const ValueKey('metronome-settings'),
              icon: Icons.timer_outlined,
              title: '节拍器',
              value:
                  '${bpm.toStringAsFixed(bpm % 1 == 0 ? 0 : 1)} BPM · ${clock.beatsPerBar}/${clock.beatUnit}',
              onPressed: () => _showMetronome(context),
            ),
          ),
          _metronomeToggle(context),
          SizedBox(
            width: 152,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _LevelMeter(label: '输入', level: c.inputLevel, compact: true),
                _LevelMeter(label: '输出', level: c.outputLevel, compact: true),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> showSystemSettings(
    BuildContext context, {
    WidgetBuilder? accountBuilder,
    bool showAccount = false,
  }) async {
    final c = controller;
    const vst3Tab = 5;
    final accountTab = controller.supportsVst3 ? vst3Tab + 1 : vst3Tab;
    var tab = showAccount && accountBuilder != null ? accountTab : 0;
    var applying = false;
    var gateEnabled = c.detectionGateEnabled;
    var gateDb = c.detectionGateDb;
    Future<List<String>>? systemPlugins;
    final calibrate = await showRhythmDialog<bool>(
      context: context,
      builder: (context) {
        final timing = _timingControls(context);
        return StatefulBuilder(
          builder: (context, update) => AnimatedBuilder(
            animation: Listenable.merge([c, c.isBusy, c.isCapturing]),
            builder: (context, _) {
              void apply(Future<void> Function() action) async {
                if (applying || c.deviceLocked) return;
                update(() => applying = true);
                try {
                  await action();
                } finally {
                  if (context.mounted) update(() => applying = false);
                }
              }

              final names = [
                '声卡',
                '时序',
                '监听',
                '检测门限',
                '录音',
                if (c.supportsVst3) 'VST3',
                if (accountBuilder != null) '用户信息',
              ];
              final keys = [
                'audio-device',
                'timing-settings',
                'audio-monitor',
                'detection-gate-settings',
                'recording-settings',
                if (c.supportsVst3) 'vst3-settings',
                if (accountBuilder != null) 'account-settings',
              ];
              final fields = tab == accountTab && accountBuilder != null
                  ? <Widget>[accountBuilder(context)]
                  : switch (tab) {
                      0 => _deviceControls(apply),
                      1 => timing,
                      2 => _monitorControls(apply),
                      4 => [
                        Text('本地存储格式', style: _labelStyle),
                        RhythmSelect(
                          key: const ValueKey('recording-format'),
                          value: c.recordingFormat,
                          options: RecordingFormat.values,
                          label: (format) => format.label,
                          onChanged: c.setRecordingFormat,
                        ),
                        const Text('适用于新归档的录音和手动保存。MP3 与 AAC 可减小文件大小。'),
                        const Text('开启录音历史后，MP3 和 AAC 直接同步，WAV 转为 AAC 上传。'),
                      ],
                      vst3Tab => _vst3Controls(
                        context,
                        apply,
                        systemPlugins!,
                        () => update(
                          () => systemPlugins = scanVst3Directories(
                            systemVst3Directories(),
                          ),
                        ),
                      ),
                      _ => <Widget>[
                        ShadSwitch(
                          label: const Text('启用检测门限'),
                          value: gateEnabled,
                          onChanged: (value) =>
                              update(() => gateEnabled = value),
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: _GateKnob(
                            db: gateDb,
                            onAdjust: gateEnabled
                                ? (delta) => update(() {
                                    gateDb = (gateDb + delta).clamp(
                                      AudioController.minDetectionGateDb,
                                      AudioController.maxDetectionGateDb,
                                    );
                                  })
                                : null,
                          ),
                        ),
                        const Text('开启后，只有达到门限的音头才会进入检测结果。'),
                        ShadButton(
                          onPressed: () => c.updateDetectionGate(
                            enabled: gateEnabled,
                            db: gateDb,
                          ),
                          child: const Text('应用'),
                        ),
                      ],
                    };
              return ShadDialog(
                title: Text(
                  '系统设置',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                constraints: BoxConstraints.tightFor(
                  width: MediaQuery.sizeOf(context).width * .6,
                ),
                actions: [
                  if (AppUpdates.isSupported)
                    ShadButton.ghost(
                      onPressed: applying
                          ? null
                          : () => showAppUpdateDialog(context),
                      child: const Text('检查更新'),
                    ),
                  ShadButton.ghost(
                    onPressed: applying ? null : () => Navigator.pop(context),
                    child: const Text('完成'),
                  ),
                ],
                child: SizedBox(
                  height: math.min(
                    420,
                    MediaQuery.sizeOf(context).height * .58,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 104,
                        child: ListView(
                          padding: EdgeInsets.zero,
                          children: [
                            for (final (i, name) in names.indexed)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Semantics(
                                  selected: i == tab,
                                  child: ShadButton.raw(
                                    key: ValueKey(keys[i]),
                                    variant: i == tab
                                        ? ShadButtonVariant.secondary
                                        : ShadButtonVariant.ghost,
                                    size: ShadButtonSize.sm,
                                    mainAxisAlignment: MainAxisAlignment.start,
                                    onPressed: applying
                                        ? null
                                        : () => update(() {
                                            tab = i;
                                            if (i == vst3Tab &&
                                                c.supportsVst3) {
                                              systemPlugins ??=
                                                  scanVst3Directories(
                                                    systemVst3Directories(),
                                                  );
                                            }
                                          }),
                                    child: Text(name),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const VerticalDivider(),
                      Expanded(
                        child: AbsorbPointer(
                          absorbing:
                              tab != accountTab &&
                              (applying ||
                                  c.settingsLocked ||
                                  ((tab == 0 || tab == vst3Tab) &&
                                      c.deviceLocked)),
                          child: SingleChildScrollView(
                            key: ValueKey(tab),
                            child: DefaultTextStyle.merge(
                              style: ShadTheme.of(context).textTheme.p,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    tab == accountTab
                                        ? '用户信息'
                                        : '${names[tab]}设置',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 12),
                                  ...fields,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
    if (calibrate == true && context.mounted) onCalibrate();
  }

  List<Widget> _vst3Controls(
    BuildContext context,
    _ApplySetting apply,
    Future<List<String>> systemPlugins,
    VoidCallback refreshPlugins,
  ) {
    final c = controller;
    final path = c.vst3Path;
    return [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('系统目录中的插件', style: _labelStyle),
          ShadButton.ghost(
            size: ShadButtonSize.sm,
            onPressed: refreshPlugins,
            child: const Text('刷新'),
          ),
        ],
      ),
      FutureBuilder(
        future: systemPlugins,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Text('正在扫描 VST3 插件…');
          }
          final plugins = snapshot.data ?? const <String>[];
          if (plugins.isEmpty) return const Text('系统目录中未找到 VST3 插件');
          final names = <String, int>{};
          for (final plugin in plugins) {
            names.update(
              vst3Name(plugin).toLowerCase(),
              (n) => n + 1,
              ifAbsent: () => 1,
            );
          }
          String label(String plugin) {
            final name = vst3Name(plugin);
            return names[name.toLowerCase()] == 1 ? name : plugin;
          }

          return ShadSelect<String>(
            key: ValueKey((path, c.vst3Error)),
            initialValue: plugins
                .where((plugin) => plugin.toLowerCase() == path?.toLowerCase())
                .firstOrNull,
            placeholder: const Text('选择已安装的插件'),
            selectedOptionBuilder: (_, plugin) =>
                Text(label(plugin), overflow: TextOverflow.ellipsis),
            options: [
              for (final plugin in plugins)
                ShadOption(
                  value: plugin,
                  child: Text(label(plugin), overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (plugin) {
              if (plugin != null) {
                apply(() => c.configureVst3(path: plugin, enabled: true));
              }
            },
          );
        },
      ),
      const SizedBox(height: 12),
      ShadSwitch(
        label: const Text('启用 VST3 效果'),
        enabled: path != null,
        value: c.vst3Enabled,
        onChanged: path == null
            ? null
            : (enabled) =>
                  apply(() => c.configureVst3(path: path, enabled: enabled)),
      ),
      const SizedBox(height: 12),
      if (path != null) SelectableText(path) else const Text('尚未选择插件'),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (path != null)
            ShadButton(
              onPressed: () => apply(c.openVst3Editor),
              child: const Text('打开插件界面'),
            ),
          ShadButton.secondary(
            onPressed: () => apply(() => c.pickVst3(bundle: false)),
            child: const Text('选择文件'),
          ),
          ShadButton.secondary(
            onPressed: () => apply(() => c.pickVst3(bundle: true)),
            child: const Text('选择文件夹'),
          ),
          if (path != null)
            ShadButton.ghost(
              onPressed: () =>
                  apply(() => c.configureVst3(path: null, enabled: false)),
              child: const Text('移除'),
            ),
        ],
      ),
      const SizedBox(height: 12),
      const Text('关闭插件窗口后自动保存参数。启用后，监听、回放和手动保存的音频使用这套参数。'),
      if (c.vst3Error case final String error) ...[
        const SizedBox(height: 8),
        Text(
          error,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ],
    ];
  }

  List<Widget> _monitorControls(_ApplySetting apply) {
    final c = controller;
    return [
      ShadSwitch(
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
      if (c.outputLevel != null)
        _LevelMeter(label: '输出电平', level: c.outputLevel!),
    ];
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

  Widget _metronomeToggle(BuildContext context, {bool large = false}) {
    final c = controller;
    return IconButton(
      tooltip: c.standaloneMetronome ? '停止节拍器' : '启动节拍器',
      style: IconButton.styleFrom(
        elevation: 0,
        shadowColor: Colors.transparent,
        backgroundColor: Colors.transparent,
        side: large ? const BorderSide(color: RhythmColors.border) : null,
        fixedSize: Size.square(large ? 52 : 24),
        minimumSize: large ? null : const Size.square(24),
        padding: large ? null : EdgeInsets.zero,
        tapTargetSize: large ? null : MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(
        c.standaloneMetronome ? Icons.stop : Icons.play_arrow,
        size: large ? 24 : 18,
      ),
      onPressed: c.deviceLocked || c.transport == null
          ? null
          : () async {
              final starting = !c.standaloneMetronome;
              await c.setStandaloneMetronome(starting);
              final error = c.errorMessage.value;
              if (starting &&
                  !c.standaloneMetronome &&
                  error != null &&
                  context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(error)));
              }
            },
    );
  }

  void _showMetronome(BuildContext context) {
    final c = controller;
    var advanced = false;
    final stopwatch = Stopwatch()..start();
    int? previousTap;
    final intervals = <int>[];
    void tapTempo() {
      if (c.settingsLocked) return;
      final now = stopwatch.elapsedMilliseconds;
      final previous = previousTap;
      previousTap = now;
      if (previous == null || now - previous > 2000) {
        intervals.clear();
        return;
      }
      final interval = now - previous;
      if (interval <= 0) return;
      intervals.add(interval);
      if (intervals.length > 4) intervals.removeAt(0);
      final mean = intervals.reduce((a, b) => a + b) / intervals.length;
      c.updateMetronome(bpm: (60000 / mean).roundToDouble().clamp(40.0, 220.0));
    }

    showRhythmDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AnimatedBuilder(
          animation: Listenable.merge([c, c.isBusy, c.isCapturing]),
          builder: (context, _) {
            final size = MediaQuery.sizeOf(context);
            final sideBySide = size.width >= 720;
            return ShadDialog(
              title: const Text('节拍器设置'),
              constraints: BoxConstraints.tightFor(
                width: math.min(
                  size.width - 32,
                  advanced && sideBySide ? 840 : 500,
                ),
              ),
              actions: [
                ShadButton.ghost(
                  onPressed: () => update(() => advanced = !advanced),
                  trailing: Icon(
                    advanced ? Icons.chevron_left : Icons.chevron_right,
                    size: 18,
                  ),
                  child: const Text('高级'),
                ),
                ShadButton.ghost(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('完成'),
                ),
              ],
              child: SizedBox(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: size.height * .65),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!advanced || sideBySide)
                        Expanded(
                          flex: 5,
                          child: SingleChildScrollView(
                            child: _metronomeControls(context, tapTempo),
                          ),
                        ),
                      if (advanced && sideBySide) const SizedBox(width: 20),
                      if (advanced)
                        Expanded(
                          flex: 4,
                          child: SingleChildScrollView(
                            key: const ValueKey('metronome-advanced'),
                            child: _advancedMetronomeControls(
                              c.metronome.value,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _metronomeControls(BuildContext context, VoidCallback tapTempo) {
    final c = controller;
    final settings = c.metronome.value;
    final locked = c.settingsLocked;
    final signature = (settings.beatsPerBar, settings.beatUnit);
    final signatures = {
      for (final beats in [2, 3, 4, 5, 6, 7])
        for (final unit in [2, 4, 8]) (beats, unit),
      signature,
    }.toList();
    final clock = c.clockSettings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pair(
          RhythmNumberField(
            label: '主拍音量',
            value: c.clickVolume * 100,
            min: 0,
            max: 100,
            unit: '%',
            onChanged: (v) => c.setClick(volume: v / 100),
          ),
          _choice<(int, int)>(
            '拍号',
            signature,
            signatures,
            (value) => '${value.$1}/${value.$2}',
            locked
                ? null
                : (value) => c.updateMetronome(
                    beatsPerBar: value.$1,
                    beatUnit: value.$2,
                  ),
          ),
        ),
        const SizedBox(height: 12),
        _pair(
          _choice<MetronomeSound>(
            '音色',
            c.clickSound,
            MetronomeSound.values,
            (sound) => sound.label,
            (sound) => c.setClick(tone: sound),
          ),
          RhythmNumberField(
            label: '声像（左 / 右）',
            value: c.clickPan * 100,
            min: -100,
            max: 100,
            unit: '%',
            onChanged: (v) => c.setClick(pan: v / 100),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            ShadSwitch(
              label: const Text('练习节拍声'),
              value: c.metronomeOn.value,
              onChanged: (v) => c.setClick(sound: v),
            ),
            ShadSwitch(
              label: const Text('节拍灯闪光'),
              value: c.flashOn,
              onChanged: (v) => c.setClick(flash: v),
            ),
          ],
        ),
        _sectionDivider,
        _pair(
          Row(
            children: [
              Expanded(
                child: RhythmNumberField(
                  label: 'BPM',
                  value: settings.bpm,
                  min: 40,
                  max: 220,
                  enabled: !locked,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w600,
                  ),
                  onChanged: (v) => c.updateMetronome(bpm: v),
                ),
              ),
              const SizedBox(width: 4),
              OutlinedButton(
                onPressed: locked ? null : tapTempo,
                style: OutlinedButton.styleFrom(
                  shape: const CircleBorder(),
                  padding: EdgeInsets.zero,
                  minimumSize: const Size.square(44),
                ),
                child: const Text('TAP'),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: _choice<Subdivision>(
                  '分割',
                  settings.subdivision,
                  Subdivision.values,
                  (v) => v.label,
                  locked ? null : (v) => c.updateMetronome(subdivision: v),
                ),
              ),
              const SizedBox(width: 8),
              _metronomeToggle(context, large: true),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          key: const ValueKey('metronome-beats'),
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (var beat = 0; beat < clock.beatsPerBar; beat++)
              Icon(
                Icons.circle,
                size: beat == 0 ? 18 : 14,
                color: c.beatLit && c.beatIndex == beat
                    ? RhythmColors.accent
                    : RhythmColors.border,
              ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _advancedMetronomeControls(MetronomeSettings settings) {
    final c = controller;
    final rule = c.training;
    final locked = c.settingsLocked;
    final ramp = rule.mode == TrainingMode.ramp;
    final free = rule.mode == TrainingMode.free;
    final duration = '${rule.amount} ${rule.unit.suffix}';
    final error = rule.validationError(settings.bpm);
    final summary = [
      if (ramp) '每 $duration +${rule.step} BPM，至 ${rule.target} BPM',
      if (rule.mode == TrainingMode.stop)
        rule.unit == TrainingUnit.time
            ? '$duration 到点后收完小节'
            : '练满 $duration 后结束',
      if (c.randomSilenceOn) '随机空拍',
    ].join(' · ');
    final plan = ramp
        ? rule.plan(settings, settings.beatDurationMs * settings.beatsPerBar)
        : null;
    final speeds = [
      settings.bpm,
      ...?plan?.settings.tempoChanges.map((change) => change.bpm),
    ].map((bpm) => bpm.toStringAsFixed(bpm % 1 == 0 ? 0 : 1)).toList();
    final speedPreview = speeds.length <= 6
        ? speeds.join(' → ')
        : '${speeds.take(3).join(' → ')} → … → ${speeds.last}';

    Widget number(
      String label,
      int value,
      int min,
      int max,
      String unit,
      ValueChanged<int> change, {
      Key? key,
    }) => RhythmNumberField(
      key: key,
      label: label,
      value: value.toDouble(),
      min: min.toDouble(),
      max: max.toDouble(),
      unit: unit,
      enabled: !locked,
      integerOnly: true,
      onChanged: (v) => change(v.toInt()),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('高级设置', style: TextStyle(fontWeight: FontWeight.w600)),
        if (summary.isNotEmpty) Text(summary, style: _labelStyle),
        const SizedBox(height: 8),
        _choice<TrainingMode>(
          '训练模式',
          rule.mode,
          TrainingMode.values,
          (mode) => mode.label,
          locked ? null : (mode) => c.updateTraining(rule.copyWith(mode: mode)),
        ),
        if (!free) ...[
          const SizedBox(height: 12),
          _pair(
            _choice<TrainingUnit>(
              '计量方式',
              rule.unit,
              TrainingUnit.values,
              (unit) => unit.label,
              locked
                  ? null
                  : (unit) => c.updateTraining(rule.copyWith(unit: unit)),
            ),
            number(
              ramp ? '每档练习量' : '练习总量',
              rule.amount,
              1,
              rule.unit == TrainingUnit.time ? 3600 : 999,
              rule.unit.suffix,
              (value) => c.updateTraining(rule.copyWith(amount: value)),
              key: ValueKey(rule.unit),
            ),
          ),
          if (ramp) ...[
            const SizedBox(height: 12),
            _pair(
              number(
                '每次增加',
                rule.step,
                1,
                180,
                'BPM',
                (value) => c.updateTraining(rule.copyWith(step: value)),
              ),
              number(
                '目标速度',
                rule.target,
                40,
                220,
                'BPM',
                (value) => c.updateTraining(rule.copyWith(target: value)),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            error ??
                (ramp
                    ? '$speedPreview BPM\n达到目标后再练 $duration 并结束。'
                          '${rule.unit == TrainingUnit.time ? ' 每档到点后，完成当前小节再换速或结束。' : ''}'
                    : '从正式练习开始计量，练满 $duration 后'
                          '${rule.unit == TrainingUnit.time ? '完成当前小节再' : ''}结束。'),
            style: error == null
                ? _labelStyle
                : _labelStyle.copyWith(color: RhythmColors.danger),
          ),
        ],
        _sectionDivider,
        _pair(
          ShadSwitch(
            label: const Text('随机空拍'),
            value: c.randomSilenceOn,
            enabled: !locked,
            onChanged: (v) => c.setClick(randomSilence: v),
          ),
          _integerField(
            '最大连续空拍',
            c.maxSilentBeats,
            List.generate(AudioController.maxAllowedSilentBeats, (i) => i + 1),
            !locked && c.randomSilenceOn
                ? (v) => c.setClick(silentBeatLimit: v)
                : null,
          ),
        ),
      ],
    );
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

  List<Widget> _timingControls(BuildContext context) {
    final c = controller;
    final settings = c.metronome.value;
    final form = GlobalKey<ShadFormState>();
    var tolerance = settings.toleranceMs;
    var offset = settings.calibrationMs;
    void apply() {
      if (c.settingsLocked || !form.currentState!.validate()) return;
      form.currentState!.save();
      c.updateMetronome(toleranceMs: tolerance, calibrationMs: offset);
    }

    return [
      ShadForm(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
            ShadButton(onPressed: apply, child: const Text('应用')),
          ],
        ),
      ),
    ];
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
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 5),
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

class _LevelMeter extends StatefulWidget {
  const _LevelMeter({
    required this.label,
    required this.level,
    this.compact = false,
  });

  final String label;
  final ValueListenable<double>? level;
  final bool compact;

  @override
  State<_LevelMeter> createState() => _LevelMeterState();
}

class _LevelMeterState extends State<_LevelMeter>
    with SingleTickerProviderStateMixin {
  static const _holdDuration = Duration(seconds: 3);
  static const _fullScaleReleaseMs = 2500;
  static const _minimumSilenceReleaseMs = 650;

  late final _bar = AnimationController(vsync: this);
  Timer? _hold;
  double _peak = 0;

  double get _sample => widget.level?.value ?? 0;
  double _db(double sample) =>
      sample > 0 ? 20 * math.log(sample) / math.ln10 : double.negativeInfinity;
  double _position(double sample) => ((_db(sample) + 90) / 90).clamp(0, 1);

  @override
  void initState() {
    super.initState();
    widget.level?.addListener(_updateLevel);
    _updateLevel();
  }

  @override
  void didUpdateWidget(covariant _LevelMeter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.level == widget.level) return;
    oldWidget.level?.removeListener(_updateLevel);
    widget.level?.addListener(_updateLevel);
    _hold?.cancel();
    _hold = null;
    _peak = 0;
    _bar.value = 0;
    _updateLevel();
  }

  void _updateLevel() {
    final sample = _sample;
    final position = _position(sample);
    if (position >= _bar.value) {
      _bar.value = position;
    } else {
      final releaseMs = ((_bar.value - position) * _fullScaleReleaseMs).ceil();
      _bar.animateTo(
        position,
        duration: Duration(
          milliseconds: position == 0
              ? math.max(_minimumSilenceReleaseMs, releaseMs)
              : releaseMs,
        ),
      );
    }
    if (sample > 0 && sample >= _peak) {
      setState(() => _peak = sample);
      _hold?.cancel();
      _hold = null;
    }
    if (_peak > 0) {
      _hold ??= Timer(_holdDuration, () {
        _hold = null;
        setState(() => _peak = _sample);
      });
    }
  }

  @override
  void dispose() {
    _hold?.cancel();
    widget.level?.removeListener(_updateLevel);
    _bar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.compact
        ? const TextStyle(fontSize: 11, height: 1.15)
        : null;
    final peakDb = _db(_peak);
    final text = widget.level == null
        ? '— dBFS'
        : peakDb.isFinite
        ? '${peakDb.toStringAsFixed(1)} dBFS'
        : '−∞ dBFS';
    return Padding(
      padding: EdgeInsets.symmetric(vertical: widget.compact ? 0 : 4),
      child: Row(
        children: [
          Text(widget.label, style: style),
          SizedBox(width: widget.compact ? 5 : 8),
          Expanded(
            child: AnimatedBuilder(
              animation: _bar,
              builder: (context, _) => Stack(
                alignment: Alignment.centerLeft,
                children: [
                  ShadProgress(
                    key: ValueKey('${widget.label}-level-bar'),
                    value: _bar.value,
                    minHeight: widget.compact ? 4 : null,
                    color: _bar.value > .995 ? RhythmColors.danger : null,
                  ),
                  if (_peak > 0)
                    Align(
                      alignment: Alignment(_position(_peak) * 2 - 1, 0),
                      child: Container(
                        width: 2,
                        height: widget.compact ? 7 : 10,
                        color: _peak >= 1
                            ? RhythmColors.danger
                            : RhythmColors.ink,
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(width: widget.compact ? 5 : 8),
          SizedBox(
            width: widget.compact ? 72 : 82,
            child: Text(text, textAlign: TextAlign.end, style: style),
          ),
        ],
      ),
    );
  }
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
