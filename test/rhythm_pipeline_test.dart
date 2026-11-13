import 'support/fake_cloud.dart';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/models/onset_event.dart';
import 'package:beatpeck/src/models/subdivision.dart';
import 'package:beatpeck/src/services/audio_backend.dart';
import 'package:beatpeck/src/services/audio_controller.dart';
import 'package:beatpeck/src/services/onset_detector.dart';

import 'support/fake_audio_backend.dart';

void main() {
  test(
    'PCM attacks are scored, rests ignored, latency and tolerance rescore the session',
    () async {
      const rate = 48000;
      const attacksMs = [2520, 3020, 3520, 6520];
      final pcm = List<double>.generate(rate * 7, (frame) {
        final timeMs = frame * 1000 / rate;
        var sample = 0.001 * math.sin(frame * 0.71);
        for (final attack in attacksMs) {
          final elapsed = timeMs - attack;
          if (elapsed >= 0 && elapsed < 120) {
            sample +=
                0.5 *
                math.exp(-elapsed / 30) *
                math.cos(elapsed * 2 * math.pi * 0.11);
          }
        }
        return sample;
      });
      final backend = FakeAudioBackend();
      final controller = AudioController(
        cloudLibrary: fakeCloud(),
        cloudScore: fakeScore(),
        backend: backend,
      );
      final detector = OnsetDetector();
      addTearDown(() async {
        controller.dispose();
        await backend.dispose();
      });
      controller.updateMetronome(
        bpm: 120,
        subdivision: Subdivision.quarter,
        toleranceMs: 10,
      );
      await controller.start();

      for (var offset = 0; offset < pcm.length; offset += 733) {
        final end = math.min(offset + 733, pcm.length);
        final chunk = AudioChunk(
          pcm.sublist(offset, end),
          1,
          rate,
          (end - 1) * 1000 / rate,
        );
        for (final timestamp in detector.process(chunk)) {
          backend.events.add(DetectedOnset(timestampMs: timestamp));
        }
      }
      await Future<void>.delayed(Duration.zero);
      expect(controller.statistics.value.total, 4);
      expect(controller.statistics.value.late, 4);
      expect(controller.statistics.value.onTime, 0);
      expect(controller.isCapturing.value, isTrue);

      await controller.stop();
      controller.updateMetronome(calibrationMs: 20);
      controller.reanalyze();
      expect(controller.statistics.value.total, 4);
      expect(controller.analysisStatistics.value!.onTime, 4);
      expect(controller.analysisStatistics.value!.accuracyPercent, 100);
      for (final event in controller.analysisEvents) {
        expect(event.deltaMs, closeTo(0, 1.5));
      }

      controller.updateMetronome(calibrationMs: 0, toleranceMs: 25);
      controller.reanalyze();
      expect(controller.analysisStatistics.value!.onTime, 4);
      await controller.stop();
      expect(controller.statistics.value.total, 4);
      controller.confirmReplacement = () async => UnsavedChoice.discard;
      await controller.start();
      expect(controller.statistics.value.total, 0);
      expect(controller.recentOnsets.value, isEmpty);
    },
  );
}
