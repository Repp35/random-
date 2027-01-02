#!/usr/bin/env python3
"""Run the distribution build and isolated Exodus RP7 regression suites."""
from pathlib import Path
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
lua = shutil.which('texlua') or shutil.which('lua')
if not lua:
    raise SystemExit('Install Lua 5.3+ or texlua to run the regression suites')
commands = [
    [sys.executable, 'scripts/exodus_rp7/build_dist.py', '--check'],
    [sys.executable, 'tests/rp7_build.py'],
    *[[lua, f'tests/{name}.lua'] for name in (
        'exodus_rp7', 'rp7_features', 'rp7_recorder', 'rp7_lifecycle', 'rp7_automatic_rate', 'rp7_reactions', 'rp7_welcome', 'rp7_prediction', 'rp7_spam_window',
    )],
]
for command in commands:
    print('+ ' + ' '.join(command), flush=True)
    result = subprocess.run(command, cwd=root)
    if result.returncode:
        raise SystemExit(result.returncode)
print('All Exodus RP7 suites passed')
