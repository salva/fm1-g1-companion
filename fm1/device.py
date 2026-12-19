import time
import os
import re
import stat
import sys
from contextlib import contextmanager, ExitStack

import mido

from .loop import PREFIX, REQUEST


def select(names, query):
    if query and names.count(query) == 1:
        return query
    matches = [name for name in names if query.casefold() in name.casefold()]
    if not query or len(matches) != 1:
        raise ValueError(f"Puerto {query!r}: {len(matches)} coincidencias. Consulta «fm1 ports»")
    return matches[0]


@contextmanager
def lease(name, root="/tmp"):
    """Same Linux flock order and ALSA keys as src/g1.rs."""
    if sys.platform != "linux":
        yield
        return
    import fcntl
    pair = re.search(r" ([0-9]+):([0-9]+)\Z", name)
    keys = [("all", fcntl.LOCK_EX)]
    if pair and all(int(n) <= 255 for n in pair.groups()):
        keys = [("all", fcntl.LOCK_SH),
                (f"{int(pair[1])}-{int(pair[2])}", fcntl.LOCK_EX)]
    with ExitStack() as stack:
        for key, mode in keys:
            path = os.path.join(root, f"fm1-alsa-v1-{key}.lock")
            try:
                fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o444)
            except FileExistsError:
                fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            stack.callback(os.close, fd)
            if not stat.S_ISREG(os.fstat(fd).st_mode):
                raise ValueError("Reserva MIDI incorrecta")
            try:
                fcntl.flock(fd, mode | fcntl.LOCK_NB)
            except BlockingIOError as exc:
                raise ValueError("Puerto MIDI ocupado. Cierra la otra consulta o captura.") from exc
        yield


def capture(port, timeout=15):
    source = select(mido.get_input_names(), port)
    target = select(mido.get_output_names(), port)
    raw = bytearray()
    if source != target:
        raise ValueError("Entrada y salida MIDI distintas; selecciona un par inequívoco")
    with lease(source), mido.open_input(source) as incoming, mido.open_output(target) as outgoing:
        outgoing.send(mido.Message.from_bytes(REQUEST))
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            msg = incoming.poll()
            if msg is None:
                time.sleep(0.002)
                continue
            if msg.type != "sysex":
                continue
            frame = msg.bin()
            if not frame.startswith(PREFIX) or frame == REQUEST:
                continue
            raw.extend(frame)
            if frame[4] in b"EX":
                return bytes(raw)
    raise ValueError("Tiempo agotado. Comprueba el puerto USB-MIDI y la versión de H1")
