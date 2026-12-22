"""Arrange H1 LAB scores for G1. Offline only; never opens a MIDI port."""
import argparse
from html import escape
import os
import runpy
import struct
import subprocess
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from fm1 import updates as u

WHITE = (53, 55, 57, 59, 60, 62, 64, 65, 67, 69, 71, 72, 74, 76, 77, 79)


def pitch(token):
    return WHITE[int(token.rstrip('#'))-1] + token.endswith('#')


class Take:
    """One editable LOOP. Positions are sixteenths; timing inside each is at 96 PPQ."""
    def __init__(self, source, title, bpm, sounds, meter=4, bars=16):
        self.title = title
        self.bar = meter * 4
        self.bars = bars
        self.length = self.bar * bars * 24
        self.events = []
        self.parts = []
        self.state = s = bytearray(source[12:3356])
        assert s[:5] == b'H1H1\x09' and source[3368:3372] == b'H1SG'
        s[12] = bpm
        s[16:24] = bytes([0, bars.bit_length()-1, int(meter == 3), 0, 1, 2, 1, 0])
        self.song = bytearray(source[3368:])
        self.song[4:12] = s[16:24]
        self.sounds = sounds
        for i, sound in enumerate(sounds):
            name, algo = sound.split()
            inst = voices[name]['num']-1
            a = voices[name]['algos'].index(algo)
            part = 1 + inst*9 + a
            self.parts.append(part)
            if i == 2:
                s[5] = inst
            p = 24 + 24*inst
            s[p+4] = a
            k = 1485 + 4*(part-1)
            # Keep short bass and rhythm releases under the bell tails.
            if i == 1:
                s[p+5:p+9] = bytes([0, 31, 62, 10])
            if sound == 'LAVA ACID':
                s[k:k+4] = bytes([52, 43, 36, 32])
            if sound == 'KNOT BELL':
                s[k:k+4] = bytes([36, 38, 6, 9])
            if i == 3:
                s[p+8] = min(s[p+8], 22)
            layer = bytes([part, 0]) + s[k:k+4] + s[p+5:p+13] + bytes([(12, 14, 0, 28, 23)[i], 0])
            s[3085+16*i:3101+16*i] = layer
            self.song[2060+16*i:2076+16*i] = layer

    def note(self, lane, pos, note, duration, velocity, delay=0):
        at = round(24*pos) + delay
        end = min(self.length-1, at+round(duration*24))
        assert 0 <= at < end and 0 < velocity < 128
        self.events += [(at, 1, lane, note, velocity), (end, 0, lane, note, 0)]

    def pack(self):
        events = sorted(self.events)
        assert len(events) <= 2048
        live = set()
        data = bytearray(struct.pack('<4sBBHHH', b'H1LP', 2, 0, len(events), self.length, 0))
        for at, on, lane, note, vel in events:
            if on:
                assert (lane, note) not in live, (self.title, at, lane, note)
                live.add((lane, note))
                assert len(live) <= 8
            else:
                live.remove((lane, note))
            data.extend(struct.pack('<H6B', at, note, on, self.parts[lane], lane+1, vel, 0))
        assert not live
        data.extend(self.song)
        return struct.pack('<4sII', b'G1W1', len(self.state), len(data)) + self.state + data

    def kit(self, bar, style, light=False):
        at = bar*self.bar
        fill = bar % 4 == 3
        kicks = {'funk': (0, 3, 7, 10), 'rock': (0, 6, 8, 11),
                 'house': (0, 4, 8, 12), 'acid': (0, 4, 8),
                 'latin': (0, 3, 6, 10, 14), 'waltz': (0, 7)}[style]
        for j in kicks:
            if not light or j in (0, 8):
                self.note(0, at+j, 60, 0.8, 114 if j % 4 == 0 else 91)
        if light:
            return
        for j in ((4, 12) if self.bar == 16 else (4,)):
            self.note(0, at+j, 63 if style in ('house', 'acid') else 62, 0.7, 104, 2)
        for j in range(0, self.bar, 2):
            if fill and j >= self.bar-4:
                continue
            self.note(0, at+j, 70 if j == self.bar-2 or (style == 'house' and j == 6) else 66,
                      0.55, 70 if j % 4 else 45, 3 if style == 'funk' and j % 4 else 0)
        if fill:
            for j, drum in enumerate((67, 65, 64) if bar % 8 == 7 else (66, 62, 62)):
                self.note(0, at+self.bar-3+j, drum, 0.6, 64+15*j)
        elif style == 'funk':
            for j in (5, 11, 15):
                self.note(0, at+j, 61 if j == 11 else 68, 0.4, 58, 4)


def melody(t, score):
    """Read the tutorial's beats, subdivisions, rests and ties."""
    pos = 0
    pending = None
    for token in score.replace('|', ' ').split() + ['.']:
        steps = token.split('/')
        for key in steps:
            if key != '-':
                if pending:
                    start, note = pending
                    t.note(2, start, note, pos-start-0.26, 113 if start % 4 == 0 else 99)
                pending = None if key == '.' else (pos, pitch(key))
            pos += 4/len(steps)
    assert pos-4 == t.bars*t.bar


def holiday(base, scores):
    t = Take(base, 'Jingle Bells — Pocket Funk', 111,
             ['BONK SNAP', 'LAVA REED', 'KNOT BELL', 'COZY TINE', 'TURBO BRASS'])
    melody(t, scores['Jingle Bells']['score'])
    for b, root in enumerate([48,48,48,48,53,48,50,55,48,48,48,48,53,48,55,48]):
        a = b*16
        t.kit(b, 'funk', b in (0, 8))
        for j, interval in ((0,0),(3,12),(6,7),(9,0),(11,12),(14,7)):
            if b in (3, 11) and j > 6:
                continue
            t.note(1, a+j, root+interval, 1.65 if j % 3 == 0 else 0.85, 105 if not j else 87, 3*(j%2))
        third = 3 if root == 50 else 4
        for j in (2, 7, 10, 15) if b%2 == 0 else (3, 10):
            for n in (root+12+third, root+21 if root != 55 else root+17):
                t.note(3, a+j, n, 0.85, 77, 2)
        if b in (3, 7, 11, 15):
            for j, n in enumerate((67, 69, 72) if b != 7 else (71, 69, 67)):
                t.note(4, a+11+2*j, n, .7, 95)
    yield t

    t = Take(base, 'Carol of the Bells — Acid Snow', 138,
             ['TILT HOUSE', 'LAVA ACID', 'KNOT CHIME', 'URCHIN GLASS', 'PIP PULSE'], 3)
    for b in range(16):
        a = 12*b
        root = [57,55,53,52][b%4]
        if b >= 2:
            t.kit(b, 'acid', b in (2, 10, 11))
        for j, n, d in ((0,72,3.8),(4,71,1.8),(6,72,1.8),(8,69,3.6)):
            t.note(2, a+j, n, d, 111 if j == 0 else 94)
        if b and b != 11:
            for j in ((0,3,6,9) if b < 4 else (0,1,3,5,6,8,9,11)):
                diff = (12 if j in (3,9) else 7 if j == 6 else 0)
                t.note(1, a+j, root+diff, .96 if j in (0,5,9) else .55, 112 if j in (0,3,9) else 74)
        if b >= 4:
            for j, n in enumerate(((76,76,76),(77,77,77),(79,79,79),(81,79,77))[b%4]):
                t.note(3, a+4*j, n, 3.1, 84)
        if b >= 12:
            for j in (2, 6, 10):
                t.note(4, a+j, root+19, 1.1, 75)
    yield t

    t = Take(base, 'Deck the Halls — Disco Sleigh', 122,
             ['TILT ANALOG', 'LAVA SQUARE', 'KOI KALIMBA', 'URCHIN ORGAN', 'KNOT PURE'])
    melody(t, '''9 -/8 7 6 | 5 6 7 5 | 6/7 8/6 7 -/6 | 5 4 5 -
                 9 -/8 7 6 | 5 6 7 5 | 6/7 8/6 7 -/6 | 5 4 5 -
                 6 -/7 8 6 | 7 -/8 9 6 | 7/8 9 10/11 12 | 11 10 9 -
                 9 -/8 7 6 | 5 6 7 5 | 10/10 10/10 9 -/8 | 7 6 5 -''')
    for b, root in enumerate([48,48,53,55,48,48,53,48,50,52,53,55,48,48,53,48]):
        a = b*16
        t.kit(b, 'house', b in (8,9))
        for j in range(0, 16, 2):
            t.note(1, a+j, root+(12 if j%4 else 0), 1.4, 93 if j%4 else 102)
        for j in (2, 6, 10, 14):
            if b not in (8,9):
                for interval in (3 if root in (50,52) else 4, 7):
                    t.note(3, a+j, root+12+interval, .9, 72)
        if b%4 == 3:
            t.note(4, a+12, 84 if root == 48 else 79, 3, 95)
    yield t

    t = Take(base, 'Silent Night — Frosted Keys', 78,
             ['BONK DUST', 'LAVA HOLLOW', 'COZY FELT', 'TWANG HARP', 'KNOT PURE'], 3, 32)
    melody(t, '''9 -/10 9 | 7 - - | 9 -/10 9 | 7 - -
                 13 - 13 | 11 - - | 12 - 12 | 9 - -
                 10 - 10 | 12 -/11 10 | 9 -/10 9 | 7 - -
                 10 - 10 | 12 -/11 10 | 9 -/10 9 | 7 - -
                 13 - 13 | 15 -/13 11 | 12 - - | 14 - -
                 12 -/9 7 | 9 -/8 6 | 5 - - | - - -
                 . . . | . . . | . . . | . . .
                 12 -/9 7 | 9 -/8 6 | 5 - - | - - .''')
    for b, root in enumerate([48]*4+[55,55,48,48]+[53,53,48,48]*2+
                             [55,55,48,48,48,55,48,48,53,53,48,55,48,55,48,48]):
        a = 12*b
        if b >= 4:
            t.note(1, a, root, 9, 67)
        for j, interval in enumerate((0,7,12,16,12,7)):
            t.note(3, a+2*j, root+interval, 1.87, 65 if j%3 == 0 else 45)
        if b%2:
            t.note(4, a+8, root+24, 3, 67)
        if 24 <= b < 28:
            for j, interval in enumerate((12, 16, 19)):
                t.note(4, a+3*j, root+interval, 2.5, 76)
        if 8 <= b < 21:
            for j in (4, 10):
                t.note(0, a+j, 68, .6, 44)
    yield t


def remix(base, entry, style, scores):
    tracks = entry['tracks']
    title = entry['title'][1]
    meter = entry.get('meter', 4)
    t = Take(base, title, entry['tempo'], [x[1] for x in tracks], meter)
    if title == 'Korobeiniki':
        # Use the complete songbook bridge, with a much sparser second half.
        melody(t, scores[title]['score'])
        for b, root in enumerate([52,57,52,57,50,57,52,57,57,52,57,52,57,52,57,52]):
            a = b*16
            t.kit(b, style, b in (0,8,9,10,11))
            for j in range(0,16,4):
                t.note(1, a+j, root+(7 if j%8 else 0), 2.7, 95)
            if b >= 8:
                for j, interval in enumerate((0,3 if root==57 else 4,7,12)):
                    t.note(4, a+2+4*j, root+interval, 1.65, 75)
            elif b%2:
                for j in (10, 14):
                    t.note(3, a+j, root+12, 1.45, 70)
        return t
    # Keep the written hooks; vary orchestration and articulation across four passes.
    for b in range(16):
        section = b//4
        if not (style == 'rock' and b < 2 or style == 'waltz' and b < 4):
            t.kit(b, style, b in (0,1,8,9))
        for lane, (role, sound, score) in enumerate(tracks[1:], 1):
            if role in ('accent', 'snare', 'clap') and section != 3:
                continue
            if lane > 2 and section == 0:
                continue
            if role == 'bass' and (b in (8,9) or title == 'Smoke on the Water' and b < 2):
                continue
            answering = tracks[3][0] == 'reply'
            reply_pass = section%2 if title == 'Für Elise' else section == 2
            if role == 'lead' and ((title == 'Seven Nation Army' and b < 4) or
                                   (answering and reply_pass)):
                continue
            if title == 'Für Elise' and role == 'reply' and section == 2:
                continue
            row = score.split('|')[b%4].split()
            for j, token in enumerate(row):
                if token == '.':
                    continue
                gap = next((k-j for k in range(j+1,len(row)) if row[k] != '.'), len(row)-j)
                duration = min(2*gap-.35, 4.8 if lane == 2 else 3.1)
                if role in ('snare','accent','clap','chords'):
                    duration = .85
                for key in token.split('+'):
                    n = pitch(key)
                    vel = (102 if lane == 2 else 94 if lane == 1 else 81) + (9 if not j%2 else -6)
                    t.note(lane, b*t.bar+2*j, n, duration, vel, 2 if j%2 and style == 'latin' else 0)
                    if lane == 1 and section == 3 and gap > 2:
                        t.note(lane, b*t.bar+2*j+4, n+12, .8, 76)
    return t


def build(lab, output):
    global voices
    voices = runpy.run_path(str(lab/'h1lab/data.py'))['BY_NAME']
    scores = {s['title'][1]:s for page in yaml.safe_load((lab/'content/songs.yaml').read_text())
              for s in page}
    book = {s['title'][1]:s for s in yaml.safe_load((lab/'content/groovebox.yaml').read_text())}
    base = subprocess.check_output([ROOT/'target/release/g1-core', 'factory-work'])
    takes = list(holiday(base, scores))
    for name, style in [('Seven Nation Army','rock'), ('Smoke on the Water','rock'),
                        ('Blinding Lights','house'), ('Around the World','house'),
                        ('Waka Waka','latin'), ('Freed from Desire','house'),
                        ('Korobeiniki','funk'), ('Für Elise','waltz')]:
        takes.append(remix(base, book[name], style, scores))
    output.mkdir(mode=0o700)
    rows = []
    for slot, take in enumerate(takes, 1):
        data = take.pack()
        file = output/f'{slot:02}.g1'
        u.persist(file, data)
        subprocess.run([ROOT/'target/release/examples/render_demo', file], check=True)
        rows.append(f'{slot:02} {take.title} | {take.state[12]} BPM | {", ".join(take.sounds)}')
        print(rows[-1], len(take.events)//2, 'notes', flush=True)
    u.persist(output/'songs.txt', ('\n'.join(rows)+'\n').encode())


def browser(folder):
    """Local audition page: the FM-1 itself lists projects by slot."""
    rows = (folder/'songs.txt').read_text().splitlines()
    assert len(rows) == 12
    cards = []
    for slot, row in enumerate(rows, 2):
        title, tempo, sounds = map(escape, row[3:].split(' | '))
        stem = f'{slot-1:02}'
        cards.append(f'''<article>
          <strong>{slot:02}</strong><div><h2>{title}</h2><p>{tempo} · {sounds}</p>
          <audio controls preload="none" src="{stem}.wav"></audio>
          <a href="{stem}.mid" download="{slot:02}.mid">MIDI</a>
          <a href="{stem}.g1" download="{slot:02}.g1">G1</a></div></article>''')
    return '''<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>G1 · Winter Sessions</title>
<style>
body{background:#101a25;color:#eff8f6;font:16px/1.5 system-ui;max-width:760px;margin:auto;padding:5vw}
h1{font-size:clamp(2rem,7vw,4rem);line-height:1.05;letter-spacing:-.05em}
article{display:flex;gap:4%;padding:1.4rem 0;border-top:1px solid #37505b}
article div{flex:1;min-width:0}strong{font: bold 1.6rem monospace;color:#ffd483}
h2{font-size:1.2rem;margin:0}p{color:#b4cad3}a,b{color:#87ebce}
audio{display:block;width:100%;margin-bottom:.5rem}a{margin-right:1rem}
</style><h1>G1 · Winter Sessions</h1>
<p>Preview the G1 engine renders here. On the FM-1, stop playback, hold
<b>EDIT</b>, tap <b>SAVE</b> and release both. Turn <b>SELECT</b> to the number,
press <b>EDIT</b> twice within three seconds and wait for restart. Press <b>PLAY</b>.</p>
<p>Loading replaces your working copy. Save any edits first.
Slot 32 holds your work from before this set was installed.</p>''' + ''.join(cards) + '''
<script>
document.addEventListener("play", e => {
  for (const player of document.querySelectorAll("audio")) if (player !== e.target) player.pause();
}, true);
</script></html>'''


def plan(snapshot, firmware, folder, job):
    """Keep the live work in place and save a return copy before browsing."""
    data, meta = u.snapshot_data(snapshot)
    u.require(meta and meta['map'] == 4, 'expected a G1 snapshot')
    first, _ = u.layout(data)
    files = u.sounds.projects(data, first)
    projects = {i+1: (folder/f'{i:02}.g1').read_bytes() for i in range(1, 13)}
    projects[32] = files[0]
    raw = u.prepare(snapshot, firmware, projects=projects)
    job.mkdir(mode=0o700)
    u.persist(job/u.SNAPSHOT, snapshot.read_bytes())
    u.persist(job/u.PACKAGE, b'G1J4'+u.sha256(raw).digest()+raw)
    rows = (folder/'songs.txt').read_text().splitlines()
    index = [f'{i:02} {row[3:]}' for i, row in enumerate(rows, 2)]
    u.persist(job/'slots.txt', ('\n'.join(index)+'\n32 Pre-demo working copy\n').encode())
    u.persist(folder/'index.html', browser(folder).encode())
    for path in (job, job.parent):
        fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('lab', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--plan', nargs=3, type=Path, metavar=('SNAPSHOT','FIRMWARE','JOB'))
    args = parser.parse_args()
    build(args.lab, args.output)
    if args.plan:
        snapshot, firmware, job = args.plan
        plan(snapshot, firmware, args.output, job)
