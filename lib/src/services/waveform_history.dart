import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:waveform_pro/waveform_pro.dart';

import 'audio_backend.dart';

/// Whole-session 1 ms peaks from actual PCM; never generated or normalized.
/// Max pyramids preserve transients at overview zoom, unlike averaging peaks.
class WaveformHistory extends ChangeNotifier {
  final List<List<List<double>>> _channels = [];
  double durationSeconds = 0;
  int generation = 0;
  int get channelCount => _channels.length;
  int get binCount => _channels.isEmpty ? 0 : _channels.first.first.length;

  void clear() {
    _channels.clear();
    durationSeconds = 0;
    generation++;
    notifyListeners();
  }

  void add(AudioChunk chunk) {
    if (chunk.samples.isEmpty) return;
    if (chunk.channels < 1 ||
        chunk.sampleRate < 1 ||
        chunk.samples.length % chunk.channels != 0 ||
        !chunk.timestampMs.isFinite) {
      throw ArgumentError('Invalid PCM block');
    }
    if (_channels.isEmpty) {
      for (var channel = 0; channel < chunk.channels; channel++) {
        _channels.add([[]]);
      }
    }
    if (_channels.length != chunk.channels) {
      throw ArgumentError('Channel count changed');
    }
    final frames = chunk.samples.length ~/ chunk.channels;
    final firstMs = math.max(
      0.0,
      chunk.timestampMs - (frames - 1) * 1000 / chunk.sampleRate,
    );
    for (var frame = 0; frame < frames; frame++) {
      final bin = ((firstMs + frame * 1000 / chunk.sampleRate) + 1e-7).floor();
      for (var channel = 0; channel < chunk.channels; channel++) {
        final levels = _channels[channel];
        final peaks = levels.first;
        final addedBin = peaks.length <= bin;
        while (peaks.length <= bin) {
          peaks.add(0);
        }
        final sample = chunk.samples[frame * chunk.channels + channel];
        final peak = sample.isFinite ? sample.abs().clamp(0.0, 1.0) : 0.0;
        if (!addedBin && peak <= peaks[bin]) continue;
        if (peak > peaks[bin]) peaks[bin] = peak;
        // Update only changed ancestors; odd tail bins are retained.
        var index = bin;
        var count = peaks.length;
        for (var level = 1; count > 1; level++) {
          if (levels.length <= level) levels.add([]);
          final lower = levels[level - 1];
          final upper = levels[level];
          index ~/= 2;
          final required = (lower.length + 1) ~/ 2;
          while (upper.length < required) {
            upper.add(0);
          }
          upper[index] = math.max(
            lower[index * 2],
            index * 2 + 1 < lower.length ? lower[index * 2 + 1] : 0,
          );
          count = upper.length;
        }
      }
    }
    durationSeconds = math.max(
      durationSeconds,
      (chunk.timestampMs + 1000 / chunk.sampleRate) / 1000,
    );
    notifyListeners();
  }

  WaveformData data(int channel, {double pixelsPerBin = 1}) =>
      _PeakData(_channels[channel], pixelsPerBin);
}

class _PeakData extends WaveformData {
  _PeakData(this.levels, double pixelsPerBin)
    : super(samples: const [], durationSeconds: 0) {
    while (level + 1 < levels.length &&
        (1 << (level + 1)) * pixelsPerBin <= 1) {
      level++;
    }
  }
  final List<List<double>> levels;
  int level = 0;
  @override
  List<double> get samples => UnmodifiableListView(levels.first);
  @override
  double get durationSeconds => sampleCount / 1000;
  @override
  int get sampleCount => levels[level].length * (1 << level);
  @override
  double get secondsPerSample => 0.001;
  @override
  double get samplesPerSecond => 1000;
  @override
  List<double> getLevel(int visibleSamples) {
    return UnmodifiableListView(levels[level]);
  }
}
