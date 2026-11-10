# 首版实现与交付说明

依据 2026-11-09 更新后的技术设计、34 项功能清单、ui-spec 和三张界面图实现。设计目录保留为需求与视觉依据，本说明记录实现和验证边界。

## 功能入口

| 功能清单 | 实现入口与行为 |
| --- | --- |
| F01–F05 | `native/audio_core/src/lib.rs`、`transport.rs`：ASIO 优先，双工输入输出、通道、采样率、缓冲验证，独立监听和输入/混音后输出电平。WASAPI 分离端点由用户明确选择同一声卡。 |
| F06–F09 | 音频回调按绝对采样帧合成主拍，声音/音量/闪光独立；一小节预备区间完整录音，不评分，录制期间冻结设置。 |
| F10–F11 | 独立有界写盘队列和线程写浮点 WAV，记录采集原点及正式起点，停止后完成文件。监听与节拍器不改变干声。 |
| F12–F17 | `analysis.rs` 为实时和文件共用的生产检测器；实时在工作线程运行。`rhythm_analyzer.dart` 为共同评分入口，保存完整事件，处理公差、补偿、同拍合并、准确率与连击。界面以局部数字变化反馈，尊重减少动画偏好。 |
| F18–F20 | `calibration.dart`：固定 100 BPM/32 拍，顺序一对一匹配、偏移中位数、MAD、有效数量、边界与多峰/整拍歧义；低质量可确认应用，无结果不能应用；只有一个持久化全局补偿。 |
| F21–F24 | `waveform_history.dart`、`session_waveform.dart`：真实 1 ms 分声道峰值及增量金字塔，默认实时最近 5 秒，停止 fit 全片段；预备区间标识，全时段音头，缩放/平移/点击定位。 |
| F25–F28 | 原生输出按采样帧播放，支持暂停、定位、到开头及结尾重播。异采样率采用线性重采样，回放增益独立。主拍来自 TakeSettings；原始连击按事件索引恢复，跟弹只监听。 |
| F29–F31 | `audio_controller.dart`：原始成绩与参数冻结；改参数显示待分析，明确点击重算及切换标记来源。保存成功才改变状态；替换、丢弃、正常退出处理保存/丢弃/取消。失败的新来源不替换旧片段。 |
| F32–F34 | 内置多格式解码和 WAV 导出。输入溢出、分析队列/写盘错误显式报告不完整；关闭和配置切换有序释放流，保存当前数据直到明确替换，正常退出清理应用创建的临时录音。 |

## 实现取舍

- 生产音头检测迁入 Rust；评分和会话内重算保留在唯一的 Dart RhythmAnalyzer 中。两种来源共用同一套评分实现，音头时间来自采样帧，不使用 UI 到达时刻。Rust 线程缓冲音头事件，Flutter 按显示刷新消费。
- 32 位浮点 WAV 是新录制和压缩文件导出的格式；已有 WAV 可直接另存副本。保存不写工程或跨会话成绩。
- 播放文件的解码和非 WAV 导出在后台 isolate 执行；声卡对象始终由原生控制线程管理，播放 PCM 通过命令队列交给回调。
- 录制队列为约 4 秒容量，不承诺在无限负载下永不溢出。真正溢出会报错，不能把缺帧录制呈现为完整成功。普通静音不停止。
- 监听开关保留用户状态。离线导入分析暂时关闭声卡流，分析结束后恢复所选监听状态；其余录制、校准和回放不隐式更改监听开关。
- 首版 Windows 交付；不新增插件、工程恢复、历史库、循环和变速。

## 自动检查与用户验收

测试覆盖评分边界、三/六连音、静音/持续音、同拍去重、连击、预备门控、原始/重算隔离、保存取消与失败、替换保护、回放位置与校准质量。原生测试检查样本时间、无累计漂移的主拍、监听/回放分离和干声 WAV。文件集成测试使用生成音频，不采集麦克风。

本轮不操作桌面/浏览器验收，不启动应用，不启用真实声卡采集测试。声卡兼容性、实际监听延迟、听感和视觉验收由用户完成，概念图与自动测试不能代替实机验收。

旧 Release 程序运行时 Windows 会锁定其 DLL。此次使用独立 CMake 构建目录 `build/windows/verified-x64`，完整 Release 包在 `build/windows/verified-x64/runner/Release`，保留原运行进程。可直接运行该目录的 `rhythm_cop.exe`，分发时须保留整个目录。

独立构建命令（Visual Studio CMake 可使用绝对路径）：

```powershell
cmake -S windows -B build/windows/verified-x64 -G 'Visual Studio 17 2022' -A x64 -DFLUTTER_TARGET_PLATFORM=windows-x64
cmake --build build/windows/verified-x64 --config Release --target INSTALL
```

常规构建仍使用 README 的 Flutter 命令，需先关闭占用同一输出目录的旧应用。
## 本次最终检查结果

- `flutter analyze --no-pub`：无问题。
- 完整 Flutter 测试：76 项通过；1 项真实声卡采集测试按本次要求跳过。已提供包内 DLL 和测试用 FFmpeg，9 项文件解码集成测试包含在通过总数中。
- `cargo test --manifest-path native/audio_core/Cargo.toml --locked`：6 项通过。
- 独立目录 Windows Release 联合编译：成功，包含 Flutter AOT、C++ runner、Rust DLL 和依赖文件。
- 工作区日志：`build/final-tests.log`、`build/final-release-build.log`。未进行桌面或真实声卡验收。
