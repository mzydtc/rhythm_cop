BeatPeck 视频演示包制作与重现

目标平台：B站横屏功能演示；抖音 / 小红书竖屏趣味推广。
主版本形式：屏幕画面 + 字幕 + 节奏音效，不含旁白。

输出目录：docs/promo/
浏览入口：docs/promo/index.html（用浏览器直接打开）

这套工具生成两份分镜预览：
- promo-45s-preview.mp4：1080×1920，45 秒，30 fps，字幕与合成节奏音效，不含旁白。
- feature-demo-150s-preview.mp4：1920×1080，150 秒，30 fps，字幕与两段合成音频示例，不含旁白。

画面使用当前 Flutter UI 在测试环境中生成的静态截图，数据为合成演示。
成片含轻微画面动效，没有旁白，不是连续操作录屏。
另保留独立的 Microsoft Huihui Desktop 系统合成配音 WAV，未混入主视频，仅供后期可选添加。
自制短音为脚本原创生成；中文 TTS 来自已安装的 Microsoft 系统语音，不能把它的语音引擎声称为自创。
对外发布时保留合成演示标识；若希望做实录版，按 production-guide.html 补拍。

一、所需环境

- Windows、PowerShell 7（pwsh）、Python 3（脚本仅用标准库）。
- Flutter 和当前仓库已安装的 pub 依赖。
- FFmpeg 可从 PATH 调用，支持 libx264 与 AAC；FFprobe 用于验证导出。
- Microsoft YaHei UI 字体，用于 PowerShell/System.Drawing 渲染中文字幕。
- Windows 已安装 Microsoft Huihui Desktop 中文语音：仅生成可选旁白素材时需要；缺失时合成脚本会报错。
- 当前构建的 audio_core.dll，仅“原生音频验证”步骤需要。
- 节奏谱面渲染使用仓库已有 Node.js/alphaTab/alphaSkia 依赖。

所有命令在仓库根目录 F:\code\rhythm_cop 执行。
脚本会覆盖 docs/promo 中同名生成素材；手工修改镜头标题与时间时，先修改 generate_assets.py 中的 PROMO / DEMO 定义，或备份 JSON/SRT。
不会修改用户的练习库或启用真实音频采集。

二、生成顺序

1. 生成原创合成音频、时间轴和 SRT：

   python tools/promo/generate_assets.py

   输出 assets/audio/*.wav、demo-manifest.json、两份 *-timeline.json 与 *.srt。
   before/after 只是两组预设输入，不代表用户训练前后的变化。

2. 捕获当前 Flutter 界面：

   flutter test --no-pub tools/promo/capture_demo_test.dart

   输出 docs/promo/assets/ui/ 下的 PNG。
   此测试使用隔离的演示数据和可控音频替身，不读取用户现有练习数据。

3. 确认界面映射：

   docs/promo/assets/ui-map.json

   该文件将 home、analysis、practice、score、plan 映射到 assets/ui 中的 PNG 文件名。
   修改截图名称或画面内容后，先更新该映射。它由制作时维护，不由音频脚本覆盖。

4. 渲染镜头卡和封面：

   pwsh -NoProfile -File tools/promo/render_frames.ps1

   输出 docs/promo/assets/frames/*.png、cover-landscape.png 和 cover-vertical.png。
   可选参数 -OutputRoot 指定包含时间轴和素材映射的其他输出目录。

5. 可选：生成本机系统旁白素材：

   & ./tools/promo/synthesize_narration.ps1

   使用 Microsoft Huihui Desktop；输出 assets/audio/narration 下的分镜 WAV、script.json 与 VOICE.txt。
   脚本不调用在线语音服务。缺少该系统语音时报错，请先安装相应 Windows 语音或修改脚本使用可用中文声音。

6. 合成视频：

   python tools/promo/build_videos.py

   中间片段位于 build/promo/；最终 MP4 位于 docs/promo/。
   横屏片在 28 秒播放 demo_before.wav，在 62 秒播放 demo_after.wav。
   需要完整旁白时，在仓库根目录运行：

   python tools/promo/build_videos.py --narration-only

   此命令使用 FFmpeg，将已保存的分镜配音按镜头时长拼接，在
   docs/promo/assets/audio/ 下生成 promo-45s-narration.wav 和
   feature-demo-150s-narration.wav。
   主视频不混入这些旁白 WAV；它们只作为独立可选素材保留。
   横屏在对应场景播放两组样例短音，其他场景保持安静；竖屏使用节奏音效。
   build_videos.py 中这两个音频入点应与时间轴同步更新。

三、可选的素材验证

1. 使用当前构建的 DLL 验证实际 WAV 检测和评分。先设置已有 DLL 的路径，例如：

   $env:BEATPECK_FILE_DLL = (Resolve-Path 'build/windows/x64/runner/Release/audio_core.dll').Path
   flutter test --no-pub tools/promo/verify_demo_audio_test.dart
   Remove-Item Env:BEATPECK_FILE_DLL

   路径应改成你实际要演示的构建。成功后写入 assets/audio/verification.json。
   当前已验证通过：before 24 次有效音头，12 准时、6 偏早、6 偏晚；after 24 次均准时。
   这些是合成输入的验证结果，不是用户能力评分。

2. 验证原创 MusicXML 的小节、击点和评分：

   flutter test --no-pub tools/promo/verify_demo_score_test.dart

   谱例为 assets/scores/punctual_patrol.musicxml，4 小节、100 BPM、4/4、18 个目标击点；解析与评分验证已通过。
   它是单独的按谱练习素材，不要将 24 击的自由节拍 WAV 当成这个谱例的演奏。

3. 检查导出视频参数：

   ffprobe -v error -show_entries format=duration:stream=codec_name,width,height,r_frame_rate -of json docs/promo/promo-45s-preview.mp4
   ffprobe -v error -show_entries format=duration:stream=codec_name,width,height,r_frame_rate -of json docs/promo/feature-demo-150s-preview.mp4

   完整播放成片，核对中文、镜头切换、音频入点、画面标识和片尾；元数据验证不能替代观看。

4. 自动检查时长、尺寸、帧率、完整解码和浏览入口的本地链接：

   python tools/promo/verify_delivery.py

   成功后输出 docs/promo/delivery-verification.json。

四、可编辑内容的位置

- generate_assets.py：合成音频、镜头标题与时间段、SRT。
- capture_demo_test.dart：真实 Flutter 控件的演示状态和截图。
- assets/ui-map.json：镜头使用哪张 UI 截图。
- render_frames.ps1：深蓝青色布局、文字、封面和截图裁切。
- synthesize_narration.ps1：中文口播文本、系统语音来源及分镜配音。
- build_videos.py：镜头时长、动效、编码、配音适配、音轨入点。
- docs/promo/production-guide.html：对应时间轴的拍摄执行包与可选旁白。
- docs/promo/publishing-copy.txt：标题、简介、章节与评论。
- docs/promo/index.html：本地浏览与下载入口。

调整时间轴后，依次重跑镜头渲染和视频合成，并同步指南、发布章节和音频入点。若还需更新可选旁白素材，再重新生成系统配音。
