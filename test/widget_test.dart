import 'support/fake_cloud.dart';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:beatpeck/src/models/metronome_settings.dart';
import 'package:beatpeck/src/models/onset_event.dart';
import 'package:beatpeck/src/models/rhythm_score.dart';
import 'package:beatpeck/src/models/subdivision.dart';
import 'package:beatpeck/src/services/audio_backend.dart';
import 'package:beatpeck/src/services/audio_controller.dart';
import 'package:beatpeck/src/services/practice_log.dart';
import 'package:beatpeck/src/services/recording_audio.dart';
import 'package:beatpeck/src/ui/home_page.dart';
import 'package:beatpeck/src/ui/rhythm_theme.dart';
import 'package:beatpeck/src/ui/rhythm_number_field.dart';
import 'package:beatpeck/src/ui/session_score.dart';

import 'support/fake_audio_backend.dart';

class _TestImportController extends AudioController {
  _TestImportController(FakeAudioBackend backend)
    : super(
        cloudLibrary: fakeCloud(),
        cloudScore: fakeScore(),
        backend: backend,
      );

  final _log = _TestPracticeLog();
  @override
  PracticeLog get practiceLog => _log;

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

class _TestPracticeLog extends PracticeLog {
  _TestPracticeLog() : super(Directory.systemTemp, cloudLibrary: fakeCloud());

  @override
  Future<PracticeScoreSelection?> scoreSelection(
    PracticeProject project,
    PracticeItem? item,
  ) async => null;

  @override
  Future<List<File>> scorePages(
    PracticeProject project,
    PracticeItem? item,
  ) async => [];

  @override
  Future<List<File>> notationScores(
    PracticeProject project,
    PracticeItem? item,
  ) async => [];

  @override
  Future<void> record(PracticeProject project, PracticeSession session) async {}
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
    bool customWindowFrame = false,
  }) {
    backend = FakeAudioBackend()..startError = startError;
    if (devices != null) backend.deviceNames = devices;
    controller = _TestImportController(backend);
    return tester.pumpWidget(
      ShadApp(
        theme: rhythmComponentTheme,
        materialThemeBuilder: rhythmMaterialTheme,
        home: HomePage(
          controller: controller,
          customWindowFrame: customWindowFrame,
        ),
      ),
    );
  }

  testWidgets('dragging the header delegates movement to Windows', (
    tester,
  ) async {
    final calls = <String>[];
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'isMaximized' || 'isFullScreen' => false,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await openHome(tester, customWindowFrame: true);
    final dragArea = find.byKey(const ValueKey('workspace-drag-area'));
    await tester.drag(dragArea, const Offset(60, 15));
    await tester.pumpAndSettle();
    expect(calls, contains('startDragging'));
    expect(tester.takeException(), isNull);
  });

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
    expect(controller.practiceProject?.isQuickStart, isTrue);
    expect(controller.isCapturing.value, isFalse);
    expect(find.byKey(const Key('wave-canvas')), findsOneWidget);
    expect(find.text('上传谱面'), findsNothing);
    expect(find.byKey(const ValueKey('workspace-logo')), findsOneWidget);
    expect(find.text('BeatPeck'), findsNothing);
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
    expect(find.text('输出'), findsOneWidget);
    final bar = find.byKey(const ValueKey('输入-level-bar'));
    final outputBar = find.byKey(const ValueKey('输出-level-bar'));
    expect(tester.getCenter(bar).dx, tester.getCenter(outputBar).dx);
    expect(tester.getCenter(bar).dy, lessThan(tester.getCenter(outputBar).dy));
    final peak = tester.widget<ShadProgress>(bar).value!;
    backend.inputLevel.value = 0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final decaying = tester.widget<ShadProgress>(bar).value!;
    expect(decaying, greaterThan(0));
    expect(decaying, lessThan(peak));
    expect(find.text('-20.0 dBFS'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(tester.widget<ShadProgress>(bar).value, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(tester.widget<ShadProgress>(bar).value, 0);
    expect(find.text('-20.0 dBFS'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('−∞ dBFS'), findsOneWidget);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('声卡设置'), findsOneWidget);
    expect(find.text('应用'), findsNothing);
    expect(find.text('输出电平'), findsNothing);
    expect(find.text('输出设备'), findsNothing);
    await tester.tap(find.text('启用检测门限'));
    await tester.pumpAndSettle();
    expect(controller.detectionGateEnabled, isTrue);
    await tester.drag(
      find.byKey(const ValueKey('detection-gate-knob')),
      const Offset(0, -35),
    );
    await tester.pumpAndSettle();
    expect(controller.detectionGateDb, greaterThan(-40));
  });

  testWidgets('desktop project sidebar expands and collapses on tap', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await openHome(tester);

    final header = find.byKey(const ValueKey('workspace-header'));
    final navigation = find.byKey(const ValueKey('workspace-navigation'));
    final expand = find.byTooltip('展开项目栏');
    expect(tester.getRect(header).contains(tester.getCenter(expand)), isTrue);
    expect(
      tester.getCenter(find.byKey(const ValueKey('workspace-logo'))).dx,
      tester.getCenter(find.byIcon(Icons.today_outlined)).dx,
    );
    expect(tester.getSize(header).height, 24);
    expect(
      find.descendant(of: navigation, matching: find.byTooltip('今日练习')),
      findsOneWidget,
    );
    await tester.tap(expand);
    expect(tester.takeException(), isNull);
    await tester.pump();
    final sidebar = find.byKey(const ValueKey('project-pane'));
    expect(sidebar, findsOneWidget);
    final statusBar = find.byKey(const ValueKey('workspace-status-bar'));
    expect(
      tester.getRect(statusBar).left,
      greaterThan(tester.getRect(sidebar).right),
    );
    expect(tester.getRect(statusBar).bottom, tester.getRect(sidebar).bottom);
    expect(find.text('管理项目与计划'), findsNothing);

    final collapse = find.descendant(
      of: header,
      matching: find.byTooltip('收起项目栏'),
    );
    await tester.tap(collapse);
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(sidebar, findsNothing);
  });

  testWidgets(
    'history menu shows recordings and the opt-in switch in the workspace',
    (tester) async {
      await openHome(tester);
      await tester.tap(find.byTooltip('历史'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('全部录音'), findsOneWidget);
      await tester.tap(find.byTooltip('展开项目栏'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('历史筛选'), findsOneWidget);
      await tester.tap(find.byTooltip('收起项目栏'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('历史筛选'), findsNothing);
      expect(controller.historyEnabled, isTrue);
      await tester.tap(find.text('自动保存录音历史'));
      await tester.pump();
      expect(controller.historyEnabled, isFalse);
      await tester.tap(find.byTooltip('快速开始'));
      await tester.pump();
      expect(find.text('自动保存录音历史'), findsNothing);
    },
  );

  testWidgets('device menus refresh, filter drivers and ignore wheel changes', (
    tester,
  ) async {
    await openHome(tester, devices: ['[WASAPI] Input A']);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('刷新设备列表'), findsNothing);
    backend.deviceNames = ['[WASAPI] Input A', '[ASIO] Studio'];
    Future<void> click(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await click(find.byKey(const ValueKey('音频设备类型')));
    await click(find.text('ASIO').last);
    expect(find.text('输入通道'), findsNothing);
    backend.deviceNames = [
      '[WASAPI] Input A',
      '[ASIO] Studio',
      '[ASIO] Guitar',
    ];
    await click(find.byKey(const ValueKey('音频设备')));
    expect(find.text('Input A'), findsNothing);
    await click(find.text('Guitar').last);
    expect(controller.selectedDevice.value, '[ASIO] Guitar');
    expect(find.text('输入通道'), findsOneWidget);
    expect(find.text('输出设备'), findsNothing);
    final buffer = find.byKey(const ValueKey('缓冲区'));
    await tester.ensureVisible(buffer);
    await tester.pumpAndSettle();
    tester.binding.handlePointerEvent(
      PointerScrollEvent(
        position: tester.getCenter(buffer),
        scrollDelta: const Offset(0, -20),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.bufferSize, 512);
    await tester.ensureVisible(buffer);
    await tester.pumpAndSettle();
    await click(buffer);
    await click(find.text('1024 帧').last);
    expect(controller.bufferSize, 1024);
    await click(find.byKey(const ValueKey('采样率')));
    await click(find.text('44100 Hz').last);
    expect(controller.sampleRate, 44100);
  });
  testWidgets('monitor controls appear in sound card settings', (tester) async {
    await openHome(tester);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('声卡设置'), findsOneWidget);
    expect(find.text('监听'), findsOneWidget);
    expect(find.text('监听音量'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('监听音量')).dy,
      lessThan(tester.getTopLeft(find.text('音频设备类型')).dy),
    );
    expect(
      tester.getTopLeft(find.text('输入通道')).dy,
      greaterThan(tester.getTopLeft(find.text('音频设备类型')).dy),
    );
    final knob = find.byKey(const ValueKey('monitor-volume-knob'));
    final before = controller.monitorVolume;
    expect(knob.hitTestable(), findsOneWidget);
    expect(find.text('检测门限').hitTestable(), findsOneWidget);
    await tester.drag(knob, const Offset(0, -35));
    await tester.pumpAndSettle();
    expect(controller.monitorVolume, greaterThan(before));
    await tester.tap(find.byKey(const ValueKey('timing-settings')));
    await tester.pumpAndSettle();
    expect(find.text('时序设置'), findsOneWidget);
    expect(find.text('监听'), findsNothing);
  });

  testWidgets(
    'sound card settings are grouped and timing settings open from the system settings dialog',
    (tester) async {
      await openHome(tester);
      expect(find.byKey(const ValueKey('metronome-settings')), findsOneWidget);
      final beat = find.byKey(const ValueKey('beat-indicator'));
      expect(beat, findsOneWidget);
      expect(
        tester.getCenter(beat).dx,
        greaterThan(tester.getCenter(find.text('连击')).dx),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('practice-dashboard'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('waveform-panel'))).dy,
        ),
      );
      final metronome = find.byKey(const ValueKey('metronome-settings'));
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(metronome),
          scrollDelta: const Offset(0, -20),
        ),
      );
      await tester.pump();
      expect(controller.metronome.value.bpm, 101);
      await tester.tap(metronome);
      await tester.pumpAndSettle();
      expect(find.text('节拍器设置'), findsOneWidget);
      expect(find.text('音色'), findsOneWidget);
      expect(find.text('声像（左 / 右）'), findsOneWidget);
      expect(find.byKey(const ValueKey('metronome-beats')), findsOneWidget);
      expect(find.text('随机空拍'), findsNothing);
      expect(find.text('训练模式'), findsNothing);
      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();
      expect(find.text('空拍模式'), findsOneWidget);
      expect(find.text('训练模式'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('metronome-advanced'))).left,
        greaterThan(tester.getRect(find.text('TAP')).right),
      );
      controller.setClick(randomSilence: true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('固定响拍'), findsOneWidget);
      expect(find.text('最大连续空拍').hitTestable(), findsOneWidget);
      expect(find.text('允许整小节空拍').hitTestable(), findsOneWidget);
      final firstBeat = find.byKey(const ValueKey('audible-beat-0'));
      final fourthBeat = find.byKey(const ValueKey('audible-beat-3'));
      expect(tester.getTopLeft(firstBeat).dy, tester.getTopLeft(fourthBeat).dy);
      await tester.tap(firstBeat);
      await tester.pumpAndSettle();
      expect(controller.audibleBeatMask, 1);
      expect(tester.takeException(), isNull);
      controller.setClick(fixedSilence: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑模式 · 1 小节'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('添加小节'));
      await tester.pumpAndSettle();
      expect(find.text('第 2 小节'), findsOneWidget);
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(controller.fixedBars.length, 2);
      controller.setClick(randomSilence: false);
      await tester.pumpAndSettle();
      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();
      final bpmField = find.descendant(
        of: find.descendant(
          of: find.byType(ShadDialog),
          matching: find.widgetWithText(RhythmNumberField, 'BPM'),
        ),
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

      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      expect(find.text('声卡设置'), findsOneWidget);
      final settingsFrame = find.descendant(
        of: find.byType(ShadDialog),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ConstrainedBox &&
              widget.constraints.hasTightWidth &&
              widget.constraints.maxWidth == 480,
        ),
      );
      expect(tester.getSize(settingsFrame).width, 480);
      expect(find.text('采样率'), findsOneWidget);
      expect(find.text('缓冲区'), findsOneWidget);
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
      await tester.ensureVisible(find.text('应用'));
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(controller.metronome.value.toleranceMs, 100);
      expect(controller.metronome.value.calibrationMs, -15);
      expect(find.text('系统设置'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('recording-settings')));
      await tester.pumpAndSettle();
      expect(find.text('本地存储格式'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('recording-format')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(RecordingFormat.mp3.label));
      await tester.pumpAndSettle();
      expect(controller.recordingFormat, RecordingFormat.mp3);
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
    expect(find.byKey(const ValueKey('metronome-settings')), findsOneWidget);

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
    final record = find.byKey(const Key('timeline-record'));
    expect(find.byTooltip('开始练习'), findsOneWidget);
    expect(
      tester.getSize(find.byTooltip('播放')),
      tester.getSize(find.byTooltip('回到开头')),
    );
    await tester.tap(record);
    await tester.pump();
    expect(find.text('停止录制'), findsOneWidget);
    expect(find.byTooltip('停止录制'), findsOneWidget);
    expect(find.text('重置'), findsNothing);
    expect(find.text('保存'), findsNothing);
    final indicator = find.byKey(const ValueKey('beat-indicator'));
    expect(indicator, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('practice-dashboard')),
        matching: indicator,
      ),
      findsOneWidget,
    );
    expect(tester.widget<Icon>(indicator).color, RhythmColors.accent);
    backend.audioChunk.value = const AudioChunk([0], 1, 1000, 299);
    await tester.pump();
    expect(tester.widget<Icon>(indicator).color, RhythmColors.border);
    backend.audioChunk.value = const AudioChunk([0], 1, 1000, 599);
    await tester.pump();
    expect(tester.widget<Icon>(indicator).color, RhythmColors.accent);
    final settings = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.settings_outlined),
    );
    expect(settings.onPressed, isNull);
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
      tester.getCenter(find.text('开始练习')).dx,
      greaterThan(tester.getCenter(save).dx),
    );
    expect(
      tester.getCenter(find.text('导入音频')).dx,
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
    expect(find.text('丢弃当前未保存片段？'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(ShadDialog), matching: save),
      findsNothing,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.hasTake, isTrue);

    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(controller.hasTake, isFalse);
    expect(controller.waveform.binCount, 0);
    expect(reset, findsNothing);
    expect(save, findsNothing);
  });

  testWidgets(
    'switches practice views during recording updates and after stopping',
    (tester) async {
      await openHome(tester);
      await tester.tap(find.byKey(const Key('timeline-record')));
      await tester.pump();
      expect(find.byTooltip('同时显示'), findsNothing);
      await tester.tap(find.byTooltip('谱面'));
      for (var i = 0; i < 8; i++) {
        backend.audioChunk.value = AudioChunk(
          const [0],
          1,
          1000,
          2400 + i * 40.0,
        );
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tap(find.byTooltip(i.isEven ? '波形' : '谱面'));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('wave-canvas')), findsNothing);
      await tester.runAsync(controller.stop);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('波形'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wave-canvas')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'loop practice opens a larger score with the recorded repetitions',
    (tester) async {
      await openHome(tester);
      final loop = find.byKey(const Key('score-loop-toggle'));
      expect(loop, findsNothing);
      expect(find.byTooltip('播放'), findsOneWidget);
      expect(find.byTooltip('回到开头'), findsOneWidget);
      await tester.tap(find.byTooltip('谱面'));
      await tester.pumpAndSettle();
      expect(tester.widget<ShadToggle>(loop).value, isFalse);
      await tester.tap(loop);
      await tester.pump();
      expect(tester.widget<ShadToggle>(loop).value, isTrue);

      await controller.start(
        score: RhythmScore(
          attacks: const [(numerator: 0, denominator: 1)],
          duration: (numerator: 1, denominator: 1),
        ),
      );
      await tester.pump();
      expect(tester.widget<ShadToggle>(loop).enabled, isFalse);
      expect(find.byTooltip('播放'), findsOneWidget);
      expect(find.byTooltip('回到开头'), findsOneWidget);
      final score = find.byType(SessionScore);
      expect(tester.widget<SessionScore>(score).recording, isTrue);
      expect(
        tester.widget<SessionScore>(score).displayedRepeats,
        greaterThanOrEqualTo(2),
      );
      final review = find.byKey(const Key('open-score-review'));
      expect(review, findsNothing);

      final targets = controller.takeScoreTimeline!.targetsMs;
      final secondTarget = targets[1];
      backend.events.add(DetectedOnset(timestampMs: targets.first));
      backend.events.add(DetectedOnset(timestampMs: secondTarget + 30));
      backend.audioChunk.value = AudioChunk(
        const [0],
        1,
        1000,
        secondTarget + 65,
      );
      await tester.pump();
      await tester.runAsync(controller.stop);
      await tester.pumpAndSettle();
      expect(tester.widget<ShadToggle>(loop).enabled, isTrue);
      expect(controller.originalStatistics.onTime, 1);
      expect(review, findsOneWidget);
      await tester.tap(review);
      await tester.pumpAndSettle();

      final dialog = find.byKey(const Key('score-review-dialog'));
      expect(dialog, findsOneWidget);
      expect(tester.getSize(dialog).height, greaterThan(500));
      final fullScore = tester.widget<SessionScore>(
        find.descendant(of: dialog, matching: score),
      );
      expect(fullScore.expanded, isTrue);
      expect(fullScore.displayedRepeats, 2);
      expect(
        find.descendant(of: dialog, matching: find.text('50.0%')),
        findsOneWidget,
      );
      Icon marker(int index) => tester.widget<Icon>(
        find.descendant(
          of: dialog,
          matching: find.byKey(ValueKey('score-mark-$index')),
        ),
      );
      expect(marker(0).color, RhythmColors.success);
      expect(marker(1).color!.r, greaterThan(marker(1).color!.g));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('关闭完整谱面'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
    },
  );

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
      final panel = find.byKey(const Key('waveform-panel'));
      final before = tester.getRect(panel);
      await tester.runAsync(controller.stop);
      await tester.pumpAndSettle();
      expect(tester.getRect(panel), before);
      expect(find.text('原始成绩', skipOffstage: false), findsNothing);
      expect(find.byTooltip('重新分析'), findsOneWidget);
      controller.updateMetronome(calibrationMs: 25);
      await tester.pump();
      expect(find.byTooltip('待重新分析'), findsOneWidget);
      expect(controller.analysisStatistics.value, isNull);
      controller.reanalyze();
      await tester.pump();
      expect(controller.originalStatistics.onTime, 0);
      expect(controller.analysisStatistics.value!.onTime, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
