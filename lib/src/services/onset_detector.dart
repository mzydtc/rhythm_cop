import 'dart:math' as math;

import 'audio_backend.dart';

/// Detects attacks in interleaved PCM without creating events for silent beats.
///
/// A one-millisecond RMS window feeds a fast envelope and a slower reference.
/// An attack must exceed both the absolute noise gate and the reference, then
/// settle before another attack can fire. Stable sustain therefore produces a
/// single event, while a new pluck can be detected without complete silence.
class OnsetDetector {
  OnsetDetector({this.silenceThreshold = 0.01, this.minGapMs = 20}) {
    if (!silenceThreshold.isFinite ||
        silenceThreshold <= 0 ||
        silenceThreshold >= 1) {
      throw ArgumentError.value(silenceThreshold, 'silenceThreshold');
    }
    if (!minGapMs.isFinite || minGapMs < 0) {
      throw ArgumentError.value(minGapMs, 'minGapMs');
    }
  }

  /// Minimum normalized RMS level for an audible attack (0.01 is -40 dBFS).
  final double silenceThreshold;
  final double minGapMs;

  int _sampleRate = 0;
  int _channels = 0;
  int _windowSize = 1;
  int _windowCount = 0;
  double _windowEnergy = 0;
  double _windowPeak = 0;
  double _peakReference = 0;
  double? _firstAudibleMs;
  double _fast = 0;
  double _reference = 0;
  double _lastOnsetMs = double.negativeInfinity;
  bool _armed = true;

  /// Clear all state at the beginning of a new recording.
  void reset() {
    _sampleRate = 0;
    _channels = 0;
    _windowSize = 1;
    _windowCount = 0;
    _windowEnergy = 0;
    _windowPeak = 0;
    _peakReference = 0;
    _firstAudibleMs = null;
    _fast = 0;
    _reference = 0;
    _lastOnsetMs = double.negativeInfinity;
    _armed = true;
  }

  /// Return the raw sample timestamps of newly detected attacks.
  ///
  /// [AudioChunk.timestampMs] is the last frame's timestamp. Windows are kept
  /// across chunk boundaries, so neither detection nor timing depends on the
  /// timer's polling interval. Multiple channels use the strongest channel to
  /// avoid cancelling opposite-polarity stereo inputs.
  List<double> process(AudioChunk chunk) {
    if (chunk.sampleRate <= 0 ||
        chunk.channels <= 0 ||
        !chunk.timestampMs.isFinite ||
        chunk.samples.length % chunk.channels != 0) {
      throw ArgumentError(
        'Audio chunk must contain complete, timestamped frames.',
      );
    }
    if (chunk.samples.isEmpty) return const [];
    if (_sampleRate != chunk.sampleRate || _channels != chunk.channels) {
      reset();
      _sampleRate = chunk.sampleRate;
      _channels = chunk.channels;
      _windowSize = math.max(1, (_sampleRate / 1000).round());
    }

    final frames = chunk.samples.length ~/ chunk.channels;
    final sampleMs = 1000.0 / chunk.sampleRate;
    final rawFirstMs = chunk.timestampMs - (frames - 1) * sampleMs;
    if (rawFirstMs < -sampleMs * 1e-6) {
      throw ArgumentError(
        'Audio samples must use a nonnegative capture timeline.',
      );
    }
    // Equivalent frame/rate calculations can differ by a few floating-point
    // bits at the first block, although its first sample is exactly time zero.
    final firstMs = math.max(0.0, rawFirstMs);
    final onsets = <double>[];
    for (var frame = 0; frame < frames; frame++) {
      double amplitude = 0;
      for (var channel = 0; channel < chunk.channels; channel++) {
        final value = chunk.samples[frame * chunk.channels + channel];
        if (value.isFinite) {
          amplitude = math.max(amplitude, value.abs().clamp(0, 1));
        }
      }
      _windowEnergy += amplitude * amplitude;
      _windowPeak = math.max(_windowPeak, amplitude);
      if (_firstAudibleMs == null && amplitude >= silenceThreshold) {
        _firstAudibleMs = firstMs + frame * sampleMs;
      }
      _windowCount++;
      if (_windowCount == _windowSize) {
        final timestamp = _finishWindow();
        if (timestamp != null) onsets.add(timestamp);
      }
    }
    return onsets;
  }

  double? _finishWindow() {
    final rms = math.sqrt(_windowEnergy / _windowCount);
    final windowMs = _windowCount * 1000.0 / _sampleRate;
    final fastTimeMs = rms > _fast ? 0.5 : 12.0;
    final fastCoefficient = math.exp(-windowMs / fastTimeMs);
    _fast = rms + fastCoefficient * (_fast - rms);
    if (_fast < math.max(silenceThreshold * 0.5, _reference * 1.15)) {
      _armed = true;
    }

    double? onset;
    final timestamp = _firstAudibleMs;
    final risesAboveReference =
        _fast >= _reference * 1.6 &&
        _fast - _reference >= silenceThreshold * 0.5;
    // A fresh pluck can recur before the RMS reference has settled. Compare
    // window peaks to a releasing peak reference; a steady waveform's cycles
    // keep that reference charged instead of generating repeated attacks.
    final risesAbovePeak =
        _windowPeak >= _peakReference * 1.35 &&
        _windowPeak - _peakReference >= silenceThreshold;
    if (timestamp != null &&
        _fast >= silenceThreshold &&
        ((_armed && risesAboveReference) || risesAbovePeak) &&
        timestamp - _lastOnsetMs >= minGapMs) {
      onset = timestamp;
      _lastOnsetMs = timestamp;
      _armed = false;
    }

    final referenceCoefficient = math.exp(-windowMs / 35.0);
    _reference = _fast + referenceCoefficient * (_reference - _fast);
    if (_windowPeak > _peakReference) {
      _peakReference =
          _windowPeak +
          (_peakReference - _windowPeak) * math.exp(-windowMs / 3.0);
    } else {
      _peakReference *= math.exp(-windowMs / 50.0);
    }
    _windowCount = 0;
    _windowEnergy = 0;
    _windowPeak = 0;
    _firstAudibleMs = null;
    return onset;
  }
}
