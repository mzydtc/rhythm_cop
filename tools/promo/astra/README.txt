BeatPeck 宣传片制作说明

成片和发布文案在 docs/promo/astra/index.html。可离线播放，页面与两个 MP4、封面、字幕和音轨放在同一目录。
45 秒为竖屏剧情版，90 秒为横屏功能演示。字幕已排进画面，单独的 SRT 增补了听觉提示。
SRT 与本地播放页属于手写交付文件，改动剪辑时长后要同步调整字幕、章节和文案。

素材来源

模型、动作和灯光由 guitar.py、robot.py、studio.py 生成。没有调用外部视频服务。
BeatPeck 的界面由 Flutter 测试独立捕获。云端、音频后端、计划及历史练习记录使用测试数据。
界面波形来自 docs/promo/assets/audio 的 demo_before.wav 和 demo_after.wav。
测试按 demo-manifest.json 提供起音时刻，应用负责判定及显示成绩。这组演示没有评估实时录音识别准确率。
A、B 是独立的合成片段，100 BPM，4/4，每个四分音符一拍，容差 ±20 ms，补偿 0 ms。
每段有 24 次击弦，A 有 12 次准时，B 有 24 次准时。两段的差异不代表某位使用者的练习进步。
片中指针、框选、彩色波形、准时计数与拍点示意为后期动画。回放取各样例开头 6.56 秒，另加主拍声。
music.py 和 lesson_music.py 用 Python 标准库生成 48 kHz 立体声配乐及音效。

本地复现

在项目根目录用 PowerShell 执行。依赖当前 Flutter 项目已还原的依赖、Python 3、Blender 5.2、Node 24、
@napi-rs/canvas 0.1.100、Windows 的 Impact 和 Arial Black 字体，以及 PATH 上的 FFmpeg、FFprobe。
film.cjs 优先使用本机 Codex 运行时的 canvas，找不到时加载 Node 本地模块。需保留项目的品牌图、中文字体和样例音频。

flutter test --no-pub tools/promo/astra/capture_test.dart
python tools/promo/astra/music.py
python tools/promo/astra/lesson_music.py
& 'C:/Program Files/Blender Foundation/Blender 5.2/blender.exe' -b --factory-startup --python-exit-code 1 -P tools/promo/astra/studio.py -- guitar caught bye
node tools/promo/astra/film.cjs short preview
node tools/promo/astra/film.cjs long preview
node tools/promo/astra/film.cjs short cover
node tools/promo/astra/film.cjs long cover
node --expose-gc tools/promo/astra/film.cjs short
node --expose-gc tools/promo/astra/film.cjs long

Flutter 会生成 build/astra/ui 中的界面图，近七天的日期随测试当天变化。
Blender 会在 build/astra 下输出 guitar、caught、bye 三组透明序列帧，共 390 帧。
preview 输出抽帧总览至 build/astra，单帧检查可用 node tools/promo/astra/film.cjs long still 50.6 57.6。
已生成序列帧和界面图后，只改字幕与剪辑可以跳过前四步。重新生成封面、音轨和视频会覆盖同名输出。

完整解码检查

ffmpeg -v error -xerror -i docs/promo/astra/BeatPeck-45s.mp4 -f null -
ffmpeg -v error -xerror -i docs/promo/astra/BeatPeck-90s.mp4 -f null -

