import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

import '../models/input_source.dart';
import '../models/metronome_settings.dart';
import '../models/onset_event.dart';
import '../models/subdivision.dart';
import 'native_bridge.dart';

class AudioController {
  AudioController() {
    _devices.value = _bridge.listInputDevices();
  }

  final NativeBridge _bridge = NativeBridge.instance;

  final ValueNotifier<InputSource> inputSource =
      ValueNotifier(InputSource.liveCapture);

  final ValueNotifier<List<String>> _devices =
      ValueNotifier<List<String>>(<String>[]);
  ValueListenable<List<String>> get devices => _devices;

  final ValueNotifier<String?> selectedDevice = ValueNotifier<String?>(null);
  final ValueNotifier<String?> selectedFilePath = ValueNotifier<String?>(null);

  final ValueNotifier<bool> isCapturing = ValueNotifier<bool>(false);
  final ValueNotifier<bool> metronomeOn = ValueNotifier<bool>(true);

  final ValueNotifier<MetronomeSettings> metronome =
      ValueNotifier<MetronomeSettings>(
    MetronomeSettings(
      bpm: 100,
      subdivision: Subdivision.eighth,
      toleranceMs: 10,
      calibrationMs: 0,
      beatsPerBar: 4,
      beatUnit: 4,
    ),
  );

  final ValueNotifier<List<OnsetEvent>> recentOnsets =
      ValueNotifier<List<OnsetEvent>>(<OnsetEvent>[]);

  StreamSubscription<OnsetEvent>? _onsetSub;

  Future<void> refreshDevices() async {
    _devices.value = _bridge.listInputDevices();
    if (_devices.value.isNotEmpty && selectedDevice.value == null) {
      selectedDevice.value = _devices.value.first;
    }
  }

  Future<void> pickAudioFile() async {
    final XFile? file = await openFile(
      acceptedTypeGroups: <XTypeGroup>[
        const XTypeGroup(
          label: 'audio',
          extensions: <String>['wav', 'mp3', 'flac', 'ogg', 'aac', 'm4a'],
        )
      ],
    );
    if (file != null) {
      selectedFilePath.value = file.path;
    }
  }

  Future<void> start() async {
    if (inputSource.value == InputSource.liveCapture) {
      final String? device = selectedDevice.value ??
          (_devices.value.isNotEmpty ? _devices.value.first : null);
      if (device != null) {
        await _bridge.startCapture(device);
        isCapturing.value = true;
        _listenOnsets();
      }
    } else {
      final String? filePath = selectedFilePath.value;
      if (filePath != null) {
        await _bridge.startFileAnalysis(filePath);
        isCapturing.value = true;
        _listenOnsets();
      }
    }
  }

  Future<void> stop() async {
    await _bridge.stopCapture();
    isCapturing.value = false;
    await _onsetSub?.cancel();
    _onsetSub = null;
  }

  void updateMetronome({
    double? bpm,
    Subdivision? subdivision,
    double? toleranceMs,
    double? calibrationMs,
    int? beatsPerBar,
    int? beatUnit,
  }) {
    metronome.value = metronome.value.copyWith(
      bpm: bpm,
      subdivision: subdivision,
      toleranceMs: toleranceMs,
      calibrationMs: calibrationMs,
      beatsPerBar: beatsPerBar,
      beatUnit: beatUnit,
    );
  }

  void _listenOnsets() {
    _onsetSub ??= _bridge.onsetStream().listen((event) {
      final updated = List<OnsetEvent>.from(recentOnsets.value)..add(event);
      if (updated.length > 200) {
        updated.removeRange(0, updated.length - 200);
      }
      recentOnsets.value = updated;
    });
  }

  void dispose() {
    inputSource.dispose();
    _devices.dispose();
    selectedDevice.dispose();
    selectedFilePath.dispose();
    isCapturing.dispose();
    metronomeOn.dispose();
    metronome.dispose();
    recentOnsets.dispose();
    _onsetSub?.cancel();
  }
}
