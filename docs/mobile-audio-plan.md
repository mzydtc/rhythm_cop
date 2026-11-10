# Rhythm Cop 移动端音频适配方案

## 当前支持情况

- **Android 和 iOS 暂无可运行的音频版本。** 当前工作区只有 Windows 和 macOS Runner，交付范围是 Windows。Dart FFI 只处理 Windows DLL 和 macOS dylib，Rust 显式配置的音频后端是 Windows ASIO/WASAPI 和 macOS CoreAudio，仓库里已有的 Rust 联合构建也只接到了 Windows CMake。补 Flutter 工程后，还需要接入系统录放音并打包原生库。 [交付说明](../README.md) · [FFI 加载](../lib/src/services/native_bridge.dart#L156) · [原生后端](../native/audio_core/src/lib.rs#L541) · [Windows 构建](../windows/CMakeLists.txt#L55)
- **能复用的部分**包括 Flutter 练习与回放界面、Rust 音头检测和干声录制、Dart 节奏评分。桌面目前在同一个 RtAudio 回调里用 `mixer.frame` 推进输入和输出。移动端需要拆开采集与渲染时钟，再把两端帧映射到同一时间轴。 [音频接口](../lib/src/services/audio_backend.dart#L50) · [双工回调](../native/audio_core/src/lib.rs#L460) · [评分](../lib/src/services/rhythm_analyzer.dart#L36)

## 内置麦克风的首发场景

| 场景 | 建议 |
| --- | --- |
| 原声吉他，或电吉他经过音箱 | 作为首发评分场景。安静室内让手机麦克风朝向琴体或音箱，从约 20–40 cm 开始试弹，依电平与削波提示调整位置。开启声音节拍时使用有线或 USB 耳机，确认输入仍是手机麦克风。 |
| 只有手机 | 提供录音回放和屏幕节拍。实时评分是否开放取决于这条路由的计时验收。关闭软件监听，避免外放回授。 |
| 手机扬声器播放节拍 | 先放几个节拍并请用户保持安静。如果检测器把节拍当作弹奏，切回屏幕节拍或提示接耳机。即使现有代码把混音和干声分别写入，麦克风依然会收进空气传播的节拍声。 |
| 电吉他不接音箱、现场嘈杂、蓝牙耳机 | 弱音或复杂噪声会增加误判风险，蓝牙路由单独验收。需要稳定的电吉他直录时，后续支持手机兼容的 USB 音频接口。 |

现有 Rust 检测器按约 1 ms 的窗口计算 RMS 和峰值，保留固定的 0.01 满幅门限（约 −40 dBFS）和 20 ms 重触发间隔。轻拨、闷音可能低于门限，扫弦有可能被拆成多个音头。首版增加短静音和轻重试弹，提示信号偏弱、环境太吵或削波。用带标注的实录调噪声相关门限和扫弦归并，对比轻拨召回与噪声误报。滤波及多频带瞬态检测可在简单门限达不到目标时引入，原始 WAV 保持输入 PCM。外放评分若有需求，后续可用实际播放的节拍样本做串音识别，同时用与节拍重叠的真音头验证效果。 [音头检测](../native/audio_core/src/analysis.rs#L30) · [录制与输出混音](../native/audio_core/src/transport.rs#L288)

## 平台音频接口与选型

### iOS

- 使用 `AVAudioSession` 的 `.playAndRecord` 类别和 `.measurement` 模式，配合 `AVAudioEngine` 录制 PCM 并播放节拍。`measurement` 尽量减少系统信号处理，录音时默认选用主内置麦克风。录音用途写入 `NSMicrophoneUsageDescription`，首次录音前申请系统授权。 [Apple Measurement 模式](https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/measurement) · [Apple 麦克风权限](https://developer.apple.com/documentation/bundleresources/information-property-list/nsmicrophoneusagedescription)
- 启动时可请求 48 kHz 和较小 I/O 缓冲，激活会话后读取实际采样率、缓冲时长及输入输出路由。用输入 tap 提供的 `AVAudioTime`，结合有效的 `sampleTime`、`hostTime` 把采样位置映射到单调时钟。为节拍播放记录同一时基上的输出帧锚点。 [Apple 音频会话硬件偏好](https://developer.apple.com/library/archive/qa/qa1631/_index.html) · [Apple 输入 tap](https://developer.apple.com/documentation/avfaudio/avaudionode/installtap%28onbus%3Abuffersize%3Aformat%3Ablock%3A%29) · [Apple AVAudioTime](https://developer.apple.com/documentation/avfaudio/avaudiotime)
- 监听系统音频中断、路由变更和媒体服务重置。拔出耳机、接入 USB 声卡、来电后重新获取当前路由及硬件参数。录音中断时标记该段，恢复前重新确认路由与校准。 [Apple 音频路由变更](https://developer.apple.com/documentation/avfaudio/responding-to-audio-route-changes) · [Apple 音频中断](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions)

### Android

- 申请 `RECORD_AUDIO` 运行时权限。检测 `AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED`，设备明确支持时选择 `UNPROCESSED`，否则用 `VOICE_RECOGNITION`。Android 官方录音指南将后者列为无自动增益及降噪的回退输入源。采集时记录实际路由和所请求的输入预设，按机型验证弱音及闷音。 [Android 录音与输入源指南](https://developer.android.com/media/platform/mediarecorder)
- 低延迟路径使用 NDK/Oboe，播放使用高优先级数据回调，打开流后核实实际采样率、共享模式、缓冲与设备路由。AAudio 路径的输入预设选择按 API 28 及以上验证，OpenSL ES 回退不具备 Oboe 帧时间戳能力。可用 `AudioRecord`/`AudioTrack` PCM 路径作为兼容原型，通过 `AudioTimestamp` 的帧位置与单调时间对齐录音和拍点，单独验收延迟和抖动。 [Android Oboe 低延迟指南](https://developer.android.com/games/sdk/oboe/low-latency-audio) · [Oboe 流配置及限制](https://github.com/google/oboe/blob/main/docs/FullGuide.md) · [Android AudioTimestamp](https://developer.android.com/reference/android/media/AudioTimestamp)
- 监听录音配置变化、流断开与设备切换。系统可能因另一个应用抢占录音而向本应用送静音，应提示用户并标记这段数据。 [Android 音频输入共享](https://developer.android.com/media/platform/sharing-audio-input) · [Oboe 流断开](https://github.com/google/oboe/blob/main/docs/FullGuide.md#disconnected-audio-stream)

### 构建和边界

- 保留现有 Flutter 界面和 Rust 节拍、检测、录音核心。将平台音频 I/O 与会话管理隔离，桌面继续用 RtAudio，移动原生层负责权限、路由、协商配置与 PCM 时钟。Android 按 ABI 随应用打包 `.so`，iOS 通过 Xcode 链接 Rust 静态库或 XCFramework 并保留 FFI 符号。CI 分别检查 Android、iOS Release 构建和 Dart 到原生的符号解析。 [RtAudio 上游平台说明](https://github.com/thestk/rtaudio#rtaudio) · [Flutter FFI 打包与链接](https://docs.flutter.dev/platform-integration/legacy-ffi-plugin)
- 把当前由 `Mixer::process` 一起推进的录制和播放拆为两个入口。每块 PCM 随附起始帧、帧数、实际采样率、时间戳有效性和路由代号。输出端按渲染帧生成节拍，输入端按捕获帧定位音头，再用系统提供的锚点把输出帧的预计播放时刻与输入帧的捕获时刻映射到同一个单调时钟，并跟踪漂移。时钟未稳定、不可用或录音中断时暂停计分，保留已有片段并标为不完整，重开流后用新时间基准。 [现有混音器](../native/audio_core/src/transport.rs#L288) · [Android 音频延迟指南](https://developer.android.com/ndk/guides/audio/audio-latency) · [Apple AVAudioTime](https://developer.apple.com/documentation/avfaudio/avaudiotime)
- 实时回调只操作预分配缓冲。分析、文件写入、统计和 Flutter 事件传递在工作线程或控制层处理。低端机的波形刷新可使用降采样峰值、电平和音头事件，评分始终使用原生采样时刻。 [Oboe 回调约束](https://github.com/google/oboe/blob/main/docs/FullGuide.md#data-callback---dos-and-donts)
- 复用现有 32 拍跟拍校准，继续把它称为整体跟拍偏移，允许其中含有个人演奏习惯。校准键加入实际输入、输出路由、采样率、缓冲和输入处理模式。先完成系统时钟对齐，再应用一次跟拍偏移，避免把同一段驱动延迟再减一次。切换路由后只读取该路由已验证的校准。 [现有校准](../lib/src/services/calibration.dart#L16) · [配置键](../lib/src/services/audio_controller.dart#L141)
- 设置、校准和历史存到应用私有持久目录。导入使用 Android 对应的扩展名/MIME 类型和 iOS 的 UTType，必要时把文档内容复制到私有缓存交给 Rust。导出接 Android 系统文档保存和 iOS 文件或分享界面。手机界面展示实际麦克风与输出设备，折叠桌面专用的驱动、通道和缓冲设置。 [文件选择器平台支持](https://pub.dev/packages/file_selector#features-supported-by-platform) · [现有导入](../lib/src/services/audio_controller.dart#L522) · [现有导出](../lib/src/services/audio_controller.dart#L1159) · [设置目录](../lib/src/services/audio_controller.dart#L1320)

## 实施顺序

1. **两端真机打通音频链路。** Android 先跑通 ARM64 真机，iOS 在 macOS/Xcode 上并行打通真机签名和原生链接。先完成权限、原始 PCM 录音、节拍输出、实际路由显示、帧时间戳和断流诊断，用各一台设备测出音频基线。 [Flutter 平台开发环境](https://docs.flutter.dev/platform-integration)
2. **做出首发练习闭环。** 接入现有音头检测、节拍与评分，完成试弹、预备拍、练习、结果回放和本地导出。分别验证屏幕节拍和有线耳机两条路线，后者务必确认麦克风未切成耳机麦。应用切后台、来电、权限撤销或拔出耳机时安全结束当前录制并保存可用片段。
3. **扩机型并调音头。** 用真实演奏和同步参考信号定位漏检、误报、偏移与漂移，按路由决定是否提供评分。首批建议至少两代 iPhone、四台覆盖不同厂商和档位的 Android 真机。手机外放评分和蓝牙等链路分别通过验收后再开放。

## 真机验收

以下数值是建议的首发门槛，需要按机型和路由测量。默认评分公差当前为 ±20 ms。 [评分设置](../lib/src/services/audio_controller.dart#L76)

| 验收项 | 方法与建议门槛 |
| --- | --- |
| 音头检出 | 原声和经音箱的电吉他分别测轻拨、重拨、闷音、连续扫弦和停顿。用接触拾音或 DI 参考轨标注真实音头，一对一匹配，匹配窗固定为 ±30 ms。安静环境支持场景的精确率和召回率各 ≥95%，分设备、路由和奏法报告。 |
| 计时精度与漂移 | 用同一参考设备同步采集实际节拍输出和拾音/DI，若给屏幕节拍打分，用光电传感器或同步高速视频记录屏幕亮拍。在独立测量段确定固定偏移后锁定，统计应用报出的早晚量与参考早晚量之差，绝对误差 P95 ≤15 ms，持续 10 分钟的首末区间中位误差变化 ≤5 ms。 |
| 节拍串音 | 在拟开放的声音节拍路由上播放 60 秒节拍且不弹奏，计分事件为 0。再测刻意早到、正拍、晚到的演奏，确认防串音策略没有吞掉正拍。 |
| 稳定性 | 前台连续运行 10 分钟，无未上报的丢帧或断流。手动触发拒绝权限、来电、拔插耳机和切后台，确认可见错误、停止计分并保留已录数据。分别记录评分误差和界面反馈耗时。 |

验收记录至少包含设备与系统版本、实际输入和输出路由、处理模式、采样率与缓冲、断流次数、测试音频和各项指标。当前工作只检查了仓库源码与平台资料，尚无移动构建或手机内置麦克风实测结果。
