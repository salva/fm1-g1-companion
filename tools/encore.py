"""G1 encores. Source MIDI: bitmidi.com/uploads/{56104,77717}.mid."""
import argparse
from pathlib import Path
import runpy
import subprocess

from navidad import ds, read_score


def band(base, score, sun):
    if sun:
        t = ds.Take(base, 'Here Comes the Sun', 128,
                    ['BONK DUST','TWANG BASS','COZY TINE','TWANG NYLON','TURBO MALL'], bars=32)
        t.length = 30*384
    else:
        t = ds.Take(base, 'The Trooper', 180,
                    ['BONK SNAP','TWANG BASS','INK FUZZ','TURBO LEAD','URCHIN BRASS'], bars=32)
    drum = {35:60,36:60,38:62,41:64,42:66,43:64,45:65,46:70,47:65,48:67,49:71,50:67}
    notes = {}
    for at,track,n,d,v in score:
        if at >= t.length-1 or not d:
            continue
        if sun:
            lane = {1:2,2:1,8:4,9:3}.get(track, 0 if 10 <= track <= 15 else None)
            if lane == 3:
                # Pick the top string of each strum, retaining the intro's octave pairs.
                at = round(at/6)*6
                if at >= t.length or (at >= 8*384 and n < 60):
                    continue
                d = min(d, 45)
        else:
            lane = {1:4,3:2,4:3,6:1,7:0}.get(track)
            if lane == 3 and (at,2,n) in notes:
                continue
        if lane is None:
            continue
        if lane == 0:
            if n == 42 and at%96 == 0:
                continue
            n = 66 if n == 46 and at%384 else drum[n]
            d = 16
        if lane == 1:
            n += 12
        notes[at,lane,n] = d, min(119, max(50,v)+(0,6,9,6,12)[lane])
    following = {}
    for (at,lane,n),(d,v) in sorted(notes.items(), reverse=True):
        length = min(d, following.get((lane,n),t.length)-at-1)
        if length > 0:
            t.note(lane,at/24,n,length/24,v)
            following[lane,n] = at
    return t


def black(base):
    t = ds.Take(base, 'Back in Black', 94,
                ['BONK BOOM','TWANG BASS','INK FUZZ','TWANG TWELVE','TURBO LEAD'])
    for b in range(16):
        a = b*16
        chorus = 8 <= b < 12
        for j in (0, 8, 11) if b%2 else (0, 6, 8):
            t.note(0,a+j,60,.85,112)
        for j in (4,12):
            t.note(0,a+j,62,.9,109,2)
        for j in range(0,16,2):
            t.note(0,a+j,70 if j == 14 else 66,.6,62 if j%4 else 77)
        if b in (0,8,12):
            t.note(0,a,71,2,84)
        if chorus:
            hits = [(0,45),(2,47),(6,45),(8,47),(12,45),(14,47)] if not b%2 else [
                (0,43),(3,45),(6,43),(8,45),(12,43),(14,45)]
        elif not b%2:
            hits = [(0,40),(6,50),(7,50),(8,50),(14,45),(15,45)]
        else:
            hits = [(0,45)]
            riff = [(4,67),(6,64),(8,62),(9,64),(10,62),(12,60),(14,57)] if b%4 == 1 else [
                (3,47),(4,43),(6,47),(7,44),(9,47),(10,45),(12,47),(13,46),(15,47)]
            for j,n in riff:
                t.note(2,a+j,n,.87 if j in (8,9) or b%4==3 else 1.65,113)
                if b%4 == 3:
                    t.note(1,a+j,n+12,.8,98)
        for j,root in hits:
            gate = 2.6 if not j and b%2 else 1.65 if not j and chorus else 3.6 if not j or j==8 else .8
            t.note(1,a+j,root+12,gate,104)
            t.note(2,a+j,root,gate,116)
            t.note(3,a+j,root+7,gate,105,1)
            t.note(3,a+j,root+12,gate,88,2)
        if 4 <= b < 8:
            for j,n in enumerate(([71,71,69,67],[64,67,69],[71,74,71,69],[67,64])[b-4]):
                t.note(4,a+2*j,n,1.7,100)
    return t


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    for name in ('lab','sun','trooper','output'):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    ds.voices = runpy.run_path(str(args.lab/'h1lab/data.py'))['BY_NAME']
    base = subprocess.check_output([ds.ROOT/'target/release/g1-core','factory-work'])
    sun = read_score(args.sun,'5ab34d6b16b526fc1b3da08c4a214c0f51db5234c8fe7992c9ddc4c12eb0b0ee')
    trooper = read_score(args.trooper,'220188e507ebb45560e276bd3ee610c666257dae9346041e3b8a94da150f43b6')
    takes = [band(base,sun,True),band(base,trooper,False),black(base)]
    for t in takes:
        count = peak = 0
        for at,on,*_ in sorted(t.events):
            count += 2*on-1
            peak = max(peak,count)
        print(t.title,len(t.events)//2,peak)
    projects = [t.pack() for t in takes]
    args.output.mkdir(mode=0o700)
    for slot, data in enumerate(projects,19):
        path = args.output/f'{slot}.g1'
        ds.u.persist(path,data)
        subprocess.run([ds.ROOT/'target/release/examples/render_demo',path],check=True)
