"""One-slot edit of Tubular Bells, Part One. Input: bitmidi.com/uploads/70855.mid."""
import argparse
from pathlib import Path
import runpy
import subprocess

from navidad import ds, read_score


def arrange(base, score):
    t = ds.Take(base, 'Tubular Bells', 150,
                ['KNOT CHIME', 'TWANG BASS', 'COZY FELT', 'TWANG NYLON', 'URCHIN ORGAN'],
                bars=64)
    # Keep whole 15-beat cycles; switch to the Part One bell finale in 4/4.
    sections = [
        (0.5, 30, {2:2, 1:0}),
        (120.5, 60, {1:0, 2:2, 3:1, 4:4}),
        (1548, 64, {2:2, 11:3, 15:1, 24:0}),
    ]
    t.length = sum(beats for _,beats,_ in sections)*96
    offset = 0
    notes = {}
    for start, beats, tracks in sections:
        for tick, track, n, length, velocity in score:
            rel = tick-int(start*96)
            if track not in tracks or not 0 <= rel < beats*96 or not length:
                continue
            lane = tracks[track]
            # Bass and bell already cover the root and its octave.
            if start == 1548 and track == 2 and n % 12 == (9,4,5,7)[rel//768 % 4]:
                continue
            # Release before the next eighth or the finale's chord change.
            if track in (1, 2, 4):
                length = min(length, 44 if start != 1548 else min(84, 767-rel%768))
            if track == 4 and (rel < 30*96 or n < 78):
                continue
            if track == 24:
                length, velocity = 384, 120
            if lane == 1:
                n += 12
            if track == 1:
                velocity = 61
            notes[offset+rel,lane,n] = min(length, beats*96-rel), velocity
        offset += beats*96
    following = {}
    for (tick,lane,n),(duration,vel) in sorted(notes.items(), reverse=True):
        gate = min(duration, following.get((lane,n), t.length)-tick-1)
        if gate > 0:
            t.note(lane, tick/24, n, gate/24, max(48,vel))
            following[lane,n] = tick
    return t


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    for name in ('lab','source','output'):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    ds.voices = runpy.run_path(str(args.lab/'h1lab/data.py'))['BY_NAME']
    score = read_score(args.source, '158b3e01be5cc8efa062b81badc667b056b7a282d6137c0bb8d594618b2221ff')
    take = arrange(subprocess.check_output([ds.ROOT/'target/release/g1-core','factory-work']), score)
    print(len(take.events)//2, 'notes')
    ds.u.persist(args.output, take.pack())
    subprocess.run([ds.ROOT/'target/release/examples/render_demo', args.output], check=True)
