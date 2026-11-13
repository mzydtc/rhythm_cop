"""Seed the running loopback-only, simulated-delivery development server via APIs."""
import base64
import hashlib
import hmac
import http.cookiejar
import io
import json
import math
from pathlib import Path
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import wave
import zipfile
from datetime import datetime, timedelta, timezone

ROOT = Path(__file__).resolve().parent
CREDENTIALS = ROOT / 'target/local-test-credentials.json'
BASE = 'http://127.0.0.1:8080'
LOCAL = timezone(timedelta(hours=8))


def encode(value):
    return json.dumps(value, ensure_ascii=False, separators=(',', ':')).encode('utf-8')


def totp(secret):
    key = base64.b32decode(secret + '=' * (-len(secret) % 8))
    digest = hmac.new(key, struct.pack('>Q', int(time.time()) // 30), hashlib.sha1).digest()
    offset = digest[-1] & 15
    return f'{(struct.unpack(">I", digest[offset:offset + 4])[0] & 0x7fffffff) % 1000000:06}'


def archive(files):
    output = io.BytesIO()
    with zipfile.ZipFile(output, 'w', compression=zipfile.ZIP_STORED) as zipped:
        for name, content in files.items():
            info = zipfile.ZipInfo(name, (2026, 11, 12, 0, 0, 0))
            zipped.writestr(info, content)
    return output.getvalue()


class Api:
    def __init__(self):
        self.browser = urllib.request.build_opener(
            urllib.request.ProxyHandler({}),
            urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()),
        )

    def call(self, method, path, body=None, token=None, headers=None, raw=False):
        headers = dict(headers or {})
        if token:
            headers['Authorization'] = 'Bearer ' + token
        if body is not None and not isinstance(body, bytes):
            body = encode(body)
            headers['Content-Type'] = 'application/json'
        request = urllib.request.Request(BASE + path, data=body, headers=headers, method=method)
        try:
            with self.browser.open(request, timeout=90) as response:
                data = response.read()
                return data if raw else json.loads(data) if data else None
        except urllib.error.HTTPError as error:
            raise RuntimeError(f'{method} {path}: HTTP {error.code}: '
                               f'{error.read().decode("utf-8", errors="replace")}') from None

    def admin(self, path, body, method='POST'):
        csrf = self.call('GET', '/admin/csrf')
        return self.call(method, path, body, headers={csrf['header']: csrf['token']})


def main():
    credentials = json.loads(CREDENTIALS.read_text(encoding='utf-8-sig'))
    if '--totp' in sys.argv:
        print(totp(credentials['mfaSecret']))
        return
    api = Api()
    assert api.call('GET', '/healthz')['status'] == 'UP'
    csrf = api.call('GET', '/admin/csrf')
    api.call('POST', '/login', urllib.parse.urlencode({
        'username': credentials['adminUsername'], 'password': credentials['adminPassword'],
    }).encode(), headers={csrf['header']: csrf['token'],
                          'Content-Type': 'application/x-www-form-urlencoded'})
    status = api.call('GET', '/admin/mfa/status')
    if not status['enrolled']:
        credentials['mfaSecret'] = api.admin('/admin/mfa/enroll', {
            'bootstrapToken': credentials['bootstrapToken'],
        })['secret']
        CREDENTIALS.write_text(json.dumps(credentials, indent=2), encoding='utf-8')
    api.admin('/admin/mfa/verify', {'code': totp(credentials['mfaSecret'])})
    dashboard = api.call('GET', '/admin/api/dashboard')
    if not dashboard['simulated']:
        raise RuntimeError('Refusing to seed a server with real verification delivery.')
    user = next((u for u in dashboard['users'] if u['contact'] == credentials['testEmail']), None)
    if user is None:
        registration = api.call('POST', '/v1/registrations', {
            'channel': 'EMAIL', 'contact': credentials['testEmail'],
        })
        path = '/v1/registrations/' + registration['id']
        api.admin('/admin/api/registrations/' + registration['id'] + '/review', {
            'approve': True, 'reason': 'Local development test fixture',
        })
        api.call('POST', path + '/ready', token=registration['registrationToken'])
        sent = api.admin('/admin/api/registrations/' + registration['id'] + '/send-code', {
            'operation': str(uuid.uuid4()),
        })
        api.call('POST', path + '/activate', {
            'code': sent['testCode'], 'password': credentials['testPassword'],
        }, token=registration['registrationToken'])
    login = {'channel': 'EMAIL', 'identifier': credentials['testEmail'],
             'password': credentials['testPassword']}
    session = api.call('POST', '/v1/sessions', login)
    token = session['accessToken']
    account = session['workspace']['accountId']
    for capability in ['history.sync', 'statistics.advanced', 'score.parse']:
        api.admin(f'/admin/api/users/{account}/entitlements', {
            'capability': capability, 'enabled': True, 'days': 0,
        })
    workspace = api.call('GET', '/v1/session', token=token)
    assert all(v['enabled'] for v in workspace['capabilities'].values())

    # Keep generated IDs/dates stable so reruns do not duplicate immutable assets.
    fixture = ROOT / 'target/local-test-fixture.json'
    if fixture.exists():
        manifest = json.loads(fixture.read_text(encoding='utf-8'))
        if manifest['accountId'] != account:
            raise RuntimeError('Fixture belongs to another database; use a separate fixture file.')
    else:
        manifest = {'accountId': account, 'date': datetime.now(LOCAL).date().isoformat(),
                    'projects': ['project-' + uuid.uuid4().hex for _ in range(2)],
                    'items': ['item-' + uuid.uuid4().hex for _ in range(4)]}
        fixture.write_text(json.dumps(manifest, indent=2), encoding='utf-8')
    today = datetime.fromisoformat(manifest['date']).replace(tzinfo=LOCAL)
    p1, p2 = manifest['projects']
    items = manifest['items']
    names = ['四分音符稳拍', '八分音符提速', '空拍节奏保持', '已归档练习']
    state = {'archived': False, 'deleted': False, 'pinned': False}
    projects = [dict(state, id=p1, name='测试 · 基础节奏', currentBpm=80, targetBpm=120),
                dict(state, id=p2, name='测试 · 节奏进阶', currentBpm=100, targetBpm=140)]
    rows = [dict(state, id=item, projectId=p1 if i < 2 else p2, name=names[i],
                 archived=i == 3, pinned=i == 0) for i, item in enumerate(items)]
    documents = {}
    methods = ['steady', 'ramp', 'silent']
    for i, item in enumerate(items[:3]):
        plan = {'period': 'day', 'start': today.date().isoformat(), 'dailyMinutes': 10,
                'bpm': 100, 'targetBpm': 120, 'method': methods[i], 'accuracyGoal': 85}
        documents[f'{item}/plan-day-{plan["start"]}.json'] = plan
        week = dict(plan, period='week', start=(today - timedelta(days=today.weekday())).date().isoformat())
        documents[f'{item}/plan-week-{week["start"]}.json'] = week
        if i < 2:
            documents[f'{item}/check-in-{plan["start"]}.json'] = {'date': plan['start']}
    library = api.call('GET', '/v1/library', token=token)
    library['projects'] = [p for p in library['projects'] if p['id'] not in manifest['projects']] + projects
    library['items'] = [i for i in library['items'] if i['id'] not in items] + rows
    library.setdefault('documents', {}).update(documents)
    saved = api.call('PUT', '/v1/library', library, token=token)

    def upload(kind, scope, name, payload, summary=None):
        headers = {'Content-Type': 'application/octet-stream'}
        if summary:
            headers['X-Asset-Summary'] = base64.urlsafe_b64encode(encode(summary)).decode()
        listing = api.call('GET', f'/v1/assets/{kind}/{scope}', token=token)['entries']
        existing = next((entry for entry in listing if entry['id'] == name), None)
        if existing and existing['digest'] == hashlib.sha256(payload).hexdigest():
            return existing
        if existing and kind == 'score':
            headers['X-Asset-Base'] = existing['digest']
        return api.call('PUT', f'/v1/assets/{kind}/{scope}/{name}', payload, token, headers)

    for i, item in enumerate(items[:3]):
        notes = ''.join('<note><pitch><step>E</step><octave>4</octave></pitch>'
                        '<duration>1</duration><type>quarter</type></note>' for _ in range(4))
        xml = (f'<?xml version="1.0" encoding="UTF-8"?><score-partwise version="4.0">'
               f'<work><work-title>测试谱例 {i + 1}</work-title></work><part-list>'
               '<score-part id="P1"><part-name>Guitar</part-name></score-part></part-list>'
               '<part id="P1"><measure number="1"><attributes><divisions>1</divisions>'
               '<key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time>'
               '<clef><sign>G</sign><line>2</line></clef></attributes><sound tempo="100"/>'
               + notes + '</measure></part></score-partwise>').encode('utf-8')
        parsed = api.call('POST', '/v1/scores/parse/musicxml', xml, token,
                          {'Content-Type': 'application/octet-stream'})
        assert parsed['tracks'][0]['score']['measures']
        name = 'import-20261112-demo/exercise.musicxml'
        upload('score', item, 'files', archive({
            'notation/' + name: xml,
            'selection.json': encode({'file': name, 'trackIndex': 0, 'trackName': 'Guitar'}),
        }))

    settings = {'bpm': 100, 'subdivision': 'quarter', 'toleranceMs': 20, 'calibrationMs': 0,
                'beatsPerBar': 4, 'beatUnit': 4}
    rounds = 0
    for days_ago in range(6, -1, -1):
        for i, item in enumerate(items[:3]):
            if days_ago == 0 and i == 2:
                continue
            ended = today - timedelta(days=days_ago) + timedelta(hours=9, minutes=i * 15)
            on_time = 940 - days_ago * 15 - i * 10
            timing = {'total': 1000, 'onTime': on_time, 'early': (1000-on_time)//2,
                      'late': (1000-on_time)-(1000-on_time)//2, 'bestCombo': 40+days_ago}
            detail = dict(settings, endedAt=ended.isoformat(), durationMs=600000,
                          currentBpm=100, targetBpm=120, itemId=item, method='steady', timing=timing)
            upload('progress', item, f'session-demo-{days_ago}-{i}.json', encode(detail))
            api.call('POST', '/v1/history/practices', {
                'id': str(uuid.uuid5(uuid.NAMESPACE_URL, account + f'/demo/{days_ago}/{i}')),
                'endedAt': int(ended.timestamp()), 'durationMs': 600000,
                'label': '测试 · ' + names[i], 'hits': 1000, 'onTime': on_time,
            }, token)
            rounds += 1

    # Synthetic audio only: no microphone or existing recordings are accessed.
    audio = io.BytesIO()
    rate, seconds = 16000, 8
    with wave.open(audio, 'wb') as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(rate)
        samples = []
        for frame in range(rate * seconds):
            t = frame / rate
            phase = t % 0.6
            value = 0.18 * math.exp(-phase * 70) * math.sin(2 * math.pi * 440 * phase) if phase < 0.09 else 0
            samples.append(struct.pack('<h', int(value * 32767)))
        wav.writeframes(b''.join(samples))
    summary = {'recordedAt': (today + timedelta(hours=10)).isoformat(), 'durationMs': seconds*1000,
               'bpm': 100, 'practiceProjectId': p1, 'practiceItemId': items[0],
               'practiceLabel': '测试 · 合成节拍录音',
               'statistics': {'total': 14, 'onTime': 14, 'early': 0, 'late': 0, 'lastCombo': 14, 'bestCombo': 14}}
    package = archive({'recording.wav': audio.getvalue(), 'summary.json': encode(summary),
                       'snapshot.json': encode({'settings': settings, 'practiceStartMs': 0})})
    upload('recording', 'all', 'take-demo-synthetic', package, summary)
    downloaded = api.call('GET', '/v1/assets/recording/all/take-demo-synthetic', token=token, raw=True)
    assert downloaded == package
    with zipfile.ZipFile(io.BytesIO(downloaded)) as zipped:
        with wave.open(io.BytesIO(zipped.read('recording.wav'))) as wav:
            assert wav.getnframes() == rate * seconds

    other = api.call('POST', '/v1/sessions', login)['accessToken']
    assert api.call('GET', '/v1/library', token=other)['revision'] == saved['revision']
    stats = api.call('GET', '/v1/statistics/practices', token=other)
    assert stats['sessions'] >= rounds
    result = {'account': credentials['testEmail'], 'projects': len(projects), 'items': len(rows),
              'practiceRecords': rounds, 'scoreFiles': 3, 'recordings': 1,
              'statistics': stats, 'api': BASE, 'admin': 'http://127.0.0.1:5173'}
    (ROOT / 'target/local-test-result.json').write_bytes(encode(result))
    api.call('DELETE', '/v1/session', token=other)
    api.call('DELETE', '/v1/session', token=token)
    api.admin('/logout', None)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
