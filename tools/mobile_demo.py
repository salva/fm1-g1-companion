"""Generate and validate Bruma.json offline after cargo build --release."""
import argparse
import json
from pathlib import Path
import struct
import subprocess
import tempfile
from zlib import crc32

from fidelity import ROOT, attacks, check, pcm, read_smf

BPM = 96
TICKS = 768  # two bars of 4/4 at 96 PPQ
# H1 part, knobs, envelope, attenuation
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
    header = bytearray(32)
    struct.pack_into("<4s4xIII", header, 0, b"X0X0", 1, len(state), crc32(state))
    struct.pack_into("<I", header, 28, crc32(header[:28]))
    flash[0xfc000:0xfc020] = header
    flash[0xfc100:0xfc100+len(state)] = state
    struct.pack_into("<4sIII", flash, 0xc8000, b"H1LR", 1, len(record), crc32(record))
    flash[0xc8100:0xc8100+len(record)] = record
    return flash


def generate(cli, tmp):
    def run(*args):
        return subprocess.check_output([cli, *args])

    def audio(path, repeats):
        wav = path.with_suffix(".wav")
        run("export", path, wav)
        samples = pcm(wav, 44100 * 5 * repeats)
        # Most significant byte of each signed 24-bit sample.
        high = samples[2::3]
        peak = max(high.translate(MAGNITUDE))
        check(peak >= 2, f"{path.stem}: audio prácticamente silencioso")
        return peak

    source, project = tmp / "Bruma.bin", tmp / "Bruma.json"
    source.write_bytes(image())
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
        tracks = read_smf(mid, TICKS * len(PARTS), (4, 2), BPM)
        count = attacks(tracks)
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
    parser.add_argument("--cli", type=Path, default=ROOT / "target/release/fm1-h1")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=args.output.parent) as folder:
        data = generate(args.cli, Path(folder))
    with args.output.open("xb") as out:
        out.write(data)
    print(args.output)
