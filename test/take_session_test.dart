import 'support/fake_cloud.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:beatpeck/src/models/metronome_training.dart';
import 'package:beatpeck/src/models/onset_event.dart';
import 'package:beatpeck/src/models/practice_plan.dart';
import 'package:beatpeck/src/models/rhythm_score.dart';
import 'package:beatpeck/src/models/subdivision.dart';
import 'package:beatpeck/src/services/local_data.dart';
import 'package:beatpeck/src/services/audio_backend.dart';
import 'package:beatpeck/src/services/audio_controller.dart';
import 'package:beatpeck/src/services/practice_log.dart';
import 'package:beatpeck/src/services/recording_audio.dart';
import 'package:beatpeck/src/services/recording_history.dart';
import 'package:beatpeck/src/services/rhythm_analyzer.dart';
import 'package:beatpeck/src/services/score_loader.dart';
import 'package:beatpeck/src/services/session_backend.dart';
import 'package:beatpeck/src/ui/home_page.dart';
import 'package:beatpeck/src/ui/rhythm_theme.dart';
import 'support/fake_audio_backend.dart';

class FakeDuplex extends FakeAudioBackend
    implements SessionBackend, LiveAudioIssueSource, LiveAnalysisProgress {
  @override
  final ValueNotifier<double> outputLevel = ValueNotifier(0);
  @override
  final ValueNotifier<double> streamTimeMs = ValueNotifier(0);
  @override
  final ValueNotifier<double?> analyzedThroughMs = ValueNotifier(null);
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
    analyzedThroughMs.dispose();
    await issues.close();
    await super.dispose();
  }
}

void main() {
  late FakeDuplex b;
  late AudioController c;
  late Directory directory;
  late LocalData storage;
  late bool cloudPermission;
  setUp(() async {
    cloudPermission = true;
    directory = await Directory.systemTemp.createTemp('rhythm-session-test-');
    b = FakeDuplex();
    storage = LocalData.memory();
    c = AudioController(
      cloudLibrary: fakeCloud(directory.path),
      cloudScore: fakeScore(),
      backend: b,
      storage: storage,
      storageRoot: directory,
      allows: (feature) => cloudPermission,
    );
    expect(c.historyEnabled, isTrue);
    expect(c.recordingFormat, RecordingFormat.aac);
    expect(c.autoSyncRecordings, isFalse);
    c.setHistoryEnabled(false);
    c.setRecordingFormat(RecordingFormat.wav);
    await Future<void>.delayed(Duration.zero);
  });
  tearDown(() async {
    await c.shutdown();
    c.dispose();
    await b.dispose();
    storage.close();
    await directory.delete(recursive: true);
  });
  test('auto sync requires cloud permission and local autosave does not', () {
    cloudPermission = false;
    c.setAutoSyncRecordings(true);
    expect(c.autoSyncRecordings, isFalse);
    c.setHistoryEnabled(true);
    expect(c.historyEnabled, isTrue);
    cloudPermission = true;
    expect(c.autoSyncRecordings, isFalse);
    c.setAutoSyncRecordings(true);
    expect(c.autoSyncRecordings, isTrue);
    cloudPermission = false;
    expect(c.autoSyncRecordings, isFalse);
  });

  Future<void> attack(double ms) async {
    b.events.add(DetectedOnset(timestampMs: ms));
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'a scored take uses the metronome meter for the count-in and clicks',
    () async {
      final score = RhythmScore(
        attacks: [
          (numerator: 0, denominator: 1),
          (numerator: 1, denominator: 2),
        ],
        duration: (numerator: 3, denominator: 1),
        measures: [
          RhythmMeasure(
            start: (numerator: 0, denominator: 1),
            duration: (numerator: 3, denominator: 1),
            beats: 6,
            beatUnit: 8,
            number: '1',
          ),
        ],
      );
      c.updateMetronome(beatsPerBar: 3, beatUnit: 4);
      await c.start(score: score);
      expect(c.takeSettings!.beatsPerBar, 3);
      expect(c.takeSettings!.beatUnit, 4);
      expect(c.practiceStartMs, 1800);
      expect(c.takeScoreTimeline!.targetsMs, [1800, 2100]);
      expect(b.controls[4], 28800);
      expect(b.controls[5], 3);
    },
  );

  test(
    'score loops follow tempo changes and archive each captured pass',
    () async {
      final score = RhythmScore(
        attacks: [
          (numerator: 0, denominator: 1),
          (numerator: 1, denominator: 1),
        ],
        duration: (numerator: 2, denominator: 1),
        tempos: const [
          RhythmTempo(position: (numerator: 0, denominator: 1), bpm: 100),
          RhythmTempo(position: (numerator: 1, denominator: 1), bpm: 50),
        ],
      );
      c.setHistoryEnabled(true);
      c.setScoreLoopEnabled(true);
      await c.start(score: score);
      final session = c.takeScoreSession;
      expect(session, isNotNull);
      expect(c.takeLoopsScore, isTrue);
      expect(c.takeScoreRepeats, 2);
      expect(c.takeScoreTimeline!.targetsMs, [2400, 3000, 4200, 4800]);
      expect(c.takeSettings!.bpmAt(4199), 50);
      expect(c.takeSettings!.bpmAt(4200), 100);
      expect(c.takeSettings!.bpmAt(4800), 50);

      for (final time in [2400.0, 3000.0, 4200.0, 6000.0]) {
        await attack(time);
      }
      b.streamTimeMs.value = 6200;
      expect(c.takeScoreRepeats, 4);
      expect(c.takeScoreSession, same(session));
      expect(c.isCapturing.value, isTrue);
      await c.stop();
      expect(c.takeScoreRepeats, 3);
      expect(c.originalStatistics.onTime, 4);
      expect(c.originalStatistics.missed, 1);
      expect(
        c.originalEvents
            .where((e) => e.kind == OnsetKind.missed)
            .single
            .targetTimestampMs,
        4800,
      );
      expect(c.takeScoreTimeline!.targetsMs, [
        2400,
        3000,
        4200,
        4800,
        6000,
        6600,
      ]);
      c.reanalyze();
      expect(c.analysisStatistics.value?.onTime, 4);
      expect(c.analysisStatistics.value?.missed, 1);
      expect(c.takeScoreSession, same(session));

      final entry = (await c.listHistory()).single;
      c.setScoreLoopEnabled(false);
      b.fileSupported = true;
      expect(await c.loadHistory(entry), isTrue);
      expect(c.takeLoopsScore, isTrue);
      expect(c.takeScoreSession, isNot(same(session)));
      expect(c.takeSettings!.bpmAt(4800), 50);
      b.audioChunk.value = AudioChunk(
        List.filled(480, .25),
        1,
        48000,
        6200 - 1000 / 48000,
      );
      for (final time in [2400.0, 3000.0, 4200.0, 6000.0]) {
        await attack(time);
      }
      await c.stop();
      expect(c.takeScoreRepeats, 3);
      expect(c.originalStatistics.missed, 1);
    },
  );

  testWidgets('the practice panel shares playback across waveform and score', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await c.start(
        score: RhythmScore(
          attacks: [
            (numerator: 0, denominator: 1),
            (numerator: 1, denominator: 1),
          ],
          duration: (numerator: 2, denominator: 1),
        ),
      );
      await attack(2400);
      await attack(3035);
      b.streamTimeMs.value = 3600;
      await c.stop();
    });
    await tester.pumpWidget(
      ShadApp(
        theme: rhythmComponentTheme,
        materialThemeBuilder: rhythmMaterialTheme,
        home: HomePage(controller: c),
      ),
    );
    await tester.pumpAndSettle();

    final waveform = find.byKey(const Key('wave-canvas'));
    final pages = find.byKey(const Key('session-score-pages'));
    expect(waveform, findsOneWidget);
    expect(pages, findsNothing);
    await tester.tap(find.byTooltip('谱面'));
    await tester.pumpAndSettle();
    expect(waveform, findsNothing);
    expect(pages, findsOneWidget);
    expect(
      tester.widget<Icon>(find.byKey(const Key('score-mark-0'))).color,
      RhythmColors.success,
    );
    final deviation = tester
        .widget<Icon>(find.byKey(const Key('score-mark-1')))
        .color!;
    expect(deviation.r, greaterThan(deviation.g));

    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    expect(c.state, SessionState.playback);
    b.playbackTimeMs.value = 2450;
    await tester.pump();
    expect(find.byKey(const Key('score-cursor-0')), findsOneWidget);
    b.playbackTimeMs.value = 3000;
    await tester.pump();
    expect(find.byKey(const Key('score-cursor-1')), findsOneWidget);

    await tester.tap(find.byTooltip('波形'));
    await tester.pumpAndSettle();
    expect(waveform, findsOneWidget);
    expect(pages, findsNothing);
    expect(c.state, SessionState.playback);
    expect(c.playbackMs, 3000);
    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    expect(c.state, SessionState.paused);
    await tester.tap(find.byTooltip('谱面'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('score-cursor-1')), findsOneWidget);
  });

  testWidgets(
    'silent windows add red marks during capture across loop passes',
    (tester) async {
      await tester.pumpWidget(
        ShadApp(
          theme: rhythmComponentTheme,
          materialThemeBuilder: rhythmMaterialTheme,
          home: HomePage(controller: c),
        ),
      );
      await tester.tap(find.byTooltip('谱面'));
      await tester.pump();
      await tester.runAsync(() async {
        b.streamTimeMs.value = 1000;
        c.selectPracticeProject(quickStartProject, item: quickStartItem);
        await c.practiceLog.saveScoreView(quickStartProject, quickStartItem, (
          scale: .5,
          tilePages: false,
        ));
        c.setScoreLoopEnabled(true);
        await c.start(
          score: RhythmScore(
            attacks: [
              (numerator: 0, denominator: 1),
              (numerator: 1, denominator: 1),
            ],
            duration: (numerator: 2, denominator: 1),
          ),
        );
        b.streamTimeMs.value = 4790;
      });
      await tester.pumpAndSettle();
      final mark = find.byKey(const Key('score-mark-2'));
      expect(mark, findsNothing);
      expect(c.statistics.value.missed, 0);

      await tester.runAsync(() async {
        // The device clock is already ahead of this delayed, accurate attack.
        await attack(3400);
        b.analyzedThroughMs.value = 4050;
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      expect(c.statistics.value.onTime, 1);
      expect(c.statistics.value.missed, 0);

      b.analyzedThroughMs.value = 4651;
      await tester.pumpAndSettle();
      expect(c.statistics.value.missed, 2);
      expect(
        c.allOnsets.value
            .where((e) => e.kind == OnsetKind.missed)
            .map((e) => e.targetTimestampMs),
        [3000, 3600],
      );
      expect(tester.widget<Icon>(mark).color, const Color(0xFF761B32));
      expect(c.isCapturing.value, isTrue);
      expect(find.byKey(const Key('score-mark-3')), findsNothing);
      final pages = find.byKey(const Key('session-score-pages'));
      final secondPass = find.byKey(const Key('score-page-1-0'));
      expect(tester.getSize(secondPass).width, 400);
      final liveViewport = tester.getRect(pages);
      final livePage = tester.getRect(secondPass);
      await tester.runAsync(c.stop);
      await tester.pumpAndSettle();
      expect(tester.getRect(pages), liveViewport);
      expect(tester.getRect(secondPass), livePage);
    },
  );

  test(
    'standalone metronome plays and changes tempo without recording',
    () async {
      c.setClick(sound: false);
      await c.setStandaloneMetronome(true);
      expect(c.standaloneMetronome, isTrue);
      expect(b.controls[2], 1);
      expect(c.isCapturing.value, isFalse);
      expect(b.path, isNull);
      c.updateMetronome(bpm: 120);
      expect(b.controls[4], 24000);
      await c.setStandaloneMetronome(false);
      expect(c.standaloneMetronome, isFalse);
      expect(b.controls[2], 0);
    },
  );

  test(
    'generated assessment uses task speed and saves the execution link',
    () async {
      final project = await c.practiceLog.saveProject(
        name: '生成计划',
        currentBpm: 90,
        targetBpm: 120,
      );
      final item = await c.practiceLog.saveItem(project, '定速');
      final plan = PracticePlan(
        period: PracticePeriod.day,
        date: DateTime.now(),
        dailyMinutes: 4,
        bpm: 100,
        method: PracticeMethod.steady,
        accuracyGoal: 90,
        taskId: 'generated-test-0',
        assessment: true,
      );
      c.applyPracticePlan(project, item, plan);
      expect(c.training.mode, TrainingMode.stop);
      expect(c.training.seconds, 240);
      await c.start();
      await attack(2400);
      b.streamTimeMs.value = 4500;
      await c.stop();
      final record = (await c.practiceLog.sessions(project)).single;
      expect(record.itemId, item.id);
      expect(record.planSnapshot?.taskId, plan.taskId);
      expect(record.scoringTrace?.assessmentGoal, 90);
      expect(record.settings.bpm, 100);
    },
  );

  test('logs a live item once using its actual ramp timeline', () async {
    final project = await c.practiceLog.saveProject(
      name: 'Legato',
      currentBpm: 90,
      targetBpm: 120,
    );
    final item = await c.practiceLog.saveItem(project, '换弦');
    c.applyPracticePlan(
      project,
      item,
      PracticePlan(
        period: PracticePeriod.week,
        date: DateTime.now(),
        dailyMinutes: 15,
        bpm: 100,
        method: PracticeMethod.ramp,
        accuracyGoal: 80,
      ),
    );
    await c.start();
    expect(c.practiceStartMs, 2400);
    expect(c.historyEnabled, isFalse);
    await attack(2400);
    final secondStage = c.takeSettings!.tempoChanges.first;
    await attack(secondStage.timeMs - 8);
    await attack(secondStage.timeMs + 2);
    b.streamTimeMs.value =
        secondStage.timeMs +
        c.takeSettings!.beatDurationAt(secondStage.bpm) * 4;
    await Future.wait([c.stop(), c.stop()]);

    final session = (await c.practiceLog.sessions(project)).single;
    expect(session.itemId, item.id);
    expect(session.bars, 5);
    expect(session.currentBpm, 90);
    expect(session.targetBpm, 120);
    expect(session.endBpm, 105);
    expect(session.method, PracticeMethod.ramp);
    expect(session.timing!.onTime, 2);
    expect(session.timingByBpm.keys, unorderedEquals([100.0, 105.0]));
    expect(session.timingByBpm[100]!.total, 1);
    final faster = session.timingByBpm[105]!;
    expect(faster.total, 1);
    expect(faster.onTime, 1);
    expect(faster.early, 1);
    expect(faster.meanMs, closeTo(-8, .001));
    expect(faster.countInBin(-1), 1);
    expect(await c.listHistory(), isEmpty);

    c.discard();
    b.fileSupported = true;
    await c.importAudio('existing.wav');
    await attack(600);
    await c.stop();
    expect(await c.practiceLog.sessions(project), hasLength(1));

    await c.shutdown();
    c.dispose();
    c = AudioController(
      cloudLibrary: fakeCloud(directory.path),
      cloudScore: fakeScore(),
      backend: b,
      storage: storage,
      storageRoot: directory,
    );
    await c.start();
    expect(c.practiceProject?.id, project.id);
    expect(c.practiceItem?.id, item.id);
  });

  for (final unit in TrainingUnit.values) {
    test('auto stop measures ${unit.name} after count-in', () async {
      c.updateTraining(
        MetronomeTraining(
          mode: TrainingMode.stop,
          unit: unit,
          seconds: 1,
          bars: 1,
        ),
      );
      await c.start();
      expect(c.isCapturing.value, isTrue);
      if (unit == TrainingUnit.time) {
        b.streamTimeMs.value = c.practiceStartMs + 1000;
        expect(c.trainingStatus, '完成当前小节后停止');
        expect(c.isCapturing.value, isTrue);
      }
      final end = c.practiceStartMs + 2400;
      b.streamTimeMs.value = end - 1;
      expect(c.isCapturing.value, isTrue);
      b.streamTimeMs.value = end;
      await c.stop();
      expect(c.state, SessionState.review);
      expect(c.trainingStatus, '已练满 1 ${unit.suffix}');
    });

    test(
      'tempo ramp uses the ${unit.name} boundary and completes the target stage',
      () async {
        c.updateTraining(
          MetronomeTraining(
            mode: TrainingMode.ramp,
            unit: unit,
            seconds: 1,
            bars: 1,
            step: 15,
            target: 110,
          ),
        );
        await c.start();
        expect(c.isCapturing.value, isTrue);
        final changeAt = c.practiceStartMs + 2400;
        if (unit == TrainingUnit.time) {
          b.streamTimeMs.value = c.practiceStartMs + 1000;
          expect(c.trainingStatus, contains('完成当前小节后提速'));
          expect(c.clockSettings.bpmAt(c.clockMs), 100);
        }
        b.streamTimeMs.value = changeAt - 1;
        expect(c.clockSettings.bpmAt(c.clockMs), 100);
        b.streamTimeMs.value = changeAt;
        expect(c.clockSettings.bpmAt(c.clockMs), 110);
        expect(c.beatIndex, 0);
        expect(c.isCapturing.value, isTrue);
        await attack(changeAt);
        await attack(changeAt + 60000 / 110);
        if (unit == TrainingUnit.time) {
          b.streamTimeMs.value = changeAt + 1000;
          expect(c.trainingStatus, contains('完成当前小节后停止'));
          expect(c.isCapturing.value, isTrue);
        }
        final end = changeAt + 4 * 60000 / 110;
        b.streamTimeMs.value = end - 1;
        expect(c.isCapturing.value, isTrue);
        b.streamTimeMs.value = end;
        await c.stop();
        expect(c.trainingStatus, '已完成 110 BPM 目标档');
        expect(c.originalStatistics.onTime, 2);
        c.updateMetronome(bpm: 120);
        c.reanalyze();
        expect(c.analysisSettings!.bpm, 100);
        expect(c.analysisSettings!.bpmAt(changeAt), 110);
        expect(c.analysisStatistics.value!.onTime, 2);
      },
    );
  }

  test(
    'starting at target BPM runs one full stage and preserves the rule',
    () async {
      const rule = MetronomeTraining(
        mode: TrainingMode.ramp,
        unit: TrainingUnit.time,
        seconds: 2,
        target: 100,
      );
      c.updateTraining(rule);
      await c.shutdown();
      c.dispose();
      c = AudioController(
        cloudLibrary: fakeCloud(directory.path),
        cloudScore: fakeScore(),
        backend: b,
        storage: storage,
        storageRoot: directory,
      );
      await c.refreshDevices();
      expect(c.training.seconds, 2);
      expect(c.training.mode, TrainingMode.ramp);
      await c.start();
      expect(c.isCapturing.value, isTrue);
      expect(c.clockSettings.tempoChanges, isEmpty);
      b.streamTimeMs.value = c.practiceStartMs + 2000;
      expect(c.isCapturing.value, isTrue);
      b.streamTimeMs.value = c.practiceStartMs + 2400;
      await c.stop();
      expect(c.trainingStatus, '已完成 100 BPM 目标档');
    },
  );

  test('calibration follows the device and buffer across restarts', () async {
    c.updateMetronome(calibrationMs: 18);
    await c.configureDevice(buffer: 1024);
    expect(c.metronome.value.calibrationMs, 0);
    c.updateMetronome(calibrationMs: 31);
    await c.configureDevice(buffer: defaultAudioBufferFrames);
    expect(c.metronome.value.calibrationMs, 18);

    await c.shutdown();
    c.dispose();
    c = AudioController(
      cloudLibrary: fakeCloud(directory.path),
      cloudScore: fakeScore(),
      backend: b,
      storage: storage,
      storageRoot: directory,
    );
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
        c.dispose();
        c = AudioController(
          cloudLibrary: fakeCloud(directory.path),
          cloudScore: fakeScore(),
          backend: b,
          storage: storage,
          storageRoot: directory,
        );
        await c.refreshDevices();
      }

      b.deviceNames = ['Test input'];
      await restart();
      expect(c.selectedDevice.value, 'Test input');
      expect(c.metronome.value.calibrationMs, 0);
      expect(c.monitorOn, isTrue);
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
      final project = await c.practiceLog.saveProject(
        name: 'Legato',
        currentBpm: 100,
        targetBpm: 120,
      );
      final item = await c.practiceLog.saveItem(project, '换把');
      c.selectPracticeProject(project, item: item);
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
      c.setRecordingFormat(RecordingFormat.mp3);
      await c.shutdown();
      c.dispose();
      c = AudioController(
        cloudLibrary: fakeCloud(directory.path),
        cloudScore: fakeScore(),
        backend: b,
        storage: storage,
        storageRoot: directory,
      );
      expect(c.historyEnabled, isTrue);
      expect(c.recordingFormat, RecordingFormat.mp3);
      c.setHistoryEnabled(false);
      c.updateMetronome(bpm: 120);
      final entry = (await c.listHistory()).single;
      expect(entry.practiceProjectId, project.id);
      expect(entry.practiceItemId, item.id);
      expect(entry.practiceLabel, 'Legato / 换把');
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
    'recording history restores the rhythm score and error counts',
    () async {
      final score = RhythmScore(
        attacks: [
          (numerator: 1, denominator: 3),
          (numerator: 3, denominator: 2),
        ],
        duration: (numerator: 2, denominator: 1),
      );
      c.setHistoryEnabled(true);
      await c.start(score: score);
      await attack(2600);
      await attack(3000);
      b.streamTimeMs.value = 3600;
      await c.stop();

      final entry = (await c.listHistory()).single;
      expect(entry.statistics.missed, 1);
      expect(entry.statistics.extra, 1);
      c.updateMetronome(bpm: 120);
      b.fileSupported = true;
      expect(await c.loadHistory(entry), isTrue);
      expect(c.takeSettings!.bpm, 100);
      expect(c.takeScore?.toJson(), score.toJson());

      b.audioChunk.value = AudioChunk(
        List.filled(480, .25),
        1,
        48000,
        3600 - 1000 / 48000,
      );
      await attack(2600);
      await attack(3000);
      b.completion.add(null);
      await Future<void>.delayed(Duration.zero);
      await c.stop();
      expect(c.originalStatistics.onTime, 1);
      expect(c.originalStatistics.missed, 1);
      expect(c.originalStatistics.extra, 1);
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

  test(
    'score matching reuses capture, combo playback and reanalysis',
    () async {
      const captureOrigin = 1000.0;
      final score = RhythmScore(
        attacks: [
          (numerator: 0, denominator: 1),
          (numerator: 1, denominator: 3),
          (numerator: 5, denominator: 4),
          (numerator: 2, denominator: 1),
        ],
        duration: (numerator: 3, denominator: 1),
      );
      b.streamTimeMs.value = captureOrigin;
      await c.start(score: score);
      await attack(captureOrigin + 2100);
      expect(c.statistics.value.total, 0);

      await attack(captureOrigin + 2415);
      await attack(captureOrigin + 3165);
      b.streamTimeMs.value = captureOrigin + 4300;
      expect(c.statistics.value.onTime, 2);
      expect(c.statistics.value.missed, 1);
      b.drainAtEnd = () => attack(captureOrigin + 3625);
      await c.stop();

      final original = c.originalEvents;
      expect(original.map((event) => event.kind), [
        OnsetKind.attack,
        OnsetKind.missed,
        OnsetKind.attack,
        OnsetKind.attack,
      ]);
      expect(original.last.rawTimestampMs, 3625);
      expect(c.originalStatistics.missed, 1);
      expect(c.originalStatistics.late, 1);

      c.seek(2500);
      expect(c.combo, 1);
      await c.play();
      expect(c.state, SessionState.playback);
      b.playbackTimeMs.value = 2800;
      expect(c.combo, 0);
      c.seek(3300);
      expect(c.combo, 1);
      c.pause();

      c.updateMetronome(bpm: 120, calibrationMs: 15);
      c.reanalyze();
      expect(c.originalEvents, same(original));
      expect(c.originalStatistics.onTime, 2);
      expect(c.analysisSettings!.bpm, 100);
      expect(c.analysisEvents.last.deltaMs, 10);
      expect(c.analysisStatistics.value!.onTime, 3);
      expect(c.analysisStatistics.value!.missed, 1);
      expect(c.analysisStatistics.value!.extra, 0);
    },
  );

  test(
    'start uses the exercise’s selected score and follows its tempo map',
    () async {
      final file = File('${directory.path}/exercise.MUSICXML');
      await file.writeAsString('''
<score-partwise version="4.0">
  <part-list>
    <score-part id="P1"><part-name>Guide</part-name></score-part>
    <score-part id="P2"><part-name>Lead Guitar</part-name></score-part>
  </part-list>
  <part id="P1"><measure number="1"><note><rest/><duration>4</duration></note></measure></part>
  <part id="P2"><measure number="1">
    <attributes><divisions>6</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
    <sound tempo="120"/>
    <note><pitch><step>E</step><octave>4</octave></pitch><duration>2</duration></note>
    <note><pitch><step>F</step><octave>4</octave></pitch><duration>1</duration></note>
    <sound tempo="60"/>
    <forward><duration>3</duration></forward>
    <note><pitch><step>G</step><octave>4</octave></pitch><duration>6</duration></note>
    <note><rest/><duration>12</duration></note>
  </measure></part>
</score-partwise>
''');
      await c.start(scorePath: file.path, scoreTrackId: 'unknown');
      expect(b.startCalls, 0);
      expect(c.errorMessage.value, contains('unknown'));

      final project = await c.practiceLog.saveProject(
        name: 'Score practice',
        currentBpm: 100,
        targetBpm: 120,
      );
      final item = await c.practiceLog.saveItem(project, 'Guitar');
      final stored = await c.practiceLog.addNotationScore(project, item, file);
      await c.practiceLog.selectNotationScore(
        project,
        item,
        file: stored,
        trackIndex: 1,
        trackName: 'Lead\u00a0Guitar',
        notation: ScoreNotation.standard,
      );
      c.selectPracticeProject(project, item: item);
      c.setHistoryEnabled(true);
      await c.start();
      expect(b.startCalls, 1);
      expect(c.takeNotation?.trackIndex, 1);
      expect(c.takeNotation?.notation, ScoreNotation.standard);
      final notationBytes = c.takeNotation!.bytes;
      expect(c.takeSettings!.tempoChanges.single.beat, 4.5);
      expect(c.takeSettings!.tempoChanges.single.bpm, 50);
      expect(b.controls[11], 1);
      await attack(2400);
      await attack(2600);
      await attack(3300);
      b.streamTimeMs.value = 7000;
      await c.stop();
      expect(c.originalStatistics.onTime, 3);
      expect(c.scoreCorrect, isTrue);

      final archived = (await c.listHistory()).single;
      b.fileSupported = true;
      final bucket = LocalData.accountBucket('test-account');
      final history = storage.bucket('$bucket/history');
      final archivedScore = '${archived.id}/score.musicxml';
      history.delete(archivedScore);
      expect(await c.loadHistory(archived), isTrue);
      expect(c.takeNotation?.bytes, notationBytes);
      expect(c.takeNotation?.notation, ScoreNotation.standard);
      await c.stop();

      history.write(archivedScore, notationBytes);
      final path = stored.path.substring(stored.path.indexOf('/scores/') + 1);
      storage.bucket('$bucket/practice').delete(path);
      expect(await c.loadHistory(archived), isTrue);
      expect(c.takeNotation?.trackIndex, 1);
      expect(c.takeNotation?.notation, ScoreNotation.standard);
      expect(c.takeNotation?.bytes, notationBytes);
      await c.stop();
    },
  );

  test('recording history keeps the prepared score preview', () async {
    final audio = File('${directory.path}/audio.wav');
    await audio.writeAsBytes([82, 73, 70, 70]);
    final score = File('${directory.path}/exercise.gp');
    await score.writeAsBytes([1, 2, 3]);
    const preview = '{"title":"Exercise"}';
    final engraving = await File(
      '${directory.path}/prepared.json',
    ).writeAsString(preview);
    final notation = (await readPlaybackScoreSource(
      score,
      0,
      engraving: engraving,
    ))!;
    await engraving.delete();
    final history = RecordingHistory(
      Directory('${directory.path}/accounts/test-account/history'),
      assets: fakeCloud().assets,
      storage: storage,
      bucket: 'history',
    );
    final entry = await history.save(
      audio: audio,
      recordedAt: DateTime.utc(2026, 1, 1),
      durationMs: 500,
      settings: c.metronome.value,
      practiceStartMs: 0,
      statistics: const TimingStatistics.empty(),
      notation: notation,
    );

    final restored = (await history.loadParameters(entry)).notation!;
    expect(restored.bytes, notation.bytes);
    expect(restored.engraving, preview.codeUnits);
    expect(restored.preparedEngraving, isTrue);

    expect(
      await File.fromUri(
        entry.directory.uri.resolve('engraving.json'),
      ).exists(),
      isFalse,
    );
    storage.bucket('history').delete('${entry.id}/engraving.json');
    final withoutPreview = (await history.loadParameters(entry)).notation!;
    expect(withoutPreview.engraving, isNull);
    expect(withoutPreview.preparedEngraving, isTrue);
  });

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
      await c.shutdown();
      expect(storage.bucket('settings').text('preferences'), contains('18'));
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
