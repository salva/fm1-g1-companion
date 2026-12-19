from io import BytesIO
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from mido import Message, MetaMessage, MidiFile

from .loop import PPQ


def midi(loop):
    song = MidiFile(type=1, ticks_per_beat=PPQ)
    conductor = song.add_track("H1")
    conductor.append(MetaMessage("set_tempo", tempo=60_000_000 // loop.bpm))
    num, den = loop.meter
    conductor.append(MetaMessage("time_signature", numerator=num, denominator=den))
    conductor.append(MetaMessage("marker", text="END", time=loop.ticks))
    for index, (name, events) in enumerate(loop.tracks.items()):
        track = song.add_track(name)
        channel = index % 15
        if channel >= 9:  # Evitar la percusión de General MIDI.
            channel += 1
        held = set()
        last = 0
        for tick, note, on, velocity in sorted(events, key=lambda event: event[0]):
            if note in held:
                track.append(Message("note_off", channel=channel, note=note, velocity=0, time=tick-last))
                held.remove(note)
                last = tick
            if on:
                track.append(Message("note_on", channel=channel, note=note, velocity=velocity, time=tick-last))
                held.add(note)
                last = tick
        for note in sorted(held):
            track.append(Message("note_off", channel=channel, note=note, velocity=0, time=max(0, loop.ticks-last)))
            last = loop.ticks
    stream = BytesIO()
    song.save(file=stream)
    return stream.getvalue()


def synthesize(loop, *, play=False):
    with TemporaryDirectory() as directory:
        source = Path(directory) / "loop.mid"
        output = source.with_suffix(".wav")
        source.write_bytes(midi(loop))
        args = [] if play else ["-Ow", "-o", str(output)]
        subprocess.run(["timidity", *args, str(source)], check=True)
        if not play:
            return output.read_bytes()
