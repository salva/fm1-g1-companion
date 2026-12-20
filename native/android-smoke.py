"""Linux: cargo rustc --locked --lib -- --cfg test
python3 native/android-smoke.py target/debug/libfm1_h1.so proyecto.json
Use a valid several-second synthetic project. Each child loads H1 afresh.
"""

import ctypes
import hashlib
import multiprocessing
from pathlib import Path
import shutil
import sys
import tempfile
import threading
import time


def worker(library, project, cache, cancel):
    lib = ctypes.CDLL(str(library.resolve()))
    out = ctypes.create_string_buffer(69)
    with tempfile.TemporaryDirectory(dir=cache) as directory:
        request = Path(directory)
        shutil.copy(project, request / "project.json")
        if cancel:
            def interrupt():
                while not (request / "audio.partial").exists():
                    time.sleep(0.0001)
                lib.fm1_android_cancel()

            threading.Thread(target=interrupt, daemon=True).start()
        status = lib.fm1_android_render(bytes(request), out)
        if cancel:
            assert status == -1 and (request / "audio.partial").exists()
            assert not list(cache.glob("*.wav"))
        else:
            assert status == 0
            wav = cache / out.value.decode()
            with wav.open("rb") as stream:
                digest = hashlib.file_digest(stream, "sha256").digest()
            assert digest == wav.with_suffix(".sha256").read_bytes()


def check(library, project, cache):
    def run(cancel=False):
        child = multiprocessing.Process(target=worker, args=(library, project, cache, cancel))
        child.start()
        child.join(60)
        if child.is_alive():
            child.kill()
            child.join()
        assert child.exitcode == 0

    run(cancel=True)
    run()
    wav, = cache.glob("*.wav")
    inode = wav.stat().st_ino
    expected = wav.with_suffix(".sha256").read_bytes()
    run()
    assert inode == wav.stat().st_ino
    with wav.open("r+b") as stream:
        stream.seek(-1, 2)
        byte = stream.read(1)[0]
        stream.seek(-1, 2)
        stream.write(bytes([byte ^ 1]))
    run()
    assert inode != wav.stat().st_ino
    assert expected == wav.with_suffix(".sha256").read_bytes()
    print("OK: cancel, render, reuse, repair")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as root:
        check(Path(sys.argv[1]), Path(sys.argv[2]), Path(root))
