《老师，我弹得准不准？》 42 秒竖屏短剧

交付文件位于 docs/promo/skit。MP4 已含对白、节奏音效及画面字幕，独立 SRT 增加说话人和部分声音提示。
覆盖范围包括上课、下课、来电、半夜砸门、床边追问、扔手机、节奏分析和最后一句反问。
画面为自主建模的 Blender 三维动画，每秒 15 个动作姿势，后期字幕和合成每秒 30 帧，1080 × 1920。
中文角色由本机 Windows 语音 Yaoyao 与 Kangkang 合成。动作根据分句能量控制张口幅度，未做音素级口型。
电脑端截图由 ../astra/capture_test.dart 通过合成数据生成。出镜的设备为剧情道具，未表示移动端应用已发布。
四个演示音头取自 docs/promo/assets/audio/demo_before.wav。第 2 下偏早 65 毫秒，第 4 下偏晚 75 毫秒。
教室、走廊、门厅、卧室及师生均在本地以 Blender 几何模型构建。人物模型参考同项目 ../astra/guitar.py 内的网格工具和琴身几何。

需要重新渲染时，在仓库根目录按顺序运行以下 PowerShell 命令。将在 build/skit 生成临时序列并替换同名输出。
依赖 Blender 5.2、Python 与 NumPy、FFmpeg、Node.js 与 @napi-rs/canvas，以及已安装的 Windows 中文语音、Arial Black。
如已有 build/astra/ui/05_waveform_review.png 可跳过第一行。生成音乐和配音需要 Python 环境含 NumPy。

flutter test --no-pub tools/promo/astra/capture_test.dart
python tools/promo/skit/foley.py
python tools/promo/skit/dub.py voices
& 'C:/Program Files/Blender Foundation/Blender 5.2/blender.exe' -b --factory-startup --python-exit-code 1 -P tools/promo/skit/door.py
& 'C:/Program Files/Blender Foundation/Blender 5.2/blender.exe' -b --factory-startup --python-exit-code 1 -P tools/promo/skit/shoot.py -- render
& 'C:/Program Files/Blender Foundation/Blender 5.2/blender.exe' -b --factory-startup --python-exit-code 1 -P tools/promo/skit/shoot.py -- poster midnight
node --expose-gc tools/promo/skit/edit.cjs
node tools/promo/skit/edit.cjs cover
ffmpeg -v error -xerror -i docs/promo/skit/BeatPeck-Teacher.mp4 -f null -

仅需按时间检查构图时，可用 node tools/promo/skit/edit.cjs still 15.2 22.8 39.3 生成预览。
混音和两个独立的对白、音效配乐音轨保存在 build/skit/mix.wav、dialogue.wav、foley.wav。
