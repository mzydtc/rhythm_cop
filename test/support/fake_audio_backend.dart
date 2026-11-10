import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/services/audio_backend.dart';

class FakeAudioBackend implements AudioBackend {
  List<String> deviceNames = ['Test input'];
  Object? listError;
  Object? startError;
  Object? stopError;
  Completer<void>? startGate;
  int startCalls = 0;
  int stopCalls = 0;
  String? startedDevice;
  bool fileSupported = false;

  @override
  final ValueNotifier<double> inputLevel = ValueNotifier<double>(0);
  @override
  final ValueNotifier<AudioChunk?> audioChunk = ValueNotifier<AudioChunk?>(
    null,
  );
  final events = StreamController<DetectedOnset>.broadcast();
  final completion = StreamController<void>.broadcast();
  @override
  Stream<void> completionStream() => completion.stream;

  @override
  List<String> listInputDevices() {
    if (listError != null) throw listError!;
    return deviceNames;
  }

  @override
  Future<void> startCapture(String deviceName) async {
    startCalls++;
    startedDevice = deviceName;
    await startGate?.future;
    if (startError != null) throw startError!;
  }

  @override
  Future<void> startFileAnalysis(String filePath) async {
    if (fileSupported) return;
    throw const AudioBackendException('文件分析尚未实现');
  }

  @override
  Future<void> stopCapture() async {
    stopCalls++;
    if (stopError != null) throw stopError!;
  }

  @override
  Stream<DetectedOnset> onsetStream() => events.stream;

  Future<void> dispose() async {
    await events.close();
    await completion.close();
    inputLevel.dispose();
    audioChunk.dispose();
  }
}
