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
import '../services/audio_controller.dart';
import '../services/recording_audio.dart';
import '../services/vst3_library.dart';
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
    const vst3Tab = 3;
    final accountTab = controller.supportsVst3 ? vst3Tab + 1 : vst3Tab;
    var tab = showAccount && accountBuilder != null ? accountTab : 0;
    var applying = false;
    String? pendingDriver;
    Future<List<String>>? systemPlugins;
    final calibrate = await showRhythmDialog<bool>(
      context: context,
      builder: (context) {
        final timing = _timingControls(context);
        return StatefulBuilder(
          builder: (context, update) => AnimatedBuilder(
            animation: Listenable.merge([c, c.isBusy, c.isCapturing]),
            builder: (context, _) {
              Future<void> apply(Future<void> Function() action) async {
                if (applying || c.deviceLocked) return;
                update(() => applying = true);
                try {
                  await action();
                } finally {
                  if (context.mounted) update(() => applying = false);
                }
              }

              void selectTab(int index) => update(() {
                tab = index;
                if (index == vst3Tab && c.supportsVst3) {
                  systemPlugins ??= scanVst3Directories(
                    systemVst3Directories(),
                  );
                }
              });

              final devices = c.devices.value;
              final drivers = devices.map(_driverOf).toSet().toList();
              final current = c.selectedDevice.value;
              final driver = drivers.contains(pendingDriver)
                  ? pendingDriver
                  : current == null
                  ? null
                  : _driverOf(current);
              final cards = devices
                  .where((d) => _driverOf(d) == driver)
                  .toList();
              final card = cards.contains(current) ? current : null;
              Future<void> rescan() => apply(c.refreshDevices);

              final names = [
                '声卡',
                '时序',
                '录音',
                if (c.supportsVst3) 'VST3',
                if (accountBuilder != null) '用户信息',
              ];
              final keys = [
                'audio-device',
                'timing-settings',
                'recording-settings',
                if (c.supportsVst3) 'vst3-settings',
                if (accountBuilder != null) 'account-settings',
              ];
              final fields = tab == accountTab && accountBuilder != null
                  ? <Widget>[accountBuilder(context)]
                  : switch (tab) {
                      0 => [
                        _pair(
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ShadSwitch(
                                label: const Text('监听'),
                                enabled: c.transport != null,
                                value: c.monitorOn,
                                onChanged: c.transport == null
                                    ? null
                                    : (v) => apply(() => c.setMonitor(v)),
                              ),
                              if (c.supportsVst3)
                                ShadButton.outline(
                                  key: const ValueKey('monitor-vst3'),
                                  size: ShadButtonSize.sm,
                                  onPressed: () => selectTab(vst3Tab),
                                  child: const Text('VST3 插件'),
                                ),
                            ],
                          ),
                          ShadSwitch(
                            label: const Text('启用检测门限'),
                            value: c.detectionGateEnabled,
                            onChanged: (value) =>
                                c.updateDetectionGate(enabled: value),
                          ),
                          minWidth: 280,
                        ),
                        const SizedBox(height: 12),
                        _pair(
                          _AudioKnob(
                            id: 'monitor-volume',
                            title: '监听音量',
                            value: c.monitorVolume * 100,
                            min: 0,
                            max: 100,
                            format: (v) => '${v.toStringAsFixed(1)}%',
                            onAdjust: (delta) => c.setMonitorVolume(
                              (c.monitorVolume + delta / 100).clamp(0.0, 1.0),
                            ),
                          ),
                          _AudioKnob(
                            id: 'detection-gate',
                            title: '检测门限',
                            value: c.detectionGateDb,
                            min: AudioController.minDetectionGateDb,
                            max: AudioController.maxDetectionGateDb,
                            format: (v) => '${v.toStringAsFixed(1)} dBFS',
                            onAdjust: c.detectionGateEnabled
                                ? (delta) => c.updateDetectionGate(
                                    db: c.detectionGateDb + delta,
                                  )
                                : null,
                          ),
                          minWidth: 280,
                        ),
                        const Text('开启检测门限后，只有达到门限的音头才会进入检测结果。'),
                        _sectionDivider,
                        _pair(
                          _choice<String>(
                            '音频设备类型',
                            driver,
                            drivers,
                            (v) => v,
                            (v) => update(() => pendingDriver = v),
                            wheelEnabled: false,
                            beforeOpen: rescan,
                          ),
                          _choice<String>(
                            '音频设备',
                            card,
                            cards,
                            _cardName,
                            (v) => apply(() async {
                              await c.configureDevice(device: v);
                              pendingDriver = null;
                            }),
                            wheelEnabled: false,
                            beforeOpen: rescan,
                          ),
                          minWidth: 280,
                        ),
                        const SizedBox(height: 10),
                        if (card == null)
                          Text(
                            devices.isEmpty
                                ? '未找到设备，点击设备类型重新检测。'
                                : '请选择音频设备以配置输入和输出。',
                          ),
                        if (card != null) ..._deviceControls(apply),
                      ],
                      1 => timing,
                      2 => [
                        ShadSwitch(
                          label: const Text('自动保存到本地'),
                          value: c.historyEnabled,
                          onChanged: c.setHistoryEnabled,
                        ),
                        ShadSwitch(
                          label: const Text('自动同步录音到云端'),
                          value: c.autoSyncRecordings,
                          enabled: c.canSyncRecordings,
                          onChanged: c.canSyncRecordings
                              ? c.setAutoSyncRecordings
                              : null,
                        ),
                        if (!c.canSyncRecordings) const Text('当前账号没有云同步权限。'),
                        Text('本地存储格式', style: _labelStyle),
                        RhythmSelect(
                          key: const ValueKey('recording-format'),
                          value: c.recordingFormat,
                          options: RecordingFormat.values,
                          label: (format) => format.label,
                          onChanged: c.setRecordingFormat,
                        ),
                        const Text('适用于新归档的录音和手动保存。MP3 与 AAC 可减小文件大小。'),
                        const Text('开启云同步后，MP3 和 AAC 直接上传，WAV 转为 AAC 上传。'),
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
                      _ => throw StateError('Unknown settings tab'),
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
                  ShadButton.ghost(
                    onPressed: applying ? null : () => Navigator.pop(context),
                    child: const Text('完成'),
                  ),
                ],
                child: SizedBox(
                  height: math.min(
                    MediaQuery.sizeOf(context).height * .68,
                    math.max(0.0, MediaQuery.sizeOf(context).height - 180),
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
                                        : () => selectTab(i),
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

  static final _driverPrefix = RegExp(
    r'^\[([^\]]+)\]\s*|^(ASIO|WASAPI|CoreAudio):\s*',
  );

  static String _driverOf(String device) {
    final match = _driverPrefix.firstMatch(device);
    return match?.group(1) ?? match?.group(2) ?? '系统默认';
  }

  static String _cardName(String device) =>
      device.replaceFirst(_driverPrefix, '');

  List<Widget> _deviceControls(_ApplySetting apply) {
    final c = controller;
    final outputCount = math.max(
      0,
      c.outputChannels - c.outputChannelCount + 1,
    );
    return [
      if (outputCount == 0) const Text('未找到这张声卡的输出通道，请检查设备连接或切换驱动。'),
      _pair(
        _choice<int>(
          '输入通道',
          c.inputChannel,
          List.generate(c.inputChannelCount, (i) => i),
          (i) => '输入 ${i + 1}',
          (i) => apply(() => c.configureDevice(input: i)),
          wheelEnabled: false,
        ),
        _choice<int>(
          '输出通道',
          c.outputChannel,
          List.generate(outputCount, (i) => i),
          (i) => c.outputChannelCount == 1
              ? '输出 ${i + 1}'
              : '输出 ${i + 1} / ${i + 2}',
          (i) => apply(() => c.configureDevice(outputFirst: i)),
          wheelEnabled: false,
        ),
        minWidth: 280,
      ),
      const SizedBox(height: 10),
      _pair(
        _choice<int>(
          '采样率',
          c.sampleRate,
          c.supportedRates,
          (v) => '$v Hz',
          (v) => apply(() => c.configureDevice(rate: v)),
          wheelEnabled: false,
        ),
        _choice<int>(
          '缓冲区',
          c.bufferSize,
          AudioController.bufferOptions,
          (v) => '$v 帧',
          (v) => apply(() => c.configureDevice(buffer: v)),
          wheelEnabled: false,
        ),
        minWidth: 280,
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
    final advancedScroll = ScrollController();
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
                  advanced && sideBySide ? 940 : 500,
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
                  constraints: BoxConstraints(
                    maxHeight: math.min(
                      size.height * .76,
                      math.max(0, size.height - 136),
                    ),
                  ),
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
                          child: RawScrollbar(
                            controller: advancedScroll,
                            thumbVisibility: true,
                            radius: const Radius.circular(4),
                            thickness: 5,
                            child: SingleChildScrollView(
                              key: const ValueKey('metronome-advanced'),
                              controller: advancedScroll,
                              padding: const EdgeInsets.only(
                                right: 9,
                                bottom: 8,
                              ),
                              child: _advancedMetronomeControls(
                                context,
                                c.metronome.value,
                              ),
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
    ).whenComplete(advancedScroll.dispose);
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

  Widget _advancedMetronomeControls(
    BuildContext context,
    MetronomeSettings settings,
  ) {
    final c = controller;
    final rule = c.training;
    final locked = c.settingsLocked;
    final ramp = rule.mode == TrainingMode.ramp;
    final free = rule.mode == TrainingMode.free;
    final duration = '${rule.amount} ${rule.unit.suffix}';
    final error = rule.validationError(settings.bpm);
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
        const SizedBox(height: 8),
        _pair(
          _choice<TrainingMode>(
            '训练模式',
            rule.mode,
            TrainingMode.values,
            (mode) => mode.label,
            locked
                ? null
                : (mode) => c.updateTraining(rule.copyWith(mode: mode)),
          ),
          _choice<int>(
            '空拍模式',
            c.fixedSilenceOn
                ? 2
                : c.randomSilenceOn
                ? 1
                : 0,
            const [0, 1, 2],
            (mode) => const ['关闭', '随机空拍', '固定空拍'][mode],
            locked
                ? null
                : (mode) => c.setClick(
                    randomSilence: mode == 1,
                    fixedSilence: mode == 2,
                  ),
          ),
          minWidth: 270,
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
        if (c.randomSilenceOn) ...[
          _sectionDivider,
          const Text('固定响拍', style: _labelStyle),
          const SizedBox(height: 5),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var beat = 0; beat < settings.beatsPerBar; beat++)
                Semantics(
                  label: '第 ${beat + 1} 拍',
                  selected: c.audibleBeatMask & (1 << beat) != 0,
                  child: ShadButton.raw(
                    key: ValueKey('audible-beat-$beat'),
                    size: ShadButtonSize.sm,
                    width: 40,
                    height: 32,
                    padding: EdgeInsets.zero,
                    variant: c.audibleBeatMask & (1 << beat) != 0
                        ? ShadButtonVariant.primary
                        : ShadButtonVariant.outline,
                    onPressed: locked
                        ? null
                        : () => c.setClick(
                            fixedAudibleBeats: c.audibleBeatMask ^ (1 << beat),
                          ),
                    child: Text('${beat + 1}'),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _pair(
            number(
              '空拍概率',
              c.silenceProbability,
              0,
              100,
              '%',
              (value) => c.setClick(probability: value),
            ),
            _integerField(
              '最大连续空拍',
              c.maxSilentBeats,
              List.generate(
                AudioController.maxAllowedSilentBeats,
                (i) => i + 1,
              ),
              locked ? null : (v) => c.setClick(silentBeatLimit: v),
              unit: '拍',
            ),
            minWidth: 270,
          ),
          const SizedBox(height: 8),
          ShadSwitch(
            label: const Text('允许整小节空拍'),
            value: c.allowSilentBar,
            enabled: !locked,
            onChanged: (value) => c.setClick(wholeBarSilence: value),
          ),
          if (c.allowSilentBar &&
              (c.maxSilentBeats < settings.beatsPerBar ||
                  c.audibleBeatMask & ((1 << settings.beatsPerBar) - 1) != 0))
            const Text('整小节空拍需要取消固定响拍，并将最大连续空拍设为至少一小节。', style: _labelStyle),
        ],
        if (c.fixedSilenceOn) ...[
          _sectionDivider,
          OutlinedButton(
            onPressed: locked ? null : () => _editFixedPattern(context),
            child: Text('编辑模式 · ${c.fixedBars.length} 小节'),
          ),
          _fixedPatternPreview(c),
        ],
      ],
    );
  }

  Widget _fixedPatternPreview(AudioController c) {
    final bars = c.fixedBars;
    final position = c.fixedPatternPosition;
    return Column(
      children: [
        for (var i = 0; i < bars.length; i++)
          Row(
            children: [
              SizedBox(width: 32, child: Text('${i + 1}')),
              for (var j = 0; j < bars[i].length; j++)
                Expanded(
                  child: Icon(
                    position == i * bars[i].length + j
                        ? Icons.radio_button_checked
                        : bars[i][j]
                        ? Icons.circle
                        : Icons.circle_outlined,
                    color: position == i * bars[i].length + j && c.flashOn
                        ? RhythmColors.accent
                        : bars[i][j]
                        ? RhythmColors.accent
                        : RhythmColors.muted,
                    size: 16,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _editFixedPattern(BuildContext context) async {
    final c = controller;
    final beats = c.metronome.value.beatsPerBar;
    var bars = c.fixedBars;
    List<bool> full(bool audible) => List.filled(beats, audible);
    final result = await showDialog<List<List<bool>>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final total = bars.length * beats;
          final audible = bars.expand((row) => row).where((v) => v).length;
          return AlertDialog(
            title: const Text('固定空拍'),
            content: SizedBox(
              width: 520,
              height: math.min(420, MediaQuery.sizeOf(context).height * .62),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${c.metronome.value.beatsPerBar}/${c.metronome.value.beatUnit} 拍 · ${bars.length} 小节 · $total 拍',
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final preset in [
                        '隔拍发声',
                        '仅第一拍',
                        '仅第二、四拍',
                        '一响一空',
                        '三响一空',
                      ])
                        ActionChip(
                          label: Text(preset),
                          onPressed: () => update(() {
                            bars = switch (preset) {
                              '隔拍发声' => [List.generate(beats, (i) => i.isEven)],
                              '仅第一拍' => [List.generate(beats, (i) => i == 0)],
                              '仅第二、四拍' => [
                                List.generate(beats, (i) => i == 1 || i == 3),
                              ],
                              '一响一空' => [full(true), full(false)],
                              _ => [
                                full(true),
                                full(true),
                                full(true),
                                full(false),
                              ],
                            };
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('● 发声    ○ 空拍'),
                  Flexible(
                    child: ReorderableListView.builder(
                      shrinkWrap: true,
                      buildDefaultDragHandles: false,
                      itemCount: bars.length,
                      onReorderItem: (from, to) => update(() {
                        bars.insert(to, bars.removeAt(from));
                      }),
                      itemBuilder: (context, i) => Row(
                        key: ObjectKey(bars[i]),
                        children: [
                          ReorderableDragStartListener(
                            index: i,
                            child: const Icon(Icons.drag_handle),
                          ),
                          SizedBox(width: 58, child: Text('第 ${i + 1} 小节')),
                          for (var j = 0; j < beats; j++)
                            Expanded(
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 24,
                                  minHeight: 36,
                                ),
                                tooltip: '第 ${j + 1} 拍',
                                onPressed: () =>
                                    update(() => bars[i][j] = !bars[i][j]),
                                icon: Icon(
                                  bars[i][j]
                                      ? Icons.circle
                                      : Icons.circle_outlined,
                                  color: bars[i][j]
                                      ? RhythmColors.accent
                                      : RhythmColors.muted,
                                ),
                              ),
                            ),
                          PopupMenuButton<String>(
                            onSelected: (action) => update(() {
                              switch (action) {
                                case 'on':
                                  bars[i].setAll(0, full(true));
                                case 'off':
                                  bars[i].setAll(0, full(false));
                                case 'copy':
                                  bars.insert(i + 1, [...bars[i]]);
                                case 'delete':
                                  bars.removeAt(i);
                              }
                            }),
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'on',
                                child: Text('全部发声'),
                              ),
                              const PopupMenuItem(
                                value: 'off',
                                child: Text('全部静音'),
                              ),
                              PopupMenuItem(
                                value: 'copy',
                                enabled:
                                    bars.length < AudioController.maxFixedBars,
                                child: const Text('复制小节'),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                enabled: bars.length > 1,
                                child: const Text('删除小节'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: bars.length < AudioController.maxFixedBars
                        ? () => update(() => bars.add(full(true)))
                        : null,
                    icon: const Icon(Icons.add),
                    label: const Text('添加小节'),
                  ),
                  Text(
                    '发声 $audible / $total 拍 · 空拍比例 ${((total - audible) * 100 / total).round()}%',
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, bars),
                child: const Text('应用'),
              ),
            ],
          );
        },
      ),
    );
    if (result != null) c.setFixedPattern(result);
  }

  static const _labelStyle = TextStyle(fontSize: 12, color: RhythmColors.muted);
  static const _sectionDivider = ShadSeparator.horizontal(
    margin: EdgeInsets.symmetric(vertical: 12),
  );

  Widget _pair(Widget left, Widget right, {double minWidth = 360}) =>
      LayoutBuilder(
        builder: (context, size) => size.maxWidth < minWidth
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
    ValueChanged<T>? change, {
    bool wheelEnabled = true,
    Future<void> Function()? beforeOpen,
  }) {
    final selected = values.contains(value) ? value : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: _labelStyle),
        const SizedBox(height: 5),
        RhythmSelect<T>(
          key: ValueKey(label),
          wheelEnabled: wheelEnabled,
          beforeOpen: beforeOpen,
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

class _AudioKnob extends StatelessWidget {
  const _AudioKnob({
    required this.id,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
    required this.onAdjust,
  });

  final String id, title;
  final double value, min, max;
  final String Function(double) format;
  final ValueChanged<double>? onAdjust;

  @override
  Widget build(BuildContext context) {
    void adjust(double delta) => onAdjust?.call(delta);

    final enabled = onAdjust != null;
    final label = format(value);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => adjust(1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => adjust(-1),
      },
      child: Focus(
        canRequestFocus: enabled,
        child: Builder(
          builder: (context) => Semantics(
            label: '$title旋钮',
            value: label,
            enabled: enabled,
            increasedValue: enabled
                ? format((value + 1).clamp(min, max))
                : null,
            decreasedValue: enabled
                ? format((value - 1).clamp(min, max))
                : null,
            onIncrease: enabled ? () => adjust(1) : null,
            onDecrease: enabled ? () => adjust(-1) : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title),
                const SizedBox(height: 4),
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
                      key: ValueKey('$id-knob'),
                      size: const Size.square(80),
                      painter: _AudioKnobPainter(
                        (value - min) / (max - min),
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

class _AudioKnobPainter extends CustomPainter {
  const _AudioKnobPainter(this.fraction, this.enabled);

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
  bool shouldRepaint(_AudioKnobPainter oldDelegate) =>
      oldDelegate.fraction != fraction || oldDelegate.enabled != enabled;
}
