import 'support/fake_cloud.dart';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/models/input_source.dart';
import 'package:beatpeck/src/models/onset_event.dart';
import 'package:beatpeck/src/services/audio_backend.dart';
import 'package:beatpeck/src/services/audio_controller.dart';

import 'support/fake_audio_backend.dart';

void main() {
  late FakeAudioBackend backend;
  late AudioController controller;

  setUp(() {
    backend = FakeAudioBackend();
    controller = AudioController(
      cloudLibrary: fakeCloud(),
      cloudScore: fakeScore(),
      backend: backend,
    );
    controller.confirmReplacement = () async => UnsavedChoice.discard;
  });

  tearDown(() async {
    controller.dispose();
    await backend.dispose();
  });

  for (final mode in InputSource.values) {
    test(
      '$mode retains waveform on stop and resets only on a successful new session',
      () async {
        backend.fileSupported = true;
        controller.inputSource.value = mode;
        controller.selectedFilePath.value = 'recording.wav';
        await controller.start();
        backend.audioChunk.value = AudioChunk(
          List.generate(96000, (i) => i == 100 ? -0.8 : 0),
          1,
          48000,
          2000 - 1000 / 48000,
        );
        expect(controller.waveform.binCount, 2000);
        await controller.stop();
        backend.audioChunk.value = null;
        expect(controller.waveform.binCount, 2000);
        expect(controller.waveform.data(0).samples[2], 0.8);
        controller.inputSource.value = mode == InputSource.liveCapture
            ? InputSource.fileImport
            : InputSource.liveCapture;
        expect(controller.waveform.binCount, 2000);
        await controller.start();
        expect(controller.waveform.binCount, 0);
      },
    );
  }

  test(
    'failed capture start stays idle, shows error and supports retry',
    () async {
      backend.startError = const AudioBackendException('设备无法启动');
      await controller.start();
      expect(controller.isCapturing.value, isFalse);
      expect(controller.isBusy.value, isFalse);
      expect(controller.errorMessage.value, '设备无法启动');
      expect(backend.stopCalls, 1);
      backend.startError = null;
      await controller.start();
      expect(controller.isCapturing.value, isTrue);
      expect(controller.errorMessage.value, isNull);
    },
  );

  test('successful capture delivers events and stop unsubscribes', () async {
    await controller.start();
    backend.events.add(const DetectedOnset(timestampMs: 2500));
    await Future<void>.delayed(Duration.zero);
    expect(controller.recentOnsets.value, hasLength(1));
    await controller.stop();
    backend.events.add(const DetectedOnset(timestampMs: 2600));
    await Future<void>.delayed(Duration.zero);
    expect(controller.isCapturing.value, isFalse);
    expect(controller.recentOnsets.value, hasLength(1));
    expect(backend.stopCalls, 1);
    await controller.start();
    expect(controller.recentOnsets.value, isEmpty);
  });

  test('no device prevents calling native start', () async {
    backend.deviceNames = [];
    await controller.refreshDevices();
    await controller.start();
    expect(controller.isCapturing.value, isFalse);
    expect(controller.errorMessage.value, contains('输入设备'));
    expect(backend.startCalls, 0);
  });

  test(
    'tolerance and input latency change the actual rhythm verdict',
    () async {
      await controller.start();
      backend.events.add(const DetectedOnset(timestampMs: 2725));
      await Future<void>.delayed(Duration.zero);
      expect(controller.recentOnsets.value.single.deltaMs, closeTo(25, 0.001));
      expect(controller.recentOnsets.value.single.isOnTime, isFalse);

      controller.updateMetronome(toleranceMs: 25);
      expect(controller.metronome.value.toleranceMs, 20);
      await controller.stop();
      controller.updateMetronome(toleranceMs: 25);
      controller.reanalyze();
      expect(controller.analysisEvents.single.isOnTime, isTrue);
      expect(controller.originalEvents.single.isOnTime, isFalse);

      controller.updateMetronome(toleranceMs: 10, calibrationMs: 25);
      controller.reanalyze();
      expect(controller.analysisEvents.single.deltaMs, closeTo(0, 0.001));
      expect(controller.analysisEvents.single.isOnTime, isTrue);
      expect(controller.originalEvents.single.deltaMs, closeTo(25, .001));
    },
  );

  test('engine initialization error survives a start attempt', () async {
    backend.listError = const AudioBackendException('音频引擎初始化失败');
    await controller.refreshDevices();
    await controller.start();
    expect(controller.errorMessage.value, '音频引擎初始化失败');
    expect(controller.isCapturing.value, isFalse);
    expect(backend.startCalls, 0);
  });

  test('refresh replaces a disconnected selection', () async {
    backend.deviceNames = ['Another input'];
    await controller.refreshDevices();
    expect(controller.selectedDevice.value, 'Another input');
    await controller.start();
    expect(backend.startedDevice, 'Another input');
  });

  test('concurrent start requests open only one stream', () async {
    backend.startGate = Completer<void>();
    final firstStart = controller.start();
    expect(controller.isBusy.value, isTrue);
    await controller.start();
    expect(backend.startCalls, 1);
    backend.startGate!.complete();
    await firstStart;
    expect(controller.isCapturing.value, isTrue);
    expect(controller.isBusy.value, isFalse);
  });

  test('stream errors stop capture and remain visible', () async {
    await controller.start();
    backend.events.addError(const AudioBackendException('输入设备已断开'));
    await Future<void>.delayed(Duration.zero);
    expect(controller.isCapturing.value, isFalse);
    expect(controller.errorMessage.value, contains('输入设备已断开'));
    expect(backend.stopCalls, 1);
  });

  test('unsupported file analysis does not enter running state', () async {
    controller.inputSource.value = InputSource.fileImport;
    controller.selectedFilePath.value = 'example.wav';
    await controller.start();
    expect(controller.isCapturing.value, isFalse);
    expect(controller.errorMessage.value, contains('文件分析'));
  });

  test('dispose during startup stops the completed stream safely', () async {
    backend.startGate = Completer<void>();
    final start = controller.start();
    controller.dispose();
    backend.startGate!.complete();
    await start;
    expect(backend.stopCalls, greaterThanOrEqualTo(1));
  });
}
