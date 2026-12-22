"""Build a private, offline song view using the Companion CLI and its actual exports."""
import argparse
import json
import subprocess
import wave
from pathlib import Path

import mido


def peaks(path):
    with wave.open(str(path)) as audio:
        assert audio.getsampwidth() == 3 and audio.getnchannels() == 2
        frames = audio.getnframes()
        result = []
        for i in range(600):
            block = audio.readframes((i + 1) * frames // 600 - audio.tell())
            high = block[2::3]
            result.append(max((min(b, 255 - b) for b in high), default=0))
        return result


def tracks(path):
    midi = mido.MidiFile(path)
    result = []
    for track in midi.tracks[1:]:
        tick = 0
        held = {}
        notes = []
        for event in track:
            tick += event.time
            if event.type == "note_on" and event.velocity:
                held[event.note] = tick
            elif event.type in ("note_off", "note_on") and event.note in held:
                notes.append([held.pop(event.note), tick, event.note])
        result.append(dict(name=track.name, notes=notes))
    return result, sum(e.time for e in midi.tracks[0])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--cli", type=Path, default=Path("target/release/g1-core"))
    args = parser.parse_args()
    source = args.project.read_bytes()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
    project = args.output / "proyecto.json"
    project.write_bytes(source)
    info = json.loads(subprocess.check_output([args.cli, "inspect", project]))
    wav, mid = (args.output / f"cancion.{ext}" for ext in ("wav", "mid"))
    for target in (wav, mid):
        subprocess.run([args.cli, "export", project, target], check=True)
    rows, ticks = tracks(mid)
    data = dict(info=info, tracks=rows, ticks=ticks, peaks=peaks(wav),
                layers=json.loads(source)["music"]["layers"])
    html = Path(__file__).with_name("preview.html").read_text(encoding="utf-8")
    output = args.output / "index.html"
    output.write_text(html.replace("__DATA__", json.dumps(data).replace("<", "\\u003c")),
                      encoding="utf-8")
    print(output.resolve())


if __name__ == "__main__":
    main()
