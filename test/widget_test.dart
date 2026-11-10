import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/audio_backend.dart';
import 'package:rhythm_cop/src/services/audio_controller.dart';
import 'package:rhythm_cop/src/ui/home_page.dart';
import 'package:rhythm_cop/src/ui/rhythm_theme.dart';
import 'package:rhythm_cop/src/ui/rhythm_number_field.dart';

import 'support/fake_audio_backend.dart';

class _TestImportController extends AudioController {
  _TestImportController(FakeAudioBackend backend) : super(backend: backend);

  @override
  Future<void> pickAudioFile(
    Future<MetronomeSettings?> Function(MetronomeSettings) configure,
  ) async {
    final settings = await configure(metronome.value);
    if (settings != null) {
      await importAudio('recording.wav', settings: settings);
    }
  }
}

void main() {
  late FakeAudioBackend backend;
  late AudioController controller;

  tearDown(() async {
    controller.dispose();
    await backend.dispose();
  });

  Future<void> openHome(
    WidgetTester tester, {
    List<String>? devices,
    Object? startError,
  }) {
    backend = FakeAudioBackend()..startError = startError;
    if (devices != null) backend.deviceNames = devices;
    controller = _TestImportController(backend);
    return tester.pumpWidget(
      ShadApp(
        theme: rhythmComponentTheme,
        home: HomePage(controller: controller),
      ),
    );
  }

  testWidgets('closing repeatedly shows one unsaved take dialog', (
    tester,
  ) async {
    await openHome(tester);
    controller.unsaved = true;

    final firstExit = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(find.text('保留当前未保存片段？'), findsOneWidget);

    final repeatedExit = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(find.text('保留当前未保存片段？', skipOffstage: false), findsOneWidget);
    expect(await repeatedExit, AppExitResponse.cancel);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await firstExit, AppExitResponse.cancel);

    final retryExit = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(find.text('保留当前未保存片段？'), findsOneWidget);
    await tester.tap(find.text('丢弃'));
    await tester.pumpAndSettle();
    expect(await retryExit, AppExitResponse.exit);
  });

  testWidgets('entry page handles long device names without overflow', (
    tester,
  ) async {
    await openHome(tester, devices: ['WASAPI: ${'Long device name ' * 12}']);
    expect(find.textContaining('Rhythm Cop'), findsOneWidget);
    expect(find.text('实时练习'), findsNothing);
    expect(find.text('导入录音'), findsNothing);
    expect(find.text('保存音频'), findsNothing);
    expect(find.text('丢弃'), findsNothing);
    expect(find.text('导入音频'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live input level is visible and the gate knob applies', (
    tester,
  ) async {
    await openHome(tester);
    expect(find.text('−∞ dBFS'), findsOneWidget);
    backend.inputLevel.value = 0.1;
    await tester.pump();
    expect(find.text('-20.0 dBFS'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('detection-gate-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GATE'));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('detection-gate-knob')),
      const Offset(0, -35),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(controller.detectionGateEnabled, isTrue);
    expect(controller.detectionGateDb, greaterThan(-40));
  });

  testWidgets('history button opens the right drawer with an opt-in switch', (
    tester,
  ) async {
    await openHome(tester);
    await tester.tap(find.byTooltip('录音历史'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Drawer), findsOneWidget);
    expect(controller.historyEnabled, isFalse);
    await tester.tap(find.text('自动保存录音历史'));
    await tester.pump();
    expect(controller.historyEnabled, isTrue);
    await tester.tap(find.byTooltip('关闭录音历史'));
    await tester.pumpAndSettle();
    expect(find.text('自动保存录音历史'), findsNothing);
  });

  testWidgets(
    'sound card settings are grouped and timing settings open from the status bar',
    (tester) async {
      await openHome(tester);
      expect(find.byKey(const ValueKey('metronome-settings')), findsOneWidget);
      expect(find.byKey(const ValueKey('beat-indicator')), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('practice-dashboard'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('waveform-panel'))).dy,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('metronome-settings')));
      await tester.pumpAndSettle();
      expect(find.text('节拍器设置'), findsOneWidget);
      final bpmField = find.descendant(
        of: find.widgetWithText(RhythmNumberField, 'BPM'),
        matching: find.byType(EditableText),
      );
      await tester.enterText(bpmField, '135');
      await tester.tap(find.byKey(const ValueKey('BPM-增加')));
      await tester.pump();
      expect(controller.metronome.value.bpm, 136);
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(bpmField),
          scrollDelta: const Offset(0, 20),
        ),
      );
      await tester.pump();
      final subdivision = find.byType(ShadSelect<Subdivision>);
      final oldSubdivision = Subdivision.values.indexOf(
        controller.metronome.value.subdivision,
      );
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(subdivision),
          scrollDelta: const Offset(0, 20),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        controller.metronome.value.subdivision,
        Subdivision.values[oldSubdivision + 1],
      );
      expect(
        find.text(Subdivision.values[oldSubdivision + 1].label),
        findsOneWidget,
      );
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(controller.metronome.value.bpm, 135);

      await tester.tap(find.byKey(const ValueKey('audio-device')));
      await tester.pumpAndSettle();
      expect(find.text('声卡设置'), findsOneWidget);
      expect(find.text('刷新设备列表'), findsOneWidget);
      expect(find.text('采样率'), findsOneWidget);
      expect(find.text('缓冲区'), findsOneWidget);
      final bufferField = find.descendant(
        of: find.widgetWithText(RhythmNumberField, '缓冲区'),
        matching: find.byType(EditableText),
      );
      await tester.enterText(bufferField, '700');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(controller.bufferSize, 512);
      await tester.enterText(bufferField, '2048');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(controller.bufferSize, 2048);
      await tester.tap(find.byKey(const ValueKey('缓冲区-减少')));
      await tester.pumpAndSettle();
      expect(controller.bufferSize, 1024);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1024 帧'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('timing-settings')));
      await tester.pumpAndSettle();
      expect(find.text('时序设置'), findsOneWidget);
      expect(find.text('判定精度'), findsOneWidget);
      expect(find.text('延迟补偿'), findsOneWidget);
      expect(find.text('延迟校准'), findsOneWidget);
      final fields = find.descendant(
        of: find.byType(ShadDialog),
        matching: find.byType(EditableText),
      );
      await tester.enterText(fields.first, '100');
      await tester.enterText(fields.last, '-15');
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(controller.metronome.value.toleranceMs, 100);
      expect(controller.metronome.value.calibrationMs, -15);
      expect(find.text('时序 · ±100.0 / -15.0 ms'), findsOneWidget);
    },
  );

  testWidgets('import starts analysis and shows progress before results', (
    tester,
  ) async {
    await openHome(tester);
    backend.fileSupported = true;
    await tester.tap(find.text('导入音频'));
    await tester.pumpAndSettle();
    expect(find.text('导入音频的节拍设置'), findsOneWidget);
    expect(controller.isFileAnalyzing, isFalse);
    final fields = find.descendant(
      of: find.byType(ShadDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(fields.at(0), '120');
    await tester.enterText(fields.at(1), '3');
    await tester.enterText(fields.at(2), '8');
    await tester.tap(find.byType(ShadSelect<Subdivision>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('四分音符').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.takeSettings!.bpm, 120);
    expect(controller.takeSettings!.beatsPerBar, 3);
    expect(controller.takeSettings!.beatUnit, 8);
    expect(controller.takeSettings!.subdivision, Subdivision.quarter);
    expect(controller.metronome.value.bpm, 100);
    expect(find.text('分析进度'), findsOneWidget);
    expect(find.text('停止分析'), findsOneWidget);
    expect(find.byKey(const ValueKey('practice-dashboard')), findsNothing);
    expect(find.byKey(const ValueKey('waveform-panel')), findsNothing);
    expect(find.byKey(const ValueKey('metronome-settings')), findsNothing);

    backend.events.add(const DetectedOnset(timestampMs: 250));
    await tester.pump();
    backend.completion.add(null);
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.text('分析完成'), findsOneWidget);
    expect(find.text('分析进度'), findsNothing);
    expect(find.text('准确率'), findsOneWidget);
    expect(controller.originalStatistics.onTime, 1);
    var saveRequested = false;
    controller.chooseSavePath = () async {
      saveRequested = true;
      return null;
    };
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saveRequested, isTrue);
    expect(controller.hasTake, isTrue);

    final play = find.descendant(
      of: find.byKey(const ValueKey('waveform-panel')),
      matching: find.byTooltip('播放'),
    );
    expect(play, findsOneWidget);

    final canvas = find.byKey(const Key('wave-canvas'));
    final volume = find.byKey(const Key('wave-volume'));
    final zoom = find.byKey(const Key('wave-zoom-in'));
    expect(tester.getCenter(play).dy, lessThan(tester.getTopLeft(canvas).dy));
    expect(tester.getCenter(volume).dy, lessThan(tester.getTopLeft(canvas).dy));
    expect(tester.getCenter(zoom).dx, greaterThan(tester.getCenter(volume).dx));
    expect(find.byType(RhythmSlider), findsNothing);

    await tester.tap(volume);
    await tester.pumpAndSettle();
    final volumeSlider = find.byKey(const Key('wave-volume-slider'));
    expect(volumeSlider, findsOneWidget);
    expect(find.text('80%'), findsOneWidget);
    await tester.tapAt(tester.getCenter(volumeSlider));
    await tester.pumpAndSettle();
    expect(controller.playbackVolume, closeTo(0.5, 0.1));
    expect(volumeSlider, findsOneWidget);
  });

  testWidgets('failed start displays error and retains start button', (
    tester,
  ) async {
    await openHome(
      tester,
      startError: const AudioBackendException('无法启动录音：设备被其他程序占用'),
    );
    await tester.tap(find.text('开始练习'));
    // Stream cancellation may complete on the real event loop in the SDK.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(
      backend.startCalls,
      1,
      reason: 'Start button must invoke the backend',
    );
    expect(
      controller.isBusy.value,
      isFalse,
      reason: 'Startup cleanup must finish',
    );
    expect(controller.errorMessage.value, isNotNull);
    expect(find.byKey(const Key('audio-error')), findsOneWidget);
    expect(find.text('无法启动录音：设备被其他程序占用'), findsOneWidget);
    expect(find.text('开始练习'), findsOneWidget);
    expect(find.text('停止录制'), findsNothing);
  });

  testWidgets('running capture disables input changes and can be stopped', (
    tester,
  ) async {
    await openHome(tester);
    await tester.tap(find.text('开始练习'));
    await tester.pump();
    expect(find.text('停止录制'), findsOneWidget);
    expect(find.text('重置'), findsNothing);
    expect(find.text('保存'), findsNothing);
    final indicator = find.byKey(const ValueKey('beat-indicator'));
    expect(indicator, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('practice-dashboard')),
        matching: indicator,
      ),
      findsNothing,
    );
    expect(tester.widget<Icon>(indicator).color, RhythmColors.accent);
    backend.audioChunk.value = const AudioChunk([0], 1, 1000, 299);
    await tester.pump();
    expect(tester.widget<Icon>(indicator).color, RhythmColors.border);
    backend.audioChunk.value = const AudioChunk([0], 1, 1000, 599);
    await tester.pump();
    expect(tester.widget<Icon>(indicator).color, RhythmColors.accent);
    final deviceItem = find.byKey(const ValueKey('audio-device'));
    expect(
      tester
          .widget<ShadButton>(
            find.descendant(of: deviceItem, matching: find.byType(ShadButton)),
          )
          .onPressed,
      isNull,
    );
    final sourceButton = tester.widget<ShadButton>(
      find.ancestor(of: find.text('导入音频'), matching: find.byType(ShadButton)),
    );
    expect(sourceButton.enabled, isFalse);
    expect(sourceButton.onPressed, isNull);
    await tester.tap(find.text('停止录制'));
    expect(backend.stopCalls, 1, reason: 'Stop button must invoke the backend');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('开始练习'), findsOneWidget);
    expect(backend.stopCalls, 1);
    expect(tester.widget<Icon>(indicator).color, RhythmColors.border);

    final reset = find.text('重置');
    final save = find.text('保存');
    expect(
      tester.getCenter(reset).dx,
      greaterThan(tester.getCenter(find.text('开始练习')).dx),
    );
    expect(tester.getCenter(save).dx, greaterThan(tester.getCenter(reset).dx));
    expect(
      tester
          .widget<ShadButton>(
            find.ancestor(of: save, matching: find.byType(ShadButton)),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(find.text('保留当前未保存片段？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.hasTake, isTrue);

    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('丢弃'));
    await tester.pumpAndSettle();
    expect(controller.hasTake, isFalse);
    expect(controller.waveform.binCount, 0);
    expect(reset, findsNothing);
    expect(save, findsNothing);
  });

  testWidgets(
    'count-in locks settings and stop exposes separate original and analysis',
    (tester) async {
      await openHome(tester);
      await controller.start();
      backend.events.add(const DetectedOnset(timestampMs: 100));
      backend.events.add(const DetectedOnset(timestampMs: 2725));
      await tester.pump();
      expect(controller.statistics.value.total, 1);
      expect(find.textContaining('预备拍 · 第'), findsOneWidget);
      expect(controller.settingsLocked, isTrue);
      await tester.runAsync(controller.stop);
      await tester.pumpAndSettle();
      expect(find.text('原始成绩', skipOffstage: false), findsOneWidget);
      expect(find.text('重新分析'), findsWidgets);
      controller.updateMetronome(calibrationMs: 25);
      await tester.pump();
      expect(find.textContaining('待重新分析'), findsOneWidget);
      expect(controller.analysisStatistics.value, isNull);
      controller.reanalyze();
      await tester.pump();
      expect(controller.originalStatistics.onTime, 0);
      expect(controller.analysisStatistics.value!.onTime, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
