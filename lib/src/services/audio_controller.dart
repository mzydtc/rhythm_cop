import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

import '../models/input_source.dart';
import '../models/metronome_settings.dart';
import '../models/metronome_training.dart';
import '../models/onset_event.dart';
import '../models/practice_plan.dart';
import '../models/practice_scoring_trace.dart';
import '../models/practice_timing.dart';
import '../models/rhythm_score.dart';
import '../models/subdivision.dart';
import 'account_client.dart';
import 'local_data.dart';
import 'cloud_practice.dart';
import 'cloud_score.dart';
import 'cloud_library.dart';
import 'audio_backend.dart';
import 'calibration.dart';
import 'native_bridge.dart' show NativeBridge, Vst3Configuration;
import 'prepared_guitar_pro_score.dart';
import 'practice_log.dart';
import 'recording_audio.dart';
import 'recording_history.dart';
import 'rhythm_analyzer.dart';
import 'score_loader.dart';
import 'session_backend.dart';
import 'vst3_library.dart';
import 'waveform_history.dart';

enum SessionState {
  idle,
  countIn,
  recording,
  review,
  playback,
  paused,
  calibration,
}

enum UnsavedChoice { save, discard, cancel }

enum MetronomeSound {
  classic('电子'),
  wood('木鱼'),
  cowbell('牛铃');

  const MetronomeSound(this.label);
  final String label;
}

class AudioController extends ChangeNotifier {
  AudioController({
    AudioBackend? backend,
    LocalData? storage,
    Directory? storageRoot,
    bool Function(WorkspaceFeature)? allows,
    this.cloud,
    this.offline = false,
    required this.cloudScore,
    required this.cloudLibrary,
  }) : _bridge = backend ?? NativeBridge.instance,
       _allows = allows,
       _storage = storage ?? LocalData.memory(),
       _storageRoot = storageRoot,
       _persistPreferences = storage != null {
    _rhythm = RhythmAnalyzer(settings: metronome.value);
    metronome.addListener(_onSettingsChanged);
    _bridge.audioChunk.addListener(_onAudioChunk);
    _analysisProgress?.addListener(_onAnalyzedThrough);
    transport?.streamTimeMs.addListener(_onClock);
    transport?.playbackTimeMs.addListener(_onPlaybackClock);
    transport?.playing.addListener(_onPlayingChanged);
    final bridge = _bridge;
    if (bridge is LiveAudioIssueSource) {
      _liveIssueSub = (bridge as LiveAudioIssueSource).liveIssues.listen(
        _onLiveIssue,
      );
    }
    _listenOnsets();
    if (_persistPreferences) _loadPreferences();
    monitorOn = transport != null;
    refreshDevices();
  }

  final AudioBackend _bridge;
  final CloudPractice? cloud;
  final bool offline;
  final CloudScore cloudScore;
  final CloudLibrary cloudLibrary;
  final bool Function(WorkspaceFeature)? _allows;
  bool _permitted(WorkspaceFeature feature) =>
      !offline && (_allows?.call(feature) ?? true);
  final bool _persistPreferences;
  final LocalData _storage;
  final Directory? _storageRoot;
  late final _localRoot =
      _storageRoot ??
      Directory(
        '${Directory.systemTemp.path}/beatpeck-session-${newLocalId()}',
      );
  late final _preferences = _storage.bucket(
    offline ? 'offline-settings' : 'settings',
  );
  SessionBackend? get transport =>
      _bridge is SessionBackend ? _bridge as SessionBackend : null;
  ValueListenable<double?>? get _analysisProgress => switch (_bridge) {
    LiveAnalysisProgress source => source.analyzedThroughMs,
    _ => null,
  };
  final WaveformHistory waveform = WaveformHistory();
  late RhythmAnalyzer _rhythm;
  final inputSource = ValueNotifier(InputSource.liveCapture);
  final _devices = ValueNotifier<List<String>>([]);
  ValueListenable<List<String>> get devices => _devices;
  final selectedDevice = ValueNotifier<String?>(null);
  final selectedFilePath = ValueNotifier<String?>(null);
  final isCapturing = ValueNotifier(false);
  final isBusy = ValueNotifier(false);
  final analysisComplete = ValueNotifier(false);
  final errorMessage = ValueNotifier<String?>(null);
  bool get supportsVst3 => Platform.isWindows && _bridge is NativeBridge;
  String? _vst3Path;
  String? get vst3Path => _vst3Path;
  bool _vst3Enabled = false;
  bool get vst3Enabled => _vst3Enabled;
  String? _vst3Error;
  String? get vst3Error => _vst3Error;
  final _vst3States = <String, Uint8List>{};
  Future<void>? _vst3EditOperation;
  final metronomeOn = ValueNotifier(true);
  final metronome = ValueNotifier(
    const MetronomeSettings(
      bpm: 100,
      subdivision: Subdivision.eighth,
      toleranceMs: 20,
      calibrationMs: 0,
      beatsPerBar: 4,
      beatUnit: 4,
    ),
  );
  final recentOnsets = ValueNotifier<List<OnsetEvent>>([]);
  final allOnsets = ValueNotifier<List<OnsetEvent>>([]);
  final statistics = ValueNotifier(const TimingStatistics.empty());
  final analysisStatistics = ValueNotifier<TimingStatistics?>(null);
  final displaySettings = ValueNotifier(
    const MetronomeSettings(
      bpm: 100,
      subdivision: Subdivision.eighth,
      toleranceMs: 20,
      calibrationMs: 0,
      beatsPerBar: 4,
      beatUnit: 4,
    ),
  );
  ValueListenable<double> get inputLevel => _bridge.inputLevel;
  ValueListenable<double>? get outputLevel => transport?.outputLevel;
  ValueListenable<AudioChunk?> get audioChunk => _bridge.audioChunk;

  bool get usesSimulatedInput =>
      _bridge is NativeBridge &&
      _bridge.isSimulatedDevice(selectedDevice.value);

  bool get canSimulateHit =>
      usesSimulatedInput &&
      !isBusy.value &&
      ((isCapturing.value && inputSource.value == InputSource.liveCapture) ||
          (state == SessionState.calibration && calibrationResult == null));

  void simulateHit() {
    if (!canSimulateHit) return;
    try {
      (_bridge as NativeBridge).simulateHit();
    } catch (error) {
      errorMessage.value = _messageFor(error);
    }
  }

  Future<UnsavedChoice> Function()? confirmReplacement;
  Future<String?> Function()? chooseSavePath;
  SessionState state = SessionState.idle;
  bool monitorOn = false, flashOn = true, playbackClickOn = true;
  static const maxAllowedSilentBeats = 16;
  bool randomSilenceOn = false;
  int silenceProbability = 25;
  int audibleBeatMask = 0;
  bool allowSilentBar = false;
  bool fixedSilenceOn = false;
  static const maxFixedBars = 52;
  List<List<bool>> _fixedBars = const [
    [true, true, true, true],
  ];
  List<List<bool>> get fixedBars => [
    for (final row in _fixedBars)
      List.generate(
        metronome.value.beatsPerBar,
        (i) => i < row.length ? row[i] : true,
      ),
  ];
  bool get silenceOn => randomSilenceOn || fixedSilenceOn;
  int get _fixedStartBeat =>
      _standaloneMetronome ? 0 : clockSettings.beatAt(practiceStartMs).round();
  bool get _fixedSilenceActive =>
      fixedSilenceOn &&
      (_standaloneMetronome ||
          (isCapturing.value &&
              !takeImported &&
              !isPlayback &&
              state != SessionState.calibration));
  int get fixedPatternPosition {
    if (!_fixedSilenceActive) return -1;
    final beat = clockSettings.beatAt(clockMs).floor() - _fixedStartBeat;
    return beat < 0
        ? -1
        : beat % (fixedBars.length * clockSettings.beatsPerBar);
  }

  void setFixedPattern(List<List<bool>> bars) {
    if (settingsLocked || bars.isEmpty) return;
    _fixedBars = [
      for (final row in bars.take(maxFixedBars)) List<bool>.unmodifiable(row),
    ];
    setClick(fixedSilence: true);
  }

  int maxSilentBeats = 1;
  MetronomeTraining _training = const MetronomeTraining();
  MetronomeTraining get training => _training;
  bool _scoreLoopEnabled = false;
  bool get scoreLoopEnabled => _scoreLoopEnabled;
  TrainingPlan? _trainingPlan;
  String? _trainingCompletion;

  String? get trainingStatus {
    if (_trainingPlan case final plan? when isCapturing.value) {
      return _trainingCompletion ?? plan.progress(elapsedMs);
    }
    return state == SessionState.review ? _trainingCompletion : null;
  }

  void updateTraining(MetronomeTraining value) {
    if (settingsLocked) return;
    _training = value;
    _queuePreferencesWrite();
    _changed();
  }

  void setScoreLoopEnabled(bool enabled) {
    if (settingsLocked || enabled == _scoreLoopEnabled) return;
    _scoreLoopEnabled = enabled;
    _queuePreferencesWrite();
    _changed();
  }

  MetronomeSound clickSound = MetronomeSound.classic;
  double clickPan = 0;
  double monitorVolume = .7, clickVolume = .25, playbackVolume = .8;
  static const bufferOptions = [64, 128, 256, 512, 1024, 2048, 4096];
  int sampleRate = 48000, bufferSize = defaultAudioBufferFrames;
  int? get activeBufferFrames {
    final bridge = _bridge;
    return bridge is NativeBridge ? bridge.activeBufferFrames : null;
  }

  int get activeSampleRate =>
      activeBufferFrames == null ? sampleRate : transport!.sampleRate;
  int inputChannel = 0, outputChannel = 0;
  String? selectedOutput;
  List<String> outputDevices = [];
  List<int> supportedRates = [44100, 48000, 96000];
  Map<String, dynamic>? _savedAudioConfiguration;
  final _calibrationByConfiguration = <String, double>{};
  String get _calibrationKey => jsonEncode([
    selectedDevice.value,
    inputChannel,
    selectedOutput,
    outputChannel,
    outputChannelCount,
    sampleRate,
    bufferSize,
  ]);

  void _applyDeviceCalibration() {
    final offset = _calibrationByConfiguration[_calibrationKey] ?? 0.0;
    if (offset != metronome.value.calibrationMs) {
      metronome.value = metronome.value.copyWith(calibrationMs: offset);
    }
  }

  int inputChannelCount = 1;
  int outputChannelCount = 2;
  int outputChannels = 2;
  void _readDeviceConfiguration() {
    if (_bridge is! NativeBridge || selectedDevice.value == null) return;
    final bridge = _bridge;
    bridge.readDeviceConfiguration(selectedDevice.value!);
    inputChannelCount = bridge.inputChannelCount;
    supportedRates = bridge.supportedRates;
    if (!supportedRates.contains(sampleRate) && supportedRates.isNotEmpty) {
      sampleRate = supportedRates.first;
    }
    outputDevices = bridge.outputDevices.keys.toList();
    selectedOutput = bridge.outputDevices.entries
        .where((e) => e.value == bridge.outputDeviceId)
        .firstOrNull
        ?.key;
    inputChannel = bridge.inputChannel;
    _readOutputConfiguration();
  }

  void _readOutputConfiguration() {
    if (_bridge is! NativeBridge || selectedDevice.value == null) return;
    final bridge = _bridge;
    bridge.readOutputConfiguration(selectedDevice.value!);
    outputChannels = bridge.outputChannels;
    outputChannelCount = bridge.outputChannelCount;
    supportedRates = bridge.supportedRates
        .where(bridge.outputRates.contains)
        .toList();
    if (!supportedRates.contains(sampleRate) && supportedRates.isNotEmpty) {
      sampleRate = supportedRates.first;
    }
    if (outputChannel + outputChannelCount > outputChannels) outputChannel = 0;
    bridge.outputChannel = outputChannel;
  }

  double elapsedMs = 0, playbackMs = 0, practiceStartMs = 0;
  int combo = 0;
  bool takeImported = false;
  bool hasTake = false,
      unsaved = false,
      detectionIncomplete = false,
      recordingIncomplete = false,
      previewIncomplete = false,
      analysisDirty = false;
  bool get incomplete => detectionIncomplete;
  bool get hasTakeAudio => hasTake && takePath != null && !recordingIncomplete;
  bool showAnalysis = false;
  String? takePath, savedPath;
  MetronomeSettings? takeSettings;
  RhythmScore? get takeScore => takeSettings == null ? null : _rhythm.score;
  Object? get takeScoreSession => _takeScoreSession;
  Object? _takeScoreSession;
  bool takeFromHistory = false;
  bool get takeLoopsScore => takeScore != null && _rhythm.loopScore;
  int get takeScoreRepeats => takeScore == null ? 0 : _rhythm.scoreRepeats;
  ({List<double> targetsMs, double endMs})? get takeScoreTimeline =>
      takeSettings == null ? null : _rhythm.scoreTimeline;
  PlaybackScoreSource? get takeNotation => _takeNotation;
  PlaybackScoreSource? _takeNotation;
  bool? get scoreCorrect => hasTake ? _rhythm.scoreCorrect : null;
  double? _historyScoringEndMs;
  List<OnsetEvent> originalEvents = const [];
  List<OnsetEvent> analysisEvents = const [];
  MetronomeSettings? analysisSettings;
  TimingStatistics originalStatistics = const TimingStatistics.empty();
  CalibrationResult? calibrationResult;
  final List<double> calibrationOnsets = [];
  double calibrationElapsedMs = 0;
  double _captureOriginMs = 0, _calibrationOriginMs = 0;
  double _savedPlaybackMs = 0;
  bool _playbackLoaded = false, _finishingCalibration = false;
  bool _calibrationIncomplete = false;
  Directory? _temporaryDirectory;
  String? _decodedTakePath;
  StreamSubscription<DetectedOnset>? _onsetSub;
  StreamSubscription<void>? _completionSub;
  StreamSubscription<LiveAudioIssue>? _liveIssueSub;
  List<LiveAudioIssue>? _startingLiveIssues;
  bool _resultsScheduled = false;
  bool _disposed = false;
  bool _saving = false;
  bool historyEnabled = true;
  bool _autoSyncRecordings = false;
  bool get canSyncRecordings => _permitted(WorkspaceFeature.history);
  bool get autoSyncRecordings => canSyncRecordings && _autoSyncRecordings;
  RecordingFormat _recordingFormat = RecordingFormat.aac;
  RecordingFormat get recordingFormat => _recordingFormat;
  final historyRevision = ValueNotifier(0);
  static const minDetectionGateDb = -90.0;
  static const maxDetectionGateDb = 0.0;
  bool _detectionGateEnabled = false;
  double _detectionGateDb = -40.0;
  bool get detectionGateEnabled => _detectionGateEnabled;
  double get detectionGateDb => _detectionGateDb;
  late final _accountBucket = LocalData.accountBucket(cloudLibrary.accountId);
  late final _history = RecordingHistory(
    LocalData.audioDirectory(_localRoot, cloudLibrary.accountId),
    assets: cloudLibrary.assets,
    storage: _storage,
    bucket: '$_accountBucket/history',
    canUpload: () => !_disposed && autoSyncRecordings,
  );
  late final practiceLog = PracticeLog(
    Directory('${_localRoot.path}/$_accountBucket/practice'),
    cloudLibrary: cloudLibrary,
    storage: _storage,
    bucket: '$_accountBucket/practice',
  );
  PracticeProject? _practiceProject, _takeProject;
  PracticeProject? get practiceProject => _practiceProject;
  PracticeItem? _practiceItem, _takeItem;
  PracticeItem? get practiceItem => _practiceItem;
  PracticeMethod? _takeMethod;
  int? _takeAssessmentGoal;
  PracticePlan? _configuredPlan, _takePlanSnapshot;
  String? _takeInputConfiguration;
  String? _takeScoreRevision;
  double? _takeInitialPlaybackMs;
  Future<void>? _practiceSelectionLoad;
  bool _practiceSelectionOverridden = false;

  Future<void> _restorePracticeSelection(
    String projectId,
    String? itemId,
  ) async {
    try {
      final project = (await practiceLog.projects())
          .where((entry) => entry.id == projectId)
          .firstOrNull;
      if (project == null || !project.state.active) return;
      final item = itemId == null
          ? null
          : (await practiceLog.items(
              project,
            )).where((entry) => entry.id == itemId).firstOrNull;
      if (itemId != null && item?.state.active != true) return;
      if (_disposed || _practiceSelectionOverridden) return;
      _practiceProject = project;
      _practiceItem = item;
      _changed();
    } catch (error) {
      if (!_disposed && !_practiceSelectionOverridden) {
        errorMessage.value = '无法恢复练习项目：$error';
      }
    }
  }

  void selectPracticeProject(
    PracticeProject? project, {
    PracticeItem? item,
    bool persist = true,
  }) {
    if (settingsLocked) return;
    if (project?.state.active == false || item?.state.active == false) return;
    _practiceSelectionOverridden = true;
    _configuredPlan = null;
    _practiceProject = project;
    _practiceItem = project == null ? null : item;
    if (persist) _queuePreferencesWrite();
    _changed();
  }

  void applyPracticePlan(
    PracticeProject project,
    PracticeItem? item,
    PracticePlan plan,
  ) {
    if (project.isQuickStart) throw StateError('快速开始不使用练习计划。');
    if (settingsLocked) throw StateError('请先结束当前录制或校准。');
    if (!project.state.active || item?.state.active == false) {
      throw StateError('请先恢复项目或条目。');
    }
    if (plan.method == PracticeMethod.ramp &&
        (plan.targetBpm <= plan.bpm || plan.targetBpm > 220)) {
      throw ArgumentError('提速练的计划目标须高于计划速度且不超过 220 BPM。');
    }
    selectPracticeProject(project, item: item);
    _configuredPlan = plan;
    updateMetronome(bpm: plan.bpm.toDouble());
    updateTraining(
      plan.method == PracticeMethod.ramp
          ? MetronomeTraining(mode: TrainingMode.ramp, target: plan.targetBpm)
          : plan.taskId != null
          ? MetronomeTraining(
              mode: TrainingMode.stop,
              unit: TrainingUnit.time,
              seconds: plan.dailyMinutes * 60,
            )
          : const MetronomeTraining(),
    );
    setClick(sound: true, randomSilence: plan.method == PracticeMethod.silent);
  }

  Future<void>? _stopOperation;
  Future<void> _preferencesWrite = Future.value();
  String? _deviceError;

  bool _standaloneMetronome = false;
  bool get standaloneMetronome => _standaloneMetronome;
  double _standaloneOriginMs = 0;

  Future<void> setStandaloneMetronome(bool enabled) async {
    final audio = transport;
    if (audio == null || deviceLocked || enabled == _standaloneMetronome) {
      return;
    }
    if (!enabled) {
      _stopStandaloneMetronome();
      _changed();
      return;
    }
    isBusy.value = true;
    errorMessage.value = null;
    try {
      await _openEngine();
      if (_disposed) return;
      final bridge = _bridge;
      _standaloneOriginMs = bridge is NativeBridge
          ? bridge.anchorMetronome()
          : audio.streamTimeMs.value;
      _standaloneMetronome = true;
      _syncControls();
    } catch (e) {
      if (!_disposed) errorMessage.value = _messageFor(e);
    } finally {
      if (!_disposed) {
        isBusy.value = false;
        _changed();
      }
    }
  }

  void _stopStandaloneMetronome() {
    if (!_standaloneMetronome) return;
    _standaloneMetronome = false;
    _syncControls();
  }

  bool get settingsLocked =>
      isCapturing.value || state == SessionState.calibration || isBusy.value;
  bool get deviceLocked => settingsLocked || state == SessionState.playback;
  bool get isPlayback =>
      state == SessionState.playback || state == SessionState.paused;
  MetronomeSettings get clockSettings => _standaloneMetronome
      ? metronome.value
      : state == SessionState.calibration
      ? const MetronomeSettings(
          bpm: 100,
          subdivision: Subdivision.quarter,
          toleranceMs: 20,
          calibrationMs: 0,
          beatsPerBar: 4,
          beatUnit: 4,
        )
      : (isCapturing.value || isPlayback
            ? takeSettings ?? metronome.value
            : metronome.value);
  double get clockMs => _standaloneMetronome
      ? math.max(0, transport!.streamTimeMs.value - _standaloneOriginMs)
      : state == SessionState.calibration
      ? calibrationElapsedMs
      : isPlayback
      ? playbackMs
      : elapsedMs;
  int get beatIndex =>
      clockSettings.beatAt(clockMs).floor() % clockSettings.beatsPerBar;
  bool get beatLit =>
      flashOn &&
      (_standaloneMetronome ||
          (isCapturing.value && !takeImported) ||
          state == SessionState.playback ||
          (state == SessionState.calibration && calibrationResult == null)) &&
      !(isCapturing.value &&
          elapsedMs >= (_trainingPlan?.endMs ?? double.infinity)) &&
      _insideBeatFlash &&
      !_isSilentBeat;

  bool get _insideBeatFlash {
    final settings = clockSettings;
    final time = clockMs;
    final beat = settings.beatAt(time).floor();
    final duration = settings.beatDurationAt(settings.bpmAt(time));
    return time - settings.timeAtBeat(beat.toDouble()) <
        math.min(120, duration / 2);
  }

  bool get _randomSilenceActive =>
      randomSilenceOn &&
      (_standaloneMetronome ||
          (isCapturing.value &&
              !takeImported &&
              !isPlayback &&
              state != SessionState.calibration));

  bool get _isSilentBeat {
    final bridge = _bridge;
    return _randomSilenceActive &&
        bridge is NativeBridge &&
        bridge.silentBeatNumber == clockSettings.beatAt(clockMs).floor() + 1;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refreshDevices() async {
    if (_disposed || deviceLocked) return;
    _stopStandaloneMetronome();
    try {
      if (transport != null) await transport!.closeEngine();
      if (_disposed) return;
      _playbackLoaded = false;
      final found = _bridge.listInputDevices();
      _deviceError = null;
      final saved = _savedAudioConfiguration;
      final savedDevice = saved?['device'];
      final restore = saved != null && found.contains(savedDevice);
      if (restore) {
        selectedDevice.value = savedDevice as String;
      } else if (!found.contains(selectedDevice.value)) {
        selectedDevice.value = found.isEmpty ? null : found.first;
      }
      _devices.value = found;
      _readDeviceConfiguration();
      if (restore) {
        final rate = saved['sampleRate'];
        final buffer = saved['bufferSize'];
        final input = saved['inputChannel'];
        final outputFirst = saved['outputChannel'];
        if (rate is int && rate > 0) sampleRate = rate;
        if (buffer is int && bufferOptions.contains(buffer)) {
          bufferSize = buffer;
        }
        _applyAudioChannels(
          input: input is int && input >= 0 && input < inputChannelCount
              ? input
              : null,
          outputFirst: outputFirst is int && outputFirst >= 0
              ? outputFirst
              : null,
        );
      }
      _applyDeviceCalibration();
      errorMessage.value = found.isEmpty ? '未找到音频输入设备，请连接声卡并重新打开设备类型列表。' : null;
      if (monitorOn && found.isNotEmpty) {
        await setMonitor(true);
        return;
      }
    } catch (error) {
      _deviceError = _messageFor(error);
      errorMessage.value = _deviceError;
      selectedDevice.value = null;
      _devices.value = [];
    }
    _changed();
  }

  Future<void> configureDevice({
    String? device,
    int? rate,
    int? buffer,
    int? input,
    String? output,
    int? outputFirst,
  }) async {
    if (deviceLocked) return;
    _stopStandaloneMetronome();
    try {
      await transport?.closeEngine();
      if (device != null) {
        selectedDevice.value = device;
        _readDeviceConfiguration();
      }
      _applyAudioChannels(
        input: input,
        output: output,
        outputFirst: outputFirst,
      );
      sampleRate = rate ?? sampleRate;
      bufferSize = buffer ?? bufferSize;
      _applyDeviceCalibration();
      _playbackLoaded = false;
      if (monitorOn) await _openEngine();
      if (selectedDevice.value != null) {
        _savedAudioConfiguration = {
          'device': selectedDevice.value,
          'inputChannel': inputChannel,
          'outputChannel': outputChannel,
          'sampleRate': sampleRate,
          'bufferSize': bufferSize,
        };
        _queuePreferencesWrite();
      }
    } catch (e) {
      errorMessage.value = _messageFor(e);
    }
    _changed();
  }

  void _applyAudioChannels({int? input, String? output, int? outputFirst}) {
    inputChannel = input ?? inputChannel;
    selectedOutput = output ?? selectedOutput;
    outputChannel = outputFirst ?? outputChannel;
    if (_bridge is NativeBridge) {
      final bridge = _bridge;
      bridge.inputChannel = inputChannel;
      bridge.outputDeviceId =
          bridge.outputDevices[selectedOutput] ?? 0xffffffff;
      _readOutputConfiguration();
    }
  }

  Future<void> _openEngine() async {
    final device = selectedDevice.value;
    if (device == null || !_devices.value.contains(device)) {
      throw AudioBackendException(_deviceError ?? '请选择可用的音频输入设备。');
    }
    await transport?.openEngine(device, rate: sampleRate, buffer: bufferSize);
    _syncControls();
  }

  void _syncControls() {
    final t = transport;
    if (t == null) return;
    final s = clockSettings;
    t.control(0, monitorOn ? 1 : 0);
    t.control(1, monitorVolume);
    t.control(
      2,
      _standaloneMetronome ||
              ((isCapturing.value && !takeImported) ||
                      state == SessionState.playback ||
                      (state == SessionState.calibration &&
                          calibrationResult == null)) &&
                  (isPlayback ? playbackClickOn : metronomeOn.value)
          ? 1
          : 0,
    );
    t.control(3, clickVolume);
    t.control(12, clickSound.index.toDouble());
    t.control(13, clickPan);
    t.control(14, _standaloneMetronome ? 1 / s.subdivision.factor : 1);
    t.control(4, s.beatDurationMs * activeSampleRate / 1000);
    t.control(5, s.beatsPerBar.toDouble());
    t.control(8, playbackVolume);
    t.control(25, silenceProbability.toDouble());
    t.control(26, audibleBeatMask.toDouble());
    t.control(27, allowSilentBar ? 1 : 0);
    t.control(10, _randomSilenceActive ? maxSilentBeats.toDouble() : 0);
    final pattern = _fixedSilenceActive
        ? fixedBars.expand((row) => row).toList()
        : const <bool>[];
    t.control(15, 0);
    if (pattern.isNotEmpty) {
      t.control(16, _fixedStartBeat.toDouble());
      for (var start = 0; start < pattern.length; start += 52) {
        var mask = 0;
        for (var i = start; i < math.min(start + 52, pattern.length); i++) {
          if (!pattern[i]) mask |= 1 << (i - start);
        }
        t.control(17 + start ~/ 52, mask.toDouble());
      }
      t.control(15, pattern.length.toDouble());
    }
    t.control(
      11,
      (state == SessionState.playback && s.tempoChanges.isNotEmpty) ||
              (isCapturing.value &&
                  (_trainingPlan != null || s.tempoChanges.isNotEmpty) &&
                  !takeImported &&
                  state != SessionState.calibration)
          ? 1
          : 0,
    );
  }

  Future<void> setMonitor(bool enabled) async {
    monitorOn = enabled;
    if (isCapturing.value && takeImported) {
      _changed();
      return;
    }
    try {
      if (enabled) await _openEngine();
      _syncControls();
    } catch (e) {
      monitorOn = false;
      errorMessage.value = _messageFor(e);
    }
    _changed();
  }

  Future<void> pickVst3({required bool bundle}) async {
    if (!supportsVst3 || _disposed || deviceLocked) return;
    try {
      String? initialDirectory;
      for (final root in systemVst3Directories()) {
        if (await root.exists()) {
          initialDirectory = root.path;
          break;
        }
      }
      if (_disposed || deviceLocked) return;
      final selected = bundle
          ? await getDirectoryPath(initialDirectory: initialDirectory)
          : (await openFile(
              initialDirectory: initialDirectory,
              acceptedTypeGroups: [
                const XTypeGroup(label: 'VST3 插件', extensions: ['vst3']),
              ],
            ))?.path;
      if (selected != null) {
        await configureVst3(path: File(selected).absolute.path, enabled: true);
      }
    } catch (error) {
      _vst3Error = _messageFor(error);
      _changed();
    }
  }

  Future<void> configureVst3({
    required String? path,
    required bool enabled,
  }) async {
    final bridge = _bridge;
    if (!supportsVst3 || bridge is! NativeBridge || _disposed || deviceLocked) {
      return;
    }
    final active = enabled && path != null ? _vst3Configuration(path) : null;
    if (path == _vst3Path && enabled == _vst3Enabled) return;
    isBusy.value = true;
    _vst3Error = null;
    try {
      if (active != null) {
        await bridge.probeVst3(active, sampleRate, bufferSize);
      }
      if (_disposed) return;
      final reload = active?.path != bridge.vst3?.path;
      if (reload) {
        _stopStandaloneMetronome();
        await bridge.closeEngine();
        _playbackLoaded = false;
      }
      if (_disposed) return;
      _vst3Path = path;
      _vst3Enabled = active != null;
      bridge.vst3 = active;
      _queuePreferencesWrite();
      if (reload && monitorOn) await _openEngine();
    } catch (error) {
      _vst3Error = _messageFor(error);
    } finally {
      if (!_disposed) {
        isBusy.value = false;
        _changed();
      }
    }
  }

  Vst3Configuration _vst3Configuration(String path) =>
      (path: path, state: _vst3States[path.toLowerCase()]);

  Future<void> openVst3Editor() async {
    final bridge = _bridge;
    final path = _vst3Path;
    if (!supportsVst3 ||
        bridge is! NativeBridge ||
        path == null ||
        _disposed ||
        deviceLocked) {
      return;
    }
    final operation = _editVst3(bridge, path);
    _vst3EditOperation = operation;
    try {
      await operation;
    } finally {
      _vst3EditOperation = null;
    }
  }

  Future<void> _editVst3(NativeBridge bridge, String path) async {
    _vst3Error = null;
    isBusy.value = true;
    try {
      final snapshot = await bridge.editVst3(
        _vst3Configuration(path),
        sampleRate,
        bufferSize,
      );
      if (_disposed) return;
      _vst3States[path.toLowerCase()] = snapshot;
      _queuePreferencesWrite();
      if (_vst3Enabled) {
        _stopStandaloneMetronome();
        _playbackLoaded = false;
        bridge.vst3 = _vst3Configuration(path);
        await bridge.closeEngine();
        if (!_disposed && monitorOn) await _openEngine();
      }
    } catch (error) {
      _vst3Error = _messageFor(error);
    } finally {
      if (!_disposed) {
        isBusy.value = false;
        _changed();
      }
    }
  }

  void setMonitorVolume(double value) {
    monitorVolume = value;
    _queuePreferencesWrite();
    _syncControls();
    _changed();
  }

  void setClick({
    bool? sound,
    bool? flash,
    double? volume,
    MetronomeSound? tone,
    double? pan,
    bool? playback,
    bool? randomSilence,
    bool? fixedSilence,
    int? silentBeatLimit,
    int? probability,
    int? fixedAudibleBeats,
    bool? wholeBarSilence,
  }) {
    if (sound != null) metronomeOn.value = sound;
    flashOn = flash ?? flashOn;
    playbackClickOn = playback ?? playbackClickOn;
    clickVolume = volume ?? clickVolume;
    clickSound = tone ?? clickSound;
    if (pan != null && pan.isFinite) clickPan = pan.clamp(-1, 1);
    if (!settingsLocked) {
      silenceProbability = (probability ?? silenceProbability).clamp(0, 100);
      audibleBeatMask = (fixedAudibleBeats ?? audibleBeatMask).clamp(0, 127);
      allowSilentBar = wholeBarSilence ?? allowSilentBar;
      if (randomSilence != null) {
        randomSilenceOn = randomSilence;
        fixedSilenceOn = false;
      }
      if (fixedSilence != null) {
        fixedSilenceOn = fixedSilence;
        if (fixedSilence) randomSilenceOn = false;
      }
      maxSilentBeats = (silentBeatLimit ?? maxSilentBeats).clamp(
        1,
        maxAllowedSilentBeats,
      );
    }
    _queuePreferencesWrite();
    _syncControls();
    _changed();
  }

  void setPlaybackVolume(double value) {
    playbackVolume = value;
    _queuePreferencesWrite();
    _syncControls();
    _changed();
  }

  Future<bool> protectTake() async {
    if (!unsaved) return true;
    final choice = await confirmReplacement?.call() ?? UnsavedChoice.cancel;
    if (choice == UnsavedChoice.cancel) return false;
    if (choice == UnsavedChoice.save) return save();
    return true; // Actual replacement happens only after the new source opens.
  }

  bool _startingFileAnalysis = false;
  bool get isFileAnalyzing =>
      _startingFileAnalysis || (isCapturing.value && takeImported);

  double? get fileAnalysisProgress {
    final bridge = _bridge;
    final duration = bridge is NativeBridge ? bridge.fileDurationMs : null;
    if (_startingFileAnalysis || !isFileAnalyzing || duration == null) {
      return null;
    }
    return (elapsedMs / duration).clamp(0.0, 0.99);
  }

  Future<void> pickAudioFile(
    Future<MetronomeSettings?> Function(MetronomeSettings) configure,
  ) async {
    if (_disposed || settingsLocked) return;
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: '音频',
            extensions: ['wav', 'mp3', 'flac', 'ogg', 'aac', 'm4a'],
          ),
        ],
      );
      if (file == null || _disposed || settingsLocked) return;
      final settings = await configure(metronome.value);
      if (settings != null) await importAudio(file.path, settings: settings);
    } catch (error) {
      if (!_disposed) errorMessage.value = _messageFor(error);
    }
  }

  Future<RhythmScoreDocument> _loadScore(File file) async {
    if (!_permitted(WorkspaceFeature.score)) {
      throw const AudioBackendException('当前账号未开通乐谱解析');
    }
    return cloudScore.load(file);
  }

  Future<void> importAudio(
    String path, {
    MetronomeSettings? settings,
    RhythmScore? score,
    String? scorePath,
    String? scoreTrackId,
  }) async {
    await _start(
      source: InputSource.fileImport,
      filePath: path,
      importSettings: settings,
      score: score,
      scorePath: scorePath,
      scoreTrackId: scoreTrackId,
    );
  }

  Future<void> start({
    InputSource? source,
    String? filePath,
    RhythmScore? score,
    String? scorePath,
    String? scoreTrackId,
    int? assessmentGoal,
    bool allowScoreLoop = true,
  }) async {
    await _start(
      source: source,
      filePath: filePath,
      score: score,
      scorePath: scorePath,
      scoreTrackId: scoreTrackId,
      assessmentGoal: assessmentGoal,
      allowScoreLoop: allowScoreLoop,
    );
  }

  Future<bool> _start({
    InputSource? source,
    String? filePath,
    RecordingEntry? history,
    MetronomeSettings? importSettings,
    RhythmScore? score,
    String? scorePath,
    String? scoreTrackId,
    int? assessmentGoal,
    double? initialPlaybackMs,
    bool allowScoreLoop = true,
  }) {
    if (_startOperation != null) return Future.value(false);
    return _startOperation =
        _startSession(
          source: source,
          filePath: filePath,
          history: history,
          importSettings: importSettings,
          score: score,
          scorePath: scorePath,
          scoreTrackId: scoreTrackId,
          assessmentGoal: assessmentGoal,
          initialPlaybackMs: initialPlaybackMs,
          allowScoreLoop: allowScoreLoop,
        ).whenComplete(() {
          _startOperation = null;
        });
  }

  Future<bool>? _startOperation;

  Future<bool> _startSession({
    InputSource? source,
    String? filePath,
    RecordingEntry? history,
    MetronomeSettings? importSettings,
    RhythmScore? score,
    String? scorePath,
    String? scoreTrackId,
    int? assessmentGoal,
    double? initialPlaybackMs,
    required bool allowScoreLoop,
  }) async {
    if (_disposed || settingsLocked) return false;
    if ((scorePath != null || score != null) &&
        !_permitted(WorkspaceFeature.score)) {
      return false;
    }
    final nextSource = source ?? inputSource.value;
    final configured = _configuredPlan;
    if (assessmentGoal == null &&
        nextSource == InputSource.liveCapture &&
        configured?.assessment == true &&
        configured!.covers(DateTime.now())) {
      assessmentGoal = configured.accuracyGoal;
    }
    if (assessmentGoal != null &&
        (assessmentGoal < 1 ||
            assessmentGoal > 100 ||
            nextSource != InputSource.liveCapture ||
            _practiceProject == null ||
            usesSimulatedInput ||
            training.mode == TrainingMode.ramp ||
            (metronomeOn.value && silenceOn))) {
      errorMessage.value = '标准测评需要关联练习条目，并使用真实输入和定速设置。';
      return false;
    }
    if (_training.validationError(metronome.value.bpm) case final error?
        when nextSource == InputSource.liveCapture) {
      errorMessage.value = error;
      return false;
    }
    isBusy.value = true;
    pause();
    if (!await protectTake() || _disposed) {
      if (!_disposed) isBusy.value = false;
      return false;
    }
    _stopStandaloneMetronome();
    errorMessage.value = null;
    bool attempted = false;
    String? newPath, decodedPath;
    try {
      final live = nextSource == InputSource.liveCapture;
      var settings = importSettings ?? metronome.value;
      var practiceStart = 0.0;
      var sessionScore = score;
      var sessionLoop = false;
      PlaybackScoreSource? sessionNotation;
      String? scoreRevision;
      TrainingPlan? plan;
      if (scorePath != null) {
        if (score != null) {
          throw const AudioBackendException('请选择一个谱例来源。');
        }
        final scoreFile = File(scorePath);
        final document = await _loadScore(scoreFile);
        if (_disposed) return false;
        final track = document.track(scoreTrackId);
        sessionScore = track.score;
        sessionNotation = await _readTakeNotation(scoreFile, document, track);
      } else if (scoreTrackId != null) {
        throw const AudioBackendException('指定练习声部需要提供谱例文件。');
      }
      if (history != null) {
        await _history.ensureAudio(history, allowDownload: canSyncRecordings);
        if (_disposed) return false;
        final parameters = await _history.loadParameters(history);
        settings = parameters.settings;
        practiceStart = parameters.practiceStartMs;
        if (_permitted(WorkspaceFeature.score)) {
          sessionScore = parameters.score;
          sessionLoop = parameters.loopScore;
          sessionNotation = parameters.notation;
          if (sessionNotation == null && sessionScore != null) {
            sessionNotation = await _recoverHistoryNotation(
              history,
              sessionScore,
            );
          }
        }
      }
      if (live) {
        if (_practiceSelectionLoad case final loading?) await loading;
        if (_disposed) return false;
        if ((_practiceProject, _practiceItem) case (
          final project?,
          final item?,
        ) when sessionScore == null && _permitted(WorkspaceFeature.score)) {
          final selection = await practiceLog.scoreSelection(project, item);
          if (selection != null) {
            final loaded = await _loadPracticeScore(selection);
            sessionScore = loaded.score;
            sessionNotation = loaded.notation;
          }
          if (_disposed) return false;
        }
        if (sessionScore != null) {
          scoreRevision = _practiceFingerprint(
            jsonEncode([sessionNotation?.trackIndex, sessionScore.toJson()]),
          );
        }
        final scheduled = _configuredPlan;
        if (scheduled?.taskId != null) {
          if (scheduled!.scoreRevision != null &&
              scoreRevision != scheduled.scoreRevision) {
            throw const AudioBackendException('谱面已变更，请重新生成包含小节范围的任务。');
          }
          if (sessionScore != null) {
            sessionScore = sessionScore.repeatAtFixedTempo(
              settings,
              minutes: scheduled.dailyMinutes,
              firstBar: scheduled.firstBar,
              lastBar: scheduled.lastBar,
            );
            if (scheduled.firstBar != null) sessionNotation = null;
          }
        }
        practiceStart = settings.beatDurationMs * settings.beatsPerBar;
        plan = _training.plan(settings, practiceStart);
        settings = plan?.settings ?? settings;
        sessionLoop =
            sessionScore != null &&
            allowScoreLoop &&
            _scoreLoopEnabled &&
            scheduled?.taskId == null;
      }
      if (sessionScore != null) {
        settings = sessionLoop
            ? sessionScore.loopSettings(settings, practiceStart)
            : settings.copyWith(
                tempoChanges: sessionScore.tempoChangesFor(
                  settings,
                  practiceStart,
                ),
              );
      }
      final configured = _configuredPlan;
      if (assessmentGoal == null &&
          nextSource == InputSource.liveCapture &&
          configured?.assessment == true &&
          configured!.covers(DateTime.now())) {
        assessmentGoal = configured.accuracyGoal;
      }
      if (assessmentGoal != null && settings.tempoChanges.isNotEmpty) {
        throw const AudioBackendException('标准测评需要从头到尾保持相同速度。');
      }
      final analyzer = RhythmAnalyzer(
        settings: settings,
        practiceStartMs: practiceStart,
        score: sessionScore,
        loopScore: sessionLoop,
      );
      if (live) {
        final device = selectedDevice.value;
        if (device == null || !_devices.value.contains(device)) {
          throw AudioBackendException(_deviceError ?? '请选择可用的音频输入设备。');
        }
        if (transport != null) {
          await _openEngine();
          attempted = true;
          if (_bridge case final NativeBridge bridge) {
            bridge.setTempoTimeline(settings, endMs: plan?.endMs);
          }
          _startingLiveIssues = [];
          transport!.control(
            4,
            settings.beatDurationMs * activeSampleRate / 1000,
          );
          transport!.control(5, settings.beatsPerBar.toDouble());
          transport!.control(2, metronomeOn.value ? 1 : 0);
          try {
            _temporaryDirectory ??= await Directory.systemTemp.createTemp(
              'beatpeck-',
            );
            newPath =
                '${_temporaryDirectory!.path}/take-${DateTime.now().microsecondsSinceEpoch}.wav';
          } on FileSystemException catch (error) {
            final bridge = _bridge;
            if (bridge is! LiveTakeTimeline) rethrow;
            _captureOriginMs = (bridge as LiveTakeTimeline).anchorTimeline();
            _startingLiveIssues!.add(
              LiveAudioIssue(
                LiveAudioIssueKind.recordingFailed,
                '无法创建临时录音目录：${_messageFor(error)}',
              ),
            );
          }
          if (newPath != null) {
            _captureOriginMs = await transport!.beginRecording(newPath);
          }
        } else {
          _captureOriginMs = 0;
        }
        attempted = true;
        await _bridge.startCapture(device);
      } else {
        _startingFileAnalysis = true;
        _changed();
        final path = history?.audio.path ?? filePath ?? selectedFilePath.value;
        if (path == null) throw const AudioBackendException('请先选择音频文件。');
        if (_disposed) return false;
        await transport?.closeEngine();
        _playbackLoaded = false;
        if (history != null &&
            RecordingFormat.fromPath(path)?.compressed == true) {
          decodedPath = await _decodeRecording(path);
        }
        attempted = true;
        await _bridge.startFileAnalysis(decodedPath ?? path);
        newPath = path;
        _captureOriginMs = 0;
      }
      if (_disposed) {
        await _bridge.stopCapture();
        return false;
      }
      final oldPath = takePath;
      final oldDecodedPath = _decodedTakePath;
      _decodedTakePath = decodedPath;
      inputSource.value = nextSource;
      if (!live) selectedFilePath.value = newPath;
      analysisComplete.value = false;
      practiceStartMs = practiceStart;
      takeSettings = settings;
      _historyScoringEndMs = sessionScore == null ? null : history?.durationMs;
      _trainingPlan = plan;
      _trainingCompletion = null;
      _rhythm = analyzer;
      _takeScoreSession = sessionScore == null ? null : Object();
      takeFromHistory = history != null;
      _takeNotation = sessionNotation;
      _takeScoreRevision = scoreRevision;
      _takeInitialPlaybackMs = initialPlaybackMs;
      waveform.clear();
      hasTake = false;
      unsaved = false;
      detectionIncomplete = false;
      recordingIncomplete = false;
      previewIncomplete = false;
      takeImported = !live;
      _takeProject = live && !usesSimulatedInput ? _practiceProject : null;
      _takeItem = _takeProject == null ? null : _practiceItem;
      _takeAssessmentGoal = assessmentGoal;
      final configuredPlan = _configuredPlan;
      _takePlanSnapshot =
          _takeProject != null &&
              (assessmentGoal == null || configuredPlan?.taskId != null) &&
              configuredPlan?.covers(DateTime.now()) == true
          ? configuredPlan
          : null;
      _takeInputConfiguration = _takeProject == null
          ? null
          : _practiceFingerprint(_calibrationKey);
      _takeMethod = _takeProject == null
          ? null
          : plan?.rule.mode == TrainingMode.ramp
          ? PracticeMethod.ramp
          : silenceOn && metronomeOn.value
          ? PracticeMethod.silent
          : PracticeMethod.steady;
      takePath = newPath;
      savedPath = history?.audio.path;
      elapsedMs = 0;
      playbackMs = 0;
      combo = 0;
      originalEvents = const [];
      analysisEvents = const [];
      originalStatistics = const TimingStatistics.empty();
      analysisStatistics.value = null;
      analysisDirty = false;
      showAnalysis = false;
      _playbackLoaded = false;
      _publishResults();
      displaySettings.value = takeSettings!;
      state = live ? SessionState.countIn : SessionState.recording;
      isCapturing.value = true;
      final liveIssues = _startingLiveIssues;
      _startingLiveIssues = null;
      if (liveIssues != null) {
        for (final issue in liveIssues) {
          _onLiveIssue(issue);
        }
      }
      _listenOnsets();
      _syncControls();
      if (oldPath != newPath) _deleteTemporary(oldPath);
      _deleteTemporary(oldDecodedPath);
      return true;
    } catch (e) {
      if (attempted) {
        try {
          await _bridge.stopCapture();
        } catch (_) {}
      }
      if (nextSource == InputSource.liveCapture) _deleteTemporary(newPath);
      _deleteTemporary(decodedPath);
      if (!_disposed) {
        errorMessage.value = history == null
            ? _messageFor(e)
            : '无法加载历史录音：${_messageFor(e)}';
        isCapturing.value = false;
      }
      return false;
    } finally {
      _startingLiveIssues = null;
      _startingFileAnalysis = false;
      if (!_disposed) {
        isBusy.value = false;
        _syncControls();
        _changed();
      }
    }
  }

  RhythmScoreTrack _practiceScoreTrack(
    RhythmScoreDocument document,
    PracticeScoreSelection selection,
  ) {
    if (document.tracks.length == 1 && selection.trackIndex == 0) {
      return document.tracks.single;
    }
    final name = scoreDisplayText(selection.trackName ?? '');
    final indexed =
        document.tracks
            .where((track) => track.notationTrackIndex == selection.trackIndex)
            .firstOrNull ??
        document.tracks.elementAtOrNull(selection.trackIndex);
    if (indexed != null &&
        (name.isEmpty || scoreDisplayText(indexed.name) == name)) {
      return indexed;
    }
    final matching = document.tracks
        .where((track) => scoreDisplayText(track.name) == name)
        .toList(growable: false);
    if (matching.length == 1) return matching.single;
    throw const FormatException('无法匹配练习谱例的轨道，请在谱例页重新选择。');
  }

  Future<PlaybackScoreSource?> _readTakeNotation(
    File file,
    RhythmScoreDocument document,
    RhythmScoreTrack track, {
    ScoreNotation notation = ScoreNotation.combined,
  }) async {
    final index = track.notationTrackIndex ?? document.tracks.indexOf(track);
    final prepared = await PreparedGuitarProScore.open(file);
    return readPlaybackScoreSource(
      file,
      index,
      notation: notation,
      engraving: prepared?.engraving(index, notation, writtenTempo: false),
    );
  }

  Future<({RhythmScore score, PlaybackScoreSource? notation})>
  _loadPracticeScore(PracticeScoreSelection selection) async {
    final file = selection.file;
    final document = await _loadScore(file);
    final track = _practiceScoreTrack(document, selection);
    return (
      score: track.score,
      notation: await _readTakeNotation(
        file,
        document,
        track,
        notation: selection.notation,
      ),
    );
  }

  Future<PlaybackScoreSource?> _recoverHistoryNotation(
    RecordingEntry history,
    RhythmScore score,
  ) async {
    final projectId = history.practiceProjectId;
    final itemId = history.practiceItemId;
    if (projectId == null || itemId == null) return null;
    try {
      final project = (await practiceLog.projects())
          .where((entry) => entry.id == projectId)
          .firstOrNull;
      if (project == null) return null;
      final item = (await practiceLog.items(
        project,
      )).where((entry) => entry.id == itemId).firstOrNull;
      if (item == null) return null;
      final selection = await practiceLog.scoreSelection(project, item);
      if (selection == null) return null;
      final loaded = await _loadPracticeScore(selection);
      if (jsonEncode(loaded.score.toJson()) != jsonEncode(score.toJson())) {
        return null;
      }
      return loaded.notation;
    } catch (_) {
      // The history snapshot remains usable when the current library is absent.
      return null;
    }
  }

  Future<void> stop() => _stopOperation ??= _stop().whenComplete(() {
    _stopOperation = null;
  });

  Future<void> _stop() async {
    if (_disposed || isBusy.value) return;
    if (state == SessionState.calibration) {
      await finishCalibration();
      return;
    }
    if (!isCapturing.value) {
      pause();
      return;
    }
    isBusy.value = true;
    try {
      await _bridge.stopCapture();
    } catch (e) {
      detectionIncomplete = true;
      errorMessage.value = '检测结果不完整：${_messageFor(e)}';
    } finally {
      await _completionSub?.cancel();
      _completionSub = null;
      if (!_disposed) {
        elapsedMs = math.min(
          _trainingPlan?.endMs ?? double.infinity,
          math.max(elapsedMs, waveform.durationSeconds * 1000),
        );
        if (!detectionIncomplete) {
          _rhythm.finish(
            math.min(elapsedMs, _historyScoringEndMs ?? elapsedMs),
          );
        } else {
          _rhythm.trimScoreLoop(
            math.min(elapsedMs, _historyScoringEndMs ?? elapsedMs),
          );
        }
        originalEvents = _rhythm.allOnsets;
        originalStatistics = _rhythm.statistics;
        hasTake = true;
        if (recordingIncomplete) {
          _deleteTemporary(takePath);
          takePath = null;
        }
        unsaved = !takeImported && !recordingIncomplete;
        state = SessionState.review;
        _publishResults();
        isCapturing.value = false;
        _syncControls();
        final endedAt = DateTime.now();
        RecordingEntry? archived;
        if ((historyEnabled || autoSyncRecordings) &&
            !takeImported &&
            !detectionIncomplete &&
            hasTakeAudio) {
          archived = await _archiveTake(endedAt);
        }
        if (_takeProject case final project?) {
          await _recordPractice(project, endedAt, archived?.id);
        }
        if (!_disposed &&
            monitorOn &&
            inputSource.value == InputSource.fileImport) {
          try {
            await _openEngine();
          } catch (e) {
            if (!_disposed) errorMessage.value = _messageFor(e);
          }
        }
        if (!_disposed) {
          isBusy.value = false;
          if (_takeInitialPlaybackMs case final position?) {
            _takeInitialPlaybackMs = null;
            seek(position);
          }
          _changed();
        }
      }
    }
  }

  Future<void> _recordPractice(
    PracticeProject project,
    DateTime endedAt,
    String? recordingId,
  ) async {
    final durationMs = elapsedMs - practiceStartMs;
    if (!durationMs.isFinite || durationMs <= 0) return;
    final settings = takeSettings!;
    try {
      final session = PracticeSession(
        endedAt: endedAt,
        recordingId: recordingId,
        durationMs: durationMs,
        settings: settings,
        currentBpm: project.currentBpm,
        targetBpm: project.targetBpm,
        timing: detectionIncomplete ? null : originalStatistics,
        timingByBpm: detectionIncomplete
            ? const {}
            : PracticeTimingBreakdown.byTempo(settings, originalEvents),
        scoringTrace: detectionIncomplete
            ? null
            : PracticeScoringTrace(
                scoreMode: takeScoreTimeline != null,
                scoreRevision: _takeScoreRevision,
                inputConfiguration: _takeInputConfiguration,
                assessmentGoal: settings.tempoChanges.isEmpty
                    ? _takeAssessmentGoal
                    : null,
                clickBeats: switch (_bridge) {
                  final NativeBridge bridge
                      when _takeMethod == PracticeMethod.silent =>
                    bridge.takeClickBeats,
                  _ => const [],
                },
                events: [
                  for (final event in originalEvents)
                    if (!event.isMerged)
                      PracticeScoringEvent.fromOnset(
                        event,
                        scorePosition: locateScoreBeat(
                          takeScore,
                          settings,
                          event.targetTimestampMs,
                          firstBar: _takePlanSnapshot?.firstBar ?? 1,
                        ),
                      ),
                ],
              ),
        planSnapshot: _takePlanSnapshot,
        itemId: _takeItem?.id,
        method: _takeMethod,
      );
      await practiceLog.record(project, session);
      if (!_disposed && cloud != null && _permitted(WorkspaceFeature.history)) {
        unawaited(
          cloud!.record(project.scopeName(_takeItem), session).catchError((
            Object _,
          ) {
            if (!_disposed) errorMessage.value = '练习明细已保存到云端，摘要同步失败，请打开练习历史重试。';
          }),
        );
      }
    } catch (error) {
      if (!_disposed) errorMessage.value = '练习统计保存失败：$error';
    }
  }

  Future<RecordingEntry?> _archiveTake(DateTime endedAt) async {
    final path = takePath!;
    try {
      final entry = await _history.save(
        audio: File(path),
        recordedAt: endedAt,
        durationMs: elapsedMs,
        settings: takeSettings!,
        practiceStartMs: practiceStartMs,
        statistics: originalStatistics,
        format: recordingFormat,
        cloudOnly: !historyEnabled,
        score: takeScore,
        loopScore: takeLoopsScore,
        notation: _takeNotation,
        practiceProjectId: _takeProject?.id,
        practiceItemId: _takeItem?.id,
        practiceLabel: _takeProject?.scopeName(_takeItem),
      );
      if (_disposed) return entry;
      if (!historyEnabled) {
        historyRevision.value++;
        return entry;
      }
      takePath = entry.audio.path;
      savedPath = takePath;
      unsaved = false;
      _deleteTemporary(path);
      historyRevision.value++;
      if (autoSyncRecordings) {
        unawaited(
          _history.sync(entry).catchError((Object _) {
            if (!_disposed) errorMessage.value = '录音已保存在本机，刷新历史可重试同步。';
          }),
        );
      }
      return entry;
    } catch (error) {
      if (!_disposed) errorMessage.value = '历史记录保存失败，当前片段已保留：$error';
      return null;
    }
  }

  Future<List<RecordingEntry>> listHistory() =>
      _history.list(includeCloud: canSyncRecordings, allowOffline: true);

  void setHistoryEnabled(bool enabled) {
    if (settingsLocked || historyEnabled == enabled) {
      return;
    }
    historyEnabled = enabled;
    historyRevision.value++;
    _queuePreferencesWrite();
    _changed();
  }

  void setAutoSyncRecordings(bool enabled) {
    if (settingsLocked ||
        (enabled && !canSyncRecordings) ||
        _autoSyncRecordings == enabled) {
      return;
    }
    _autoSyncRecordings = enabled;
    historyRevision.value++;
    _queuePreferencesWrite();
    _changed();
  }

  void setRecordingFormat(RecordingFormat format) {
    if (settingsLocked || format == _recordingFormat) return;
    _recordingFormat = format;
    _queuePreferencesWrite();
    _changed();
  }

  void updateDetectionGate({bool? enabled, double? db}) {
    if (settingsLocked || (db != null && !db.isFinite)) return;
    final nextEnabled = enabled ?? _detectionGateEnabled;
    final nextDb =
        db?.clamp(minDetectionGateDb, maxDetectionGateDb) ?? _detectionGateDb;
    if (nextEnabled == _detectionGateEnabled && nextDb == _detectionGateDb) {
      return;
    }
    _detectionGateEnabled = nextEnabled;
    _detectionGateDb = nextDb;
    _syncDetectionGate();
    _queuePreferencesWrite();
    _changed();
  }

  void _syncDetectionGate() {
    final bridge = _bridge;
    if (bridge is NativeBridge) {
      bridge.detectionGateDb = _detectionGateEnabled ? _detectionGateDb : null;
    }
  }

  Future<bool> loadHistory(RecordingEntry entry) =>
      _start(source: InputSource.fileImport, history: entry);

  Future<bool> loadHistoryAt(RecordingEntry entry, double positionMs) => _start(
    source: InputSource.fileImport,
    history: entry,
    initialPlaybackMs: positionMs,
  );

  void updateMetronome({
    double? bpm,
    Subdivision? subdivision,
    double? toleranceMs,
    double? calibrationMs,
    int? beatsPerBar,
    int? beatUnit,
  }) {
    if (settingsLocked) return;
    metronome.value = metronome.value.copyWith(
      bpm: bpm,
      subdivision: subdivision,
      toleranceMs: toleranceMs,
      calibrationMs: calibrationMs,
      beatsPerBar: beatsPerBar,
      beatUnit: beatUnit,
    );
    if (calibrationMs != null) {
      _calibrationByConfiguration[_calibrationKey] =
          metronome.value.calibrationMs;
    }
    _queuePreferencesWrite();
  }

  void _queuePreferencesWrite() {
    if (_persistPreferences) {
      _preferencesWrite = _preferencesWrite.then((_) => _savePreferences());
    }
  }

  void _onSettingsChanged() {
    if (_disposed) return;
    if (hasTake) {
      analysisDirty = true;
    } else if (!isCapturing.value) {
      displaySettings.value = metronome.value;
    }
    _syncControls();
    _changed();
  }

  void reanalyze() {
    if (!hasTake || settingsLocked) return;
    final current = metronome.value;
    final original = takeSettings;
    final settings =
        original != null &&
            (takeScore != null || original.tempoChanges.isNotEmpty)
        ? original.copyWith(
            subdivision: current.subdivision,
            toleranceMs: current.toleranceMs,
            calibrationMs: current.calibrationMs,
          )
        : current;
    final analyzer = _rhythm.rescored(settings);
    analysisSettings = settings;
    analysisEvents = analyzer.allOnsets;
    analysisStatistics.value = analyzer.statistics;
    analysisDirty = false;
    if (showAnalysis) selectAnalysis(true);
    _changed();
  }

  void selectAnalysis(bool value) {
    showAnalysis = value && analysisStatistics.value != null;
    allOnsets.value = showAnalysis ? analysisEvents : originalEvents;
    displaySettings.value = showAnalysis
        ? analysisSettings!
        : takeSettings ?? metronome.value;
    _changed();
  }

  void _listenOnsets() {
    _completionSub ??= _bridge.completionStream().listen((_) {
      if (_disposed || !isCapturing.value) return;
      analysisComplete.value = true;
      unawaited(stop());
    });
    _onsetSub ??= _bridge.onsetStream().listen(
      (event) {
        if (_disposed) return;
        if (state == SessionState.calibration) {
          if (calibrationResult == null) {
            calibrationOnsets.add(event.timestampMs - _calibrationOriginMs);
          }
          return;
        }
        if (!isCapturing.value) return;
        final raw = event.timestampMs - _captureOriginMs;
        if (raw < (_rhythm.score == null ? practiceStartMs : 0) ||
            raw >=
                (_trainingPlan?.endMs ??
                    _historyScoringEndMs ??
                    double.infinity)) {
          return;
        }
        _rhythm.processOnset(raw);
        if (!takeImported) _scheduleResultsPublication();
      },
      onError: (Object error) {
        if (_disposed) return;
        if (isCapturing.value) detectionIncomplete = true;
        errorMessage.value =
            '${isCapturing.value ? '检测结果不完整：' : ''}${_messageFor(error)}';
        unawaited(_recoverEngine());
      },
    );
  }

  void _onAnalyzedThrough() {
    if (_disposed ||
        !isCapturing.value ||
        takeImported ||
        detectionIncomplete) {
      return;
    }
    final through = _analysisProgress?.value;
    if (through == null || !through.isFinite) return;
    final raw = through - _captureOriginMs;
    if (raw < 0) return;
    final end = _trainingPlan?.endMs ?? double.infinity;
    if (_rhythm.advanceAnalysis(math.min(raw, end))) {
      _scheduleResultsPublication();
    }
  }

  void _scheduleResultsPublication() {
    if (_resultsScheduled) return;
    _resultsScheduled = true;
    scheduleMicrotask(() {
      if (!_disposed && _resultsScheduled) _publishResults();
    });
  }

  void _onLiveIssue(LiveAudioIssue issue) {
    if (_disposed) return;
    final startingIssues = _startingLiveIssues;
    if (startingIssues != null) {
      startingIssues.add(issue);
      return;
    }

    final capturing = isCapturing.value;
    final calibrating =
        state == SessionState.calibration && calibrationResult == null;
    switch (issue.kind) {
      case LiveAudioIssueKind.previewDropped:
        if (!capturing) return;
        previewIncomplete = true;
      case LiveAudioIssueKind.recordingFailed:
        if (!capturing) return;
        recordingIncomplete = true;
      case LiveAudioIssueKind.detectionIncomplete:
        if (!capturing && !calibrating) return;
        if (capturing) detectionIncomplete = true;
        if (calibrating) _calibrationIncomplete = true;
      case LiveAudioIssueKind.deviceFailed:
        if (capturing) detectionIncomplete = true;
        if (calibrating) _calibrationIncomplete = true;
        scheduleMicrotask(() {
          if (!_disposed) unawaited(_recoverEngine());
        });
      case LiveAudioIssueKind.effectBypassed:
        _vst3Error = issue.message;
    }
    errorMessage.value = issue.message;
    _changed();
  }

  Future<void> _recoverEngine() async {
    await stop();
    if (_disposed) return;
    try {
      await transport?.closeEngine();
    } catch (_) {}
    _playbackLoaded = false;
    _changed();
  }

  void _onAudioChunk() {
    if (_disposed || !isCapturing.value || state == SessionState.calibration) {
      return;
    }
    final chunk = _bridge.audioChunk.value;
    if (chunk == null) return;
    final frames = chunk.samples.length ~/ chunk.channels;
    final end = chunk.timestampMs - _captureOriginMs;
    if (end < 0) return;
    final first = end - (frames - 1) * 1000 / chunk.sampleRate;
    final skip = first < 0
        ? (-first * chunk.sampleRate / 1000).ceil().clamp(0, frames)
        : 0;
    if (skip >= frames) return;
    waveform.add(
      AudioChunk(
        chunk.samples.sublist(skip * chunk.channels),
        chunk.channels,
        chunk.sampleRate,
        end,
      ),
    );
    elapsedMs = math.max(elapsedMs, end + 1000 / chunk.sampleRate);
    _rhythm.advanceScoreLoop(elapsedMs);
    if (state == SessionState.countIn && elapsedMs >= practiceStartMs) {
      state = SessionState.recording;
    }
    if (transport == null) _checkTrainingEnd();
    _changed();
  }

  void _publishResults() {
    _resultsScheduled = false;
    recentOnsets.value = _rhythm.recentOnsets;
    allOnsets.value = _rhythm.allOnsets;
    statistics.value = _rhythm.statistics;
    combo = _rhythm.combo;
    _changed();
  }

  void _onClock() {
    if (_disposed) return;
    if (state == SessionState.calibration) {
      if (calibrationResult != null) return;
      calibrationElapsedMs = math.max(
        0,
        transport!.streamTimeMs.value - _calibrationOriginMs,
      );
      if (calibrationElapsedMs >= 2400 + 32 * 600 + 250 &&
          calibrationResult == null &&
          !_finishingCalibration) {
        unawaited(finishCalibration());
      }
    } else if (isCapturing.value &&
        inputSource.value == InputSource.liveCapture) {
      elapsedMs = math.max(
        elapsedMs,
        transport!.streamTimeMs.value - _captureOriginMs,
      );
      _rhythm.advanceScoreLoop(elapsedMs);
      if (elapsedMs >= practiceStartMs) state = SessionState.recording;
      _checkTrainingEnd();
    }
    _changed();
  }

  void _checkTrainingEnd() {
    final plan = _trainingPlan;
    if (plan == null || isBusy.value || elapsedMs < plan.endMs) return;
    _trainingCompletion = plan.completion;
    unawaited(stop());
  }

  void _onPlaybackClock() {
    if (_disposed || state != SessionState.playback) return;
    playbackMs = transport!.playbackTimeMs.value;
    _restoreCombo();
    _changed();
  }

  void _restoreCombo() {
    int lo = 0, hi = originalEvents.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (originalEvents[mid].rawTimestampMs <= playbackMs) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    combo = lo == 0 ? 0 : originalEvents[lo - 1].combo;
  }

  void _onPlayingChanged() {
    if (_disposed) return;
    if (state == SessionState.playback && transport?.playing.value == false) {
      state = SessionState.paused;
      _syncControls();
      _changed();
    }
  }

  Future<void> play() async {
    if (!hasTakeAudio || settingsLocked || transport == null) {
      return;
    }
    _stopStandaloneMetronome();
    isBusy.value = true;
    try {
      await _openEngine();
      if (!_playbackLoaded) {
        final path = takePath!;
        if (!takeImported &&
            RecordingFormat.fromPath(path)?.compressed == true) {
          _decodedTakePath ??= await _decodeRecording(path);
        }
        await transport!.loadPlayback(_decodedTakePath ?? path);
        _playbackLoaded = true;
      }
      if (_bridge case final NativeBridge bridge) {
        bridge.setTempoTimeline(takeSettings ?? metronome.value);
      }
      if (playbackMs >= elapsedMs) {
        playbackMs = 0;
        combo = 0;
      }
      transport!.seek(playbackMs);
      state = SessionState.playback;
      _syncControls();
      transport!.control(6, 1);
      _changed();
    } catch (e) {
      errorMessage.value = _messageFor(e);
      _changed();
    } finally {
      if (!_disposed) {
        isBusy.value = false;
        _changed();
      }
    }
  }

  void pause() {
    transport?.control(6, 0);
    if (state == SessionState.playback) state = SessionState.paused;
    _syncControls();
    _changed();
  }

  void seek(double ms) {
    if (!hasTakeAudio || settingsLocked) return;
    playbackMs = ms.clamp(0, elapsedMs);
    transport?.seek(playbackMs);
    _restoreCombo();
    _changed();
  }

  Future<bool> save({String? path}) async {
    if (!hasTakeAudio ||
        isCapturing.value ||
        state == SessionState.calibration) {
      return false;
    }
    if (_saving) return false;
    _saving = true;
    final wasBusy = isBusy.value;
    isBusy.value = true;
    try {
      final format = recordingFormat;
      path ??= chooseSavePath != null
          ? await chooseSavePath!()
          : (await getSaveLocation(
              suggestedName: format.namedRecording(DateTime.now()),
              acceptedTypeGroups: [
                XTypeGroup(
                  label: format.label,
                  extensions: [format.extension],
                  uniformTypeIdentifiers: [format.uniformTypeIdentifier],
                ),
              ],
            ))?.path;
      if (path == null) return false;
      final pathFormat = RecordingFormat.fromPath(path);
      if (pathFormat != format) {
        if (pathFormat != null) {
          path = path.substring(
            0,
            path.length - pathFormat.extension.length - 1,
          );
        }
        path = '$path.${format.extension}';
      }
      final source = File(takePath!);
      if (source.absolute.path.toLowerCase() ==
          File(path).absolute.path.toLowerCase()) {
        throw const AudioBackendException('请选择其他文件名，不能覆盖当前片段的源文件。');
      }
      await _exportRecording(source, File(path), format);
      savedPath = path;
      unsaved = false;
      _changed();
      return true;
    } catch (e) {
      errorMessage.value = '保存失败，当前片段已保留：${_messageFor(e)}';
      _changed();
      return false;
    } finally {
      _saving = false;
      if (!_disposed) {
        isBusy.value = wasBusy;
        _changed();
      }
    }
  }

  Future<void> _exportRecording(
    File source,
    File destination,
    RecordingFormat format,
  ) async {
    final sourceFormat = RecordingFormat.fromPath(source.path);
    if (!_vst3Enabled && sourceFormat == format) {
      await source.copy(destination.path);
      return;
    }
    final staging = await Directory.systemTemp.createTemp('beatpeck-export-');
    try {
      final output = File.fromUri(staging.uri.resolve(format.fileName));
      var input = _decodedTakePath == null ? source : File(_decodedTakePath!);
      if (takeImported && _decodedTakePath == null && Platform.isMacOS) {
        // The open panel grants access to the app, not its encoder process.
        final stagedSource = File.fromUri(staging.uri.resolve('source'));
        input = await source.copy(stagedSource.path);
      }
      if (_vst3Enabled || sourceFormat == null) {
        final bridge = _bridge;
        if (bridge is! NativeBridge) {
          throw const AudioBackendException('导出引擎不可用');
        }
        if (_vst3Enabled &&
            sourceFormat?.compressed == true &&
            _decodedTakePath == null) {
          input = await transcodeRecording(
            input,
            File.fromUri(staging.uri.resolve('decoded.wav')),
            RecordingFormat.wav,
          );
        }
        final rendered = File.fromUri(staging.uri.resolve('rendered.wav'));
        await bridge.exportWav(input.path, rendered.path);
        input = rendered;
      }
      if (RecordingFormat.fromPath(input.path) != format) {
        input = await transcodeRecording(input, output, format);
      }
      await input.copy(destination.path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  // Decode the container edit list before reusing the recording's timing grid.
  Future<String> _decodeRecording(String path) async {
    final temporary = _temporaryDirectory ??= await Directory.systemTemp
        .createTemp('beatpeck-');
    final decoded = File.fromUri(
      temporary.uri.resolve('decoded-${newLocalId()}.wav'),
    );
    try {
      await transcodeRecording(File(path), decoded, RecordingFormat.wav);
      return decoded.path;
    } catch (_) {
      _deleteTemporary(decoded.path);
      rethrow;
    }
  }

  void _deleteTemporary(String? path) {
    if (path != null &&
        _temporaryDirectory != null &&
        File(path).parent.path == _temporaryDirectory!.path) {
      unawaited(File(path).delete().catchError((Object _) => File(path)));
    }
  }

  void discard() {
    if (settingsLocked) return;
    pause();
    _deleteTemporary(takePath);
    _deleteTemporary(_decodedTakePath);
    _decodedTakePath = null;
    hasTake = false;
    unsaved = false;
    detectionIncomplete = false;
    recordingIncomplete = false;
    previewIncomplete = false;
    takePath = null;
    savedPath = null;
    takeSettings = null;
    _takeScoreSession = null;
    takeFromHistory = false;
    _takeNotation = null;
    _historyScoringEndMs = null;
    _trainingPlan = null;
    _trainingCompletion = null;
    takeImported = false;
    analysisComplete.value = false;
    originalEvents = const [];
    analysisEvents = const [];
    originalStatistics = const TimingStatistics.empty();
    analysisDirty = false;
    showAnalysis = false;
    allOnsets.value = [];
    recentOnsets.value = [];
    statistics.value = const TimingStatistics.empty();
    analysisStatistics.value = null;
    waveform.clear();
    combo = 0;
    elapsedMs = 0;
    playbackMs = 0;
    practiceStartMs = 0;
    displaySettings.value = metronome.value;
    state = SessionState.idle;
    _playbackLoaded = false;
    _changed();
  }

  Future<void> startCalibration() async {
    if (settingsLocked || transport == null) return;
    _stopStandaloneMetronome();
    pause();
    _savedPlaybackMs = playbackMs;
    calibrationResult = null;
    calibrationOnsets.clear();
    calibrationElapsedMs = 0;
    _calibrationIncomplete = false;
    isBusy.value = true;
    var captureAttempted = false;
    try {
      await _openEngine();
      transport!.control(4, 600.0 * activeSampleRate / 1000);
      transport!.control(5, 4);
      transport!.control(2, metronomeOn.value ? 1 : 0);
      _calibrationOriginMs = transport!.streamTimeMs.value;
      // Read actual stream frame, rather than the previous UI refresh time.
      final bridge = _bridge;
      if (bridge is LiveTakeTimeline) {
        _calibrationOriginMs = (bridge as LiveTakeTimeline).anchorTimeline();
      } else {
        transport!.control(9, _calibrationOriginMs * activeSampleRate / 1000);
      }
      state = SessionState.calibration;
      captureAttempted = true;
      await _bridge.startCapture(selectedDevice.value!);
      _listenOnsets();
      _syncControls();
    } catch (e) {
      if (captureAttempted) {
        try {
          await _bridge.stopCapture();
        } catch (_) {}
      }
      errorMessage.value = _messageFor(e);
      state = hasTake ? SessionState.review : SessionState.idle;
    } finally {
      isBusy.value = false;
      _changed();
    }
  }

  Future<void> finishCalibration() async {
    if (state != SessionState.calibration || _finishingCalibration) return;
    _finishingCalibration = true;
    try {
      await _bridge.stopCapture();
      await _completionSub?.cancel();
      _completionSub = null;
      calibrationResult = _calibrationIncomplete
          ? const CalibrationResult()
          : Calibration.estimate(calibrationOnsets);
    } catch (e) {
      errorMessage.value = _messageFor(e);
      calibrationResult = const CalibrationResult();
    } finally {
      _finishingCalibration = false;
      transport?.control(2, 0);
      _changed();
    }
  }

  Future<void> closeCalibration({bool apply = false}) async {
    if (state != SessionState.calibration) return;
    if (calibrationResult == null) await finishCalibration();
    final result = calibrationResult;
    state = hasTake ? SessionState.review : SessionState.idle;
    playbackMs = _savedPlaybackMs;
    if (apply && result?.offsetMs != null) {
      updateMetronome(calibrationMs: result!.offsetMs);
    }
    _syncControls();
    _changed();
  }

  void _loadPreferences() {
    try {
      _autoSyncRecordings =
          _preferences.text('$_accountBucket/autoSyncRecordings') == 'true';
      final preferences = _preferences.text('preferences');
      if (preferences == null) return;
      final data = jsonDecode(preferences) as Map<String, dynamic>;
      historyEnabled = data['autoSaveRecordings'] != false;
      _recordingFormat =
          RecordingFormat.fromName(data['recordingFormat']) ??
          RecordingFormat.aac;
      if (data['practiceProjectId'] case final String id when !offline) {
        _practiceSelectionLoad = _restorePracticeSelection(
          id,
          data['practiceItemId'] as String?,
        );
      }
      final audio = data['audioConfiguration'];
      if (audio is Map<String, dynamic>) _savedAudioConfiguration = audio;
      if (_bridge case final NativeBridge bridge when supportsVst3) {
        if (data['vst3States'] case final Map<String, dynamic> states) {
          for (final MapEntry(:key, :value) in states.entries) {
            if (value is! String) continue;
            try {
              _vst3States[key] = base64Decode(value);
            } on FormatException {
              _vst3Error = '无法读取保存的 VST3 参数。';
            }
          }
        }
        if (data['vst3Path'] case final String path when path.isNotEmpty) {
          _vst3Path = path;
          _vst3Enabled = data['vst3Enabled'] == true;
          bridge.vst3 = _vst3Enabled ? _vst3Configuration(path) : null;
        }
      }

      double? readNumber(String key, double min, double max) {
        final value = data[key];
        return value is num && value >= min && value <= max
            ? value.toDouble()
            : null;
      }

      _detectionGateEnabled = data['detectionGateEnabled'] == true;
      _detectionGateDb =
          readNumber(
            'detectionGateDb',
            minDetectionGateDb,
            maxDetectionGateDb,
          ) ??
          _detectionGateDb;
      _syncDetectionGate();

      final beatUnit = data['beatUnit'];
      metronome.value = metronome.value.copyWith(
        bpm: readNumber('bpm', 40, 220),
        subdivision: Subdivision.values
            .where((value) => value.name == data['subdivision'])
            .firstOrNull,
        toleranceMs: readNumber(
          'toleranceMs',
          2,
          MetronomeSettings.maxToleranceMs.toDouble(),
        ),
        beatsPerBar: readNumber('beatsPerBar', 2, 7)?.toInt(),
        beatUnit: beatUnit is int && const [2, 4, 8].contains(beatUnit)
            ? beatUnit
            : null,
      );
      metronomeOn.value = data['metronomeOn'] != false;
      flashOn = data['flashOn'] != false;
      randomSilenceOn = data['randomSilenceOn'] == true;
      silenceProbability =
          readNumber('silenceProbability', 0, 100)?.toInt() ?? 25;
      audibleBeatMask = readNumber('audibleBeatMask', 0, 127)?.toInt() ?? 0;
      allowSilentBar = data['allowSilentBar'] == true;
      fixedSilenceOn = data['fixedSilenceOn'] == true;
      if (fixedSilenceOn) randomSilenceOn = false;
      final savedBars = data['fixedBars'];
      if (savedBars is List) {
        final valid = [
          for (final row in savedBars.take(maxFixedBars))
            if (row is List && row.isNotEmpty && row.every((v) => v is bool))
              row.cast<bool>().take(7).toList(),
        ];
        if (valid.isNotEmpty) _fixedBars = valid;
      }
      _scoreLoopEnabled = data['scoreLoopEnabled'] == true;
      maxSilentBeats =
          readNumber(
            'maxSilentBeats',
            1,
            maxAllowedSilentBeats.toDouble(),
          )?.toInt() ??
          maxSilentBeats;
      _training = MetronomeTraining(
        mode:
            TrainingMode.values
                .where((v) => v.name == data['trainingMode'])
                .firstOrNull ??
            _training.mode,
        unit:
            TrainingUnit.values
                .where((v) => v.name == data['trainingUnit'])
                .firstOrNull ??
            _training.unit,
        seconds:
            readNumber('trainingSeconds', 1, 3600)?.toInt() ??
            _training.seconds,
        bars: readNumber('trainingBars', 1, 999)?.toInt() ?? _training.bars,
        step: readNumber('trainingStep', 1, 180)?.toInt() ?? _training.step,
        target:
            readNumber('trainingTarget', 40, 220)?.toInt() ?? _training.target,
      );
      playbackClickOn = data['playbackClickOn'] != false;
      monitorVolume = readNumber('monitorVolume', 0, 1) ?? monitorVolume;
      clickVolume = readNumber('clickVolume', 0, 1) ?? clickVolume;
      clickSound = MetronomeSound.values.firstWhere(
        (sound) => sound.name == data['clickSound'],
        orElse: () => MetronomeSound.classic,
      );
      clickPan = readNumber('clickPan', -1, 1) ?? 0;
      playbackVolume = readNumber('playbackVolume', 0, 1) ?? playbackVolume;

      final calibrations = data['calibrationByConfiguration'];
      if (calibrations is Map<String, dynamic>) {
        for (final MapEntry(:key, :value) in calibrations.entries) {
          if (value is num && value.isFinite && value.abs() <= 1000) {
            _calibrationByConfiguration[key] = value.toDouble();
          }
        }
      }
    } catch (e) {
      errorMessage.value = '无法读取设置：$e';
    }
  }

  Future<void> _savePreferences() async {
    try {
      if (_practiceSelectionLoad case final loading?) await loading;
      final settings = metronome.value;
      final data = jsonEncode({
        'calibrationByConfiguration': _calibrationByConfiguration,
        'autoSaveRecordings': historyEnabled,
        'recordingFormat': recordingFormat.name,
        'practiceProjectId': _practiceProject?.id,
        'practiceItemId': _practiceItem?.id,
        'detectionGateEnabled': _detectionGateEnabled,
        'detectionGateDb': _detectionGateDb,
        'audioConfiguration': _savedAudioConfiguration,
        'vst3Path': _vst3Path,
        'vst3Enabled': _vst3Enabled,
        'vst3States': _vst3States.map(
          (path, state) => MapEntry(path, base64Encode(state)),
        ),
        'bpm': settings.bpm,
        'subdivision': settings.subdivision.name,
        'toleranceMs': settings.toleranceMs,
        'beatsPerBar': settings.beatsPerBar,
        'beatUnit': settings.beatUnit,
        'metronomeOn': metronomeOn.value,
        'flashOn': flashOn,
        'randomSilenceOn': randomSilenceOn,
        'silenceProbability': silenceProbability,
        'audibleBeatMask': audibleBeatMask,
        'allowSilentBar': allowSilentBar,
        'fixedSilenceOn': fixedSilenceOn,
        'fixedBars': _fixedBars,
        'scoreLoopEnabled': _scoreLoopEnabled,
        'maxSilentBeats': maxSilentBeats,
        'trainingMode': _training.mode.name,
        'trainingUnit': _training.unit.name,
        'trainingSeconds': _training.seconds,
        'trainingBars': _training.bars,
        'trainingStep': _training.step,
        'trainingTarget': _training.target,
        'playbackClickOn': playbackClickOn,
        'monitorVolume': monitorVolume,
        'clickVolume': clickVolume,
        'clickSound': clickSound.name,
        'clickPan': clickPan,
        'playbackVolume': playbackVolume,
      });
      _preferences.writeText('preferences', data);
      _preferences.writeText(
        '$_accountBucket/autoSyncRecordings',
        _autoSyncRecordings.toString(),
      );
    } catch (e) {
      if (!_disposed) errorMessage.value = '设置未能保存：$e';
    }
  }

  String _messageFor(Object e) =>
      e is AudioBackendException ? e.message : '音频操作失败：$e';

  Future<void> prepareExit() async {
    await _finishVst3Editor();
    await _startOperation;
    if (isCapturing.value || isBusy.value) await stop();
  }

  Future<void> shutdown() async {
    await _finishVst3Editor();
    await _startOperation;
    await _stopOperation;
    if (isCapturing.value) await stop();
    if (state == SessionState.calibration) await closeCalibration();
    _stopStandaloneMetronome();
    pause();
    await transport?.closeEngine();
    await _preferencesWrite;
    await practiceLog.flushScoreViews();
    final temporary = _temporaryDirectory;
    if (temporary != null && await temporary.exists()) {
      try {
        await temporary.delete(recursive: true);
        _temporaryDirectory = null;
      } catch (_) {}
    }
  }

  Future<void> _finishVst3Editor() async {
    if (_vst3EditOperation case final Future<void> operation) {
      if (_bridge case final NativeBridge bridge) bridge.closeVst3Editor();
      await operation;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_bridge case final NativeBridge bridge) bridge.closeVst3Editor();
    _bridge.audioChunk.removeListener(_onAudioChunk);
    _analysisProgress?.removeListener(_onAnalyzedThrough);
    transport?.streamTimeMs.removeListener(_onClock);
    transport?.playbackTimeMs.removeListener(_onPlaybackClock);
    transport?.playing.removeListener(_onPlayingChanged);
    _onsetSub?.cancel();
    _completionSub?.cancel();
    _liveIssueSub?.cancel();
    unawaited(_bridge.stopCapture().catchError((Object _) {}));
    unawaited(
      transport?.closeEngine().catchError((Object _) {}) ?? Future.value(),
    );
    metronome.removeListener(_onSettingsChanged);
    for (final n in <ChangeNotifier>[
      inputSource,
      _devices,
      selectedDevice,
      selectedFilePath,
      isCapturing,
      isBusy,
      analysisComplete,
      historyRevision,
      errorMessage,
      metronomeOn,
      metronome,
      recentOnsets,
      allOnsets,
      statistics,
      analysisStatistics,
      displaySettings,
      waveform,
    ]) {
      n.dispose();
    }
    super.dispose();
  }
}

String _practiceFingerprint(String text) {
  var hash = 0x4bf29ce484222325;
  for (final unit in text.codeUnits) {
    hash = ((hash ^ unit) * 0x100000001b3) & 0x7fffffffffffffff;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}
