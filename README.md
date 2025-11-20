# Rhythm Cop（桌面）

面向 Windows/macOS 的节奏校准工具，计划提供：
- 实时声卡/ASIO 录音与文件导入双模式
- 吉他拨弦音头检测、节拍器与分割（四分/八分/十六/三连/六连）
- 偏差判定、公差与延迟校准
- Rust + miniaudio FFI 音频内核

## 当前状态
- Flutter 桌面 UI 骨架（实时/文件模式切换、设备选择占位、节拍器/公差/校准控制）。
- Android 已在 `.metadata` 中移除平台声明，聚焦桌面构建。
- `native/audio_core` 为 Rust cdylib 骨架（miniaudio 依赖占位），后续落地音频与音头检测。

## 快速开始（桌面）
```
flutter pub get
flutter run -d windows   # 或 macos
```

## Rust FFI
- 入口：`native/audio_core`
- 产物命名：`audio_core.dll` (Windows) / `libaudio_core.dylib` (macOS)
- Dart 侧动态加载于 `lib/src/services/native_bridge.dart`
