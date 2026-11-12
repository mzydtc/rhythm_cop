"""Generate original, deterministic audio and edit timelines for the promo kit.

Run from any directory: python tools/promo/generate_assets.py
No external Python packages. These are synthetic examples, not player results.
"""
from array import array
import json
import math
from pathlib import Path
import sys
import wave

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs' / 'promo'
RATE = 48000


def tone(samples, start, frequency=220, amplitude=.45, duration=.12):
    begin = round(start * RATE)
    for j in range(round(duration * RATE)):
        pos = begin + j
        if 0 <= pos < len(samples):
            age = j / RATE
            # Immediate transient and fast decay: a clearly detectable pluck.
            value = amplitude * math.exp(-age / .024) * (
                .8 * math.cos(2 * math.pi * frequency * age)
                + .2 * math.cos(2 * math.pi * frequency * 3 * age))
            samples[pos] += value


def save_wav(path, samples):
    data = array('h', (round(max(-.98, min(.98, s)) * 32767) for s in samples))
    if sys.byteorder != 'little':
        data.byteswap()
    with wave.open(str(path), 'wb') as f:
        f.setparams((1, 2, RATE, 0, 'NONE', 'not compressed'))
        f.writeframes(data.tobytes())


PROMO = [
    (0, 4, '我以为自己很稳。', '直到，节奏警察来查拍。', 'hook', None),
    (4, 9, '抢拍，被发现了。', '耳朵：差不多。\n拍点：差了几十毫秒。', 'caught', None),
    (9, 15, '早了？晚了？看得见。', '偏早 / 准时 / 偏晚\n每一次击弦，都有时间证据。', 'timing', None),
    (15, 22, '给「感觉」一个证据。', '看波形，找偏差。\n识别击弦时机，不判音高。', 'evidence', 'analysis'),
    (22, 29, '先别加速，先弹稳。', '设置适合自己的 BPM\n跟拍练习，看准时反馈与连击。', 'practice', 'practice'),
    (29, 36, '刚才哪里飘了？', '停下来回放，定位波形。\n把那一下，听清楚。', 'review', 'analysis'),
    (36, 41, '下次练什么，也安排好。', '谱例、节奏型、练习计划\n让练习有一个起点。', 'plan', 'plan'),
    (41, 45, 'Rhythm Cop', '把「我觉得挺准」\n变成「我知道哪里不准」。', 'end', None),
]

DEMO = [
    (0, 12, 'Rhythm Cop 功能演示', 'Windows 吉他节奏训练工具\n配置 → 检测 → 回放 → 计划', 'intro', 'home'),
    (12, 28, '01 先统一判定条件', '100 BPM · 4/4 · 四分音符\n判定精度 ±20 ms · 合成样例补偿 0 ms', 'settings', 'home'),
    (28, 45, '02 导入一段不太稳的节奏', '波形 → 导入音频 → 开始分析\n使用 demo_before.wav，无谱例自由练习', 'before', 'analysis'),
    (45, 62, '03 找到偏早与偏晚', '负偏差是偏早，正偏差是偏晚\n放大波形，观察音头与目标拍点', 'inspect', 'analysis'),
    (62, 78, '04 再看一段准时样例', '导入 demo_after.wav，保持相同参数\n两段均为预设合成音频，不是练习提升记录', 'after', 'practice'),
    (78, 94, '05 停下来听，定位再看', '播放 / 暂停 / 点击波形定位\n试听确认后，再保存音频', 'replay', 'analysis'),
    (94, 111, '06 从谱例开始练习', '条目详情 → 添加谱例 / 新建节奏\n结构化谱例检测击弦时机、漏弹与多弹', 'score', 'score'),
    (111, 128, '07 把练习安排进计划', '项目或条目 → 练习计划 → 进入练习\n练习后查看统计，决定下一次练什么', 'schedule', 'plan'),
    (128, 142, '08 换上你的吉他', '声卡 → 输入与输出 → 跟拍校准\n开始练习，一小节预备后进入评分', 'live', 'home'),
    (142, 150, '现在，听见并看见你的节奏', '准备真实吉他实录，即可替换本预览的静态镜头\nRhythm Cop · Windows', 'end', None),
]


def srt_time(seconds):
    ms = round(seconds * 1000)
    return f'{ms//3600000:02}:{ms//60000%60:02}:{ms//1000%60:02},{ms%1000:03}'


def write_timeline(name, scenes):
    items = [dict(start=s, end=e, title=t, detail=d, kind=k, ui=u)
             for s, e, t, d, k, u in scenes]
    (OUT / f'{name}-timeline.json').write_text(
        json.dumps(items, ensure_ascii=False, indent=2), encoding='utf-8')
    subtitles = []
    for i, (s, e, title, detail, _, _) in enumerate(scenes, 1):
        subtitles.append(f'{i}\n{srt_time(s)} --> {srt_time(e)}\n{title}\n{detail}\n')
    (OUT / f'{name}.srt').write_text('\n'.join(subtitles), encoding='utf-8-sig')


def main():
    audio = OUT / 'assets' / 'audio'
    audio.mkdir(parents=True, exist_ok=True)
    before = [0, -65, 0, 75, 0, -48, 0, 52, 0, -80, 0, 90,
              0, -55, 0, 70, 0, -60, 0, 65, 0, -75, 0, 80]
    manifest = {'notice': '合成演示，非真人录音，非训练提升证据',
                'sample_rate': RATE, 'duration_seconds': 16,
                'settings': {'bpm': 100, 'beats_per_bar': 4, 'beat_unit': 4,
                             'subdivision': 'quarter', 'tolerance_ms': 20,
                             'calibration_ms': 0, 'score': None}, 'files': []}
    for name, deltas in [('demo_before', before), ('demo_after', [0] * 24)]:
        samples = [0.] * (16 * RATE)
        attacks = []
        for i, delta in enumerate(deltas):
            target = (i + 1) * .6
            actual = target + delta / 1000
            tone(samples, actual, frequency=196 if i % 4 == 0 else 246.94)
            attacks.append({'target_ms': round(target * 1000),
                            'onset_ms': round(actual * 1000), 'delta_ms': delta})
        save_wav(audio / f'{name}.wav', samples)
        manifest['files'].append({'name': f'{name}.wav', 'attacks': attacks,
                                  'expected_on_time': sum(abs(d) <= 20 for d in deltas),
                                  'expected_early': sum(d < -20 for d in deltas),
                                  'expected_late': sum(d > 20 for d in deltas)})
    # Original, deliberately sparse 100 BPM percussion bed and cue sounds.
    samples = [0.] * (45 * RATE)
    for beat in range(75):
        t = beat * .6
        if 3.6 <= t < 4.8:  # Comedic pause before the 'caught' scene.
            continue
        tone(samples, t, 90 if beat % 4 == 0 else 880, .13 if beat % 4 == 0 else .055, .1)
    for start in [4.05, 4.22, 4.39]:
        tone(samples, start, 660, .14, .12)
    for i in range(24):
        t = 9 + i * .6
        tone(samples, t + before[i] / 1000, 246.94, .16)
    for start, freq in [(41, 392), (41.2, 493.88), (41.4, 587.33)]:
        tone(samples, start, freq, .15, .3)
    # Brief fades keep cuts clean.
    for i in range(RATE):
        samples[-RATE + i] *= 1 - i / RATE
    save_wav(audio / 'promo_soundtrack.wav', samples)
    (audio / 'demo-manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding='utf-8')
    (audio / 'RIGHTS.txt').write_text(
        '这些音频由 tools/promo/generate_assets.py 程序合成，未使用第三方歌曲、采样或真人声音。\n'
        'demo_before / demo_after 是预设节奏样例；不得作为练习效果、真人准确率对比或用户证言。\n'
        'promo_soundtrack 是节奏音效底轨，无口播。\n', encoding='utf-8')
    write_timeline('promo-45s', PROMO)
    write_timeline('feature-demo-150s', DEMO)
    print(f'Created audio, manifests, timelines and subtitles in {OUT}')


if __name__ == '__main__':
    main()
