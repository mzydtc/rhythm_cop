import 'support/fake_cloud.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/models/input_source.dart';
import 'package:beatpeck/src/models/metronome_settings.dart';
import 'package:beatpeck/src/models/subdivision.dart';
import 'package:beatpeck/src/services/audio_backend.dart';
import 'package:beatpeck/src/services/audio_controller.dart';
import 'package:beatpeck/src/services/native_bridge.dart';
import 'package:beatpeck/src/services/onset_detector.dart';
import 'package:beatpeck/src/services/recording_audio.dart';
import 'package:beatpeck/src/services/recording_history.dart';
import 'package:beatpeck/src/services/rhythm_analyzer.dart';

Uint8List wav(List<int> samples, int rate, int channels) {
  final bytes = ByteData(44 + samples.length * 2);
  void tag(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      bytes.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  bytes.setUint32(4, bytes.lengthInBytes - 8, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, channels, Endian.little);
  bytes.setUint32(24, rate, Endian.little);
  bytes.setUint32(28, rate * channels * 2, Endian.little);
  bytes.setUint16(32, channels * 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  bytes.setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    bytes.setInt16(44 + i * 2, samples[i], Endian.little);
  }
  return bytes.buffer.asUint8List();
}

void main() {
  final dll = Platform.environment['BEATPECK_FILE_DLL'];
  final ffmpeg = Platform.environment['BEATPECK_TEST_FFMPEG'];
  for (final format in [RecordingFormat.mp3, RecordingFormat.aac]) {
    test(
      'saves ${format.name} and decodes it on the original onset timeline',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'beatpeck-codec-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final source = await File('${directory.path}/source.wav').writeAsBytes(
          wav(
            List<int>.filled(48000, 0)
              ..fillRange(12000, 12128, 16000)
              ..fillRange(36000, 36128, -16000),
            48000,
            1,
          ),
        );
        final assets = fakeCloud().assets;
        final history = RecordingHistory(
          Directory('${directory.path}/local'),
          assets: assets,
        );
        final saved = await history.save(
          audio: source,
          recordedAt: DateTime.now(),
          durationMs: 1000,
          settings: const MetronomeSettings(
            bpm: 120,
            subdivision: Subdivision.quarter,
            toleranceMs: 20,
            calibrationMs: 0,
            beatsPerBar: 4,
            beatUnit: 4,
          ),
          practiceStartMs: 0,
          statistics: const TimingStatistics.empty(),
          format: format == RecordingFormat.aac ? RecordingFormat.wav : format,
        );
        await history.sync(saved);
        final other = RecordingHistory(
          Directory('${directory.path}/remote'),
          assets: assets,
        );
        final entry = (await other.list()).single;
        await other.ensureAudio(entry);
        final encoded = entry.audio;
        expect(encoded.path, endsWith(format.namedRecording(saved.recordedAt)));
        expect(await encoded.length(), lessThan((await source.length()) ~/ 3));
        final decoded = await transcodeRecording(
          encoded,
          File('${directory.path}/decoded.wav'),
          RecordingFormat.wav,
        );
        final bridge = NativeBridge(libraryPath: dll);
        final events = <double>[];
        final subscription = bridge.onsetStream().listen(
          (event) => events.add(event.timestampMs),
        );
        addTearDown(subscription.cancel);
        addTearDown(bridge.stopCapture);
        final completion = bridge.completionStream().first;
        await bridge.startFileAnalysis(decoded.path);
        await completion.timeout(const Duration(seconds: 10));
        expect(events, hasLength(2));
        expect(events.first, closeTo(250, 5));
        expect(events.last, closeTo(750, 5));
      },
      skip: dll == null || ffmpeg == null
          ? 'Set BEATPECK_FILE_DLL and BEATPECK_TEST_FFMPEG, with FFmpeg on PATH.'
          : false,
    );
  }

  test(
    'file gate rejects quiet attacks without changing decoded PCM',
    () async {
      final directory = await Directory.systemTemp.createTemp('rhythm_gate_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/gate.wav');
      final samples = List<int>.filled(4800, 0)
        ..fillRange(480, 528, 1638)
        ..fillRange(2880, 2928, 16384);
      await file.writeAsBytes(wav(samples, 48000, 1));
      final bridge = NativeBridge(libraryPath: dll)..detectionGateDb = -20;
      final onsets = <double>[];
      var quietPcmPresent = false;
      void inspectPcm() {
        for (final sample in bridge.audioChunk.value?.samples ?? <double>[]) {
          if ((sample - 0.05).abs() < 0.001) quietPcmPresent = true;
        }
      }

      bridge.audioChunk.addListener(inspectPcm);
      final sub = bridge.onsetStream().listen(
        (event) => onsets.add(event.timestampMs),
      );
      addTearDown(() async {
        bridge.audioChunk.removeListener(inspectPcm);
        await sub.cancel();
        await bridge.stopCapture();
      });
      final completed = bridge.completionStream().first;
      await bridge.startFileAnalysis(file.path);
      await completed.timeout(const Duration(seconds: 10));
      expect(onsets, [60.0]);
      expect(quietPcmPresent, isTrue);
    },
    skip: dll == null ? 'Set BEATPECK_FILE_DLL.' : false,
  );

  for (final extension in ['mp3', 'flac', 'ogg', 'aac', 'm4a']) {
    test(
      'decodes $extension recordings using the shared PCM path',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'rhythm_codec_',
        );
        addTearDown(() => directory.delete(recursive: true));
        final source = File('${directory.path}/source.wav');
        await source.writeAsBytes(
          wav(
            List.generate(24000, (i) => (16000 * math.sin(i * 0.05)).round()),
            48000,
            1,
          ),
        );
        final target = '${directory.path}/recording.$extension';
        final encoded = await Process.run(ffmpeg!, [
          '-v',
          'error',
          '-y',
          '-i',
          source.path,
          target,
        ]);
        expect(encoded.exitCode, 0, reason: encoded.stderr.toString());
        final bridge = NativeBridge(libraryPath: dll);
        final onsets = <double>[];
        final sub = bridge.onsetStream().listen(
          (event) => onsets.add(event.timestampMs),
        );
        final completed = bridge.completionStream().first;
        addTearDown(() async {
          await bridge.stopCapture();
          await sub.cancel();
        });
        await bridge.startFileAnalysis(target);
        await completed.timeout(const Duration(seconds: 10));
        expect(onsets, isNotEmpty);
        expect(bridge.audioChunk.value!.sampleRate, 48000);
      },
      skip: dll == null || ffmpeg == null
          ? 'Set decoder DLL and test-only FFmpeg paths.'
          : false,
    );
  }

  test(
    'manual stop cancels file input and a new import restarts cleanly',
    () async {
      final directory = await Directory.systemTemp.createTemp('rhythm_cancel_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/recording.wav');
      await file.writeAsBytes(wav(List.filled(48000, 0), 48000, 1));
      final bridge = NativeBridge(libraryPath: dll);
      final firstChunk = Completer<void>();
      var completed = false;
      void received() {
        if (bridge.audioChunk.value != null && !firstChunk.isCompleted) {
          firstChunk.complete();
        }
      }

      bridge.audioChunk.addListener(received);
      final sub = bridge.completionStream().listen((_) => completed = true);
      addTearDown(() async {
        await bridge.stopCapture();
        bridge.audioChunk.removeListener(received);
        await sub.cancel();
      });
      await bridge.startFileAnalysis(file.path);
      expect(bridge.fileDurationMs, closeTo(1000, 0.01));
      await firstChunk.future.timeout(const Duration(seconds: 5));
      await bridge.stopCapture();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(completed, isFalse);
      expect(bridge.audioChunk.value, isNull);
      final done = bridge.completionStream().first;
      await bridge.startFileAnalysis(file.path);
      await done.timeout(const Duration(seconds: 5));
      expect(completed, isTrue);
    },
    skip: dll == null ? 'Set BEATPECK_FILE_DLL.' : false,
  );
  for (final channels in [1, 2]) {
    test(
      'imported $channels-channel PCM uses the same detection and scoring as live PCM',
      () async {
        final directory = await Directory.systemTemp.createTemp('rhythm_file_');
        final file = File('${directory.path}/录音.wav');
        addTearDown(() => directory.delete(recursive: true));
        const rate = 44100;
        final samples = List<int>.generate(rate * 2 * channels, (index) {
          final ms = (index ~/ channels) * 1000 / rate;
          double sample = 0;
          for (final start in [320, 620, 1520]) {
            final age = ms - start;
            if (age >= 0 && age < 80) {
              sample += 0.5 * math.exp(-age / 20) * math.cos(age * 1.4);
            }
          }
          return (sample * 32768).round();
        });
        await file.writeAsBytes(wav(samples, rate, channels));
        final expected = OnsetDetector().process(
          AudioChunk(
            samples.map((s) => s / 32768).toList(),
            channels,
            rate,
            (rate * 2 - 1) * 1000 / rate,
          ),
        );
        final bridge = NativeBridge(libraryPath: dll);
        final controller = AudioController(
          cloudLibrary: fakeCloud(),
          cloudScore: fakeScore(),
          backend: bridge,
        );
        addTearDown(controller.dispose);
        // Device refresh selects the calibration profile before this test sets it.
        await controller.refreshDevices();
        controller.inputSource.value = InputSource.fileImport;
        controller.selectedFilePath.value = file.path;
        controller.updateMetronome(calibrationMs: 20, toleranceMs: 10);
        final finished = Completer<void>();
        void changed() {
          if (controller.analysisComplete.value &&
              !controller.isBusy.value &&
              !finished.isCompleted) {
            finished.complete();
          }
        }

        controller.isBusy.addListener(changed);
        addTearDown(() => controller.isBusy.removeListener(changed));
        await controller.start();
        await finished.future.timeout(const Duration(seconds: 10));
        expect(controller.errorMessage.value, isNull);
        expect(controller.isCapturing.value, isFalse);
        expect(controller.waveform.channelCount, channels);
        expect(controller.waveform.binCount, 2000);
        expect(controller.waveform.durationSeconds, closeTo(2, 1e-6));
        expect(controller.statistics.value.total, 3);
        final actual = controller.recentOnsets.value;
        expect(actual.length, expected.length);
        for (var i = 0; i < actual.length; i++) {
          expect(actual[i].rawTimestampMs, closeTo(expected[i], 1e-6));
        }
        expect(controller.statistics.value.onTime, 3);
        controller.updateMetronome(calibrationMs: 0);
        controller.reanalyze();
        expect(controller.analysisStatistics.value!.late, 3);
        expect(controller.originalStatistics.onTime, 3);
      },
      skip: dll == null
          ? 'Set BEATPECK_FILE_DLL to the built decoder DLL.'
          : false,
    );
  }

  test(
    'missing and invalid files report errors and can be retried',
    () async {
      final bridge = NativeBridge(libraryPath: dll);
      await expectLater(
        bridge.startFileAnalysis('missing-recording.wav'),
        throwsA(isA<AudioBackendException>()),
      );
      final directory = await Directory.systemTemp.createTemp(
        'rhythm_invalid_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/bad.wav');
      await file.writeAsString('not audio');
      await expectLater(
        bridge.startFileAnalysis(file.path),
        throwsA(isA<AudioBackendException>()),
      );
      await bridge.stopCapture();
    },
    skip: dll == null
        ? 'Set BEATPECK_FILE_DLL to the built decoder DLL.'
        : false,
  );
}
