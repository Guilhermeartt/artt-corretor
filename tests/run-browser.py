#!/usr/bin/env python3
"""Run the extension fixture against an already running local artt engine.

Needs Playwright and its Chromium where Node can find them: `npm install --no-save playwright`
in the repository, or ARTT_TEST_DEPS pointing to a folder that has node_modules.
"""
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
    if env.get('ARTT_TEST_DEPS'):
        env.setdefault('NODE_PATH', str(Path(env['ARTT_TEST_DEPS']) / 'node_modules'))
    result = subprocess.run(['node', str(root / 'tests' / 'browser-integration.cjs')], env=env)
    sys.exit(result.returncode)
finally:
    server.shutdown()
