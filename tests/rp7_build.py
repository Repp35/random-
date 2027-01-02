"""Verify that incomplete module manifests cannot silently ship a partial bundle."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

source = Path(__file__).resolve().parents[1] / 'scripts/exodus_rp7'
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory) / 'exodus_rp7'
    shutil.copytree(source, root)
    def run(*args):
        return subprocess.run([sys.executable, str(root / 'build_dist.py'), *args], capture_output=True, text=True)
    assert run('--check').returncode == 0
    (root / 'modules/unlisted.luau').write_text('-- omitted module\n')
    result = run()
    assert result.returncode != 0 and 'unlisted.luau' in result.stderr
    (root / 'modules/unlisted.luau').unlink()
    (root / 'modules_order.txt').write_text((root / 'modules_order.txt').read_text() + 'startup.luau\n')
    assert run().returncode != 0
    assert run('--typo').returncode != 0
print('RP7 build validation OK')
