import os
import re
import signal
import subprocess
import tempfile
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from socketserver import ThreadingMixIn
from threading import BoundedSemaphore
from time import monotonic

MAX_BYTES = 8 * 1024 * 1024
FORMAT = r"(musicxml|xml|mxl|gp|gpx|gp3|gp4|gp5)"
PARSE = re.compile(r"/parse/" + FORMAT)
RENDER = re.compile(
    r"/render/" + FORMAT + r"/([0-9]{1,4})/(standard|tablature|combined)/(preview|playback|practice|practice-preview)"
)
MAX_RENDER_BYTES = 32 * 1024 * 1024
REQUESTS = BoundedSemaphore(1)


class Worker(ThreadingMixIn, HTTPServer):
    daemon_threads = True

    def process_request(self, request, address):
        if not REQUESTS.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, address)
        except BaseException:
            REQUESTS.release()
            raise

    def process_request_thread(self, request, address):
        try:
            super().process_request_thread(request, address)
        finally:
            REQUESTS.release()


class ParseRequest(BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(5)
        super().setup()

    def reply(self, status, body=b""):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_POST(self):
        render = RENDER.fullmatch(self.path)
        match = render or PARSE.fullmatch(self.path)
        length = self.headers.get("Content-Length", "")
        if not match or not length.isascii() or not length.isdigit() or len(length) > 8:
            self.reply(400)
            return
        size = int(length)
        if size <= 0 or size > MAX_BYTES:
            self.reply(413)
            return
        try:
            with tempfile.TemporaryDirectory() as temp:
                directory = Path(temp)
                score = directory / ("score." + match[1])
                deadline = monotonic() + 10
                with score.open("wb") as target:
                    while size > 0:
                        chunk = self.rfile.read1(min(size, 16384))
                        if not chunk or monotonic() >= deadline:
                            self.reply(408)
                            return
                        target.write(chunk)
                        size -= len(chunk)
                render_args = render.groups()[1:] if render else ()
                status, body = run_score_tool(score, directory, render_args)
                self.reply(status, body)
        except TimeoutError:
            self.reply(408)
        except OSError:
            self.reply(503)


def run_score_tool(score, directory, render_args):
    output = directory / "output.json"
    max_result = MAX_RENDER_BYTES if render_args else MAX_BYTES
    with output.open("wb") as result:
        process = subprocess.Popen(
            ["/usr/bin/prlimit", f"--fsize={max_result}", "--cpu=28", "--",
             "/usr/bin/python3", "/worker/parser_sandbox.py", str(score), *render_args],
            cwd="/worker",
            env={"BEATPECK_NODE": "/usr/local/bin/node", "TMPDIR": str(directory),
                 "HOME": str(directory)},
            stdout=result,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        try:
            code = process.wait(timeout=30)
        except subprocess.TimeoutExpired:
            return 504, b""
        finally:
            # Clean up converter children even if the parser has already exited.
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.wait()
    if code in (65, 66, -signal.SIGXFSZ) or (render_args and code == 1):
        return 422, b""
    if code != 0 or not 0 < output.stat().st_size <= max_result:
        return 503, b""
    return 200, output.read_bytes()


if __name__ == "__main__":
    Worker(("0.0.0.0", 8081), ParseRequest).serve_forever()
