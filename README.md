# BeatPeck（桌面）

<img src="assets/branding/beatpeck.png" alt="BeatPeck" width="160" />

精准节奏训练：发现偏差，练出节奏感。

应用显示名称为「BeatPeck」，Windows 发行程序为 `BeatPeck.exe`。品牌原图位于 `assets/branding/beatpeck.png`；替换原图后，在 Windows 上运行 `powershell -File tools/branding/generate-icons.ps1` 可更新 Windows、macOS 和管理台图标。

Dart 包名为 `beatpeck`，本地数据使用 `BeatPeck` 目录，Node.js 路径由 `BEATPECK_NODE` 指定。编辑器保存的谱例标记为 `BeatPeck Rhythm Editor`。

Windows 吉他节奏训练工具，使用 Flutter、waveform_pro、Dart FFI 与 Rust/RtAudio。首版范围和三张界面图见 [设计交付](docs/design/README.md)，功能实现与自动检查说明见 [交付说明](docs/implementation-notes.md)。macOS 不属于本次编译交付。

## 练习、监听与保存

ASIO 在设备列表中优先显示，WASAPI 为兼容路径。选择声卡、吉他输入通道、同一声卡的输出设备/通道、采样率与缓冲后，独立开启清音监听。输出与输入采样率取设备声明的交集，启动时继续由驱动验证配置；WASAPI 的分离端点须由用户确认属于同一声卡。错误显示具体原因，失败不进入录制状态。

Realtek ASIO 因输出缓冲区不兼容而禁止开启双工流，兼容设备会排在它之前。使用 Realtek 声卡时可选择同一声卡的 WASAPI 输入和输出。

点击“开始练习”后录制一小节预备拍，再开始评分。预备音频保留但不计分，BPM、拍号、分割、公差与补偿在整个录制期间锁定。音频回调以采样帧合成主拍、混合监听与回放；干声通过独立有界队列持续写入 32 位浮点 WAV，不混入主拍声音，也不受监听音量影响。声音和闪光独立开关，细分只改变标尺与评分。

回调给检测队列里的每块 PCM 标记绝对采样帧，练习起止与主拍拍点使用同一帧轴。检测处理或界面刷新晚到时，评分仍用采样时刻。波形积压只影响预览，写盘失败时继续评分并提示录音文件不可用。驱动报告丢帧或检测队列溢出时，结果会标为不完整。

停止后保留完整片段，可以播放、暂停、回到开头、拖动播放条或点击波形定位。回放使用录制参数与原始连击事件，跟弹只监听，不产生新成绩。到结尾后再次播放会回到开头。回放音量、主拍音量独立控制，混音输出限幅。

Windows 的「系统设置 → VST3」默认扫描系统和当前用户的标准 VST3 目录。可以直接选择已安装的插件，也可以手动指定一个 `.vst3` 文件或插件文件夹，并随时旁通。支持与应用架构一致、具有单声道或立体声主输入和主输出的效果插件。点击「打开插件界面」可调整插件参数，关闭窗口后自动保存。启用后，监听、回放和导出使用保存的参数。录音、波形和评分使用干声。回放从干声重新渲染，保存音频导出渲染后的浮点 WAV。渲染会补偿插件报告的延迟，并保留原片段时长。

“保存音频”使用另存为对话框；成功后才解除未保存标记。新录制、导入替换和正常退出均保护未保存片段，提供保存、丢弃、取消。保存失败或取消不继续替换，当前源文件禁止原地覆盖。

## 项目、计划与复盘

展开左侧栏，可切换项目目录、日历视图和条目状态视图。项目目录支持右键管理项目和条目，归档栏和回收站可恢复相应内容。点击项目或条目查看详情与练习计划。在日历上选择日期后可查看当天的练习队列。项目和条目的单日计划优先于周计划，周计划优先于月计划。

项目详情、日程、实时检测和统计都显示在中间工作区。右侧录音历史可独立打开。在详情或日程中点击“开始计划”，会加载对应速度和练习方式并启动实时练习。“全部开始练习”会把尚未达标的计划排成队列，停止录制后可点击“下一项”。

选择项目或条目后，实时练习结束时会上传详细练习记录，统计视图使用当前账号的云端数据。项目汇总包含其下所有条目。时长扣除预备拍，小节按节拍器经过的完整小节计算。每日报告按练习结束日期汇总，同一天达到计划时长和有效击弦准时率后可以打卡。

## 云端模式与客户端职责

应用只提供登录后的云端工作区，不再提供独立本地版或断网回退库。

| 功能 | 唯一数据来源 / 执行位置 | 已移除的本地版路径 |
| --- | --- | --- |
| 项目、条目、归档与回收站 | 云端练习库 API | 本地 `project.json`、条目 JSON 的扫描和写入 |
| 计划、打卡、跳过、生成计划 | 云端练习库文档 | 本地 agenda 和 generated-plans 读写 |
| 练习明细与统计 | 云端 progress 文件；客户端按云端明细绘图和计算分析 | 旧项目目录中的 session 读取和迁移 |
| 录音历史 | 云端 recording 文件列表和按需下载 | 无云端服务的独立历史库 |
| 乐谱评分时间轴 | 云端乐谱解析 API | 客户端导入解析回退、预览缓存内的重复评分编译 |
| 乐谱图片、源文件和声部选择 | 云端 score 文件包 | 旧 agenda 谱例迁移和未选择的旧图片扫描 |

客户端仍负责声卡采集、节拍器、监听、实时评分、回放、VST、校准和谱面排版。设备设置、视图偏好、录音元数据、谱例和练习明细存入 SQLCipher 加密数据库，密钥由系统安全存储保护。Windows 数据库位于 `%APPDATA%\BeatPeck\data\local.sqlite3`，macOS 位于应用的 `Library/Application Support/BeatPeck/data/local.sqlite3`。录音 WAV 独立存放。云端读写失败会报错，待上传录音和练习明细可在恢复连接后重试。

MusicXML 编译器仍供服务端解析工作进程及节奏编辑器校验共用，不作为桌面导入或练习加载的回退路径。服务端开发启动脚本和本地模拟验证码属于云端服务的开发环境，也予以保留。

## 模拟声卡测试

在底部“声卡”设置中选择“[测试] 模拟声卡（鼠标）”后，Windows 会打开独立的“模拟敲击”窗口。选好可用的输出设备，开始练习或跟拍校准，然后点击小窗内任意位置。每次点击会生成一段可听的短音，关闭监听时也能听到。切换到实体声卡会关闭小窗。手动关闭后，切换到其他输入再选回模拟声卡即可重新打开。模拟声卡只替代物理输入，输出仍通过所选扬声器或耳机，生成的 PCM 会进入常规录音、波形、音头检测和评分流程。

## 导入与分析

支持 WAV、MP3、FLAC、OGG/Vorbis、AAC、M4A/ALAC，单/双声道、原文件采样率。Symphonia 在应用内解码，不依赖 FFmpeg。导入从首个采样建立时间零点，不裁剪静音，不自动对齐首个音头，不假定文件含预备拍。导入分析期间暂缓实时监听，结束后恢复用户的监听开关。

实时音频在 Rust 分析线程检测音头，文件解码使用同一个 Rust 检测器；所有音头交给同一个 RhythmAnalyzer 评分。Dart 检测器保留作合成 PCM 对照测试，生产路径不重复检测。时间来自样本位置，界面刷新不决定拍点。

- 修正时间 = 原始音头时间 − 正式开始时间 − 全局补偿；匹配最近的非负分拍拍点。负偏差为偏早，正偏差为偏晚，公差默认 ±20 ms。
- 准时增加连击，超差立即断连。同一目标窗口后续准时音头合并，不增加成绩、不进入准确率分母。静音不生成漏拍或成绩，也不改变连击。
- 停止后原始成绩和参数保持不变。修改参数只标记待分析，点击“重新分析”生成独立结果。波形默认使用原始判定，也可明确切换重算标记。
- 原始事件保留完整当前片段，最近音头列表仅作显示缓存。录制时跟随最近 5 秒，停止后自动显示完整波形。

波形使用真实 PCM 每声道 1 ms 最大绝对幅度包络，支持拖动、滚轮、Ctrl+滚轮、双指缩放、按钮缩放、底部平移条和“显示全部”。补偿时波形、标记及定位采用同一坐标换算。它不是逐采样正负极性编辑器。

## 练习谱例

每个练习条目显示一个谱例或自建节奏型。「添加谱例」可导入一份 Guitar Pro、MusicXML 或图片。已有内容时，可以用「替换谱例」或「改为节奏型」更换。谱面支持上下滚动、放大缩小，也可用「适应整页」或「适应宽度」调整当前页的缩放比例。切换谱式时会保留当前页。

结构化谱例支持切换轨道。原谱包含弦号、品位等指法信息时，可以直接切换「五线谱」「六线谱」或「五线谱 + 六线谱」。当前谱例和轨道随条目保存，「开始练习」按该轨道检测。

点击「新建节奏」可以直接编排练习。每个小节可设置拍号、分组（如 `3+2+2/8`）、弱起长度和速度，最多添加四个声部。点音符、休止符或节奏型图标即可插入，位置在所选音符之后，或在声部末尾。点谱面上的音符后可修改、移动、删除或连接延音线。按住 Shift 或打开「连续多选」，可选中连续音符并设置连音组。「自定义节奏型」也支持直接填写以四分音符为 `1` 的分数时值，例如 `5/12`。使用「复制小节区间」可将连续小节组合并重复插入。

自建节奏保存为 MusicXML，可在同一条目预览、再次编辑并开始检测。未填满的小节尾部按休止处理。多个声部同时发音时合并为一个检测目标。

`AudioController.loadScore(path)` 支持 Guitar Pro（`.gp`、`.gpx`、`.gp3`、`.gp4`、`.gp5`）和 MusicXML（`.musicxml`、`.xml`、`.mxl`）。加载结果来自云端解析接口，包含各声部的评分时间轴、轨道名称与谱面轨道索引。服务端将 GP 转为 MusicXML 后使用共用编译器提取击弦位置、小节、拍号和速度标记；客户端保留原始文件用于谱面预览。

调用 `start(scorePath: path, scoreTrackId: id)` 或 `importAudio(audioPath, scorePath: path, scoreTrackId: id)` 可以在开始检测前直接加载文件。多声部文件需要指定 `loadScore` 返回的声部 ID。也可以将已经加载的 `document.track(id).score` 传给现有 `score` 参数。录音历史保存编译后的谱例快照，回放和重算使用录制时的时间轴。

检测以练习 BPM 为起始速度，保留谱内分段变速的比例。已配置的提速计划优先。变拍号影响谱面小节长度和评分位置，节拍器重音使用当前练习拍号。评分对象是击弦时机，同一时刻的和弦只产生一个目标。

GP/MusicXML 谱面预览使用本地 Node.js、锁定版本的 alphaTab 和 alphaSkia。需要这些功能时，在构建 Windows 包之前运行 `npm ci --prefix tools/score_import`。构建会把所需脚本、字体和依赖放进发行目录的 `score_import`。运行时从 `BEATPECK_NODE` 指定的路径、同目录下的 `score_import/node.exe` 或系统 `PATH` 查找 Node.js。评分时间轴统一由云端解析接口返回；客户端 Node.js 仅用于谱面排版和预览。

## 跟拍校准

校准固定 100 BPM、4/4，一小节预备后跟拍 32 拍。显示估计偏移、有效数量、MAD、稳定性、搜索边界与多峰/整拍配对歧义。质量偏低时允许“仍然应用”，无可用估计时禁用应用。补偿按输入设备、输出设备、通道、采样率与缓冲设置保存在加密的本地数据库中。切回已校准的配置会恢复对应补偿，首次使用某个配置时从零开始。原始成绩保持录制时补偿。

校准保留当前片段与查看位置。结果包含当前监听链路和个人跟拍偏移，并非纯硬件延迟。

## Windows 开发环境

- Flutter（Dart SDK 要求见 `pubspec.yaml`）。
- Visual Studio 2022，安装“使用 C++ 的桌面开发”、Windows SDK 和 C++ CMake 工具（CMake 3.20 或更新）。
- Rust stable MSVC 工具链，`cargo` 在 `PATH` 中。默认 x64 构建需要 `x86_64-pc-windows-msvc` 目标；ARM64 构建需要 `aarch64-pc-windows-msvc` 目标。

可以先运行 `flutter doctor -v` 检查 Flutter 和 Visual Studio 环境。首次构建需要访问 pub.dev 和 crates.io 下载已锁定的依赖。

## 运行和构建

在项目根目录执行：

```powershell
flutter pub get
flutter run -d windows
```

桌面端启动后需要联网登录。先在仓库根目录运行 `pwsh -File server/start-local.ps1`，
再启动桌面端。本地管理台位于 `http://127.0.0.1:5173`。在桌面端申请注册后，
管理员先审核，用户点击「我已准备接收」，管理员再手动发送验证码。用管理台显示的
模拟验证码激活账号。等待审核期间可复制申请凭据，重启后通过「恢复已有申请」继续。

桌面端默认访问 `http://127.0.0.1:8080`。接入远程后端时在运行或构建命令中
传入 `--dart-define=RHYTHM_API_BASE_URL=https://你的服务地址`。远程地址必须使用
HTTPS。登录后按服务端权限开放录音历史、统计分析和乐谱。会话校验失败会返回登录页。

开启 `history.sync` 后，新完成的练习会把时长、名称和节奏成绩摘要同步到后端。
「历史」页面可打开「云端练习历史」，开启 `statistics.advanced` 后可从「统计分析」
打开「云端练习统计」。汇总仅包含已同步的练习；录音历史从云端列出，播放时按需下载到账号缓存。
开通 `score.parse` 后，导入 MusicXML 或 Guitar Pro 乐谱会上传文件并获取服务端解析结果，
练习评分使用返回的声部与节奏数据。原始文件与选定声部同步到云端，客户端管理下载缓存和谱面预览。
登录后，项目和条目、日历计划、跳过和打卡状态随账号保存在后端，看板按这些数据更新。
点击窗口顶部的刷新按钮可载入其他设备的变更。开启录音历史后，新归档录音会同步，其他设备在播放时下载。谱面及选定声部会随项目或条目同步，详细练习记录用于跨设备恢复日历进度。

在「系统设置 → 录音」可选择本地格式。默认保存 WAV，也可选择 MP3（160 kbps）或 AAC（128 kbps，`.m4a`）。设置用于新归档的录音和手动保存。云端直接同步 MP3 或 AAC，本地 WAV 则先转为 AAC 再上传。已有的云端 WAV 可照常回放。

录音转码使用包含 `libmp3lame` 和 `aac` 编码器的 FFmpeg。开发环境可从 `PATH` 加载 FFmpeg。Windows 发行版优先使用 `data/ffmpeg/ffmpeg.exe`，macOS 发行版优先使用 `Contents/Helpers/ffmpeg`。
如果后端已经运行，升级后先停止旧后端再运行启动脚本。

Windows CMake 构建会自动调用 Cargo 编译当前 Rust 源码，并把对应配置的 `audio_core.dll` 放到应用程序旁；无需提前手工复制 DLL。Debug 使用 Rust debug 配置，Profile/Release 使用 Rust release 配置。Rust 中使用的 CMake 由 Flutter/Visual Studio 构建传入，不要求另行添加到 `PATH`。

```powershell
flutter build windows --debug
flutter build windows --release
```

默认 x64 产物分别位于 `build/windows/x64/runner/Debug` 和 `build/windows/x64/runner/Release`。分发应用时复制整个配置目录，包括 `audio_core.dll`、Flutter/插件动态库及 `data` 目录。

Rust 中间产物位于 `%TEMP%\rc-<构建目录哈希>`，每个 Windows 构建目录使用独立缓存。这个短路径用于避免 MSBuild 在编译原生音频依赖时触及路径长度限制。未设置 `TEMP` 时使用对应 Windows 构建目录下的 `r`。提交 `native/audio_core/Cargo.lock`，保证 Windows 构建使用 `cargo build --locked` 固定依赖。

## 发行打包

先部署支持云端排版的 API 和 [乐谱 worker](server/README.md#乐谱解析和排版-worker)。两个 Release 构建脚本默认启用 Dart 混淆和云端排版，符号文件保存在 `build/symbols`，用于内部崩溃分析。发行版使用正式 HTTPS 后端地址。

```powershell
pwsh -File tools/build-windows.ps1 -ApiBaseUrl 'https://你的后端域名'
# 若需签署 Windows 程序，在打包前完成。
pwsh -File tools/package-windows.ps1 -Architecture x64
```

Windows ZIP 随包附带对应架构的 VC++ CRT。ARM64 使用 ARM64 Flutter SDK 编译，打包时传入 `-Architecture arm64`。脚本通过 `vswhere` 查找 Visual Studio 的可再发行 DLL，也可用 `-VcRedistDirectory` 指定对应架构的 `Microsoft.VC*.CRT` 目录。发行构建使用默认的云端排版配置。

可用 `-FfmpegDirectory` 指定随包发布的编码器目录，其中应包含对应架构的 `ffmpeg.exe` 及其发行文件。macOS 可在运行构建脚本前设置 `BEATPECK_FFMPEG_PATH`，指向支持目标架构的独立 FFmpeg 可执行文件。随应用发布 FFmpeg 时一并提供所选构建要求的许可和源代码材料。未随包提供编码器的构建需要系统安装 FFmpeg。

```sh
sh tools/build-macos.sh universal 'https://你的后端域名'
# 如需公开分发，先签署 BeatPeck.app，再生成并公证 DMG。
sh tools/package-macos.sh
```

ZIP 和 DMG 默认写入 `build/distribution`。发行用户可以直接使用云端谱面预览，无需安装 Node.js。

### 应用更新

在登录窗口右上角或工作区「系统设置」中点击「检查更新」。应用查询 [GitHub Releases](https://github.com/mzydtc/rhythm_cop/releases) 上标为 Latest 的正式发行版，并按系统和架构提供下载。下载由浏览器完成。Windows 用户解压新版 ZIP 到新目录，macOS 用户打开 DMG 并将新版拖入「应用程序」。安装前先关闭 BeatPeck。

发布新版时，先更新 `pubspec.yaml` 的版本并重新构建。以 `v1.2.3` 形式创建与应用版本一致的正式 Release，上传打包脚本生成的 ZIP 和 DMG，保留 `BeatPeck-Windows-x64.zip`、`BeatPeck-Windows-arm64.zip` 和 `BeatPeck-macOS-Universal.dmg` 的文件名。仅递增构建号时可用 `v1.2.3+2`。附件上传完成后再将发行版设为 Latest。

## 验证

默认 Flutter 测试使用可控的音频替身，不依赖本机声卡或录音权限；真实采集测试默认跳过。

文件导入集成测试可通过 `BEATPECK_FILE_DLL` 指定已构建的 `audio_core.dll`，执行 `flutter test --no-pub test/file_analysis_test.dart`；它生成测试录音，不使用麦克风。可选设置 `BEATPECK_TEST_FFMPEG` 为测试机的 FFmpeg 路径，以生成并验证 MP3/FLAC/OGG/AAC/M4A 格式，应用本身不依赖 FFmpeg。

```powershell
flutter analyze --no-pub
flutter test --no-pub
cargo test --manifest-path native/audio_core/Cargo.toml --locked
```

完成 Release 构建后，可显式启用 Dart 到包内 DLL 的真实采集测试。测试只短时检查音频帧和启停状态，不保存音频：

```powershell
$env:BEATPECK_AUDIO_DLL = (Resolve-Path 'build/windows/x64/runner/Release/audio_core.dll').Path
flutter test --no-pub test/native_capture_integration_test.dart
Remove-Item Env:BEATPECK_AUDIO_DLL
```

同一集成测试文件也覆盖模拟声卡。可用 `--plain-name 'simulated input'` 单独运行，并用 `BEATPECK_SIMULATED_OUTPUT` 指定系统输出设备的名称。

直接运行 Cargo 时，如果 CMake 不在 `PATH` 中，需要将 `CMAKE` 环境变量设为本机的 `cmake.exe`。例如 Visual Studio 2022 Community 的默认位置：

```powershell
$env:CMAKE = 'C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
cargo test --manifest-path native/audio_core/Cargo.toml --locked
```

本次开发只执行自动化单元测试、合成文件集成测试和编译，不启动应用操作界面、不执行声卡录制验收。实机验收由用户按 [功能清单](docs/design/mvp-functional-checklist.md) 完成。

## 代码入口

- `lib/src/ui/home_page.dart`：界面、波形和节拍网格。
- `lib/src/services/audio_controller.dart`：采集状态与用户操作。
- `lib/src/services/native_bridge.dart`：动态库加载与 C ABI 调用。
- `lib/src/services/onset_detector.dart`：跨音频块的声音门限、能量包络与音头时间定位。
- `lib/src/services/rhythm_analyzer.dart`：公差、延迟补偿、拍点匹配和整场统计。
- `native/audio_core/src/analysis.rs`：实时工作线程与共用音头检测。
- `native/audio_core/src/transport.rs`：监听、采样帧节拍、干声写盘和回放。
- `lib/src/services/calibration.dart`：跟拍校准与质量判定。
- `windows/CMakeLists.txt`：Flutter/Rust 联合构建和打包。
