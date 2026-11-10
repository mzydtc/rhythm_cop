import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/services/audio_backend.dart';
import 'package:rhythm_cop/src/services/audio_controller.dart';
import 'package:rhythm_cop/src/services/native_bridge.dart';

void main() {
  final libraryPath = Platform.environment['RHYTHM_COP_AUDIO_DLL'];
  test(
    'Realtek ASIO fails safely before opening a duplex stream',
    () async {
      final bridge = NativeBridge(libraryPath: libraryPath);
      final controller = AudioController(backend: bridge);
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
    skip: libraryPath == null ? 'Set RHYTHM_COP_AUDIO_DLL.' : false,
  );

  test(
    'simulated input sends PCM through the real capture and detector',
    () async {
      final bridge = NativeBridge(libraryPath: libraryPath);
      final controller = AudioController(backend: bridge);
      addTearDown(controller.dispose);
      await controller.refreshDevices();
      final device = controller.devices.value.singleWhere(
        bridge.isSimulatedDevice,
      );
      await controller.configureDevice(device: device);
      final output = Platform.environment['RHYTHM_COP_SIMULATED_OUTPUT'];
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
        ? 'Set RHYTHM_COP_AUDIO_DLL and connect audio output.'
        : false,
  );

  test(
    'packaged audio engine delivers real samples through Dart FFI and restarts',
    () async {
      final bridge = NativeBridge(libraryPath: libraryPath);
      final controller = AudioController(backend: bridge);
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
        ? 'Set RHYTHM_COP_AUDIO_DLL to opt in to a short hardware capture.'
        : false,
  );
}
