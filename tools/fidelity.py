"""Offline U4 regression bench; see docs/FIDELITY.md. Python >= 3.12."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import time
import wave

ROOT = Path(__file__).resolve().parents[1]
REV = "144e131c909aeb47dbd3bfa72fbbc2de2a3383e9"
CHANNELS = [*range(9), *range(10, 16)]


def check(ok, message):
    if not ok:
        raise ValueError(message)


def compile_h1(tmp):
    def git(*args):
        return subprocess.check_output(["git", "-C", ROOT / "repos/h1", *args])

    # Use the pinned tree, even if HEAD, the index or untracked headers differ.
    for name in git("ls-tree", "-r", "--name-only", REV, "core").decode().splitlines():
        path = tmp / name
        path.parent.mkdir(exist_ok=True)
        path.write_bytes(git("show", f"{REV}:{name}"))
    app = git("show", f"{REV}:app/app.c").decode()
    start = app.index("void app_render(")
    (tmp / "app_render.inc").write_text(app[start:app.index("\n}", start)+2] + "\n")
    exe = tmp / "reference"
    build = ["cc", "-std=c99", "-O2", "-fno-fast-math", "-ffp-contract=off",
             "-I", tmp, "-I", tmp / "core", ROOT / "tools/h1_reference.c",
             *sorted((tmp / "core").glob("*.c")), "-lm"]
    subprocess.run([*build, "-o", exe], check=True)
    subprocess.run([*build, "-fPIC", "-shared", "-Dmain=reference_main",
                    "-o", tmp / "reference.so"], check=True)
    subprocess.run(["cc", ROOT / "tools/h1_reload.c", "-ldl", "-o", tmp / "reload"], check=True)
    return exe


def read_smf(path, end, meter, bpm=120):
    """Strict reader for the SMF subset under test. Events keep wire order."""
    data = BytesIO(path.read_bytes())

    def take(n):
        b = data.read(n)
        check(len(b) == n, "SMF truncado")
        return b

    def vlq():
        n = 0
        for _ in range(4):
            x = take(1)[0]
            n = n * 128 + (x & 127)
            if x < 128:
                return n
        raise ValueError("VLQ inválido")

    magic, length, fmt, count, ppq = struct.unpack(">4sIHHH", take(14))
    check((magic, length, fmt, ppq) == (b"MThd", 6, 1, 96), "cabecera SMF")
    tracks = {}
    meta = []
    for i in range(count):
        check(take(4) == b"MTrk", "falta MTrk")
        size = int.from_bytes(take(4), "big")
        limit = data.tell() + size
        tick = 0
        status = name = None
        notes = []
        while True:
            tick += vlq()
            check(tick <= end, "evento fuera de duración")
            first = take(1)[0]
            if first == 255:
                status = None
                kind = take(1)[0]
                value = take(vlq())
                if kind == 47:
                    check(not value and data.tell() == limit, "fin de pista")
                    break
                if kind == 3:
                    check(not tick and name is None, "nombre de pista")
                    name = value.decode().split(" - ")[0]
                elif kind == 6 and tick == end and value == b"END":
                    continue  # historical export
                else:
                    meta.append((i, tick, kind, value))
                continue
            if first >= 128:
                status = first
                first = take(1)[0]
            check(status and 128 <= status < 160, "evento MIDI inesperado")
            velocity = take(1)[0]
            check(max(first, velocity) < 128, "datos MIDI")
            notes.append((tick, status & 15, first, velocity if status >= 144 else 0))
        if i == 0:
            check(not notes and tick == end, "duración del conductor")
        else:
            check(name and name not in tracks, "pista duplicada o sin nombre")
            tracks[name] = notes
    check(not data.read(), "bytes sobrantes")
    check(meta == [(0, 0, 81, (60000000 // bpm).to_bytes(3, "big")),
                   (0, 0, 88, bytes([*meter, 24, 8]))], "tempo/compás")
    return tracks


def pcm(path, frames):
    with wave.open(str(path), "rb") as wav:
        check(wav.getparams()[:4] == (2, 3, 44100, frames), f"formato WAV: {path.name}")
        audio = wav.readframes(frames)
        check(len(audio) == 6 * frames, "WAV truncado")
        return audio


class Bench:
    def __init__(self, tmp, cli):
        self.tmp, self.cli = tmp, cli
        self.exe = compile_h1(tmp)
        # Restrict PATH so no real player can be launched.
        player = tmp / "aplay"
        player.write_text('#!/bin/sh\nexec /bin/cat "$1" > "$TMPDIR/listen.wav"\n')
        player.chmod(0o700)
        self.env = dict(os.environ, PATH=str(tmp), TMPDIR=str(tmp))

    def run(self, *args, fail=False):
        r = subprocess.run([self.cli, *args], env=self.env, stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE if fail else None)
        check(r.returncode > 0 if fail else r.returncode == 0, f"CLI: {args[0]}")
        return r.stdout

    def render(self, label, project, state, record, frames, listen=False):
        base = self.tmp / label
        args = [base.with_suffix(ext) for ext in (".state", ".record", ".pre", ".post")]
        s, r, pre, post = args
        s.write_bytes(state)
        r.write_bytes(record)
        subprocess.run([self.exe, s, r, str(frames), pre, post], check=True)
        expected = post.read_bytes()
        wav = base.with_suffix(".wav")
        self.run("export", project, wav)
        check(pcm(wav, frames) == expected, label + ": WAV ≠ H1")
        if listen:
            heard = self.tmp / "listen.wav"
            heard.unlink(missing_ok=True)
            self.run("play", project)
            check(pcm(heard, frames) == expected, label + ": escucha ≠ H1")
        mid = base.with_suffix(".mid")
        self.run("export", project, mid)
        print(f"{label}: {frames} frames, PCM {sha256(expected).hexdigest()[:16]}", flush=True)
        return expected, mid


def real_tracks(lp, parts):
    """Independently expand H1LP for the five known layers, including retriggers."""
    events = list(struct.iter_unpack("<H6B", lp[12:]))
    tracks = {}
    for layer in range(1, 6):
        notes = []
        for index, mask in enumerate(parts):
            if not mask & (1 << (layer - 1)):
                continue
            held = set()
            for tick, key, on, _, owner, vel, _ in sorted(events, key=lambda e: e[0]):
                if owner != layer:
                    continue
                at = index * 768 + tick
                if key in held:
                    notes.append((at, layer - 1, key, 0))
                    held.remove(key)
                if on:
                    notes.append((at, layer - 1, key, vel or 127))
                    held.add(key)
            notes.extend(((index+1)*768, layer-1, key, 0) for key in sorted(held))
        tracks[f"Capa {layer}"] = notes
    return tracks


def attacks(tracks):
    return sum(v > 0 for notes in tracks.values() for _, _, _, v in notes)


def real(b, directory):
    project = directory / "g1-0.1.0/original-h1.json"
    old = directory / "h1-20261219-195754/cancion"
    state = (old / "state.h1h1").read_bytes()
    loop = (old / "loop.h1lp").read_bytes()
    song = (old / "song.h1sg").read_bytes()
    source = project.read_bytes()
    doc = json.loads(source)
    check(bytes(doc["h1"]["state"]) == state and bytes(doc["h1"]["record"]) == loop+song,
          "referencia de otra toma")
    parts = struct.unpack_from("<10H", song, 2320)
    expected = real_tracks(loop, parts)
    check(attacks(real_tracks(loop, [31])) == 56 and attacks(expected) == 329, "ataques")
    info = json.loads(b.run("editor-info", project))
    check([l["efectiva"] for l in info["capas"]] == [True]*5, "capas de la toma real")
    notes = info["loop_notes"]
    check(len(notes) == 56 and sum(bool(n["release"]) for n in notes) == 46, "ambigüedad")
    frames = 40 * 44100
    a, mid = b.render("A", project, state, loop+song, frames, listen=True)
    check(read_smf(mid, 7680, (4, 2)) == expected, "SMF A")
    check(a == pcm(directory / "g1-0.1.0/proyecto.wav", frames), "PCM de proyecto")
    check(read_smf(directory / "g1-0.1.0/proyecto.mid", 7680, (4, 2)) == expected,
          "MIDI de proyecto")
    prototype = pcm(old / "cancion.wav", frames)
    if prototype != a:
        first = next(i for i, (x, y) in enumerate(zip(prototype, a)) if x != y)
        print("Diferencia con prototipo anterior, primer frame:", first // 6,
              "igual a pre-MASTER:", prototype == (b.tmp / "A.pre").read_bytes())
    historical = read_smf(old / "cancion.mid", 7680, (4, 2))
    check(historical == expected, "SMF histórico")
    changed = b.tmp / "edited.json"
    changes = [dict(op="note", layer=1, tick=48, note=71, duration=20, velocity=77),
               dict(op="mix", layer=1, knobs=[70, 45, 8, 45])]
    b.run("revise", project, changed, json.dumps(changes))
    events = [loop[i:i+8] for i in range(12, len(loop), 8)]
    for tick, velocity in [(48, 77), (68, 0)]:
        events.append(struct.pack("<H6B", tick, 71, int(velocity > 0), 66, 1, velocity, 0))
    events.sort(key=lambda e: int.from_bytes(e[:2], "little"))
    lp = loop[:6] + struct.pack("<H", len(events)) + loop[8:12] + b"".join(events)
    sg = bytearray(song)
    sg[2062] = 70
    note = b.tmp / "note.json"
    b.run("revise", project, note, json.dumps(changes[:1]))
    note_audio, note_mid = b.render("note", note, state, lp+song, frames)
    audio, midi = b.render("B", changed, state, lp+sg, frames, listen=True)
    edited = real_tracks(lp, parts)
    check(attacks(edited) == 337 and read_smf(midi, 7680, (4, 2)) == edited, "SMF B")
    check(note_mid.read_bytes() == midi.read_bytes() and a != note_audio != audio,
          "efecto de nota y K1")
    check(a != audio and a != (b.tmp / "A.pre").read_bytes(), "audio o MASTER invariable")
    doc["music"]["meter"] = [5, 4]
    invalid = b.tmp / "invalid.json"
    invalid.write_text(json.dumps(doc))
    dest = b.tmp / "invalid.wav"
    b.run("export", invalid, dest, fail=True)
    check(not dest.exists(), "se publicó una revisión incompatible")
    b.run("export", project, dest)
    check(pcm(dest, frames) == a, "A tras fallo de B")
    cancel(b, changed)
    again, restored = b.render("A2", project, state, loop+song, frames)
    check(project.read_bytes() == source and a == again and mid.read_bytes() == restored.read_bytes(),
          "reapertura A")


def cancel(b, project):
    # Interrupt during actual synthesis, before handing anything to the player.
    with tempfile.TemporaryDirectory(dir=b.tmp) as folder:
        with subprocess.Popen([b.cli, "play", project], env=dict(b.env, TMPDIR=folder)) as p:
            deadline = time.monotonic() + 10
            while p.poll() is None and time.monotonic() < deadline:
                try:
                    if any(f.stat().st_size >= 65536 for f in Path(folder).iterdir()
                           if f.name != "listen.wav"):
                        break
                except FileNotFoundError:
                    pass
                time.sleep(.002)
            else:
                p.kill()
                raise ValueError("no se observó preparación de audio")
            p.terminate()
            check(p.wait(timeout=5) == -15 and not (Path(folder) / "listen.wav").exists(),
                  "reproducción tras cancelar")


def reset_probe(b, first, second):
    """Diagnostic, not a requirement on upstream h1_init."""
    def job(label, out, length):
        return [b.tmp / (label + ".state"), b.tmp / (label + ".record"), str(length),
                out.with_suffix(".pre"), out.with_suffix(".post")]

    n = (b.tmp / (first+".post")).stat().st_size // 6
    (b.tmp / "bad.record").write_bytes(b"bad")
    for mode, length in [("completa", (b.tmp / (second + ".post")).stat().st_size // 6),
                         ("interrumpida", 12345), ("rechazada", 0)]:
        for reload in (False, True):
            cmd = [b.tmp / "reload", b.tmp / "reference.so"] if reload else [b.exe]
            with tempfile.TemporaryDirectory(dir=b.tmp) as folder:
                root = Path(folder)
                middle = job(second, root / "B", length)
                if not length:
                    middle[1] = b.tmp / "bad.record"
                subprocess.run([*cmd, *job(first, root / "A", n), *middle,
                                *job(first, root / "A2", n)], check=True)
                for ext in (".pre", ".post"):
                    a = (root / ("A"+ext)).read_bytes()
                    check(a == (b.tmp / (first+ext)).read_bytes(), "arranque frío")
                    again = (root / ("A2"+ext)).read_bytes()
                    if reload:
                        check(a == again, "recarga de imagen: " + mode + ext)
                    else:
                        i = next((i//6 for i, (x, y) in enumerate(zip(a, again)) if x != y), None)
                        print(f"h1_init A→B {mode}→A {ext}: primer frame distinto = {i}")
            if reload:
                print(f"dlclose/dlopen A→B {mode}→A: PCM pre y post idénticos")


def fixture(b, name, *, step=True, enabled=True, flags=(0, 0), masks=(0, 0),
            events=(), steps=(), grid=0, bars=1, bpm=120):
    """Construct a standalone 7/8 song from H1 defaults. No flash or private input."""
    state = bytearray(subprocess.check_output([b.exe]))
    state[12:14] = bytes([bpm, 100])
    state[37:41] = bytes(4)  # dry current instrument
    state[41] = 0
    banks = []
    for i in range(16):
        p = list(state[24+i*24:48+i*24])
        banks.append(dict(index=i, algorithm=p[4], adsr=p[5:9], lfo=p[9:13],
                          fx=p[13:17], arp=p[17:21], attenuation=p[21]))
    sg = bytearray(2352)
    sg[:4] = b"H1SG"
    sg[4:11] = bytes([step, bars.bit_length()-1, 4, 0, grid, 2, enabled])
    layers = []
    for i, flag in enumerate(flags):
        knobs, adsr, lfo = [35, 30, 35, 25], [0, 60, 100, 50], [0, 55, 0, 0]
        start = 2060 + 16*i
        sg[start:start+16] = bytes([8, 0, *knobs, *adsr, *lfo, 0, flag])
        layers.append(dict(id=i+1, part=8, instrument="COZY 8", knobs=knobs, adsr=adsr,
                           lfo=lfo, attenuation=0, mute=bool(flag & 1), solo=bool(flag & 2)))
    known = list(range(1, len(flags)+1))
    struct.pack_into("<BBH", sg, 2316, bool(masks), len(masks), (1 << len(flags))-1)
    parts = []
    for i, mask in enumerate(masks):
        struct.pack_into("<H", sg, 2320+2*i, mask)
        parts.append([k for k in known if mask & (1 << (k-1))])
    lp = bytearray(struct.pack("<4s4H", b"H1LP", 2, len(events), 336, 0))
    musical = []
    for tick, key, vel, layer in events:
        part = 8 if layer else 0
        lp.extend(struct.pack("<H6B", tick, key, bool(vel), part, layer, vel, 0))
        musical.append(dict(tick=tick, note=key, on=bool(vel), part=part, layer=layer, velocity=vel))
    pattern = []
    for index, slot, key, vel, layer in steps:
        part = 8 if layer else 0
        j = index*8 + slot
        sg[12+j], sg[524+j], sg[1036+j], sg[1548+j] = key+1, part, vel, layer
        pattern.append(dict(step=index, slot=slot, note=key, velocity=vel, layer=layer, part=part))
    record = lp + sg
    music = dict(ppq=96, tempo=bpm, swing=100, tune=state[14], mode="step" if step else "loop",
                 bars=bars, meter=[7, 8], loop_ticks=336, events=musical, layers_enabled=enabled,
                 layers=layers, instruments=banks, step_grid=grid, steps=pattern,
                 arrangement=dict(enabled=bool(masks), known_layers=known, parts=parts))
    h1 = dict(profile="H1@144e131", state=list(state), record=list(record),
              sha256=sha256(state+record).hexdigest())
    path = b.tmp / (name+".json")
    path.write_text(json.dumps(dict(format="fm1-companion/song/1", music=music, h1=h1)))
    return path, state, record


def synthetic(b):
    odd = [(i, 0, 64+i, 80+i, 0) for i in range(7)]
    original, _, _ = fixture(b, "start", steps=odd[:-1])
    project = b.tmp / "added.json"
    b.run("step", original, project, "--step", "7", "--layer", "0", "--note", "70",
          "--velocity", "86")
    _, state, record = fixture(b, "odd", steps=odd)
    frames = math.ceil(70464 * 44100 / (100 * 192))
    audio, mid = b.render("odd", project, state, record, frames, listen=True)
    expected = []
    for base in (0, 35232):
        for i, tick in enumerate([0, 6432, 9600, 16032, 19200, 25632, 28800]):
            length = 3168 if i % 2 else 6432
            expected.append(((base+tick+50)//100, 0, 64+i, 80+i))
            expected.append((((base+tick)*100 + length*85+5000)//10000, 0, 64+i, 0))
    check(read_smf(mid, 705, (7, 3)) == {"H1 parte 0": expected}, "swing 7/8")
    check(any(audio), "STEP sin capa inaudible")

    chord = [(55, 0, 60, 78, 1), (55, 1, 67, 93, 2), (55, 2, 71, 77, 0)]
    wide = fixture(b, "wide", steps=chord, grid=2, bars=128, masks=(), bpm=150)
    wav, mid = b.render("wide", *wide, 123480)
    check(read_smf(mid, 672, (7, 3), 150) == {
        "H1 parte 0": [(660, 0, 71, 77), (670, 0, 71, 0)],
        "Capa 1": [(660, 1, 60, 78), (670, 1, 60, 0)],
        "Capa 2": [(660, 2, 67, 93), (670, 2, 67, 0)]}, "acorde final")
    short, back = b.tmp / "short.json", b.tmp / "back.json"
    b.run("sequence", wide[0], short, "--bars", "1")
    b.run("sequence", short, back, "--bars", "128")
    s = bytearray(wide[2])
    s[12+5] = 0
    quiet, empty = b.render("short", short, wide[1], s, 61740)
    control = fixture(b, "blank", grid=2, bars=128, masks=(), bpm=150)
    blank, _ = b.render("blank", *control, 123480)
    check(quiet == blank[:len(quiet)] and not read_smf(empty, 336, (7, 3), 150), "paso oculto")
    recovered, midi = b.render("back", back, *wide[1:], 123480)
    check(wav != blank and wav == recovered
          and mid.read_bytes() == midi.read_bytes(), "recuperación")
    many = [(i//8, i%8, 48+i, 70+i, i+1) for i in range(16)]
    multi = fixture(b, "many", steps=many, masks=(), flags=[0]*16)
    b.run("export", multi[0], b.tmp / "many.mid")
    tracks = read_smf(b.tmp / "many.mid", 352, (7, 3))
    check(len(tracks) == 16, "pistas con timbres iguales")
    for i in range(16):
        channel = CHANNELS[i % 15]
        check(tracks[f"Capa {i+1}"] == [(64 if i >= 8 else 0, channel, 48+i, 70+i),
                                        (91 if i >= 8 else 55, channel, 48+i, 0)], "canales")
    masks_test(b)
    reset_probe(b, "odd", "wide")


def masks_test(b):
    for step in (False, True):
        # A note on layer 1 and a distinct unlayered note. Layer 2 is silent.
        free = [(0, 73, 99, 0), (40, 73, 0, 0)]
        both = [free[0], (0, 55, 91, 1), free[1], (40, 55, 0, 1)]
        # A hidden slot keeps the solo layer alive across H1 layers_tidy().
        hidden = [(55, 0, 61, 93, 2)]
        alone = [(0, 0, 73, 99, 0)] + hidden
        pair = [(0, 0, 73, 99, 0), (0, 1, 55, 91, 1)] + hidden
        n = math.ceil(35232 * 44100 / 19200) if step else 77175
        end = 352 if step else 336
        mode = "step" if step else "loop"
        ref = fixture(b, mode, step=step, events=free, steps=alone, masks=())
        baseline, _ = b.render(mode, *ref, n)
        shifted = fixture(b, mode+"-shift", step=step, events=[(0, 74, 99, 0), (40, 74, 0, 0)],
                          steps=[(0, 0, 74, 99, 0)] + hidden, masks=())
        other, _ = b.render(mode+"-shift", *shifted, n)
        check(other != baseline, "sin capa inaudible")
        for case, flags, masks, enabled, heard in [
                ("solo", (0, 2), (1,), True, False),
                ("empty", (0, 0), (0,), True, False),
                ("mute", (1, 0), (), True, False),
                ("song", (1, 0), (1,), True, True),
                ("off", (1, 2), (0,), False, True)]:
            name = mode + "-" + case
            song = fixture(b, name, step=step, enabled=enabled, flags=flags,
                           events=both, steps=pair, masks=masks)
            audio, mid = b.render(name, *song, n)
            check((audio != baseline) == heard, name + ": máscara PCM")
            tracks = read_smf(mid, end, (7, 3))
            keys = sorted((key, v) for notes in tracks.values() for _, _, key, v in notes if v)
            check(keys == ([(55, 91), (73, 99)] if heard else [(73, 99)]), name + ": máscara MIDI")
            if case == "solo":
                info = json.loads(b.run("editor-info", song[0]))
                check(info["capas"][1]["efectiva"] and info["capas"][1]["notas"] == 0
                      and info["SONG"]["capas_por_parte"] == [[2]], name + ": Solo con paso oculto")
            if case == "song":
                duet = audio
            if case == "off":
                current = fixture(b, name+"-current", step=step, enabled=False, masks=(),
                                  events=[(t, k, v, 0) for t, k, v, _ in both],
                                  steps=[(t, j, k, v, 0) for t, j, k, v, _ in pair])
                plain, _ = b.render(name+"-current", *current, n)
                check(plain == audio, name + ": instrumento actual")
        # Dropping the last (hidden) step releases Solo, not the editable slot.
        name = mode + "-unused"
        unused = fixture(b, name, step=step, flags=(0, 2), masks=(3,),
                         events=both, steps=pair[:-1])
        audio, mid = b.render(name, *unused, n)
        check(audio == duet != baseline, name + ": Solo vacío cambia PCM")
        off = 55 if step else 40
        check(read_smf(mid, end, (7, 3)) == {
            "H1 parte 0": [(0, 0, 73, 99), (off, 0, 73, 0)],
            "Capa 1": [(0, 1, 55, 91), (off, 1, 55, 0)]}, name + ": Solo vacío cambia MIDI")
        info = json.loads(b.run("editor-info", unused[0]))
        check([l["efectiva"] for l in info["capas"]] == [True, False]
              and info["SONG"]["capas_por_parte"] == [[1]]
              and info["delivery"]["midi"]["attacks"] == 2, name + ": informe efectivo")
        check(info["music"] == json.loads(unused[0].read_text())["music"],
              name + ": se perdieron ajustes editables")
        # Only a LOOP release on layer 2 is sufficient, even in STEP mode.
        release = fixture(b, mode+"-release", step=step, flags=(0, 2), masks=(1,),
                          events=both+[(44, 61, 0, 2)], steps=pair[:-1])
        audio, mid = b.render(mode+"-release", *release, n)
        check(audio == baseline and attacks(read_smf(mid, end, (7, 3))) == 1,
              mode + ": Solo con liberación LOOP")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, default=ROOT / "target/release/fm1-h1")
    parser.add_argument("--real", type=Path, help="raíz privada de backups")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="fm1-u4-") as folder:
        b = Bench(Path(folder), args.cli.resolve())
        synthetic(b)
        if args.real:
            real(b, args.real.resolve())
            reset_probe(b, "A", "B")


if __name__ == "__main__":
    main()
