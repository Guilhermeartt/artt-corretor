#!/usr/bin/env python3
"""Compatibility entrypoint for browser integration against the running artt engine."""
from pathlib import Path
import subprocess
import sys

if len(sys.argv) != 1:
    raise SystemExit('Uso: python3 tests/run-integration.py (inicie o motor artt antes)')
raise SystemExit(subprocess.run([sys.executable, str(Path(__file__).with_name('run-browser.py'))]).returncode)
