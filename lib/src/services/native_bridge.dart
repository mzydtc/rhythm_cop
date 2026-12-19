import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../models/metronome_settings.dart';
import 'package:flutter/foundation.dart';

import '../models/onset_event.dart';
import 'audio_backend.dart';
import 'session_backend.dart';

export 'audio_backend.dart' show AudioChunk;

typedef Vst3Configuration = ({String path, Uint8List? state});

// WASAPI often exposes separate "Microphone (Card)" and "Speakers (Card)"
// endpoints. Keep nested parentheses such as "Realtek(R) Audio" intact.
String? matchingAudioOutput(String device, Iterable<String> outputs) {
  final input = device.replaceFirst(RegExp(r'^\[[^\]]+\]\s*'), '').trim();
  String card(String name) {
    final normalized = name
        .trim()
        .toLowerCase()
        .replaceAll('（', '(')
        .replaceAll('）', ')');
    final start = normalized.indexOf('(');
    if (start > 0 && normalized.endsWith(')')) {
      return normalized.substring(start + 1, normalized.length - 1).trim();
    }
    return normalized;
  }

  final exact = outputs
      .where((name) => name.toLowerCase() == input.toLowerCase())
      .firstOrNull;
  if (exact != null) return exact;
  final key = card(input);
  if (key.isEmpty) return null;
  return outputs.where((name) => card(name) == key).firstOrNull;
}

class NativeBridge
    implements
        AudioBackend,
        SessionBackend,
        LiveAudioIssueSource,
        LiveAnalysisProgress,
        LiveTakeTimeline {
  NativeBridge({String? libraryPath}) : _libraryPath = libraryPath;

  static final NativeBridge instance = NativeBridge();
  static const _audioPermissions = MethodChannel('beatpeck/audio_permissions');
  static const _simulatedInputId = 0;
  static const _driverInputGap = 1;
  static const _previewDropped = 2;
  static const _analysisGap = 4;
  static const _deviceFailure = 8;
  static const _beatOutputGap = 16;
  static const _effectFailure = 32;
  final String? _libraryPath;
  bool get _usesMacOSRunner => Platform.isMacOS && _libraryPath == null;
  String? _resolvedLibraryPath;
  String _initializationError = '音频引擎尚未初始化。';
  double? detectionGateDb;
  Vst3Configuration? vst3;
  static int _nextVst3EditorRequest = 0;
  int? _vst3EditorRequest;

  Future<void> probeVst3(Vst3Configuration config, int rate, int frames) async {
    _ensureAvailable();
    final library = _resolvedLibraryPath!;
    await Isolate.run(() => _probeVst3(library, config, rate, frames));
  }

  Future<Uint8List> editVst3(
    Vst3Configuration config,
    int rate,
    int frames,
  ) async {
    _ensureAvailable();
    final library = _resolvedLibraryPath!;
    final request = ++_nextVst3EditorRequest;
    _vst3EditorRequest = request;
    try {
      return await Isolate.run(
        () => _editVst3(library, request, config, rate, frames),
      );
    } finally {
      _vst3EditorRequest = null;
    }
  }

  void closeVst3Editor() {
    if (_vst3EditorRequest case final int request) {
      _lib!.lookupFunction<Void Function(Uint64), void Function(int)>(
        'ac_close_vst3_editor',
      )(request);
    }
  }

  void _applyDetectionGate() {
    final setGate = _lib!
        .lookupFunction<Void Function(Double), void Function(double)>(
          'ac_set_detection_gate',
        );
    setGate(detectionGateDb ?? double.negativeInfinity);
  }

  @override
  final ValueNotifier<double> inputLevel = ValueNotifier<double>(0);
  @override
  final ValueNotifier<AudioChunk?> audioChunk = ValueNotifier<AudioChunk?>(
    null,
  );
  @override
  final ValueNotifier<double?> analyzedThroughMs = ValueNotifier(null);

  @override
  final ValueNotifier<double> outputLevel = ValueNotifier<double>(0);
  @override
  final ValueNotifier<double> streamTimeMs = ValueNotifier<double>(0);
  @override
  final ValueNotifier<double> playbackTimeMs = ValueNotifier<double>(0);
  @override
  final ValueNotifier<bool> playing = ValueNotifier(false);
  @override
  int sampleRate = 48000;
  bool _engineOpen = false;
  Future<void>? _openOperation;
  Future<void>? _closeOperation;
  int? _activeBufferFrames;
  int? get activeBufferFrames => _activeBufferFrames;
  bool _liveTakeOpen = false;
  bool _recording = false;
  bool _analyzing = false;
  Future<void>? _endOperation;
  int _reportedCaptureStatus = 0;
  bool _reportedRecordingFailure = false;
  bool _reportedPreviewFailure = false;
  int _bufferSize = defaultAudioBufferFrames;
  late void Function(int, double) _control;
  late double Function(int) _position;
  late int Function(Pointer<Uint8>, int, int, int) _recordBegin;
  late int Function() _captureStatus;
  int Function()? _analysisProgress;
  DynamicLibrary? _lib;
  bool _available = false;

  late _AcInit _acInit;
  late _AcListDevices _acListDevices;
  late _AcReadBuffer _acReadBuffer;
  late _AcLastError _acLastError;

  final Map<String, int> _deviceIds = <String, int>{};

  bool isSimulatedDevice(String? device) =>
      _deviceIds[device] == _simulatedInputId;

  void simulateHit() {
    final hit = _lib!.lookupFunction<Uint8 Function(), int Function()>(
      'ac_simulate_hit',
    );
    if (hit() == 0) {
      throw const AudioBackendException('模拟声卡尚未打开。');
    }
  }

  final StreamController<DetectedOnset> _onsetController =
      StreamController<DetectedOnset>.broadcast(sync: true);
  final _liveIssues = StreamController<LiveAudioIssue>.broadcast(sync: true);
  Timer? _detectionTimer;
  Timer? _readTimer;
  Pointer<Float>? _sampleBuf;
  Pointer<_AcAudioBuffer>? _metaBuf;
  bool _fileMode = false;
  double? fileDurationMs;
  final _completion = StreamController<void>.broadcast();
  late _AcOpenFile _openFile;
  late _AcReadFile _readFile;
  late void Function() _closeFile;

  void _init() {
    _available = false;
    try {
      _lib = _loadLibrary();
      _applyDetectionGate();
      _acInit = _lib!.lookupFunction<_AcInitC, _AcInit>('ac_init');
      _acListDevices = _lib!.lookupFunction<_AcListDevicesC, _AcListDevices>(
        'ac_list_devices',
      );
      _acReadBuffer = _lib!.lookupFunction<_AcReadBufferC, _AcReadBuffer>(
        'ac_read_buffer',
      );
      _acLastError = _lib!.lookupFunction<_AcLastErrorC, _AcLastError>(
        'ac_last_error',
      );
      _control = _lib!
          .lookupFunction<
            Void Function(Uint32, Double),
            void Function(int, double)
          >('ac_control');
      _position = _lib!
          .lookupFunction<Double Function(Uint32), double Function(int)>(
            'ac_position',
          );
      _recordBegin = _lib!
          .lookupFunction<
            Int64 Function(Pointer<Uint8>, IntPtr, Uint32, Uint32),
            int Function(Pointer<Uint8>, int, int, int)
          >('ac_record_begin');
      _captureStatus = _lib!.lookupFunction<Uint32 Function(), int Function()>(
        'ac_capture_status',
      );
      _analysisProgress = _lib!.providesSymbol('ac_analysis_progress')
          ? _lib!.lookupFunction<Int64 Function(), int Function()>(
              'ac_analysis_progress',
            )
          : null;
      if (_acInit() == 0) {
        throw AudioBackendException('音频引擎初始化失败：${_readNativeError()}');
      }
      _available = true;
    } on AudioBackendException catch (error) {
      _initializationError = error.message;
    } catch (error) {
      debugPrint('Audio engine initialization: $error');
      _initializationError = '音频引擎版本不兼容或无法加载，请重新构建或安装应用。';
    }
  }

  DynamicLibrary _loadLibrary() {
    if (_libraryPath != null) {
      _resolvedLibraryPath = File(_libraryPath).absolute.path;
      return DynamicLibrary.open(_resolvedLibraryPath!);
    }
    final String name;
    if (Platform.isWindows) {
      name = 'audio_core.dll';
    } else if (Platform.isMacOS) {
      name = 'libaudio_core.dylib';
    } else {
      throw const AudioBackendException('当前平台暂不支持音频采集。');
    }
    final executableDirectory = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      '$executableDirectory/$name',
      if (Platform.isMacOS) '$executableDirectory/../Frameworks/$name',
      if (kDebugMode) 'native/audio_core/target/debug/$name',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        _resolvedLibraryPath = File(path).absolute.path;
        return DynamicLibrary.open(_resolvedLibraryPath!);
      }
    }
    throw const AudioBackendException('未找到音频引擎，请重新构建或安装应用后重试。');
  }

  void _ensureAvailable() {
    if (!_available) _init();
    if (!_available) throw AudioBackendException(_initializationError);
  }

  String _readNativeError() => _readError(_acLastError);

  @override
  List<String> listInputDevices() {
    _ensureAvailable();
    const int maxDevices = 256;
    final Pointer<_AcDeviceInfo> ptr = calloc<_AcDeviceInfo>(maxDevices);
    try {
      final int count = _acListDevices(ptr, maxDevices);
      final error = _readNativeError();
      if (error.isNotEmpty) throw AudioBackendException('无法获取输入设备：$error');
      _deviceIds.clear();
      final List<String> names = <String>[];
      for (int i = 0; i < count.clamp(0, maxDevices); i++) {
        final info = (ptr + i).ref;
        if (_usesMacOSRunner && info.id == _simulatedInputId) continue;
        final name = utf8.decode(
          info.name.asTypedList(info.nameLen),
          allowMalformed: true,
        );
        final label = _deviceIds.containsKey(name)
            ? '$name (${info.id})'
            : name;
        _deviceIds[label] = info.id;
        names.add(label);
      }
      return names;
    } finally {
      calloc.free(ptr);
    }
  }

  int inputChannel = 0, outputChannel = 0;
  int outputDeviceId = 0xffffffff;
  int outputChannelCount = 2;
  final Map<String, int> outputDevices = {};
  int inputChannelCount = 1;
  int outputChannels = 2;
  List<int> outputRates = [48000];
  List<int> supportedRates = [48000];
  void readDeviceConfiguration(String device) {
    _ensureAvailable();
    final id = _deviceIds[device];
    if (id == null) return;
    final caps = _lib!
        .lookupFunction<
          IntPtr Function(Uint32, Pointer<Uint32>, IntPtr),
          int Function(int, Pointer<Uint32>, int)
        >('ac_device_caps');
    final values = calloc<Uint32>(128);
    try {
      final n = caps(id, values, 128);
      if (n >= 2) {
        inputChannelCount = values[0];
        supportedRates = [for (int i = 2; i < n; i++) values[i]];
        if (inputChannel >= inputChannelCount) inputChannel = 0;
        if (device.startsWith('[ASIO] ')) {
          // The native default-output sentinel uses the input device itself
          // for duplex streams, including cards with identical display names.
          outputDeviceId = 0xffffffff;
          outputChannels = values[1];
          outputChannelCount = outputChannels < 2 ? 1 : 2;
          outputRates = supportedRates;
          outputDevices.clear();
          if (outputChannels > 0) {
            outputDevices[device.substring('[ASIO] '.length)] = outputDeviceId;
          }
          return;
        }
      }
    } finally {
      calloc.free(values);
    }
    final list = _lib!
        .lookupFunction<
          IntPtr Function(Uint32, Pointer<_AcDeviceInfo>, IntPtr),
          int Function(int, Pointer<_AcDeviceInfo>, int)
        >('ac_list_outputs');
    final output = calloc<_AcDeviceInfo>(256);
    try {
      final n = list(id, output, 256);
      outputDevices.clear();
      for (int i = 0; i < n; i++) {
        final d = (output + i).ref;
        outputDevices[utf8.decode(
              d.name.asTypedList(d.nameLen),
              allowMalformed: true,
            )] =
            d.id;
      }
      final matching = isSimulatedDevice(device)
          ? outputDevices.keys.firstOrNull
          : matchingAudioOutput(device, outputDevices.keys);
      outputDeviceId = outputDevices[matching] ?? 0xffffffff;
    } finally {
      calloc.free(output);
    }
  }

  void readOutputConfiguration(String inputDevice) {
    if (inputDevice.startsWith('[ASIO] ')) return;
    outputChannels = 0;
    outputChannelCount = 1;
    outputRates = [];
    if (outputDeviceId == 0xffffffff) return;
    final id = _deviceIds[inputDevice];
    if (id == null) return;
    final caps = _lib!
        .lookupFunction<
          IntPtr Function(Uint32, Uint32, Pointer<Uint32>, IntPtr),
          int Function(int, int, Pointer<Uint32>, int)
        >('ac_output_caps');
    final values = calloc<Uint32>(128);
    try {
      final n = caps(id, outputDeviceId, values, 128);
      if (n > 0) {
        outputChannels = values[0];
        outputChannelCount = outputChannels < 2 ? 1 : 2;
        outputRates = [for (int i = 1; i < n; i++) values[i]];
      }
    } finally {
      calloc.free(values);
    }
  }

  @override
  Future<void> openEngine(
    String deviceName, {
    int rate = 48000,
    int buffer = defaultAudioBufferFrames,
  }) =>
      _openOperation ??= _openEngine(deviceName, rate, buffer).whenComplete(() {
        _openOperation = null;
      });

  Future<void> _openEngine(String deviceName, int rate, int buffer) async {
    final stopping = _closeOperation ?? _endOperation;
    if (stopping != null) {
      try {
        await stopping;
      } on AudioBackendException {
        // The previous device has been released. Try the requested device.
      }
    }
    _ensureAvailable();
    final id = _deviceIds[deviceName];
    if (id == null) {
      throw const AudioBackendException('所选输入设备已不可用，请重新打开音频设备列表。');
    }
    if (_engineOpen) return;
    if (_usesMacOSRunner) {
      final granted = await _audioPermissions.invokeMethod<bool>(
        'requestAudioInput',
      );
      if (granted != true) {
        throw const AudioBackendException(
          '无法使用音频输入。请在“系统设置 → 隐私与安全性 → 麦克风”中允许盯拍访问。',
        );
      }
    }
    final library = _resolvedLibraryPath!;
    final channels = (
      inputChannel,
      outputDeviceId,
      outputChannel,
      outputChannelCount,
    );
    final effect = vst3;
    final config = await Isolate.run(
      () => _startNativeEngine(library, id, rate, buffer, channels, effect),
    );
    sampleRate = config >> 32;
    _activeBufferFrames = config & 0xffffffff;
    _bufferSize = buffer;
    _engineOpen = true;
    _reportedCaptureStatus = 0;
    _startReadLoop();
  }

  @override
  Future<void> startCapture(String deviceName) async {
    await openEngine(deviceName, rate: sampleRate, buffer: _bufferSize);
    if (!_liveTakeOpen) anchorTimeline();
    _analyzing = true;
  }

  @override
  void control(int key, double value) {
    if (_available) _control(key, value);
  }

  bool _tempoTimelineInstalled = false;

  void setTempoTimeline(MetronomeSettings settings, {double? endMs}) {
    final changes = settings.tempoChanges;
    final loop = settings.tempoLoop;
    final hasTimeline = changes.isNotEmpty || loop != null || endMs != null;
    if (!hasTimeline && !_tempoTimelineInstalled) return;
    final framesPerMs = sampleRate / 1000;
    final data = changes.isEmpty
        ? nullptr.cast<Double>()
        : calloc<Double>(changes.length * 3);
    try {
      for (var i = 0; i < changes.length; i++) {
        final change = changes[i];
        data[i * 3] = change.timeMs * framesPerMs;
        data[i * 3 + 1] = change.beat.toDouble();
        data[i * 3 + 2] = settings.beatDurationAt(change.bpm) * framesPerMs;
      }
      final endFrame = (endMs ?? 0) * framesPerMs;
      final bool installed;
      if (loop == null) {
        final install = _lib!
            .lookupFunction<
              Bool Function(Pointer<Double>, IntPtr, Double),
              bool Function(Pointer<Double>, int, double)
            >('ac_tempo_timeline');
        installed = install(data, changes.length, endFrame);
      } else {
        final install = _lib!
            .lookupFunction<
              Bool Function(
                Pointer<Double>,
                IntPtr,
                Double,
                Double,
                Double,
                Double,
                Double,
              ),
              bool Function(
                Pointer<Double>,
                int,
                double,
                double,
                double,
                double,
                double,
              )
            >('ac_tempo_loop');
        installed = install(
          data,
          changes.length,
          endFrame,
          loop.startMs * framesPerMs,
          loop.startBeat,
          loop.durationMs * framesPerMs,
          loop.durationBeats,
        );
      }
      if (!installed) {
        throw AudioBackendException(_readNativeError());
      }
      _tempoTimelineInstalled = hasTimeline;
    } finally {
      if (changes.isNotEmpty) calloc.free(data);
    }
  }

  @override
  Future<double> beginRecording(String path) async {
    _applyDetectionGate();
    final frame = _withPath(path, (p, n) => _recordBegin(p, n, sampleRate, 1));
    if (frame == -2) {
      final error = _readNativeError();
      final origin = anchorTimeline();
      _reportRecordingFailure(error.isEmpty ? '无法创建录音文件。' : error);
      return origin;
    }
    if (frame < 0) throw AudioBackendException(_readNativeError());
    _beginLiveTake();
    _recording = true;
    return frame * 1000 / sampleRate;
  }

  @override
  Future<void> endRecording() => _endOperation ??= _endRecording().whenComplete(
    () => _endOperation = null,
  );

  Future<void> _endRecording() async {
    if (!_liveTakeOpen) return;
    final library = _resolvedLibraryPath!;
    try {
      final endFrame = await _detachLiveTake(library);
      streamTimeMs.value = endFrame * 1000 / sampleRate;
      // Finalize each branch independently so a failed WAV cannot drop onsets.
      final analysis = _finishLiveAnalysis(library, endFrame);
      final recording = _recording ? _finishWav(library) : Future<void>.value();
      final waveform = _finishLiveWaveform(endFrame);
      await Future.wait([analysis, recording, waveform]);
    } finally {
      _recording = false;
      _analyzing = false;
      _liveTakeOpen = false;
      analyzedThroughMs.value = null;
      audioChunk.value = null;
    }
  }

  Future<int> _detachLiveTake(String library) async {
    try {
      return await Isolate.run(() => _endNativeTake(library));
    } catch (error) {
      // A failed detach can leave a take active in the driver. Close it before
      // another take can use the engine, while keeping the original error.
      try {
        await _disconnectEngine();
      } catch (cleanupError) {
        if (_recording) _reportRecordingFailure(cleanupError.toString());
        debugPrint('Audio engine cleanup after stop failure: $cleanupError');
      }
      rethrow;
    }
  }

  Future<void> _finishLiveAnalysis(String library, int endFrame) async {
    final complete = await Isolate.run(
      () => _waitNativeAnalysis(library, endFrame),
    );
    _drainOnsets(maximumMs: endFrame * 1000 / sampleRate);
    _pollLiveStatus();
    if (!complete) {
      _liveIssues.add(
        const LiveAudioIssue(
          LiveAudioIssueKind.detectionIncomplete,
          '分析线程未完成，音头检测结果不完整。',
        ),
      );
    }
  }

  Future<void> _finishWav(String library) async {
    final error = await Isolate.run(() => _finishNativeWav(library));
    if (error != null) _reportRecordingFailure(error);
  }

  Future<void> _finishLiveWaveform(int endFrame) async {
    final budget = Stopwatch()..start();
    try {
      while (_readOnce(endFrame: endFrame) > 0) {
        if (budget.elapsedMilliseconds >= 8) {
          await Future<void>.delayed(Duration.zero);
          budget.reset();
        }
      }
    } catch (error) {
      _reportPreviewFailure(error.toString());
    } finally {
      _analyzing = false;
    }
  }

  void _beginLiveTake() {
    analyzedThroughMs.value = null;
    _liveTakeOpen = true;
    _reportedCaptureStatus &= _deviceFailure | _effectFailure;
    _reportedPreviewFailure = false;
    _reportedRecordingFailure = false;
  }

  @override
  double anchorTimeline() {
    _applyDetectionGate();
    final anchor = _lib!.lookupFunction<Int64 Function(), int Function()>(
      'ac_anchor',
    );
    final frame = anchor();
    if (frame < 0) throw AudioBackendException(_readNativeError());
    _beginLiveTake();
    return frame * 1000 / sampleRate;
  }

  double get currentStreamTimeMs => _position(0) * 1000 / sampleRate;

  double anchorMetronome() {
    final frame = _position(0);
    control(9, frame);
    return frame * 1000 / sampleRate;
  }

  int get silentBeatNumber => _position(6).toInt();

  // 0 is unknown, 1 is audible and 2 is a randomly muted metronome beat.
  List<int> get takeClickBeats => [
    for (var beat = 0, count = _position(7).toInt(); beat < count; beat++)
      _position(8 + beat).toInt(),
  ];
  Future<void> exportWav(String source, String destination) async {
    _ensureAvailable();
    final library = _resolvedLibraryPath!;
    final effect = vst3;
    final error = await Isolate.run(
      () => _fileOperation(library, source, destination, effect),
    );
    if (error != null) throw AudioBackendException(error);
  }

  @override
  Future<void> loadPlayback(String path) async {
    final library = _resolvedLibraryPath!;
    final effect = vst3;
    final error = await Isolate.run(
      () => _fileOperation(library, path, null, effect),
    );
    if (error != null) throw AudioBackendException(error);
  }

  @override
  void seek(double milliseconds) =>
      control(7, milliseconds * sampleRate / 1000);
  @override
  Future<void> closeEngine() => _closeOperation ??= _closeEngine().whenComplete(
    () => _closeOperation = null,
  );

  Future<void> _closeEngine() async {
    try {
      await _openOperation;
    } on AudioBackendException {
      return;
    }
    if (!_engineOpen) return;
    try {
      await endRecording();
    } finally {
      await _disconnectEngine();
    }
  }

  Future<void> _disconnectEngine() async {
    if (!_engineOpen) return;
    _stopReadLoop();
    _engineOpen = false;
    _activeBufferFrames = null;
    analyzedThroughMs.value = null;
    inputLevel.value = 0;
    outputLevel.value = 0;
    await _stopEngineCapture();
  }

  Future<void> _stopEngineCapture() async {
    final library = _resolvedLibraryPath!;
    final error = await Isolate.run(() => _stopNativeCapture(library));
    if (error != null) throw AudioBackendException('停止录音失败：$error');
  }

  @override
  Future<void> startFileAnalysis(String filePath) async {
    if (_readTimer != null || _fileMode) {
      throw const AudioBackendException('请先停止当前分析或录音。');
    }
    late final double Function() readDuration;
    try {
      _lib ??= _loadLibrary();
      _applyDetectionGate();
      _acLastError = _lib!.lookupFunction<_AcLastErrorC, _AcLastError>(
        'ac_last_error',
      );
      readDuration = _lib!.lookupFunction<Double Function(), double Function()>(
        'ac_file_duration_ms',
      );
      _openFile = _lib!
          .lookupFunction<Uint8 Function(Pointer<Uint8>, IntPtr), _AcOpenFile>(
            'ac_open_file',
          );
      _readFile = _lib!
          .lookupFunction<
            Int32 Function(Pointer<Float>, Uint32, Pointer<_AcAudioBuffer>),
            _AcReadFile
          >('ac_read_file');
      _closeFile = _lib!.lookupFunction<Void Function(), void Function()>(
        'ac_close_file',
      );
    } catch (_) {
      throw const AudioBackendException('文件解码引擎无法加载，请重新构建或安装应用。');
    }
    final path = utf8.encode(filePath);
    final pointer = calloc<Uint8>(path.length);
    try {
      pointer.asTypedList(path.length).setAll(0, path);
      if (_openFile(pointer, path.length) == 0) {
        throw AudioBackendException(_readNativeError());
      }
    } finally {
      calloc.free(pointer);
    }
    final duration = readDuration();
    fileDurationMs = duration.isFinite && duration > 0 ? duration : null;
    _fileMode = true;
    _analyzing = true;
    inputLevel.value = 0;
    audioChunk.value = null;
    _startReadLoop();
  }

  @override
  Future<void> stopCapture() async {
    final stopping = _closeOperation ?? _endOperation;
    if (stopping != null) {
      await stopping;
      return;
    }
    final opening = _openOperation;
    if (opening != null) {
      try {
        await opening;
      } on AudioBackendException {
        return;
      }
    }
    if (_engineOpen && !_fileMode) {
      await endRecording();
      return;
    }
    _stopReadLoop();
    inputLevel.value = 0;
    audioChunk.value = null;
    if (_fileMode) {
      _closeFile();
      _fileMode = false;
      fileDurationMs = null;
      _analyzing = false;
    } else if (_available) {
      await _stopEngineCapture();
    }
  }

  @override
  Stream<DetectedOnset> onsetStream() => _onsetController.stream;
  @override
  Stream<void> completionStream() => _completion.stream;
  @override
  Stream<LiveAudioIssue> get liveIssues => _liveIssues.stream;

  void _startReadLoop() {
    const int maxFrames = 2048;
    _sampleBuf ??= calloc<Float>(maxFrames * 2);
    _metaBuf ??= calloc<_AcAudioBuffer>();
    if (_fileMode) {
      _readTimer = Timer(Duration.zero, _readFileBatch);
      return;
    }
    const interval = Duration(milliseconds: 16);
    _detectionTimer = Timer.periodic(interval, (_) => _pollLiveDetection());
    _readTimer = Timer.periodic(interval, (_) => _pollLiveWaveform());
  }

  void _pollLiveDetection() {
    if (_endOperation != null) return;
    _pollLiveStatus();
    if (_endOperation != null) return;
    if (_analyzing) {
      // The worker publishes progress after enqueuing its onsets. Read that
      // snapshot before draining, then advance the scorer after delivery.
      final frame = _analysisProgress?.call();
      _drainOnsets();
      if (frame != null && frame >= 0) {
        _pollLiveStatus();
        if (_endOperation == null && _liveTakeOpen && _analyzing) {
          analyzedThroughMs.value = frame * 1000 / sampleRate;
        }
      }
    }
    streamTimeMs.value = _position(0) * 1000 / sampleRate;
    playbackTimeMs.value = _position(1) * 1000 / sampleRate;
    playing.value = _position(2) != 0;
    outputLevel.value = _position(3);
  }

  void _pollLiveStatus() {
    final status = _captureStatus();
    final fresh = status & ~_reportedCaptureStatus;
    final error = fresh & (_deviceFailure | _effectFailure) == 0
        ? ''
        : _readNativeError();
    _reportedCaptureStatus |= status;
    if (_liveTakeOpen) {
      if (fresh & _driverInputGap != 0) {
        _liveIssues.add(
          const LiveAudioIssue(
            LiveAudioIssueKind.detectionIncomplete,
            '声卡驱动报告输入丢帧，采集数据有缺口，检测结果不完整。请增大声卡缓冲区后重录。',
          ),
        );
      }
      if (fresh & _analysisGap != 0) {
        _liveIssues.add(
          const LiveAudioIssue(
            LiveAudioIssueKind.detectionIncomplete,
            '音头分析队列积压，部分输入未能分析。请降低系统负载后重录。',
          ),
        );
      }
      if (fresh & _beatOutputGap != 0) {
        _liveIssues.add(
          const LiveAudioIssue(
            LiveAudioIssueKind.detectionIncomplete,
            '声卡报告节拍器输出欠载，听到的拍点可能中断，本次评分参考不完整。',
          ),
        );
      }
      if (fresh & _previewDropped != 0) {
        _reportPreviewFailure('波形读取队列积压，部分输入未能显示。');
      }
      if (_recording && _position(5) != 0) {
        _reportRecordingFailure('录音写盘失败或队列溢出。');
      }
    }
    if (fresh & _deviceFailure != 0) {
      _liveIssues.add(
        LiveAudioIssue(
          LiveAudioIssueKind.deviceFailed,
          error.isEmpty ? '声卡停止提供音频数据，请检查设备后重试。' : error,
        ),
      );
    } else if (fresh & _effectFailure != 0) {
      _liveIssues.add(
        LiveAudioIssue(
          LiveAudioIssueKind.effectBypassed,
          error.isEmpty ? 'VST3 处理失败，监听已恢复干声。' : error,
        ),
      );
    }
  }

  void _reportPreviewFailure(String message) {
    if (_reportedPreviewFailure || !_liveTakeOpen) return;
    _reportedPreviewFailure = true;
    _liveIssues.add(LiveAudioIssue(LiveAudioIssueKind.previewDropped, message));
  }

  void _reportRecordingFailure(String message) {
    if (_reportedRecordingFailure) return;
    _reportedRecordingFailure = true;
    _liveIssues.add(
      LiveAudioIssue(LiveAudioIssueKind.recordingFailed, message),
    );
  }

  void _pollLiveWaveform() {
    if (_endOperation != null) return;
    try {
      for (int i = 0; i < 16; i++) {
        if (_readOnce() == 0) break;
      }
    } catch (error) {
      _reportPreviewFailure(error.toString());
    }
  }

  void _readFileBatch() {
    // Read at decoder speed, yielding between batches for UI and cancellation.
    final batch = _readTimer;
    final budget = Stopwatch()..start();
    try {
      do {
        final frames = _readOnce();
        if (_readTimer != batch) return;
        // The decoder can emit an onset for its final partial window at EOF.
        _drainOnsets();
        if (_readTimer != batch) return;
        if (frames == 0) {
          _stopReadLoop();
          _readTimer = Timer(Duration.zero, () {
            _readTimer = null;
            _completion.add(null);
          });
          return;
        }
      } while (budget.elapsedMilliseconds < 8);
      _readTimer = Timer(Duration.zero, _readFileBatch);
    } catch (error, stack) {
      _stopReadLoop();
      _onsetController.addError(error, stack);
    }
  }

  void _drainOnsets({double? maximumMs}) {
    final read = _lib!
        .lookupFunction<
          IntPtr Function(Pointer<Double>, IntPtr),
          int Function(Pointer<Double>, int)
        >('ac_read_onsets');
    final buffer = calloc<Double>(1024);
    try {
      int n;
      do {
        n = read(buffer, 1024);
        for (int i = 0; i < n; i++) {
          if (maximumMs == null || buffer[i] < maximumMs) {
            _onsetController.add(DetectedOnset(timestampMs: buffer[i]));
          }
        }
      } while (n == 1024);
    } finally {
      calloc.free(buffer);
    }
  }

  int _readOnce({int? endFrame}) {
    const maxFrames = 2048;
    final int frames = _fileMode
        ? _readFile(_sampleBuf!, maxFrames, _metaBuf!)
        : _acReadBuffer(_sampleBuf!, maxFrames, _metaBuf!);
    if (frames <= 0) {
      final error = _readNativeError();
      if (error.isNotEmpty) throw AudioBackendException(error);
      if (frames < 0) throw const AudioBackendException('录音文件解码失败。');
      return frames;
    }
    final meta = _metaBuf!.ref;
    if (frames > maxFrames ||
        meta.channels < 1 ||
        meta.channels > 2 ||
        meta.sampleRate <= 0) {
      throw const AudioBackendException('音频引擎返回了无效的波形数据格式。');
    }
    var usedFrames = frames;
    if (endFrame != null && !_fileMode) {
      final firstFrame =
          (meta.timestampMs * meta.sampleRate / 1000).round() - frames + 1;
      usedFrames = (endFrame - firstFrame).clamp(0, frames);
      if (usedFrames == 0) return 0;
    }
    final int samples = usedFrames * meta.channels;
    if (!_fileMode) {
      double peak = 0;
      for (int i = 0; i < samples; i++) {
        final double v = _sampleBuf![i].abs();
        if (v > peak) peak = v;
      }
      inputLevel.value = peak.clamp(0, 1);
    }
    if (!_fileMode && !_analyzing && endFrame == null) return frames;
    // Copy chunk for UI waveform.
    final List<double> block = List<double>.from(
      _sampleBuf!.asTypedList(samples),
    );
    final chunk = AudioChunk(
      block,
      meta.channels,
      meta.sampleRate,
      meta.timestampMs - (frames - usedFrames) * 1000 / meta.sampleRate,
    );
    audioChunk.value = chunk;
    return frames;
  }

  void _stopReadLoop() {
    _detectionTimer?.cancel();
    _detectionTimer = null;
    _readTimer?.cancel();
    _readTimer = null;
    if (_sampleBuf != null) {
      calloc.free(_sampleBuf!);
      _sampleBuf = null;
    }
    if (_metaBuf != null) {
      calloc.free(_metaBuf!);
      _metaBuf = null;
    }
  }
}

final class _AcDeviceInfo extends Struct {
  @Uint32()
  external int id;

  external Pointer<Uint8> name;

  @IntPtr()
  external int nameLen;
}

final class _AcAudioBuffer extends Struct {
  external Pointer<Float> frames;

  @Uint32()
  external int frameCount;

  @Uint32()
  external int channels;

  @Uint32()
  external int sampleRate;

  @Double()
  external double timestampMs;
}

typedef _AcInitC = Uint8 Function();
typedef _AcInit = int Function();

typedef _AcListDevicesC = IntPtr Function(Pointer<_AcDeviceInfo>, IntPtr);
typedef _AcListDevices = int Function(Pointer<_AcDeviceInfo>, int);

typedef _AcStartCaptureC = Uint8 Function(Uint32, Uint32, Uint32, Uint32);
typedef _AcStartCapture = int Function(int, int, int, int);

typedef _AcStopCaptureC = Void Function();
typedef _AcStopCapture = void Function();

typedef _AcReadBufferC =
    Uint32 Function(Pointer<Float>, Uint32, Pointer<_AcAudioBuffer>);
typedef _AcReadBuffer =
    int Function(Pointer<Float>, int, Pointer<_AcAudioBuffer>);

typedef _AcLastErrorC = IntPtr Function(Pointer<Uint8>, IntPtr);
typedef _AcLastError = int Function(Pointer<Uint8>, int);
typedef _AcOpenFile = int Function(Pointer<Uint8>, int);
typedef _AcReadFile =
    int Function(Pointer<Float>, int, Pointer<_AcAudioBuffer>);

String _readError(_AcLastError read) {
  const capacity = 4096;
  final buffer = calloc<Uint8>(capacity);
  try {
    final length = read(buffer, capacity).clamp(0, capacity);
    return utf8.decode(buffer.asTypedList(length), allowMalformed: true);
  } finally {
    calloc.free(buffer);
  }
}

String _readLibraryError(DynamicLibrary library) => _readError(
  library.lookupFunction<_AcLastErrorC, _AcLastError>('ac_last_error'),
);

int _endNativeTake(String library) {
  final lib = DynamicLibrary.open(library);
  final end = lib.lookupFunction<Int64 Function(), int Function()>(
    'ac_end_take',
  );
  final frame = end();
  if (frame >= 0) return frame;
  final error = _readLibraryError(lib);
  throw AudioBackendException(error.isEmpty ? '无法停止音头检测。' : error);
}

bool _waitNativeAnalysis(String library, int frame) {
  final wait = DynamicLibrary.open(library)
      .lookupFunction<Uint8 Function(Uint64), int Function(int)>(
        'ac_analysis_wait',
      );
  return wait(frame) != 0;
}

String? _finishNativeWav(String library) {
  final lib = DynamicLibrary.open(library);
  final finish = lib.lookupFunction<Uint8 Function(), int Function()>(
    'ac_record_end',
  );
  if (finish() != 0) return null;
  final error = _readLibraryError(lib);
  return error.isEmpty ? '无法完成录音文件。' : error;
}

String? _stopNativeCapture(String library) {
  final lib = DynamicLibrary.open(library);
  lib.lookupFunction<_AcStopCaptureC, _AcStopCapture>('ac_stop_capture')();
  final error = _readLibraryError(lib);
  return error.isEmpty ? null : error;
}

int _startNativeEngine(
  String library,
  int device,
  int rate,
  int buffer,
  (int, int, int, int) channels,
  Vst3Configuration? effect,
) {
  final lib = DynamicLibrary.open(library);
  final streamConfig = lib.lookupFunction<Uint64 Function(), int Function()>(
    'ac_stream_config',
  );
  final configure = lib
      .lookupFunction<
        Void Function(Uint32, Uint32, Uint32, Uint32),
        void Function(int, int, int, int)
      >('ac_configure');
  configure(channels.$1, channels.$2, channels.$3, channels.$4);
  final started = effect == null
      ? lib.lookupFunction<_AcStartCaptureC, _AcStartCapture>(
          'ac_start_capture',
        )(device, rate, 1, buffer)
      : _withVst3Config(effect, (config) {
          final start = lib
              .lookupFunction<
                Uint8 Function(
                  Uint32,
                  Uint32,
                  Uint32,
                  Uint32,
                  Pointer<_AcVst3Config>,
                ),
                int Function(int, int, int, int, Pointer<_AcVst3Config>)
              >('ac_start_capture_vst3_with_state');
          return start(device, rate, 1, buffer, config);
        });
  if (started != 0) return streamConfig();
  throw AudioBackendException('无法启动声卡：${_readLibraryError(lib)}');
}

// Each operation runs off the Flutter isolate. It touches no RtAudio object;
// native playback hands decoded samples to the callback through its command queue.
String? _fileOperation(
  String library,
  String source,
  String? destination,
  Vst3Configuration? effect,
) {
  final lib = DynamicLibrary.open(library);
  int load(String path) => _withPath(
    path,
    lib.lookupFunction<Uint8 Function(Pointer<Uint8>, IntPtr), _AcOpenFile>(
      'ac_play_load',
    ),
  );
  if (effect != null) {
    final base = destination == null
        ? Directory.systemTemp
        : File(destination).absolute.parent;
    final staging = base.createTempSync('.rhythm-render-');
    try {
      final rendered = File.fromUri(staging.uri.resolve('rendered.wav'));
      final render = lib
          .lookupFunction<
            Uint8 Function(
              Pointer<_AcVst3Config>,
              Pointer<Uint8>,
              IntPtr,
              Pointer<Uint8>,
              IntPtr,
            ),
            int Function(
              Pointer<_AcVst3Config>,
              Pointer<Uint8>,
              int,
              Pointer<Uint8>,
              int,
            )
          >('ac_render_vst3_with_state');
      final result = _withVst3Config(
        effect,
        (config) => _withPath(
          source,
          (s, m) =>
              _withPath(rendered.path, (d, k) => render(config, s, m, d, k)),
        ),
      );
      if (result == 0) return _readLibraryError(lib);
      if (destination == null) {
        return load(rendered.path) != 0 ? null : _readLibraryError(lib);
      }
      rendered.renameSync(File(destination).absolute.path);
      return null;
    } finally {
      staging.deleteSync(recursive: true);
    }
  }

  final result = destination == null
      ? load(source)
      : _withPath(
          source,
          (s, n) => _withPath(
            destination,
            (d, m) =>
                lib.lookupFunction<
                  Uint8 Function(
                    Pointer<Uint8>,
                    IntPtr,
                    Pointer<Uint8>,
                    IntPtr,
                  ),
                  int Function(Pointer<Uint8>, int, Pointer<Uint8>, int)
                >('ac_export_wav')(s, n, d, m),
          ),
        );
  if (result != 0) return null;
  return _readLibraryError(lib);
}

void _probeVst3(
  String library,
  Vst3Configuration effect,
  int rate,
  int frames,
) {
  final lib = DynamicLibrary.open(library);
  final probe = lib
      .lookupFunction<
        Uint8 Function(Pointer<_AcVst3Config>, Uint32, Uint32),
        int Function(Pointer<_AcVst3Config>, int, int)
      >('ac_probe_vst3_with_state');
  if (_withVst3Config(effect, (config) => probe(config, rate, frames)) == 0) {
    throw AudioBackendException(_readLibraryError(lib));
  }
}

Uint8List _editVst3(
  String library,
  int request,
  Vst3Configuration effect,
  int rate,
  int frames,
) {
  final lib = DynamicLibrary.open(library);
  final edit = lib
      .lookupFunction<
        Uint8 Function(
          Uint64,
          Pointer<_AcVst3Config>,
          Uint32,
          Uint32,
          Pointer<Pointer<Uint8>>,
          Pointer<UintPtr>,
        ),
        int Function(
          int,
          Pointer<_AcVst3Config>,
          int,
          int,
          Pointer<Pointer<Uint8>>,
          Pointer<UintPtr>,
        )
      >('ac_edit_vst3_state');
  final release = lib
      .lookupFunction<
        Void Function(Pointer<Uint8>, UintPtr),
        void Function(Pointer<Uint8>, int)
      >('ac_free_vst3_state');
  final data = calloc<Pointer<Uint8>>();
  final length = calloc<UintPtr>();
  try {
    final success = _withVst3Config(
      effect,
      (config) => edit(request, config, rate, frames, data, length),
    );
    if (success == 0) throw AudioBackendException(_readLibraryError(lib));
    return Uint8List.fromList(data.value.asTypedList(length.value));
  } finally {
    release(data.value, length.value);
    calloc.free(length);
    calloc.free(data);
  }
}

final class _AcVst3Config extends Struct {
  external Pointer<Uint8> path;
  @IntPtr()
  external int pathLength;
  external Pointer<Uint8> state;
  @IntPtr()
  external int stateLength;
}

T _withVst3Config<T>(
  Vst3Configuration effect,
  T Function(Pointer<_AcVst3Config>) call,
) {
  final config = calloc<_AcVst3Config>();
  try {
    return _withPath(
      effect.path,
      (path, pathLength) => _withBytes(effect.state, (state, stateLength) {
        config.ref
          ..path = path
          ..pathLength = pathLength
          ..state = state
          ..stateLength = stateLength;
        return call(config);
      }),
    );
  } finally {
    calloc.free(config);
  }
}

T _withPath<T>(String path, T Function(Pointer<Uint8>, int) call) =>
    _withBytes(utf8.encode(path), call);

T _withBytes<T>(List<int>? bytes, T Function(Pointer<Uint8>, int) call) {
  if (bytes == null || bytes.isEmpty) return call(nullptr, 0);
  final ptr = calloc<Uint8>(bytes.length);
  try {
    ptr.asTypedList(bytes.length).setAll(0, bytes);
    return call(ptr, bytes.length);
  } finally {
    calloc.free(ptr);
  }
}
