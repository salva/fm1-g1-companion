"""Generate and validate Bruma.json offline after cargo build --release."""
import argparse
import json
from pathlib import Path
import struct
import subprocess
import tempfile
from zlib import crc32

import hashlib
import wave
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def check(ok, message):
    if not ok:
        raise ValueError(message)

BPM = 96
TICKS = 768  # two bars of 4/4 at 96 PPQ
# G1 part, knobs, envelope, attenuation
VOICES = [
    (1, [0, 8, 24, 16], [2, 44, 64, 32], 16),     # COZY: tine piano
    (66, [26, 22, 8, 20], [1, 38, 72, 18], 10),   # URCHIN: bass
    (21, [45, 18, 38, 12], [0, 42, 60, 28], 12),  # KOI: kalimba
    (74, [30, 42, 60, 5], [0, 55, 74, 25], 12),   # TWANG: nylon
    (37, [48, 34, 18, 22], [28, 52, 78, 44], 22), # TIDE: moon
]
PARTS = ["15", "145", "124", "1234", "235", "2345", "12345", "135"]


def image():
    state = bytearray(3344)
    state[:5] = b"H1H1\x09"
    state[12:16] = bytes([BPM, 0, 50, 100])
    state[456] = 16
    sg = bytearray(2352)
    sg[:4] = b"H1SG"
    sg[4:12] = state[16:24] = bytes([0, 1, 0, 1, 1, 0, 1, 0])
    for i, (part, knobs, env, cut) in enumerate(VOICES):
        bank, algo = divmod(part - 1, 9)
        params = bytes([*env, 0, 50, 0, 0])
        pos = 24 + 24 * bank
        state[pos:pos+17] = bytes([*knobs, algo]) + params + bytes([12, 3, 26, 54])
        pos = 2060 + 16 * i
        sg[pos:pos+16] = bytes([part, 0, *knobs]) + params + bytes([cut, 0])
    masks = [sum(1 << (int(n) - 1) for n in group) for group in PARTS]
    struct.pack_into("<BBH8H", sg, 2316, 1, len(masks), 31, *masks)

    events = []

    def play(layer, tick, pitch, velocity, duration):
        events.append((tick, pitch, velocity, layer))
        events.append((tick + duration, pitch, 0, layer))

    def step(index, slot, layer, pitch, velocity):
        j = index * 8 + slot
        sg[12+j], sg[524+j] = pitch + 1, VOICES[layer-1][0]
        sg[1036+j], sg[1548+j] = velocity, layer

    # Am7 – Fmaj7 – Cmaj7 – G6. Keep common tones and stagger the piano.
    harmony = [
        (45, (60, 64, 67), (76, 79, 81)),
        (41, (60, 64, 69), (79, 76, 72)),
        (48, (59, 64, 67), (74, 76, 79)),
        (43, (59, 62, 64), (74, 71, 72)),
    ]
    for i, (bass, chord, melody) in enumerate(harmony):
        t = i * 192
        play(2, t, bass, 96, 158)
        play(5, t, chord[1] + 12, 70, 180)
        play(4, t + 48, chord[0], 82, 64)
        play(4, t + 144, chord[2], 72, 40)
        for j, pitch in enumerate(chord):
            play(1, t + 4*j, pitch, 82 - 5*j, 164)
            play(3, t + (0, 72, 120)[j], melody[j], (90, 68, 80)[j], 54)

        # Alternate STEP: reversed progression, syncopated chord stabs.
        s = 8 * (3 - i)
        step(s, 0, 2, bass, 100)
        step(s, 1, 5, chord[2], 72)
        for j, pitch in enumerate(chord):
            step(s + 2, j, 1, pitch, 86)
        step(s + 4, 0, 4, chord[1], 84)
        step(s + 6, 0, 3, melody[0], 92)

    record = bytearray(struct.pack("<4s4H", b"H1LP", 2, len(events), TICKS, 0))
    for tick, key, vel, layer in sorted(events):
        part = VOICES[layer-1][0]
        record.extend(struct.pack("<H6B", tick, key, bool(vel), part, layer, vel, 0))
    record.extend(sg)

    flash = bytearray(b"\xff" * (1 << 20))
    work = struct.pack("<4sII", b"G1W1", len(state), len(record)) + state + record
    root = bytearray(b'\xff'*256)
    pages = []
    for i, start in enumerate(range(0, len(work), 1640), 1):
        part = work[start:start+1640]
        # Literal-only GFP1 packets, independent of the production encoder.
        coded = b''.join(bytes([len(part[k:k+128])-1])+part[k:k+128] for k in range(0, len(part), 128))
        struct.pack_into('<QHB', root, 88+(i-1)*11, i, len(part), (len(coded)+231)//232)
        for j, at in enumerate(range(0, len(coded), 232)):
            payload = coded[at:at+232]
            head = struct.pack('<4sBBHQHH', b'G1PG', 1, 1, len(payload), i, j, 65535)
            pages.append(bytearray((head+bytes(4)+payload).ljust(256, b'\xff')))
    struct.pack_into('<4sBBHQI4xIIB', root, 0, b'G1PG', 2, 1, 64+i*11, i+1, 0,
                     len(work), crc32(work), i)
    pages.append(root)
    for sector in range(0xa3, 0xa3+(len(pages)+13)//14):
        header = bytearray(b'\xff'*256)
        struct.pack_into('<4s4sQI4xI', header, 0, b'G1FS', b'GFP1', sector, 0, sector)
        for j, page in enumerate([header]+pages[:14]):
            page[20:24] = bytes(4)
            struct.pack_into('<I', page, 20, crc32(page, 0x31504647))
            off = sector*4096 + j*256
            flash[off:off+256] = page
        del pages[:14]
    return flash


def snapshot(path, data, map_id=2):
    meta = json.dumps(dict(schema=1, firmware='G1', source='G1 USB-MIDI', model='FM-1',
                           identity='FM-1_471000200', version='0.2.0', protocol=1,
                           map=map_id, flash_read=True, size=len(data), page_size=256,
                           session=1, base='G1', crc32=crc32(data), saved_unix=1,
                           sha256=hashlib.sha256(data).hexdigest())).encode()
    with zipfile.ZipFile(path, 'x') as out:
        out.writestr('flash.bin', data)
        out.writestr('manifest.json', meta)
        out.writestr('manifest.sha256', hashlib.sha256(meta).hexdigest())


def generate(cli, tmp):
    import mido
    def run(*args):
        return subprocess.check_output([cli, *args])

    def audio(path, repeats):
        wav = path.with_suffix(".wav")
        run("export", path, wav)
        with wave.open(str(wav), 'rb') as stream:
            frames = 44100 * 5 * repeats
            check(stream.getparams()[:4] == (2, 3, 44100, frames), 'formato WAV')
            samples = stream.readframes(frames)
        # Most significant byte of each signed 24-bit sample.
        high = samples[2::3]
        peak = max(high.translate(MAGNITUDE))
        check(peak >= 2, f"{path.stem}: audio prácticamente silencioso")
        return peak

    source, project = tmp / "Bruma.zip", tmp / "Bruma.json"
    snapshot(source, image())
    run("project", source, project)
    alternate = tmp / "STEP.json"
    run("sequence", project, alternate, "--mode", "step")
    for path, mode in [(project, "loop"), (alternate, "step")]:
        info = json.loads(run("editor-info", path))
        music = info["music"]
        check(music["mode"] == mode and len(info["loop_notes"]) == 40, "LOOP")
        check(len(music["steps"]) == 28, "STEP")
        check(music["arrangement"]["parts"] == [list(map(int, p)) for p in PARTS], "SONG")
        names = [layer["instrument"] for layer in music["layers"]]
        check(len({name.split()[0] for name in names}) == 5, "instrumentos")
        mid = path.with_suffix(".mid")
        run("export", path, mid)
        tracks = [t for t in mido.MidiFile(mid).tracks if any(m.type == 'note_on' for m in t)]
        count = sum(m.type == 'note_on' and m.velocity > 0 for t in tracks for m in t)
        check(len(tracks) == 5 and count == info["delivery"]["midi"]["attacks"], "MIDI")
        print(mode, count, "ataques MIDI, pico WAV /128:", audio(path, len(PARTS)))
    for layer, name in enumerate(names, 1):
        solo = tmp / f"solo{layer}.json"
        run("revise", project, solo, json.dumps([
            {"op": "song", "enabled": False}, {"op": "mix", "layer": layer, "solo": True}
        ]))
        print(name, "pico en solo /128:", audio(solo, 1))
    return project.read_bytes()


MAGNITUDE = bytes(min(i, 256-i) for i in range(256))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, nargs="?", default=Path("Bruma.json"))
    parser.add_argument("--cli", type=Path, default=ROOT / "target/release/g1-core")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=args.output.parent) as folder:
        data = generate(args.cli, Path(folder))
    with args.output.open("xb") as out:
        out.write(data)
    print(args.output)
