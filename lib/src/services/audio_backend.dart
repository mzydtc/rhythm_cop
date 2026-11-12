import 'package:flutter/foundation.dart';

import '../models/onset_event.dart';

class AudioChunk {
  const AudioChunk(
    this.samples,
    this.channels,
    this.sampleRate,
    this.timestampMs,
  );

  final List<double> samples;
  final int channels;
  final int sampleRate;
  final double timestampMs;
}

class AudioBackendException implements Exception {
  const AudioBackendException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum LiveAudioIssueKind {
  previewDropped,
  recordingFailed,
  detectionIncomplete,
  deviceFailed,
  effectBypassed,
}

class LiveAudioIssue {
  const LiveAudioIssue(this.kind, this.message);

  final LiveAudioIssueKind kind;
  final String message;
}

abstract interface class LiveAudioIssueSource {
  Stream<LiveAudioIssue> get liveIssues;
}

abstract interface class LiveTakeTimeline {
  double anchorTimeline();
}

abstract interface class LiveAnalysisProgress {
  /// Exclusive position on the capture clock. All earlier onsets have been
  /// emitted, and null means the current take has no known position yet.
  ValueListenable<double?> get analyzedThroughMs;
}

abstract interface class AudioBackend {
  ValueListenable<double> get inputLevel;
  ValueListenable<AudioChunk?> get audioChunk;

  List<String> listInputDevices();
  Future<void> startCapture(String deviceName);
  Future<void> startFileAnalysis(String filePath);
  Future<void> stopCapture();
  Stream<DetectedOnset> onsetStream();
  Stream<void> completionStream();
}
