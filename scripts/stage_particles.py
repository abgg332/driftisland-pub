#!/usr/bin/env python3
"""Stage compact particle background assets (3.2.54)."""
import pathlib, sys, shutil

root = pathlib.Path(__file__).resolve().parents[1]
stage = pathlib.Path(sys.argv[1])
scheme = sys.argv[2] if len(sys.argv) > 2 else ''
src = root / 'particles' / 'assets' / 'NightScenes'
dst = stage / 'Library' / 'Application Support' / 'DriftIslandParticles' / 'NightScenes'
dst.mkdir(parents=True, exist_ok=True)
total = 0
for f in sorted(src.iterdir()):
    if f.suffix.lower() in ('.jpg', '.png'):
        shutil.copy2(f, dst / f.name)
        total += f.stat().st_size
print('DriftIslandParticles staged: %d files, %d bytes; scheme=%s' % (len(list(dst.iterdir())), total, scheme))
