import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/services/audio_backend.dart';
import 'package:rhythm_cop/src/services/waveform_history.dart';

void main() {
  test(
    'retains more than the old 40000 samples and preserves original amplitude',
    () {
      final history = WaveformHistory();
      for (var second = 0; second < 12; second++) {
        final samples = List<double>.filled(48000, 0);
        samples[24000] = second == 0 ? -0.75 : 0.25;
        history.add(
          AudioChunk(samples, 1, 48000, (second + 1) * 1000 - 1000 / 48000),
        );
      }
      expect(history.durationSeconds, closeTo(12, 1e-8));
      expect(history.binCount, 12000);
      expect(history.data(0).samples[500], 0.75);
      expect(history.data(0).samples[11500], 0.25);
      final overview = history.data(0, pixelsPerBin: 0.01);
      expect(overview.getLevel(100).reduce((a, b) => a > b ? a : b), 0.75);
    },
  );

  test(
    'chunk boundaries do not create time drift and stereo stays separate',
    () {
      final history = WaveformHistory();
      for (var start = 0; start < 44100; start += 127) {
        final end = (start + 127).clamp(0, 44100);
        final samples = <double>[];
        for (var i = start; i < end; i++) {
          samples.addAll([i == 20000 ? 0.9 : 0, i == 10000 ? -0.4 : 0]);
        }
        history.add(AudioChunk(samples, 2, 44100, (end - 1) * 1000 / 44100));
      }
      expect(history.channelCount, 2);
      expect(history.binCount, 1000);
      expect(history.data(0).samples[453], 0.9);
      expect(history.data(1).samples[226], 0.4);
      expect(history.data(0).samples[226], 0);
      final generation = history.generation;
      history.clear();
      expect(history.generation, generation + 1);
      expect(history.binCount, 0);
    },
  );

  test('silence stays flat, independent of chunk notifications', () {
    final history = WaveformHistory();
    history.add(
      AudioChunk(List.filled(96000, 0), 1, 48000, 2000 - 1000 / 48000),
    );
    expect(history.data(0).samples.every((value) => value == 0), isTrue);
    expect(
      history
          .data(0, pixelsPerBin: 0.02)
          .getLevel(100)
          .every((value) => value == 0),
      isTrue,
    );
  });
}
