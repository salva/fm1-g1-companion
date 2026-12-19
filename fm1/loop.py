"""Protocolo de app/app.c y formato H1LP de core/synth.c."""
from dataclasses import dataclass
import struct
import zlib

PREFIX = b"\xf0\x7dh1"
REQUEST = PREFIX + b"L\xf7"
METERS = [(4, 4), (3, 4), (5, 4), (6, 8), (7, 8)]
INSTRUMENTS = "COZY ORBIT KOI HAUNT TIDE PIP BONK URCHIN TWANG LAVA KNOT INK BARD TURBO TILT PLUNK".split()
PPQ = 96


@dataclass(frozen=True)
class Loop:
    bpm: int
    meter: tuple[int, int]
    ticks: int
    tracks: dict[str, list[tuple[int, int, bool, int]]]

    def describe(self):
        num, den = self.meter
        seconds = self.ticks * 60 / (PPQ * self.bpm)
        yield f"{self.bpm} BPM · {num}/{den} · {self.ticks} ticks · {seconds:.2f} s"
        total = 0
        for name, events in self.tracks.items():
            count = sum(on for _, _, on, _ in events)
            total += count
            yield f"  {name}: {count} notas"
        yield f"Total: {total} notas en {len(self.tracks)} pistas"


def unpack7(data):
    result = bytearray()
    for pos in range(0, len(data), 8):
        mask, low = data[pos], data[pos + 1:pos + 8]
        if not low or mask >> len(low):
            raise ValueError("Bloque SysEx de 7 bits incorrecto")
        for bit, value in enumerate(low):
            result.append(value | (((mask >> bit) & 1) << 7))
    return bytes(result)


def decode(raw):
    header = None
    blob = bytearray()
    chunk = 0
    pos = 0
    while pos < len(raw):
        end = raw.find(b"\xf7", pos)
        if end < pos + 5 or not raw.startswith(PREFIX, pos):
            raise ValueError("Trama H1 incompleta o desconocida")
        kind, body = raw[pos + 4], raw[pos + 5:end]
        pos = end + 1
        if any(b > 127 for b in body):
            raise ValueError("Datos SysEx fuera de rango")
        if kind == ord("X"):
            raise ValueError("H1 canceló el envío. Cierra la toma y repite la descarga")
        if kind == ord("H") and header is None:
            header = unpack7(body)
            if len(header) != 58 or header[0] != 1:
                raise ValueError("Cabecera H1 no compatible")
            size = int.from_bytes(header[54:], "little")
        elif kind == ord("D") and header is not None:
            if len(body) < 4 or body[0] + 128 * body[1] != chunk:
                raise ValueError(f"Se esperaba el bloque {chunk}")
            blob.extend(unpack7(body[2:]))
            chunk += 1
        elif kind == ord("E") and header is not None and pos == len(raw):
            if len(blob) != size or unpack7(body) != struct.pack("<I", zlib.crc32(blob)):
                raise ValueError("Longitud o CRC-32 incorrectos; repite la descarga")
            return parse_loop(header, blob)
        else:
            raise ValueError("Secuencia de tramas H1 inesperada")
    raise ValueError("Descarga incompleta: falta el final de H1")


def parse_loop(meta, blob):
    if len(blob) < 12 or blob[:4] != b"H1LP" or blob[4] not in (1, 2):
        raise ValueError("Formato de bucle no compatible")
    count, ticks = struct.unpack_from("<HH", blob, 6)
    if len(blob) != 12 + count * 8 or not meta[1] or meta[2] >= len(METERS):
        raise ValueError("Datos del bucle incorrectos")
    groups = {}
    for tick, note, flags, part, layer, velocity, _ in struct.iter_unpack("<H6B", blob[12:]):
        if layer > 16 or note > 127 or velocity > 127:
            raise ValueError("Evento fuera de rango")
        if layer:
            part = meta[5 + layer]
        key = (layer, part)
        groups.setdefault(key, []).append((tick, note, bool(flags & 1), velocity or 127))
    tracks = {}
    for (layer, part), events in sorted(groups.items()):
        name = f"Capa {layer} - " if layer else ""
        if blob[4] == 2 and 1 <= part <= 144 and (part % 9 or part == 90):
            inst, algo = divmod(part - 1, 9)
            name += f"{INSTRUMENTS[inst]} {algo + 1}"
        elif blob[4] == 1 and 128 <= part < 240:
            inst, algo = divmod(part - 128, 8)
            name += f"{INSTRUMENTS[inst]} {algo + 1}"
        else:
            name += f"H1 ({part})"
        tracks[name] = events
    return Loop(meta[1], METERS[meta[2]], ticks, tracks)
