import 'support/fake_cloud.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/models/metronome_training.dart';
import 'package:beatpeck/src/services/audio_backend.dart';
import 'package:beatpeck/src/services/audio_controller.dart';
import 'package:beatpeck/src/services/native_bridge.dart';

void main() {
  final libraryPath = Platform.environment['BEATPECK_AUDIO_DLL'];
  test(
    'standalone metronome outputs beats on consecutive starts',
    () async {
      final bridge = NativeBridge(libraryPath: libraryPath);
      final controller = AudioController(
        cloudLibrary: fakeCloud(),
        cloudScore: fakeScore(),
        backend: bridge,
      );
      addTearDown(() async {
        await controller.shutdown();
        controller.dispose();
      });
      await controller.refreshDevices();
      final device = controller.devices.value.singleWhere(
        bridge.isSimulatedDevice,
      );
      await controller.configureDevice(device: device);
      final output = Platform.environment['BEATPECK_SIMULATED_OUTPUT'];
      if (output != null) await controller.configureDevice(output: output);
      controller.updateMetronome(bpm: 180);
      for (var attempt = 1; attempt <= 2; attempt++) {
        await controller.setStandaloneMetronome(true);
        expect(
          controller.standaloneMetronome,
          isTrue,
          reason: 'Attempt $attempt: ${controller.errorMessage.value}',
        );
        final deadline = Stopwatch()..start();
        while (bridge.outputLevel.value == 0 &&
            deadline.elapsed < const Duration(seconds: 2)) {
          await Future<void>.delayed(const Duration(milliseconds: 8));
        }
        expect(
          bridge.outputLevel.value,
          greaterThan(0),
          reason: 'Attempt $attempt',
        );
        expect(controller.takePath, isNull);
        await controller.setStandaloneMetronome(false);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    },
    skip: libraryPath == null ? 'Set BEATPECK_AUDIO_DLL.' : false,
  );
  test(
    'timed tempo training records through the final bar on simulated input',
    () async {
      final bridge = NativeBridge(libraryPath: libraryPath);
      final controller = AudioController(
        cloudLibrary: fakeCloud(),
        cloudScore: fakeScore(),
        backend: bridge,
      );
      addTearDown(() async {
        await controller.shutdown();
        controller.dispose();
      });
      await controller.refreshDevices();
      final device = controller.devices.value.singleWhere(
        bridge.isSimulatedDevice,
      );
      await controller.configureDevice(device: device);
      final output = Platform.environment['BEATPECK_SIMULATED_OUTPUT'];
      if (output != null) await controller.configureDevice(output: output);
      controller.setClick(sound: false);
      controller.updateMetronome(bpm: 200, beatsPerBar: 2);
      controller.updateTraining(
        const MetronomeTraining(
          mode: TrainingMode.ramp,
          unit: TrainingUnit.time,
          seconds: 1,
          step: 20,
          target: 220,
        ),
      );
      await controller.start();
      expect(
        controller.isCapturing.value,
        isTrue,
        reason: controller.errorMessage.value,
      );
      final deadline = Stopwatch()..start();
      while (controller.isCapturing.value &&
          deadline.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(controller.trainingStatus, '已完成 220 BPM 目标档');
      expect(controller.state, SessionState.review);
      expect(controller.errorMessage.value, isNull);
      final wav = ByteData.sublistView(
        await File(controller.takePath!).readAsBytes(),
      );
      final rate = wav.getUint32(24, Endian.little);
      final blockAlign = wav.getUint16(32, Endian.little);
      final frames = wav.getUint32(40, Endian.little) ~/ blockAlign;
      final expectedFrames = ((1.8 + 4 * 60 / 220) * rate).ceil();
      expect(frames, expectedFrames);
    },
    skip: libraryPath == null
        ? 'Set BEATPECK_AUDIO_DLL and connect audio output.'
        : false,
  );

  test(
    'Realtek ASIO fails safely before opening a duplex stream',
    () async {
      final bridge = NativeBridge(libraryPath: libraryPath);
      final controller = AudioController(
        cloudLibrary: fakeCloud(),
        cloudScore: fakeScore(),
        backend: bridge,
      );
      addTearDown(controller.dispose);
      await controller.refreshDevices();
      final devices = controller.devices.value;
      expect(devices, isNotEmpty, reason: controller.errorMessage.value);
      final realtek = devices
          .where((device) => device.toLowerCase() == '[asio] realtek asio')
          .firstOrNull;
      if (realtek == null) {
        markTestSkipped('Requires the Realtek ASIO driver.');
        return;
      }

      await controller.configureDevice(device: realtek);
      await controller.start();
      expect(controller.isCapturing.value, isFalse);
      expect(controller.errorMessage.value, contains('WASAPI'));
    },
    skip: libraryPath == null ? 'Set BEATPECK_AUDIO_DLL.' : false,
  );

  test(
    'simulated input sends PCM through the real capture and detector',
    () async {
      final bridge = NativeBridge(libraryPath: libraryPath);
      final controller = AudioController(
        cloudLibrary: fakeCloud(),
        cloudScore: fakeScore(),
        backend: bridge,
      );
      addTearDown(controller.dispose);
      await controller.refreshDevices();
      final device = controller.devices.value.singleWhere(
        bridge.isSimulatedDevice,
      );
      await controller.configureDevice(device: device);
      final output = Platform.environment['BEATPECK_SIMULATED_OUTPUT'];
      if (output != null) {
        expect(controller.outputDevices, contains(output));
        await controller.configureDevice(output: output);
      }
      controller.metronomeOn.value = false;
      await controller.setMonitor(true);
      expect(
        controller.monitorOn,
        isTrue,
        reason: controller.errorMessage.value,
      );
      await controller.start();
      expect(
        controller.canSimulateHit,
        isTrue,
        reason: controller.errorMessage.value,
      );
      expect(controller.activeBufferFrames, greaterThan(0));
      expect(controller.activeSampleRate, bridge.sampleRate);
      final countIn = Stopwatch()..start();
      while (controller.state == SessionState.countIn &&
          countIn.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(controller.state, SessionState.recording);

      var hasPcm = false;
      void readPcm() {
        hasPcm |=
            bridge.audioChunk.value?.samples.any((s) => s.abs() > 0.1) ?? false;
      }

      bridge.audioChunk.addListener(readPcm);
      addTearDown(() => bridge.audioChunk.removeListener(readPcm));
      final onset = bridge.onsetStream().first;
      controller.simulateHit();
      // Stall the Dart isolate while the native callback and workers run.
      sleep(const Duration(milliseconds: 100));
      await onset.timeout(const Duration(seconds: 3));
      await controller.stop();
      // Detection is independent of preview polling. Stop drains final PCM.
      expect(hasPcm, isTrue);
      expect(controller.errorMessage.value, isNull);
      expect(controller.canSimulateHit, isFalse);
      expect(controller.originalStatistics.total, 1);
      final wav = ByteData.sublistView(
        await File(controller.takePath!).readAsBytes(),
      );
      const dataOffset = 44;
      final frames = (wav.lengthInBytes - dataOffset) ~/ 4;
      var attackFrame = 0;
      while (attackFrame < frames &&
          wav.getFloat32(dataOffset + attackFrame * 4, Endian.little).abs() <
              .01) {
        attackFrame++;
      }
      expect(attackFrame, lessThan(frames));
      final rate = wav.getUint32(24, Endian.little);
      expect(
        controller.originalEvents.single.rawTimestampMs,
        closeTo(attackFrame * 1000 / rate, 1e-6),
      );
    },
    skip: libraryPath == null
        ? 'Set BEATPECK_AUDIO_DLL and connect audio output.'
        : false,
  );

  test(
    'packaged audio engine delivers real samples through Dart FFI and restarts',
    () async {
      final bridge = NativeBridge(libraryPath: libraryPath);
      final controller = AudioController(
        cloudLibrary: fakeCloud(),
        cloudScore: fakeScore(),
        backend: bridge,
      );
      addTearDown(controller.dispose);
      expect(
        controller.devices.value,
        isNotEmpty,
        reason: controller.errorMessage.value,
      );

      for (var attempt = 0; attempt < 2; attempt++) {
        await controller.start();
        expect(
          controller.isCapturing.value,
          isTrue,
          reason: controller.errorMessage.value,
        );
        final deadline = Stopwatch()..start();
        while (bridge.audioChunk.value == null &&
            deadline.elapsedMilliseconds < 2500) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(
          bridge.audioChunk.value,
          isNotNull,
          reason: controller.errorMessage.value,
        );
        final chunk = bridge.audioChunk.value!;
        expect(chunk.samples, isNotEmpty);
        expect(chunk.samples.every((sample) => sample.isFinite), isTrue);
        expect(chunk.sampleRate, greaterThan(0));
        expect(chunk.timestampMs, greaterThanOrEqualTo(0));
        await controller.stop();
        expect(controller.isCapturing.value, isFalse);
        expect(controller.errorMessage.value, isNull);
        expect(bridge.audioChunk.value, isNull);
      }

      await expectLater(
        bridge.startCapture('missing-device-for-integration-test'),
        throwsA(isA<AudioBackendException>()),
      );
    },
    skip: libraryPath == null
        ? 'Set BEATPECK_AUDIO_DLL to opt in to a short hardware capture.'
        : false,
  );
}
