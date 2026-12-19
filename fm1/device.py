import time

import mido

from .loop import PREFIX, REQUEST


def select(names, query):
    if query in names:
        return query
    matches = [name for name in names if query.casefold() in name.casefold()]
    if not query or len(matches) != 1:
        raise ValueError(f"Puerto {query!r}: {len(matches)} coincidencias. Consulta «fm1 ports»")
    return matches[0]


def capture(port, timeout=15):
    source = select(mido.get_input_names(), port)
    target = select(mido.get_output_names(), port)
    raw = bytearray()
    with mido.open_input(source) as incoming, mido.open_output(target) as outgoing:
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
