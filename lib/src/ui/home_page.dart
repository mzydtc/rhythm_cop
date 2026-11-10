import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FontFeature, AppExitResponse;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../models/input_source.dart';
import '../models/metronome_settings.dart';
import '../models/subdivision.dart';
import '../services/audio_controller.dart';
import '../services/calibration.dart';
import '../services/recording_history.dart';
import '../services/rhythm_analyzer.dart';
import 'audio_status_bar.dart';
import 'combo_celebration.dart';
import 'practice_page.dart';
import 'rhythm_number_field.dart';
import 'rhythm_select.dart';
import 'rhythm_theme.dart';
import 'session_waveform.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.controller});
  final AudioController? controller;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _simulatedInputWindow = MethodChannel(
    'rhythm_cop/simulated_input_window',
  );
  late final AudioController c;
  late final AppLifecycleListener lifecycle;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  Future<List<RecordingEntry>>? _historyEntries;
  bool _handlingExit = false;
  bool _resetting = false;
  @override
  void initState() {
    super.initState();
    c = widget.controller ?? AudioController();
    c.confirmReplacement = _confirmReplacement;
    if (defaultTargetPlatform == TargetPlatform.windows) {
      _simulatedInputWindow.setMethodCallHandler((call) async {
        if (call.method == 'hit') c.simulateHit();
      });
      c.selectedDevice.addListener(_syncSimulatedInputWindow);
      _syncSimulatedInputWindow();
    }
    lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        if (_handlingExit) return AppExitResponse.cancel;
        _handlingExit = true;
        try {
          await c.prepareExit();
          if (!await c.protectTake()) return AppExitResponse.cancel;
          await c.shutdown();
          return AppExitResponse.exit;
        } finally {
          _handlingExit = false;
        }
      },
    );
  }

  @override
  void dispose() {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      c.selectedDevice.removeListener(_syncSimulatedInputWindow);
      _simulatedInputWindow.setMethodCallHandler(null);
      if (c.usesSimulatedInput) unawaited(_showSimulatedInputWindow(false));
    }
    lifecycle.dispose();
    c.confirmReplacement = null;
    if (widget.controller == null) c.dispose();
    super.dispose();
  }

  void _syncSimulatedInputWindow() =>
      unawaited(_showSimulatedInputWindow(c.usesSimulatedInput));

  Future<void> _showSimulatedInputWindow(bool show) async {
    try {
      await _simulatedInputWindow.invokeMethod<void>('show', show);
    } on MissingPluginException {
      if (show && mounted) {
        c.errorMessage.value = '无法打开模拟敲击窗口，请重新构建 Windows 程序。';
      }
    } on PlatformException catch (error) {
      if (show && mounted) {
        c.errorMessage.value = error.message ?? '无法打开模拟敲击窗口。';
      }
    }
  }

  Future<UnsavedChoice> _confirmReplacement() async =>
      await showRhythmDialog<UnsavedChoice>(
        context: context,
        builder: (context) => ShadDialog(
          title: const Text('保留当前未保存片段？'),
          actions: [
            ShadButton.ghost(
              onPressed: () => Navigator.pop(context, UnsavedChoice.cancel),
              child: const Text('取消'),
            ),
            ShadButton.ghost(
              onPressed: () => Navigator.pop(context, UnsavedChoice.discard),
              child: const Text('丢弃'),
            ),
            ShadButton(
              onPressed: () => Navigator.pop(context, UnsavedChoice.save),
              child: const Text('保存'),
            ),
          ],
        ),
      ) ??
      UnsavedChoice.cancel;

  Future<void> _resetTake() async {
    if (_resetting || c.settingsLocked) return;
    _resetting = true;
    try {
      if (await c.protectTake() && mounted) c.discard();
    } finally {
      _resetting = false;
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([
      c,
      c.isCapturing,
      c.isBusy,
      c.errorMessage,
      c.devices,
      c.selectedDevice,
      c.inputSource,
      c.analysisComplete,
      c.metronome,
    ]),
    builder: (context, _) => Scaffold(
      key: _scaffoldKey,
      backgroundColor: RhythmColors.canvas,
      endDrawer: _historyDrawer(),
      endDrawerEnableOpenDragGesture: false,
      body: ComboCelebration(
        combo:
            c.isCapturing.value &&
                c.inputSource.value == InputSource.liveCapture
            ? c.combo
            : 0,
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Wrap(
                              spacing: 24,
                              runSpacing: 10,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [_brand(), _toolbar()],
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: '练习项目与统计',
                            icon: const Icon(Icons.insights),
                            onPressed: c.settingsLocked
                                ? null
                                : () => Navigator.of(context).push<void>(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          PracticePage(controller: c),
                                    ),
                                  ),
                          ),
                          IconButton(
                            tooltip: '录音历史',
                            icon: const Icon(Icons.history),
                            onPressed: c.isBusy.value
                                ? null
                                : () {
                                    final entries = c.listHistory();
                                    setState(() {
                                      _historyEntries = entries;
                                    });
                                    _scaffoldKey.currentState?.openEndDrawer();
                                  },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (c.errorMessage.value case final error?) ...[
                        ShadAlert.destructive(
                          key: const Key('audio-error'),
                          icon: const Icon(LucideIcons.circleAlert),
                          description: Text(error),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Expanded(
                        child: c.isFileAnalyzing
                            ? _fileProgress()
                            : _workspace(),
                      ),
                    ],
                  ),
                ),
              ),
              if (!c.isFileAnalyzing)
                AudioStatusBar(controller: c, onCalibrate: _calibrate),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _historyDrawer() => Drawer(
    backgroundColor: RhythmColors.canvas,
    child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: const Text('录音历史'),
            trailing: IconButton(
              tooltip: '关闭录音历史',
              icon: const Icon(Icons.close),
              onPressed: () => _scaffoldKey.currentState?.closeEndDrawer(),
            ),
          ),
          SwitchListTile(
            title: const Text('自动保存录音历史'),
            subtitle: const Text('录音结束后保存音频和节拍统计'),
            value: c.historyEnabled,
            onChanged: c.settingsLocked ? null : c.setHistoryEnabled,
          ),
          const Divider(),
          Expanded(
            child: FutureBuilder<List<RecordingEntry>>(
              future: _historyEntries,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return const Center(child: Text('无法读取录音历史'));
                }
                final entries = snapshot.data ?? const <RecordingEntry>[];
                if (entries.isEmpty) {
                  return const Center(child: Text('暂无录音历史'));
                }
                return ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    final date = entry.recordedAt.toLocal();
                    final locale = MaterialLocalizations.of(context);
                    final stats = entry.statistics;
                    final accuracy = stats.total == 0
                        ? '—'
                        : '${stats.accuracyPercent.toStringAsFixed(1)}%';
                    return ListTile(
                      selected: c.takePath == entry.audio.path,
                      enabled: !c.settingsLocked,
                      title: Text(
                        '${locale.formatShortDate(date)} '
                        '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
                      ),
                      subtitle: Text(
                        '${entry.bpm.toStringAsFixed(0)} BPM · '
                        '${_time(entry.durationMs)} · 准确率 $accuracy',
                      ),
                      onTap: c.settingsLocked
                          ? null
                          : () async {
                              _scaffoldKey.currentState?.closeEndDrawer();
                              await c.loadHistory(entry);
                            },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  Widget _brand() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const ShadBadge.secondary(child: Icon(LucideIcons.audioLines, size: 20)),
      const SizedBox(width: 10),
      Text('Rhythm Cop', style: ShadTheme.of(context).textTheme.h4),
    ],
  );

  Widget _toolbar() => Wrap(
    spacing: 12,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      ShadButton(
        onPressed: c.isBusy.value || c.state == SessionState.calibration
            ? null
            : () async {
                if (c.isCapturing.value) {
                  await c.stop();
                } else {
                  await c.start(source: InputSource.liveCapture);
                }
              },
        enabled: !c.isBusy.value && c.state != SessionState.calibration,
        backgroundColor: c.isCapturing.value ? RhythmColors.danger : null,
        hoverBackgroundColor: c.isCapturing.value
            ? const Color(0xFF961C34)
            : null,
        leading: Icon(
          c.isCapturing.value ? Icons.stop : Icons.fiber_manual_record,
        ),
        child: Text(
          c.isBusy.value
              ? '正在处理…'
              : c.isCapturing.value
              ? (c.isFileAnalyzing
                    ? '停止分析'
                    : c.recordingIncomplete
                    ? '停止练习'
                    : '停止录制')
              : '开始练习',
        ),
      ),
      if (c.practiceProject case final project?)
        ShadBadge.secondary(
          child: Text(project.name, overflow: TextOverflow.ellipsis),
        ),
      if (c.hasTake && !c.isCapturing.value && !c.isFileAnalyzing) ...[
        ShadButton.outline(
          size: ShadButtonSize.sm,
          onPressed: c.settingsLocked ? null : _resetTake,
          child: const Text('重置'),
        ),
        ShadButton.outline(
          size: ShadButtonSize.sm,
          onPressed: c.settingsLocked || !c.hasTakeAudio ? null : c.save,
          child: const Text('保存'),
        ),
      ],
      if (!c.isFileAnalyzing && c.unsaved)
        const ShadBadge.outline(
          foregroundColor: RhythmColors.warning,
          child: Text('未保存片段'),
        ),
      if (!c.isFileAnalyzing && c.savedPath != null)
        ShadTooltip(
          builder: (_) => Text(c.savedPath!),
          child: const ShadBadge.secondary(child: Text('音频已保存')),
        ),
      ShadButton.outline(
        size: ShadButtonSize.sm,
        enabled: !c.settingsLocked,
        onPressed: c.settingsLocked
            ? null
            : () => c.pickAudioFile(_configureImport),
        leading: const Icon(LucideIcons.fileAudio, size: 15),
        child: const Text('导入音频'),
      ),
    ],
  );

  Widget _fileProgress() {
    final progress = c.fileAnalysisProgress;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: ShadCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('分析进度'),
                  if (progress != null) Text('${(progress * 100).floor()}%'),
                ],
              ),
              const SizedBox(height: 8),
              ShadProgress(value: progress),
            ],
          ),
        ),
      ),
    );
  }

  Future<MetronomeSettings?> _configureImport(MetronomeSettings initial) {
    if (!mounted) return Future.value();
    final form = GlobalKey<ShadFormState>();
    var settings = initial;
    return showRhythmDialog<MetronomeSettings>(
      context: context,
      builder: (context) {
        void apply() {
          final fields = form.currentState!;
          if (!fields.validate()) return;
          fields.save();
          Navigator.pop(context, settings);
        }

        return ShadDialog(
          title: const Text('导入音频的节拍设置'),
          actions: [
            ShadButton.ghost(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            ShadButton(onPressed: apply, child: const Text('开始分析')),
          ],
          child: SizedBox(
            width: 320,
            child: ShadForm(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  RhythmNumberField(
                    label: 'BPM',
                    value: initial.bpm,
                    min: 40,
                    max: 220,
                    onSaved: (value) =>
                        settings = settings.copyWith(bpm: value),
                  ),
                  RhythmNumberField(
                    label: '每小节拍数',
                    value: initial.beatsPerBar.toDouble(),
                    min: 2,
                    max: 7,
                    allowedValues: const [2, 3, 4, 5, 6, 7],
                    onSaved: (value) => settings = settings.copyWith(
                      beatsPerBar: value.toInt(),
                    ),
                  ),
                  RhythmNumberField(
                    label: '拍号分母',
                    value: initial.beatUnit.toDouble(),
                    min: 2,
                    max: 8,
                    allowedValues: const [2, 4, 8],
                    onSaved: (value) =>
                        settings = settings.copyWith(beatUnit: value.toInt()),
                  ),
                  const Text('分割'),
                  RhythmSelect<Subdivision>(
                    value: initial.subdivision,
                    options: Subdivision.values,
                    label: (item) => item.label,
                    onChanged: (value) =>
                        settings = settings.copyWith(subdivision: value),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _workspace() => LayoutBuilder(
    builder: (context, constraints) {
      final reviewing = c.hasTake && !c.isCapturing.value;
      return SingleChildScrollView(
        child: SizedBox(
          height: math.max(constraints.maxHeight, reviewing ? 510.0 : 365.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _practiceDashboard(reviewing),
              const SizedBox(height: 10),
              Expanded(child: _waveformPanel(reviewing)),
            ],
          ),
        ),
      );
    },
  );

  Widget _practiceDashboard(bool reviewing) {
    final running = c.isCapturing.value;
    final beats = c.clockSettings.beatsPerBar;
    final stateText = c.state == SessionState.countIn
        ? '预备拍 · 第 ${c.beatIndex + 1} / $beats 拍'
        : running
        ? (c.inputSource.value == InputSource.fileImport
              ? '文件分析中'
              : c.recordingIncomplete
              ? '检测中'
              : '录制中')
        : c.isPlayback
        ? '回放'
        : reviewing && c.takeImported
        ? (c.analysisComplete.value ? '分析完成' : '分析已停止')
        : c.hasTake
        ? (c.recordingIncomplete ? '练习结果' : '完整录音')
        : null;
    final latest = c.isPlayback
        ? c.originalEvents
              .where((e) => e.rawTimestampMs <= c.playbackMs)
              .lastOrNull
        : c.recentOnsets.value.lastOrNull;
    final comboColor = latest != null && !latest.isOnTime
        ? RhythmColors.danger
        : RhythmColors.accent;
    return ShadCard(
      key: const ValueKey('practice-dashboard'),
      padding: EdgeInsets.zero,
      rowMainAxisSize: MainAxisSize.max,
      columnCrossAxisAlignment: CrossAxisAlignment.stretch,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (stateText != null) ...[
              Row(
                children: [
                  Icon(
                    running ? Icons.fiber_manual_record : Icons.graphic_eq,
                    size: 16,
                    color: running ? RhythmColors.danger : RhythmColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      stateText,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    _time(c.isPlayback ? c.playbackMs : c.elapsedMs),
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 24,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '连击',
                      style: TextStyle(color: RhythmColors.muted),
                    ),
                    AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 140),
                      child: Text(
                        '${c.combo}',
                        key: ValueKey(c.combo),
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          color: comboColor,
                        ),
                      ),
                    ),
                  ],
                ),
                if (latest != null)
                  _metric(
                    latest.isMerged
                        ? '合并'
                        : latest.isOnTime
                        ? '准时'
                        : latest.deltaMs < 0
                        ? '偏早'
                        : '偏晚',
                    '${latest.deltaMs >= 0 ? '+' : ''}${latest.deltaMs.toStringAsFixed(1)} ms',
                    latest.isOnTime
                        ? RhythmColors.success
                        : latest.deltaMs < 0
                        ? RhythmColors.warning
                        : RhythmColors.danger,
                  ),
                ValueListenableBuilder<TimingStatistics>(
                  valueListenable: c.statistics,
                  builder: (context, stats, _) =>
                      _timingMetrics(reviewing ? c.originalStatistics : stats),
                ),
              ],
            ),
            if (reviewing) ...[
              const ShadSeparator.horizontal(
                margin: EdgeInsets.symmetric(vertical: 8),
              ),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '原始成绩',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (c.takeImported && c.takeSettings != null)
                    _takeBeatSummary(c.takeSettings!),
                  ShadButton.ghost(
                    onPressed: c.settingsLocked ? null : c.reanalyze,
                    child: Text(c.analysisDirty ? '待重新分析' : '重新分析'),
                  ),
                  if (c.analysisStatistics.value case final stats?) ...[
                    const Text(
                      '重算结果',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    _timingMetrics(stats),
                    ShadToggle.outline(
                      value: c.showAnalysis,
                      onChanged: c.selectAnalysis,
                      child: const Text('显示重算标记'),
                    ),
                  ],
                ],
              ),
            ],
            if (c.detectionIncomplete)
              const Text(
                '检测结果不完整',
                style: TextStyle(color: RhythmColors.danger),
              ),
            if (c.recordingIncomplete)
              const Text(
                '录音文件不可用',
                style: TextStyle(color: RhythmColors.warning),
              ),
            if (c.previewIncomplete)
              const Text(
                '波形预览不完整',
                style: TextStyle(color: RhythmColors.warning),
              ),
          ],
        ),
      ),
    );
  }

  Widget _takeBeatSummary(MetronomeSettings settings) => Text(
    '${settings.bpm} BPM · ${settings.beatsPerBar}/${settings.beatUnit}'
    ' · ${settings.subdivision.label}',
  );

  Widget _timingMetrics(TimingStatistics stats) => Wrap(
    spacing: 16,
    runSpacing: 6,
    children: [
      _metric(
        '准确率',
        stats.total == 0 ? '—' : '${stats.accuracyPercent.toStringAsFixed(1)}%',
      ),
      _metric('准时', '${stats.onTime}', RhythmColors.success),
      _metric('偏早', '${stats.early}', RhythmColors.warning),
      _metric('偏晚', '${stats.late}', RhythmColors.danger),
      _metric('上次连击', '${stats.lastCombo}'),
      _metric('最大连击', '${stats.bestCombo}'),
    ],
  );

  Widget _metric(
    String label,
    String value, [
    Color color = RhythmColors.ink,
  ]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(fontSize: 12, color: RhythmColors.muted),
      ),
      Text(
        value,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );

  Widget _waveformPanel(bool reviewing) {
    final running = c.isCapturing.value;
    final playbackAvailable = reviewing && c.hasTakeAudio;
    return ShadCard(
      key: const ValueKey('waveform-panel'),
      padding: EdgeInsets.zero,
      rowMainAxisSize: MainAxisSize.max,
      columnCrossAxisAlignment: CrossAxisAlignment.stretch,
      backgroundColor: RhythmColors.waveSurface,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: SessionWaveform(
          history: c.waveform,
          toolbarActions: playbackAvailable ? _playbackControls() : const [],
          settings: c.displaySettings,
          onsets: c.allOnsets,
          recording: running && c.inputSource.value == InputSource.liveCapture,
          practiceStartMs: c.practiceStartMs,
          playbackPositionMs: playbackAvailable ? c.playbackMs : null,
          onSeek: playbackAvailable && !c.settingsLocked ? c.seek : null,
        ),
      ),
    );
  }

  Widget _playButton() {
    final playing = c.state == SessionState.playback;
    final enabled = c.transport != null && !c.settingsLocked;
    return Tooltip(
      message: playing ? '暂停' : '播放',
      child: ShadIconButton(
        enabled: enabled,
        onPressed: !enabled ? null : (playing ? c.pause : c.play),
        icon: Icon(playing ? Icons.pause : Icons.play_arrow, size: 18),
      ),
    );
  }

  List<Widget> _playbackControls() {
    final enabled = c.transport != null && !c.settingsLocked;
    return [
      _playButton(),
      Tooltip(
        message: '回到开头',
        child: ShadIconButton.ghost(
          enabled: !c.settingsLocked,
          onPressed: () => c.seek(0),
          icon: const Icon(LucideIcons.skipBack, size: 17),
        ),
      ),
      Tooltip(
        message: c.playbackClickOn ? '关闭回放节拍声' : '开启回放节拍声',
        child: ShadIconButton.ghost(
          enabled: enabled,
          onPressed: () => c.setClick(playback: !c.playbackClickOn),
          icon: Icon(
            Icons.timer_outlined,
            size: 18,
            color: c.playbackClickOn ? RhythmColors.accent : RhythmColors.muted,
          ),
        ),
      ),
      MenuAnchor(
        menuChildren: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: SizedBox(
              width: 180,
              height: 32,
              child: AnimatedBuilder(
                animation: c,
                builder: (context, _) => Row(
                  children: [
                    Expanded(
                      child: RhythmSlider(
                        key: const Key('wave-volume-slider'),
                        value: c.playbackVolume * 100,
                        max: 100,
                        onChanged: (value) => c.setPlaybackVolume(value / 100),
                        semanticFormatterCallback: (value) =>
                            '回放音量 ${value.round()}%',
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${(c.playbackVolume * 100).round()}%',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
        builder: (context, menu, child) => Tooltip(
          message: '回放音量',
          child: ShadIconButton.ghost(
            key: const Key('wave-volume'),
            enabled: !c.settingsLocked,
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: Icon(
              c.playbackVolume == 0 ? Icons.volume_off : Icons.volume_up,
              size: 18,
            ),
          ),
        ),
      ),
      Text('${_time(c.playbackMs)} / ${_time(c.elapsedMs)}'),
    ];
  }

  Future<void> _calibrate() async {
    await c.startCalibration();
    if (!mounted || c.state != SessionState.calibration) return;
    await showRhythmDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AnimatedBuilder(
          animation: c,
          builder: (context, _) {
            final r = c.calibrationResult;
            final progress = ((c.calibrationElapsedMs - 2400) / 600)
                .floor()
                .clamp(0, 32);
            final offset = r?.offsetMs;
            final value = offset == null
                ? '—'
                : '${offset >= 0 ? '+' : ''}${offset.toStringAsFixed(1)} ms';
            return ShadDialog(
              title: const Text('跟拍延迟校准'),
              actions: [
                ShadButton.ghost(
                  onPressed: () async {
                    await c.closeCalibration();
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('取消'),
                ),
                if (r != null)
                  ShadButton.outline(
                    onPressed: () async {
                      await c.closeCalibration();
                      await c.startCalibration();
                    },
                    child: const Text('重新校准'),
                  ),
                ShadButton(
                  enabled: offset != null,
                  onPressed: offset == null
                      ? null
                      : () async {
                          await c.closeCalibration(apply: true);
                          if (context.mounted) Navigator.pop(context);
                        },
                  child: Text('${r?.stable == true ? '应用' : '仍然应用'} $value'),
                ),
              ],
              child: SizedBox(
                width: 620,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        r != null
                            ? '校准结果'
                            : c.calibrationElapsedMs < 2400
                            ? '预备拍'
                            : c.usesSimulatedInput
                            ? '每拍点击一次 · $progress / 32 拍'
                            : '每拍弹一个短音 · $progress / 32 拍',
                      ),
                      const SizedBox(height: 14),
                      ShadProgress(value: progress / 32),
                      const SizedBox(height: 14),
                      Text(
                        '估计整体偏移  $value',
                        style: TextStyle(
                          fontSize: 30,
                          color: r?.stable == true
                              ? RhythmColors.accent
                              : RhythmColors.warning,
                        ),
                      ),
                      Text(
                        '当前全局补偿 ${c.metronome.value.calibrationMs.toStringAsFixed(1)} ms',
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 130,
                        child: CustomPaint(
                          painter: _CalibrationPlot(c.calibrationOnsets, r),
                        ),
                      ),
                      if (r != null) ...[
                        Text(
                          '有效音头 ${r.valid} / 32 · 排除 ${r.rejected} · MAD ${r.madMs.toStringAsFixed(1)} ms',
                        ),
                        Text('稳定度 ${r.stable ? '良好' : '偏低'}'),
                        if (r.ambiguous)
                          const Text(
                            '检测到多个候选偏移',
                            style: TextStyle(color: RhythmColors.warning),
                          ),
                        if (r.atBoundary)
                          const Text(
                            '偏移接近搜索边界',
                            style: TextStyle(color: RhythmColors.warning),
                          ),
                        if (!r.stable)
                          Text(
                            offset == null ? '无法估计偏移' : '跟拍不稳定，可重新校准',
                            style: const TextStyle(color: RhythmColors.warning),
                          ),
                      ],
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
}

String _time(double ms) {
  final seconds = ms / 1000;
  return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toStringAsFixed(1).padLeft(4, '0')}';
}

class _CalibrationPlot extends CustomPainter {
  _CalibrationPlot(this.onsets, this.result);
  final List<double> onsets;
  final CalibrationResult? result;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.height / 2;
    canvas.drawLine(
      Offset(0, center),
      Offset(size.width, center),
      Paint()..color = RhythmColors.border,
    );
    for (int i = 0; i < 32; i++) {
      final x = (i + .5) * size.width / 32;
      canvas.drawLine(
        Offset(x, size.height - 8),
        Offset(x, size.height),
        Paint()..color = RhythmColors.accent,
      );
    }
    for (final t in onsets) {
      final beat = ((t - 2400) / 600).round();
      if (beat < 0 || beat >= 32) continue;
      final delta = t - 2400 - beat * 600;
      final accepted =
          result?.offsetMs != null &&
          (delta - result!.offsetMs!).abs() <= math.max(20, result!.madMs * 3);
      canvas.drawCircle(
        Offset(
          (beat + .5) * size.width / 32,
          (center - delta * size.height / 600).clamp(5, size.height - 12),
        ),
        3,
        Paint()..color = accepted ? RhythmColors.success : RhythmColors.warning,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CalibrationPlot old) => true;
}
