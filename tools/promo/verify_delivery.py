"""Verify finished video metadata, full decoding, and local delivery links."""
from html.parser import HTMLParser
import json
from pathlib import Path
import subprocess
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs/promo'


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = []

    def handle_starttag(self, tag, attrs):
        for key, value in attrs:
            if key in ('href', 'src', 'poster') and value:
                self.links.append(value)


def main():
    report = {'videos': [], 'html_links': {}, 'ui_capture_count': len(list((OUT / 'assets/ui').glob('*.png')))}
    for name, width, height, duration in [('promo-45s-preview.mp4', 1080, 1920, 45),
                                          ('feature-demo-150s-preview.mp4', 1920, 1080, 150)]:
        path = OUT / name
        result = json.loads(subprocess.check_output([
            'ffprobe', '-v', 'error', '-show_entries',
            'format=duration:stream=codec_name,width,height,r_frame_rate',
            '-of', 'json', str(path)], text=True))
        video, audio = result['streams']
        assert (video['width'], video['height']) == (width, height)
        assert video['codec_name'] == 'h264' and audio['codec_name'] == 'aac'
        assert video['r_frame_rate'] == '30/1'
        assert abs(float(result['format']['duration']) - duration) < .05
        subprocess.run(['ffmpeg', '-v', 'error', '-xerror', '-i', str(path), '-f', 'null', '-'], check=True)
        report['videos'].append({'file': name, 'width': width, 'height': height,
                                 'duration_seconds': duration, 'fps': 30,
                                 'bytes': path.stat().st_size, 'full_decode': 'passed'})
    for name in ['index.html', 'production-guide.html']:
        parser = Links()
        parser.feed((OUT / name).read_text(encoding='utf-8'))
        local = [p for p in parser.links if not p.startswith(('http:', 'https:', '#', 'mailto:'))]
        missing = [p for p in local if not (OUT / unquote(p.split('#')[0])).exists()]
        assert not missing, (name, missing)
        report['html_links'][name] = {'checked': len(local), 'missing': missing}
    assert report['ui_capture_count'] == 8
    (OUT / 'delivery-verification.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
