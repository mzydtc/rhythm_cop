import 'dart:async';
import 'dart:ffi';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/onset_event.dart';

/// Rust FFI 桥的占位实现，支持 mock 数据用于界面联调。
class NativeBridge {
  NativeBridge._();

  static final NativeBridge instance = NativeBridge._();

  DynamicLibrary? _library;
  bool get isLoaded => _library != null;

  StreamController<OnsetEvent>? _mockController;
  Timer? _mockTimer;
  bool _mockRunning = false;
  final Random _rand = Random();

  /// 尝试加载本地动态库；目前不抛异常，便于 UI 在无库时继续工作。
  void ensureLoaded() {
    if (_library != null) return;
    const candidates = <String>[
      'audio_core.dll',
      'libaudio_core.dylib',
      'libaudio_core.so',
    ];
    for (final path in candidates) {
      try {
        _library = DynamicLibrary.open(path);
        break;
      } catch (_) {
        // 动态库尚未编译/部署时忽略。
      }
    }
  }

  List<String> listInputDevices() {
    ensureLoaded();
    if (_library == null) {
      return const ['(占位) 默认设备', '(占位) ASIO Device'];
    }
    // TODO: 调用 FFI 获取真实设备列表。
    return const ['(占位) 默认设备'];
  }

  Future<void> startCapture(String deviceId) async {
    ensureLoaded();
    if (_library == null) {
      _startMockOnsets();
      return;
    }
    // TODO: 调用 FFI 开启采集。
  }

  Future<void> stopCapture() async {
    if (_library == null) {
      _stopMockOnsets();
      return;
    }
    // TODO: 调用 FFI 停止采集。
  }

  Future<void> startFileAnalysis(String path) async {
    ensureLoaded();
    if (_library == null) {
      _startMockOnsets();
      return;
    }
    // TODO: 调用 FFI 加载并开始文件解码。
  }

  Stream<OnsetEvent> onsetStream() {
    if (_library == null) {
      _mockController ??= StreamController<OnsetEvent>.broadcast();
      return _mockController!.stream;
    }
    // TODO: 替换为 FFI 驱动的事件通道。
    return const Stream.empty();
  }

  void _startMockOnsets() {
    _mockController ??= StreamController<OnsetEvent>.broadcast();
    _mockTimer?.cancel();
    _mockRunning = true;
    _mockTimer = Timer.periodic(const Duration(milliseconds: 380), (timer) {
      if (!_mockRunning) return;
      final now = DateTime.now().millisecondsSinceEpoch.toDouble();
      final delta = (_rand.nextDouble() * 40) - 20; // -20..20ms
      final onset = OnsetEvent(
        timestampMs: now,
        deltaMs: delta,
        isOnTime: delta.abs() <= 10,
      );
      _mockController?.add(onset);
    });
  }

  void _stopMockOnsets() {
    _mockRunning = false;
    _mockTimer?.cancel();
    _mockTimer = null;
  }
}
