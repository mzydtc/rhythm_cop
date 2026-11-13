"""Assemble editable scene PNGs and original audio into H.264 preview videos."""
import argparse
import json
from pathlib import Path
import subprocess
import wave

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs' / 'promo'
WORK = ROOT / 'build' / 'promo'


def run(args):
    subprocess.run(args, check=True, cwd=ROOT)


def narration(edition, timeline):
    clips = []
    for i, scene in enumerate(timeline):
        source = OUT / 'assets/audio/narration' / f'{edition}-{i:02}.wav'
        with wave.open(str(source), 'rb') as f:
            length = f.getnframes() / f.getframerate()
        duration = scene['end'] - scene['start']
        speed = max(1, length / (duration - .5))
        clip = WORK / f'{edition}-voice-{i:02}.wav'
        run(['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-i', str(source),
             '-af', f'atempo={speed:.6f},adelay=180,apad', '-t', str(duration),
             '-ar', '48000', '-ac', '1', str(clip)])
        clips.append(clip)
    output = OUT / 'assets/audio' / f'{edition}-narration.wav'
    with wave.open(str(output), 'wb') as writer:
        writer.setparams((1, 2, 48000, 0, 'NONE', 'not compressed'))
        for clip in clips:
            with wave.open(str(clip), 'rb') as reader:
                writer.writeframes(reader.readframes(reader.getnframes()))
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--narration-only', action='store_true',
                        help='Build both full-length narration WAVs from the scene clips.')
    args = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)
    for edition, width, height in [('promo-45s', 1080, 1920), ('feature-demo-150s', 1920, 1080)]:
        timeline = json.loads((OUT / f'{edition}-timeline.json').read_text(encoding='utf-8'))
        if args.narration_only:
            output = narration(edition, timeline)
            print(f'Built {output}', flush=True)
            continue
        segments = []
        for i, scene in enumerate(timeline):
            segment = WORK / f'{edition}-{i:02}.mp4'
            duration = scene['end'] - scene['start']
            # Subtle motion preserves text readability and gives still captures pacing.
            vf = (f"zoompan=z='1+0.000012*on':x='iw/2-iw/zoom/2':y='ih/2-ih/zoom/2':"
                  f'd={duration*30}:s={width}x{height}:fps=30,format=yuv420p')
            run(['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y',
                 '-i', str(OUT / 'assets' / 'frames' / f'{edition}-{i:02}.png'),
                 '-vf', vf, '-t', str(duration), '-an', '-c:v', 'libx264',
                 '-preset', 'veryfast', '-crf', '20', str(segment)])
            segments.append(segment)
        concat = WORK / f'{edition}-concat.txt'
        concat.write_text('\n'.join("file '" + p.as_posix().replace("'", "'\\''") + "'" for p in segments), encoding='utf-8')
        visual = WORK / f'{edition}-visual.mp4'
        run(['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-f', 'concat',
             '-safe', '0', '-i', str(concat), '-c', 'copy', str(visual)])
        output = OUT / f'{edition}-preview.mp4'
        if edition == 'promo-45s':
            run(['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-i', str(visual),
                 '-i', str(OUT / 'assets/audio/promo_soundtrack.wav'), '-c:v', 'copy',
                 '-c:a', 'aac', '-b:a', '192k', '-shortest', '-movflags', '+faststart', str(output)])
        else:
            # Play the two original samples exactly over their demonstration scenes.
            # Other scenes intentionally leave room for the user's recorded narration.
            run(['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-i', str(visual),
                 '-i', str(OUT / 'assets/audio/demo_before.wav'),
                 '-i', str(OUT / 'assets/audio/demo_after.wav'),
                 '-filter_complex', '[1:a]adelay=28000[a];[2:a]adelay=62000[b];[a][b]amix=inputs=2:normalize=0,apad=whole_dur=150[out]',
                 '-map', '0:v', '-map', '[out]', '-c:v', 'copy', '-c:a', 'aac',
                 '-b:a', '192k', '-t', '150', '-movflags', '+faststart', str(output)])
        print(f'Built {output}', flush=True)


if __name__ == '__main__':
    main()
