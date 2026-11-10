import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/services/audio_backend.dart';
import 'package:rhythm_cop/src/services/onset_detector.dart';

List<double> detect(
  OnsetDetector detector,
  double durationMs,
  double Function(double timeMs, int channel) signal, {
  int sampleRate = 48000,
  int channels = 1,
  List<int> chunkSizes = const [512],
  double startMs = 0,
}) {
  final totalFrames = (durationMs * sampleRate / 1000).round();
  final events = <double>[];
  var nextFrame = 0;
  var chunkIndex = 0;
  while (nextFrame < totalFrames) {
    final frames = math.min(
      chunkSizes[chunkIndex++ % chunkSizes.length],
      totalFrames - nextFrame,
    );
    final samples = <double>[];
    for (var frame = nextFrame; frame < nextFrame + frames; frame++) {
      for (var channel = 0; channel < channels; channel++) {
        samples.add(signal(frame * 1000.0 / sampleRate, channel));
      }
    }
    events.addAll(
      detector.process(
        AudioChunk(
          samples,
          channels,
          sampleRate,
          startMs + (nextFrame + frames - 1) * 1000.0 / sampleRate,
        ),
      ),
    );
    nextFrame += frames;
  }
  return events;
}

double tone(double timeMs, double frequency) =>
    math.sin(2 * math.pi * frequency * timeMs / 1000);

void main() {
  test('silence and low background noise never produce onsets', () {
    final random = math.Random(42);
    final detector = OnsetDetector();
    expect(detect(detector, 1000, (_, _) => 0), isEmpty);
    expect(
      detect(detector, 1000, (_, _) => (random.nextDouble() - 0.5) * 0.006),
      isEmpty,
    );
  });

  for (final frequency in [82.4, 110.0, 440.0]) {
    test('stable $frequency Hz sustain produces only its first attack', () {
      final events = detect(
        OnsetDetector(),
        1200,
        (time, _) => 0.3 * tone(time, frequency),
      );
      expect(events, hasLength(1));
      expect(events.single, inInclusiveRange(0, 2));
    });
  }

  test('silent gaps are ignored and each new sound has a sample timestamp', () {
    final events = detect(OnsetDetector(), 900, (time, _) {
      for (final start in [100.0, 350.0, 700.0]) {
        final age = time - start;
        if (age >= 0 && age < 60) return 0.5 * tone(age, 220);
      }
      return 0;
    });
    expect(events, hasLength(3));
    for (var i = 0; i < events.length; i++) {
      expect(events[i], closeTo([100.0, 350.0, 700.0][i], 1.5));
    }
  });

  test('fresh plucks over an audible decaying tail are detected', () {
    final starts = [100.0, 250.0, 400.0];
    final events = detect(OnsetDetector(), 650, (time, _) {
      double value = 0;
      for (final start in starts) {
        final age = time - start;
        if (age >= 0) value += 0.6 * math.exp(-age / 100) * tone(age, 220);
      }
      return value;
    });
    expect(events, hasLength(3));
    for (var i = 0; i < events.length; i++) {
      expect(events[i], closeTo(starts[i], 2));
    }
  });

  test('nearby attacks beyond the refractory interval are retained', () {
    final starts = [40.0, 80.0, 120.0];
    final events = detect(OnsetDetector(), 220, (time, _) {
      for (final start in starts) {
        final age = time - start;
        if (age >= 0 && age < 5) return 0.7 * tone(age, 500);
      }
      return 0;
    });
    expect(events, hasLength(3));
    for (var i = 0; i < events.length; i++) {
      expect(events[i], closeTo(starts[i], 1.5));
    }
  });

  for (final interval in [40.0, 65.0]) {
    test('repeated plucks every $interval ms do not need silent gaps', () {
      final starts = List<double>.generate(8, (i) => 100 + i * interval);
      final events = detect(OnsetDetector(), starts.last + 150, (time, _) {
        final active = starts.where((start) => start <= time);
        if (active.isEmpty) return 0;
        final age = time - active.last;
        return 0.6 * math.exp(-age / 45) * tone(age, 220);
      });
      expect(events, hasLength(starts.length));
      for (var i = 0; i < events.length; i++) {
        expect(events[i], closeTo(starts[i], 2));
      }
    });
  }

  test('fastest supported subdivision retains decaying plucks', () {
    final interval = 60000 / 220 * (4 / 8) / 6;
    final starts = List<double>.generate(12, (i) => 100 + i * interval);
    final events = detect(OnsetDetector(), starts.last + 150, (time, _) {
      final active = starts.where((start) => start <= time);
      if (active.isEmpty) return 0;
      final age = time - active.last;
      return 0.6 * math.exp(-age / 45) * tone(age, 220);
    });
    expect(events, hasLength(starts.length));
    for (var i = 0; i < events.length; i++) {
      expect(events[i], closeTo(starts[i], 2));
    }
  });

  test('changing chunk boundaries does not change events or timestamps', () {
    double signal(double time, int _) =>
        time >= 37 && time < 250 ? 0.4 * tone(time - 37, 140) : 0;
    final normal = detect(OnsetDetector(), 500, signal);
    final fragmented = detect(
      OnsetDetector(),
      500,
      signal,
      chunkSizes: [1, 17, 511, 48, 2048, 7],
    );
    expect(fragmented, hasLength(normal.length));
    for (var i = 0; i < normal.length; i++) {
      expect(fragmented[i], closeTo(normal[i], 1e-8));
    }
  });

  test(
    '44.1 kHz stereo input uses its audible channel without cancellation',
    () {
      final events = detect(
        OnsetDetector(),
        300,
        (time, channel) {
          if (time < 42) return 0;
          return (channel == 0 ? -1 : 1) * 0.4 * tone(time - 42, 220);
        },
        sampleRate: 44100,
        channels: 2,
        chunkSizes: [257, 1024],
      );
      expect(events, hasLength(1));
      expect(events.single, closeTo(42, 1.5));
    },
  );

  test('reset clears sustain state for a new session', () {
    final detector = OnsetDetector();
    final first = detect(detector, 100, (time, _) => 0.5 * tone(time, 220));
    detector.reset();
    final second = detect(detector, 100, (time, _) => 0.5 * tone(time, 220));
    expect(first, second);
    expect(second, hasLength(1));
  });

  test(
    'nonzero chunk timestamps are preserved instead of using polling time',
    () {
      final events = detect(
        OnsetDetector(),
        100,
        (time, _) => 0.4 * tone(time, 220),
        startMs: 1234.5,
      );
      expect(events, hasLength(1));
      expect(events.single, closeTo(1234.5, 1.5));
    },
  );

  test('first sample timestamps never become negative from rounding', () {
    for (final rate in [44100, 48000]) {
      for (final frames in [1, 2, 7, 44, 48, 511, 512, 1024, 2048]) {
        final detector = OnsetDetector();
        final events = detector.process(
          AudioChunk(
            List<double>.filled(frames, 0.5),
            1,
            rate,
            (frames - 1) * 1000.0 / rate,
          ),
        );
        events.addAll(
          detector.process(
            AudioChunk(
              List<double>.filled(100, 0.5),
              1,
              rate,
              (frames + 99) * 1000.0 / rate,
            ),
          ),
        );
        expect(
          events,
          hasLength(1),
          reason: '$rate Hz, $frames initial frames',
        );
        expect(events.single, greaterThanOrEqualTo(0));
        expect(events.single, closeTo(0, 1e-9));
      }
    }
  });

  test('genuinely negative sample timestamps are rejected', () {
    expect(
      () => OnsetDetector().process(
        AudioChunk(List<double>.filled(48, 0.5), 1, 48000, 0),
      ),
      throwsArgumentError,
    );
  });
}
