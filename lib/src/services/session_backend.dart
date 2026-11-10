import 'package:flutter/foundation.dart';

const defaultAudioBufferFrames = 512;

/// Optional device transport implemented by the native duplex engine.
abstract interface class SessionBackend {
  ValueListenable<double> get outputLevel;
  ValueListenable<double> get streamTimeMs;
  ValueListenable<double> get playbackTimeMs;
  ValueListenable<bool> get playing;
  int get sampleRate;
  Future<void> openEngine(String device, {int rate = 48000, int buffer = defaultAudioBufferFrames});
  void control(int key, double value);
  Future<double> beginRecording(String path);
  Future<void> endRecording();
  Future<void> loadPlayback(String path);
  void seek(double milliseconds);
  Future<void> closeEngine();
}
