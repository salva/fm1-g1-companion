"""Prepare the G1 firmware's default XQ bank in Cargo's private build tree."""

import hashlib
from pathlib import Path
import runpy
import shutil
import sys


source, core = map(Path, sys.argv[1:])
stage = runpy.run_path(str(source / "tools/samples/stage_xq.py"))["stage"]
if core.exists():
    shutil.rmtree(core)
shutil.copytree(source / "core", core)
stage(core, source / "assets/xq")

# Fingerprint actual render inputs, including local edits and the generated bank.
digest = hashlib.sha256(Path("native/render.c").read_bytes())
for path in sorted(core.rglob("*")):
    if path.is_file():
        digest.update(path.relative_to(core).as_posix().encode() + b"\0")
        digest.update(hashlib.sha256(path.read_bytes()).digest())
print(digest.hexdigest())
