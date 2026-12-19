"""Exercise publication only on an isolated loopback API with a disposable database."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import build_opener, HTTPCookieProcessor, ProxyHandler, Request
from zipfile import ZipFile


def check(base, password, package):
    admin = build_opener(ProxyHandler({}), HTTPCookieProcessor())
    public = build_opener(ProxyHandler({}))

    def call(path, method='GET', data=None, status=200, authenticated=False, csrf=True):
        headers = {}
        if authenticated and csrf and method != 'GET':
            token = json.loads(call('/admin/csrf', authenticated=True))
            headers[token['header']] = token['token']
        if data is not None:
            headers['Content-Type'] = ('application/x-www-form-urlencoded' if path == '/login'
                                       else 'application/json' if method == 'PUT'
                                       else 'application/octet-stream')
        request = Request(base + path, data, headers, method=method)
        try:
            response = (admin if authenticated else public).open(request, timeout=45)
        except HTTPError as error:
            response = error
        with response:
            assert response.status == status, (method, path, response.status, status)
            return response.read()

    for _ in range(80):
        try:
            if json.loads(call('/healthz'))['status'] == 'UP':
                break
        except URLError:
            time.sleep(.25)
    else:
        raise RuntimeError('Local test API did not start')
    call('/login', 'POST', urlencode(dict(username='admin', password=password)).encode(), 204, True)
    releases = '/admin/api/releases/windows-x64/'
    downloads = '/v1/releases/windows-x64/'
    latest = downloads + 'latest'
    old, new = '0.1.3', '0.1.4'
    fixture = io.BytesIO()
    with ZipFile(fixture, 'w') as archive:
        archive.writestr('BeatPeck/fixture.txt', 'test')
    previous = fixture.getvalue()
    payload = package.read_bytes() if package else previous
    publish = b'{"published":true}'
    call(releases + old, 'POST', b'invalid', 400, True)
    first = json.loads(call(releases + old, 'POST', previous, 201, True))
    assert not first['published'] and first['publishedAt'] == 0
    call(latest, status=404)
    call(first['downloadPath'], status=404)
    call(releases + old, 'PUT', publish, 204, True)
    draft = json.loads(call(releases + new + '/draft', 'POST', payload, 201, True))
    assert not draft['published'] and draft['publishedAt'] == 0
    assert draft['sha256'] == hashlib.sha256(payload).hexdigest()
    call(releases + new, 'PUT', publish, 403)
    call(releases + new, 'PUT', publish, 403, True, csrf=False)
    call(draft['downloadPath'], status=404)
    assert json.loads(call(latest))['version'] == old
    assert call(first['downloadPath']) == previous
    print('PASS private draft, rejected unauthorized publication, previous release unchanged')
    call(releases + new, 'PUT', publish, 204, True)
    active = json.loads(call(latest))
    assert active['version'] == new and active['published'] and active['publishedAt'] > 0
    assert call(draft['downloadPath']) == payload
    call(releases + new, 'PUT', b'{"published":false}', 204, True)
    call(draft['downloadPath'], status=404)
    assert json.loads(call(latest))['version'] == old
    print('PASS explicit publish, byte-identical download, withdrawal and fallback')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('jar', type=Path)
    parser.add_argument('--java', default='java')
    parser.add_argument('--package', type=Path, help='Optional signed Windows x64 0.1.4 ZIP')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        with socket.socket() as listener:
            listener.bind(('127.0.0.1', 0))
            port = listener.getsockname()[1]
        password = secrets.token_urlsafe(24)
        env = {k: v for k, v in os.environ.items() if not k.startswith(('RHYTHM_', 'SPRING_'))}
        env.update(RHYTHM_ADMIN_PASSWORD=password, RHYTHM_ADMIN_MFA_ENABLED='false')
        proc = subprocess.Popen([args.java, '-jar', str(args.jar.resolve()),
                                 '--spring.profiles.active=local', '--server.address=127.0.0.1',
                                 f'--server.port={port}', '--spring.datasource.url=jdbc:sqlite:test.db'],
                                cwd=directory, env=env, stdout=subprocess.DEVNULL)
        try:
            check(f'http://127.0.0.1:{port}', password, args.package)
        finally:
            proc.terminate()
            proc.wait(timeout=10)
