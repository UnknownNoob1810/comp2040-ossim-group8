#!/usr/bin/env python3
"""Live demo of ossim in the browser (Python 3, standard library only).

    make
    python3 demo/server.py            # then open http://localhost:8000

GET /            sends demo/index.html.
GET /run?args=   runs ./ossim with these arguments plus --trace --gantt and
                 sends back what it printed. The page only draws this output,
                 every number in it comes from the simulator.
"""
import json
import shlex
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parent.parent
MAX_OUTPUT = 3_000_000      # characters, more than this is too much for the page


def run_ossim(text):
    """Run ossim with the arguments in text, return the result for the page."""
    args = shlex.split(text)
    if not args:
        raise ValueError("give a workload file first")
    workload = (ROOT / args[0]).resolve()
    if ROOT / "workloads" not in workload.parents or not workload.is_file():
        raise ValueError("the first argument must be a file in workloads/")
    if "--csv" in args:
        raise ValueError("--csv is not used in the demo")
    # A list of arguments, so no shell sees the text typed in the page.
    done = subprocess.run(["./ossim", *args, "--trace", "--gantt"], cwd=ROOT,
                          capture_output=True, text=True, timeout=10)
    if done.returncode != 0:
        raise ValueError(done.stderr.strip() or "ossim failed")
    if len(done.stdout) > MAX_OUTPUT:
        raise ValueError("the output is too long, use a smaller --max-ticks")
    return {"output": done.stdout, "workload": workload.read_text()}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/":
            self.send(200, "text/html", (ROOT / "demo/index.html").read_bytes())
        elif url.path == "/run":
            try:
                result = run_ossim(parse_qs(url.query).get("args", [""])[0])
            except subprocess.TimeoutExpired:
                result = {"error": "ossim ran for more than 10 seconds"}
            except (ValueError, OSError) as err:
                result = {"error": str(err)}
            self.send(200, "application/json", json.dumps(result).encode())
        else:
            self.send(404, "text/plain", b"not found")

    def send(self, status, kind, body):
        self.send_response(status)
        self.send_header("Content-Type", kind + "; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass                # keep the terminal quiet during the demo


if __name__ == "__main__":
    if not (ROOT / "ossim").exists():
        sys.exit("ossim is not built yet, run make first")
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8000
    print(f"ossim demo: http://localhost:{port}  (Ctrl+C to stop)", flush=True)
    try:
        ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
    except KeyboardInterrupt:
        print()
