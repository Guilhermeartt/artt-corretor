#!/usr/bin/env python3
"""Run the extension fixture against an already running local artt engine."""
import functools
import http.server
import os
from pathlib import Path
import subprocess
import sys
import threading

root = Path(__file__).resolve().parents[1]
fixture = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(root / 'extension' / 'tests'))
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), fixture)
threading.Thread(target=server.serve_forever, daemon=True).start()
try:
    env = os.environ.copy()
    env['ARTT_FIXTURE_URL'] = f'http://127.0.0.1:{server.server_port}/fixture.html'
    env.setdefault('NODE_PATH', '/tmp/artt-test-deps/node_modules')
    env.setdefault('PLAYWRIGHT_BROWSERS_PATH', '/tmp/artt-pw-browsers')
    result = subprocess.run(['node', str(root / 'tests' / 'browser-integration.cjs')], env=env)
    sys.exit(result.returncode)
finally:
    server.shutdown()
