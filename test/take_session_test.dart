import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/audio_backend.dart';
import 'package:rhythm_cop/src/services/audio_controller.dart';
import 'package:rhythm_cop/src/services/session_backend.dart';
import 'support/fake_audio_backend.dart';

class FakeDuplex extends FakeAudioBackend
    implements SessionBackend, LiveAudioIssueSource {
  @override
  final ValueNotifier<double> outputLevel = ValueNotifier(0);
  @override
  final ValueNotifier<double> streamTimeMs = ValueNotifier(0);
  @override
  final ValueNotifier<double> playbackTimeMs = ValueNotifier(0);
  @override
  final ValueNotifier<bool> playing = ValueNotifier(false);
  final issues = StreamController<LiveAudioIssue>.broadcast(sync: true);
  @override
  Stream<LiveAudioIssue> get liveIssues => issues.stream;
  @override
  int sampleRate = 48000;
  final Map<int, double> controls = {};
  int openCalls = 0, closeCalls = 0;
  String? path, loaded;
  Future<void> Function()? drainAtEnd;
  LiveAudioIssue? recordingStartIssue;
  @override
  Future<void> openEngine(
    String device, {
    int rate = 48000,
    int buffer = 128,
  }) async {
    openCalls++;
    sampleRate = rate;
  }

  @override
  void control(int key, double value) {
    controls[key] = value;
    if (key == 6) playing.value = value != 0;
  }

  @override
  Future<double> beginRecording(String path) async {
    this.path = path;
    final issue = recordingStartIssue;
    if (issue == null) {
      await File(path).writeAsBytes([82, 73, 70, 70]);
    } else {
      issues.add(issue);
    }
    return streamTimeMs.value;
  }

  @override
  Future<void> endRecording() async => await drainAtEnd?.call();
  @override
  Future<void> stopCapture() async {
    await super.stopCapture();
    await endRecording();
  }

  @override
  Future<void> loadPlayback(String path) async {
    loaded = path;
  }

  @override
  void seek(double milliseconds) {
    playbackTimeMs.value = milliseconds;
  }

  @override
  Future<void> closeEngine() async {
    closeCalls++;
  }

  @override
  Future<void> dispose() async {
    await issues.close();
    await super.dispose();
  }
}

void main() {
  late FakeDuplex b;
  late AudioController c;
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('rhythm-session-test-');
    b = FakeDuplex();
    c = AudioController(
      backend: b,
      settingsFile: File('${directory.path}/settings.json'),
    );
    await Future<void>.delayed(Duration.zero);
  });
  tearDown(() async {
    await c.shutdown();
    c.dispose();
    await b.dispose();
    await directory.delete(recursive: true);
  });
  Future<void> attack(double ms) async {
    b.events.add(DetectedOnset(timestampMs: ms));
    await Future<void>.delayed(Duration.zero);
  }

  test('calibration follows the device and buffer across restarts', () async {
    c.updateMetronome(calibrationMs: 18);
    await c.configureDevice(buffer: 1024);
    expect(c.metronome.value.calibrationMs, 0);
    c.updateMetronome(calibrationMs: 31);
    await c.configureDevice(buffer: defaultAudioBufferFrames);
    expect(c.metronome.value.calibrationMs, 18);

    await c.shutdown();
    final settings = c.settingsFile;
    c.dispose();
    c = AudioController(backend: b, settingsFile: settings);
    await c.refreshDevices();
    expect(c.metronome.value.calibrationMs, 18);
    await c.configureDevice(buffer: 1024);
    expect(c.metronome.value.calibrationMs, 31);
  });

  test(
    'restores practice preferences and remembers a disconnected device',
    () async {
      const preferred = 'Preferred input';
      b.deviceNames = ['Test input', preferred];
      await c.refreshDevices();
      await c.configureDevice(device: preferred, rate: 44100, buffer: 512);
      c.updateMetronome(
        bpm: 137,
        subdivision: Subdivision.triplet,
        toleranceMs: 100,
        beatsPerBar: 6,
        beatUnit: 8,
        calibrationMs: 17,
      );
      c.setClick(sound: false, flash: false, playback: false, volume: .3);
      c.setMonitorVolume(.4);
      c.setPlaybackVolume(.5);
      await c.setMonitor(true);

      Future<void> restart() async {
        await c.shutdown();
        final settings = c.settingsFile;
        c.dispose();
        c = AudioController(backend: b, settingsFile: settings);
        await c.refreshDevices();
      }

      b.deviceNames = ['Test input'];
      await restart();
      expect(c.selectedDevice.value, 'Test input');
      expect(c.metronome.value.calibrationMs, 0);
      expect(c.monitorOn, isFalse);
      c.setPlaybackVolume(.6);

      b.deviceNames = ['Test input', preferred];
      await restart();
      expect(c.selectedDevice.value, preferred);
      expect(c.sampleRate, 44100);
      expect(c.bufferSize, 512);
      final settings = c.metronome.value;
      expect(settings.bpm, 137);
      expect(settings.subdivision, Subdivision.triplet);
      expect(settings.toleranceMs, 100);
      expect(settings.beatsPerBar, 6);
      expect(settings.beatUnit, 8);
      expect(settings.calibrationMs, 17);
      expect(c.displaySettings.value, settings);
      expect(c.metronomeOn.value, isFalse);
      expect(c.flashOn, isFalse);
      expect(c.playbackClickOn, isFalse);
      expect(c.clickVolume, .3);
      expect(c.monitorVolume, .4);
      expect(c.playbackVolume, .6);
    },
  );

  test('exit waits for a pending recording start before stopping', () async {
    b.startGate = Completer<void>();
    final start = c.start();
    final exit = c.prepareExit();
    await Future<void>.delayed(Duration.zero);
    expect(b.stopCalls, 0);

    b.startGate!.complete();
    await Future.wait([start, exit]);
    expect(b.stopCalls, 1);
    expect(c.isCapturing.value, isFalse);
    expect(c.unsaved, isTrue);
  });

  test(
    'recording history analyzes the archived file with its original settings',
    () async {
      expect(c.historyEnabled, isFalse);
      c.setHistoryEnabled(true);
      await c.start();
      b.audioChunk.value = AudioChunk(
        List.filled(480, .5),
        1,
        48000,
        10 - 1000 / 48000,
      );
      await attack(2400);
      b.streamTimeMs.value = 2500;
      await Future.wait([c.stop(), c.stop()]);
      expect(c.unsaved, isFalse);
      final archivedPath = c.takePath;
      await c.shutdown();
      c.dispose();
      c = AudioController(
        backend: b,
        settingsFile: File('${directory.path}/settings.json'),
      );
      expect(c.historyEnabled, isTrue);
      c.setHistoryEnabled(false);
      c.updateMetronome(bpm: 120);
      final entry = (await c.listHistory()).single;
      b.fileSupported = true;
      expect(await c.loadHistory(entry), isTrue);
      expect(c.takePath, archivedPath);
      expect(c.takeSettings!.bpm, 100);
      expect(c.practiceStartMs, 2400);
      expect(c.isFileAnalyzing, isTrue);
      expect(b.loaded, isNull);
      b.audioChunk.value = AudioChunk(
        List.filled(480, .25),
        1,
        48000,
        2500 - 1000 / 48000,
      );
      await attack(2399);
      await attack(2435);
      expect(c.statistics.value.total, 0);
      b.completion.add(null);
      await Future<void>.delayed(Duration.zero);
      await c.stop();
      expect(c.analysisComplete.value, isTrue);
      expect(c.elapsedMs, closeTo(2500, .001));
      expect(entry.statistics.onTime, 1);
      expect(c.originalStatistics.late, 1);
      expect(c.originalEvents.single.rawTimestampMs, 2435);
      expect(c.waveform.binCount, 2500);
      expect(c.waveform.data(0).samples.last, .25);
      await c.play();
      expect(b.loaded, archivedPath);
      c.discard();
      expect(await entry.audio.exists(), isTrue);
    },
  );

  test(
    'monitor remains independent; pre-roll is retained and excluded from scores',
    () async {
      await c.setMonitor(true);
      await c.start();
      expect(c.state, SessionState.countIn);
      expect(c.practiceStartMs, 2400);
      b.audioChunk.value = AudioChunk(
        List.filled(4800, .2),
        1,
        48000,
        100 - 1000 / 48000,
      );
      await attack(2399.9);
      expect(c.statistics.value.total, 0);
      await attack(2400);
      expect(c.statistics.value.onTime, 1);
      b.streamTimeMs.value = 2500;
      expect(c.state, SessionState.recording);
      await c.stop();
      expect(c.monitorOn, isTrue);
      expect(b.controls[0], 1);
      expect(c.waveform.binCount, 100);
      expect(c.originalEvents.length, 1);
      expect(c.unsaved, isTrue);
      expect(File(c.takePath!).existsSync(), isTrue);
    },
  );
  test(
    'a 100 ms analysis delay preserves samples and the final score',
    () async {
      const rate = 48000;
      const originMs = 1000.0;
      const onsetFrame = 2400 * rate ~/ 1000;
      const delayMs = 100.0;
      const onsetMs = originMs + onsetFrame * 1000 / rate;
      b.streamTimeMs.value = originMs;
      await c.start();

      final samples = List<double>.filled((delayMs * rate / 1000).round(), 0);
      samples[0] = -.75;
      b.audioChunk.value = AudioChunk(
        samples,
        1,
        rate,
        onsetMs + (samples.length - 1) * 1000 / rate,
      );
      b.streamTimeMs.value = onsetMs + delayMs;
      expect(c.waveform.data(0).samples[2400], .75);
      expect(c.waveform.binCount, 2500);
      expect(c.statistics.value.total, 0);

      final finish = Completer<void>();
      b.drainAtEnd = () async {
        await finish.future;
        await attack(onsetMs);
      };
      final stopping = c.stop();
      expect(c.isCapturing.value, isTrue);
      finish.complete();
      await stopping;

      expect(c.originalEvents.single.rawTimestampMs, 2400);
      expect(c.originalEvents.single.deltaMs, 0);
      expect(c.originalStatistics.onTime, 1);
      expect(c.waveform.data(0).samples[2400], .75);
      expect(c.waveform.binCount, 2500);
    },
  );
  test('a preview gap leaves capture and final scoring intact', () async {
    await c.start();
    b.issues.add(
      const LiveAudioIssue(LiveAudioIssueKind.previewDropped, 'preview gap'),
    );
    expect(c.previewIncomplete, isTrue);
    expect(c.isCapturing.value, isTrue);
    expect(b.stopCalls, 0);
    await attack(2400);
    await c.stop();
    expect(c.detectionIncomplete, isFalse);
    expect(c.hasTakeAudio, isTrue);
    expect(c.originalStatistics.onTime, 1);
  });

  test('a detection gap leaves the dry recording available', () async {
    await c.start();
    await attack(2400);
    b.issues.add(
      const LiveAudioIssue(
        LiveAudioIssueKind.detectionIncomplete,
        'analysis gap',
      ),
    );
    expect(c.detectionIncomplete, isTrue);
    expect(c.isCapturing.value, isTrue);
    expect(b.stopCalls, 0);
    await c.stop();
    expect(c.detectionIncomplete, isTrue);
    expect(c.recordingIncomplete, isFalse);
    expect(c.hasTakeAudio, isTrue);
    final path = '${directory.path}/saved.wav';
    expect(await c.save(path: path), isTrue);
    expect(await File(path).exists(), isTrue);
  });

  test('a WAV startup error still allows a scored practice session', () async {
    b.recordingStartIssue = const LiveAudioIssue(
      LiveAudioIssueKind.recordingFailed,
      'disk error',
    );
    c.setHistoryEnabled(true);
    await c.start();
    expect(c.recordingIncomplete, isTrue);
    expect(c.isCapturing.value, isTrue);
    await attack(2400);
    await c.stop();
    expect(c.detectionIncomplete, isFalse);
    expect(c.originalStatistics.onTime, 1);
    expect(c.hasTakeAudio, isFalse);
    expect(c.unsaved, isFalse);
    expect(await c.listHistory(), isEmpty);
    expect(await c.save(path: '${directory.path}/saved.wav'), isFalse);
  });
  test(
    'cancel, failed save and cancelled save all block replacement',
    () async {
      await c.start();
      await c.stop();
      final path = c.takePath;
      c.confirmReplacement = () async => UnsavedChoice.cancel;
      await c.start();
      expect(c.takePath, path);
      expect(b.startCalls, 1);
      c.confirmReplacement = () async => UnsavedChoice.save;
      c.chooseSavePath = () async => null;
      await c.start();
      expect(c.takePath, path);
      expect(c.unsaved, isTrue);
      c.chooseSavePath = () async =>
          '${directory.path}/nonexistent/sub/output.wav';
      await c.start();
      expect(c.takePath, path);
      expect(c.errorMessage.value, contains('保存失败'));
    },
  );
  test('successful save permits replacement and records destination', () async {
    await c.start();
    await c.stop();
    final destination = '${directory.path}/saved.wav';
    c.confirmReplacement = () async => UnsavedChoice.save;
    c.chooseSavePath = () async => destination;
    await c.start();
    expect(b.startCalls, 2);
    expect(File(destination).readAsBytesSync(), [82, 73, 70, 70]);
  });
  test(
    'failed replacement keeps the original unsaved take and waveform',
    () async {
      await c.start();
      b.audioChunk.value = AudioChunk(
        List.filled(480, .5),
        1,
        48000,
        10 - 1000 / 48000,
      );
      await c.stop();
      final path = c.takePath;
      c.confirmReplacement = () async => UnsavedChoice.discard;
      b.startError = const AudioBackendException('device failed');
      await c.start();
      expect(c.takePath, path);
      expect(c.hasTake, isTrue);
      expect(c.unsaved, isTrue);
      expect(c.waveform.binCount, 10);
    },
  );
  test(
    'explicit reanalysis and playback never change the frozen result',
    () async {
      await c.start();
      await attack(2725);
      await attack(3000);
      b.streamTimeMs.value = 4000;
      await c.stop();
      final original = c.originalEvents;
      c.updateMetronome(calibrationMs: 25);
      expect(c.analysisDirty, isTrue);
      expect(c.analysisStatistics.value, isNull);
      c.reanalyze();
      expect(identical(c.originalEvents, original), isTrue);
      expect(c.originalEvents.first.deltaMs, 25);
      expect(c.analysisEvents.first.deltaMs, 0);
      c.seek(2800);
      await c.play();
      expect(c.state, SessionState.playback);
      expect(b.playbackTimeMs.value, 2800);
      expect(b.controls[4], 28800); // Original 100 BPM.
      c.updateMetronome(bpm: 120);
      expect(b.controls[4], 28800);
      c.seek(3000);
      expect(c.combo, 1);
      final count = c.originalStatistics.total;
      await attack(4200);
      expect(c.originalStatistics.total, count);
      c.pause();
      expect(b.controls[2], 0);
      expect(c.state, SessionState.paused);
      c.seek(3200);
      b.playbackTimeMs.value = 3000; // A clock update from before the seek.
      expect(c.playbackMs, 3200);
      await c.play();
      expect(b.playbackTimeMs.value, 3200);
    },
  );
  test(
    'calibration preserves take, waveform and position and only applies on confirmation',
    () async {
      await c.start();
      b.streamTimeMs.value = 4000;
      await c.stop();
      c.seek(1500);
      final path = c.takePath;
      await c.startCalibration();
      for (int i = 0; i < 32; i++) {
        await attack(4000 + 2400 + i * 600 + 18.0);
      }
      await c.finishCalibration();
      expect(c.calibrationResult!.offsetMs, 18);
      expect(c.metronome.value.calibrationMs, 0);
      await c.closeCalibration(apply: true);
      expect(c.takePath, path);
      expect(c.playbackMs, 1500);
      expect(c.unsaved, isTrue);
      expect(c.metronome.value.calibrationMs, 18);
      expect(c.takeSettings!.calibrationMs, 0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        File('${directory.path}/settings.json').readAsStringSync(),
        contains('18'),
      );
    },
  );
  test(
    'a detection gap invalidates calibration without changing the take',
    () async {
      await c.start();
      await attack(2400);
      b.streamTimeMs.value = 4000;
      await c.stop();

      await c.startCalibration();
      for (int i = 0; i < 32; i++) {
        await attack(4000 + 2400 + i * 600 + 18.0);
      }
      b.issues.add(
        const LiveAudioIssue(
          LiveAudioIssueKind.detectionIncomplete,
          'analysis gap',
        ),
      );
      await c.finishCalibration();

      expect(c.calibrationResult!.offsetMs, isNull);
      expect(c.detectionIncomplete, isFalse);
      expect(c.hasTakeAudio, isTrue);
      expect(c.originalStatistics.onTime, 1);
    },
  );
}
