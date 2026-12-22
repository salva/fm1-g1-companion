"""Offline G1 arrangements. Inputs: H1 LAB, BitMidi 77558 (Ken Hodges)
and 101786, respectively https://bitmidi.com/uploads/{id}.mid.
Run with mido and PyYAML, after building g1-core and render_demo.
"""
import argparse
from collections import defaultdict
from hashlib import sha256
from pathlib import Path
import runpy
import subprocess

import mido
import demo_set as ds


def carol(base, bells):
    if bells:
        t = ds.Take(base, 'Campana sobre campana · funk', 106,
                    ['BONK WOOD', 'LAVA REED', 'KNOT BELL', 'TWANG NYLON', 'KOI MARIMBA'])
        rows = ['65 65 65 65 64 65 67 64', '60 - 67 67 69 70 69 67',
                '69 - 65 - - . . .'] * 2 + [
                    '69 - 72 - - 74 72 70', '74 - 72 - 72 74 72 74',
                    '76 - 77 - 72 72 70 69', '67 - 65 - - . . .',
                    '69 70 69 67 65 - 72 -', '74 72 70 69 72 - 72 -',
                    '71 - 67 - 72 70 69 67', '65 - - - . . . .',
                    '69 70 69 67 65 - 72 -', '72 70 69 67 65 - - -']
        roots = [53,48,53]*2 + [53,48,53,53,53,46,48,53,53,53]
    else:
        t = ds.Take(base, 'Los peces en el río · acid rumba', 118,
                    ['TILT HOUSE', 'LAVA ACID', 'TWANG TWELVE', 'COZY REED', 'KNOT CHIME'])
        rows = ['72 72 72 72 71 69 71 68', '64 - - . . . . .',
                '74 74 74 74 72 71 72 71', '72 71 69 - - . . .'] * 2 + [
                    '69 71 72 72 72 72 72 72', '72 74 72 74 72 71 - .',
                    '71 72 74 72 74 72 71 71', '69 68 69 71 72 69 - .'] * 2
        roots = [57,52,52,57]*4
    for b, (row, root) in enumerate(zip(rows, roots, strict=True)):
        a = b*16
        t.kit(b, 'funk' if bells else 'latin', b in (0, 7))
        notes = row.split()
        for j, key in enumerate(notes):
            if key in ('.', '-'):
                continue
            k = j+1
            while k < 8 and notes[k] == '-':
                k += 1
            t.note(2, a+2*j, int(key), 2*(k-j)-.32, 113 if j%2 == 0 else 96)
        third = 3 if root == 57 else 4
        for j in ((0,3,6,10,14) if bells else (0,2,3,6,7,10,12,15)):
            if b in (7,15) and j >= 10:
                continue
            t.note(1, a+j, root+(12 if j in (3,10) else 7 if j in (6,14) else 0),
                   .8 if j else 1.8, 106 if j%2 == 0 else 75, 2*(j%2))
        for j in (2,7,10,14) if b%2 == 0 else (3,10):
            for interval in (third,7):
                t.note(3, a+j, root+12+interval, 1.1, 82, 2)
        if notes[-1] == '.':
            for j, step in enumerate((7,third,0)):
                t.note(4, a+13+j, root+12+step, .82, 80+6*j)
    return t


def read_score(path, digest):
    if sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(f'Unexpected arrangement: {path}')
    midi = mido.MidiFile(path)
    # Type 0 Stones uses channels; Type 1 Dire Straits uses track numbers.
    notes = []
    for i, track in enumerate(midi.tracks):
        held = {}
        tick = 0
        for msg in track:
            tick += msg.time
            if msg.type not in ('note_on', 'note_off'):
                continue
            at = round(tick*96/midi.ticks_per_beat)
            key = msg.channel, msg.note
            if key in held:
                start, vel = held.pop(key)
                notes.append((start, i or msg.channel, msg.note, at-start, vel))
            if msg.type == 'note_on' and msg.velocity:
                held[key] = at, msg.velocity
    return sorted(notes)


def rock(base, score, title, sections, stones=False):
    bars = sum(end-start for start,end in sections)
    t = ds.Take(base, title, 137 if stones else 140,
                ['BONK SNAP', 'TWANG BASS', 'INK FUZZ' if stones else 'TWANG NYLON',
                 'TWANG TWELVE', 'URCHIN ORGAN' if stones else 'COZY REED'],
                bars=1 << (bars-1).bit_length())
    # H1LP has exact tick lengths even when the overdub selector rounds up.
    t.length = bars*384
    if not stones:
        t.song[2094:2098] = bytes([18, 68, 80, 14])  # bright, near-bridge pluck
        t.state[3119:3123] = t.song[2094:2098]
    voices = defaultdict(dict)
    offset = 0
    for start, end in sections:
        for tick, track, n, length, vel in score:
            if not start*384 <= tick < end*384:
                continue
            at = offset+tick-start*384
            bar = tick//384
            if track == (9 if stones else 4):
                if n == 36 or (n == 42 and tick%96 < 24) or (stones and n == 40 and tick%192 == 0):
                    continue
                n = {35:60,37:61,38:62,40:62,42:66,46:70,49:71}.get(n)
                if not n:
                    continue
                lane, length = 0, 16
            elif track == 1:
                lane = 1
                if not stones:
                    n += 12
            elif stones:
                if track not in (2,3,5,7):
                    continue
                lane = {2:2,3:4,5:3,7:2}[track]
            elif track in (9,10) or (track == 6 and bar < 190) or (track == 3 and tick < 7*384):
                lane = 2
            elif track == 7:
                lane = 4
            elif track == 3 or (track == 6 and bar >= 190):
                lane = 3
            else:
                continue
            if lane == 3:
                # Keep the highest guitar string per strum.
                at = round(at/12)*12
                if at >= offset+(end-start)*384:
                    continue
                length = min(length, 44)
                if voices[lane].get((at,0), (0,))[0] >= n:
                    continue
            vel = min(123, max(45, vel)+(12,5,15,0,10)[lane])
            voices[lane][at,0 if lane == 3 else n] = (n, min(length, end*384-tick), vel)
        offset += (end-start)*384
    # Keep the three highest strings on wide lead chords to leave room
    # for the rhythm section without stealing voices during a strum.
    chords = defaultdict(list)
    for at,n in voices[2]:
        chords[at].append(n)
    for at, pitches in chords.items():
        for n in sorted(pitches)[:-3]:
            del voices[2][at,n]
    for lane, stream in voices.items():
        following = {}
        for (at,_), (n, length, vel) in sorted(stream.items(), reverse=True):
            duration = min(max(length, 3), following.get(n,t.length)-at-1)
            if duration > 0:
                t.note(lane, at/24, n, duration/24, vel)
                following[n] = at
    return t


def arrange(args):
    ds.voices = runpy.run_path(str(args.lab/'h1lab/data.py'))['BY_NAME']
    base = subprocess.check_output([ds.ROOT/'target/release/g1-core','factory-work'])
    s = read_score(args.sultans, '0d98c4f2dfca0a4ff64cf0b791179ca8fb19e66b1e226816588bdf2945259ae8')
    r = read_score(args.stones, '41327af4e4b9f7da2f4eb32141ae6f39e05787f333f1a3432fd0f703b67d3398')
    yield carol(base, False)
    yield carol(base, True)
    yield rock(base, r, 'Satisfaction', [(1,33)], True)
    yield rock(base, s, 'Sultans of Swing · edición corta', [(2,14),(117,125),(190,202)])
    cuts = [1,29,59,89,117,145,177,213]
    for i, pair in enumerate(zip(cuts,cuts[1:]), 1):
        yield rock(base, s, f'Sultans of Swing · {i}/7', [pair])


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    for name in ('lab','sultans','stones','output'):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    args.output.mkdir(mode=0o700)
    rows = []
    for slot, take in enumerate(arrange(args), 14):
        path = args.output/f'{slot:02}.g1'
        print(slot, take.title, len(take.events)//2, flush=True)
        ds.u.persist(path, take.pack())
        subprocess.run([ds.ROOT/'target/release/examples/render_demo', path], check=True)
        rows.append(f'{slot:02} {take.title} | {take.state[12]} BPM')
    ds.u.persist(args.output/'slots.txt', ('\n'.join(rows)+'\n').encode())
