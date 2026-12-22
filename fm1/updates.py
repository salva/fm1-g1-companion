"""G1 Companion: offline migration, full USB update and interrupted-install retry."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zipfile
from zlib import crc32

ROOT = Path(__file__).resolve().parents[1]
G1 = Path(os.environ.get('G1_SOURCE', ROOT.parent/'g1')).resolve()
sys.path.insert(0, str(G1/'tools'))
import sounds
from sounds import pkg

SECTOR = 4096
ERASED = b'\xff' * SECTOR
SNAPSHOT = 'before.zip'
PACKAGE = 'migration.g1job'
# Only this reviewed RAM loader understands the migration receipt and map 4.
LOADER_SHA256 = 'f5ff86050faead5a90b9725da3fabe262df60ae37fe303db843d65432bf3c3f5'


def require(ok, message):
    if not ok:
        raise ValueError(message)


def word(data, at):
    return struct.unpack_from('<I', data, at)[0]


def layout(flash):
    """Validate the compact JLFS block, including its SDK trailer."""
    app = bytearray(flash[0x4000:pkg.FLASH_SIZE])
    pkg.sfc(app, 0, len(app), 0, pkg.KEY)
    size = word(app, 40)
    block = word(app, 8)
    require(0 < size <= pkg.APP_SLOT and not size % 4 and block == 0x120+size+383
            and word(app, 68) == size+0x120 and word(app, 72) == 383
            and word(app, block+8) == 64+655, 'invalid SDK layout')
    for pos in (0, 32, 64, block, block+32):
        require(pkg.crc16(app[pos+2:pos+32]) == int.from_bytes(app[pos:pos+2], 'little'),
                'bad SDK entry')
    require(pkg.crc16(app[32:block]) == int.from_bytes(app[2:4], 'little'), 'bad application CRC')
    first = (0x4120 + size + 1102 + 4095)//4096
    require(0x50 <= first <= 0x93, 'invalid filesystem boundary')
    return first, app


def library(app):
    pos = app.find(b'G1FSSND2', 0x120)
    if pos < 0:
        pos = app.find(b'G1FSSND1', 0x120)
    require(pos >= 0, 'missing sound library')
    n = word(app, pos+8)
    data = bytes(app[pos:pos+n])
    require(n == len(data) and n >= 32 and crc32(data[:28]+data[32:]) == word(data, 28),
            'sound library CRC mismatch')
    return pos, data


def rebind_displays(previous, target):
    """Keep the user's bank, references and custom Forth. Stock bytecode
    and its shared prefix dictionary must always come from the same build."""
    if target[4:8] != b'SND2':
        raise ValueError('target requires a sound-owned animation library')
    stock, _ = sounds.stock_files(target)
    count = word(previous, 12)
    start = word(previous, 20)+25696
    end = word(previous, 24)
    require(1 <= count <= 128 and word(previous, 16) == 32+sounds.ENTRY.size*count and
            start == word(previous, 16)+83276+25696 and start <= end <= len(previous),
            'invalid source library')
    old_end = sounds.stock_files(previous)[1] if previous[4:8] == b'SND2' else start
    result = bytearray(previous[:start]) + sounds.art_block(stock, start)
    shift = len(result)-old_end
    result.extend(previous[old_end:])
    for i in range(count):
        pos = 32+i*sounds.ENTRY.size
        fields = list(sounds.ENTRY.unpack_from(previous, pos))
        require(not fields[11] and not fields[12],
                'native sound modules: rebuild for target and select --replace-sounds')
        if fields[10]:
            require(old_end <= fields[10] <= end-4, 'invalid custom animation offset')
            fields[10] += shift
        sounds.ENTRY.pack_into(result, pos, *fields)
    result[4:8] = b'SND2'
    struct.pack_into('<I', result, 8, len(result))
    struct.pack_into('<I', result, 24, end+shift)
    struct.pack_into('<I', result, 28, crc32(result[:28]+result[32:]))
    return result


def template(path):
    data = path.read_bytes()
    raw = data[36:]
    require(len(raw) > 1044+pkg.FLASH_SIZE and data[:4] == b'G1U4' and
            sha256(raw).digest() == data[4:36], 'damaged G1 update')
    product = ''.join(chr(raw[48*i+47]-i-1) for i in range(20) if raw[48*i+47] != 125)
    flash = raw[1044:1044+pkg.FLASH_SIZE]
    loader = raw[1044+pkg.FLASH_SIZE:]
    require(sha256(loader).hexdigest() == LOADER_SHA256, 'unsupported migration loader')
    require(product.startswith('FM-1_471') and 64 < len(loader) <= 0x4d00 and
            pkg.ufw(flash, loader, product) == raw, 'invalid G1 update package')
    first, app = layout(flash)
    pos, lib = library(app)
    sounds.stock_files(lib)
    require((pos+len(lib)+3) & ~3 == word(app, 40)+0x120, 'unexpected SND2 placement')
    return flash, loader, product, first, lib


def seal(page):
    page[20:24] = bytes(4)
    struct.pack_into('<I', page, 20, crc32(page, 0x31504647))
    return bytes(page)


def panel(flash):
    choices = []
    for sector in (0xdc, 0xdd):
        data = flash[sector*4096:(sector+1)*4096]
        if data[:4] != b'X0X0' or data[4:6] != b'\1\0':
            continue
        p = data[256:288]
        if (word(data, 12) == 32 and crc32(data[:28]) == word(data, 28) and
                crc32(p) == word(data, 16) and word(p, 0) == 0x50414e35 and
                max(p[4:18]) < 14 and max(p[18:25]) < 7 and set(p[25:]) <= {1, 255}):
            choices.append((word(data, 8), p))
    return max(choices, key=lambda x: x[0])[1] if choices else None


def panel_pages(mapping, epoch):
    for kind in (1, 2):
        p = bytearray(ERASED[:256])
        struct.pack_into('<4sBBHQHH', p, 0, b'G1PG', kind, 1, 32 if kind == 1 else 75,
                         epoch+kind, 0, 65535 if kind == 1 else 33)
        if kind == 1:
            p[24:56] = mapping
        else:
            struct.pack_into('<IIB', p, 24, 32, crc32(mapping), 1)
            struct.pack_into('<QHB', p, 88, epoch+1, 32, 1)
        yield seal(p)


def compact(old, old_first, first, files, *, original):
    live = sounds.read_records(old, old_first, 'pages')
    sectors = [*range(first, 0xe0), *range(0xe5, 0xff)]
    wear, pages, epoch = {}, [], 0
    for i in range(0, len(live), 256):
        p = live[i:i+256]
        epoch = max(epoch, int.from_bytes(p[8:16], 'little'))
        if p[:4] == b'G1FS':
            wear[word(p, 24)] = word(p, 16)
        else:
            pages.append(p)
    if old_first is None and 33 not in files and (mapping := panel(original)):
        files[33] = mapping
        pages.extend(panel_pages(mapping, epoch))
        epoch += 2
    # Firmware admission bound includes an entire new autosave. The remaining
    # four pages per sector cover GC and interrupted publications.
    require(len(pages)+121 <= 10*len(sectors), 'not enough room for files and autosave reserve')
    result = {}
    for s in sorted(sectors, key=lambda x: (wear.get(x, 0), x)):
        sector = bytearray(ERASED)
        if pages or s in wear:
            epoch += 1
            h = bytearray(ERASED[:256])
            struct.pack_into('<4s4sQI4xI', h, 0, b'G1FS', b'GFP1', epoch, wear.get(s, 0)+1, s)
            sector[:256] = seal(h)
            for j, p in enumerate(pages[:14], 1):
                sector[j*256:(j+1)*256] = p
            del pages[:14]
        result[s] = sector
    require(not pages, 'migration overflow')
    return result


def prepare(snapshot, update, replace_sounds=False):
    old, meta = sounds.backup(snapshot)
    require(meta['source'] == 'G1 USB-MIDI' and meta['protocol'] == 1, 'need a complete G1 USB backup')
    base, loader, product, first, lib = template(update)
    old_first = None
    if meta['map'] == 4:
        old_first, _ = layout(old)
    if meta['map'] >= 3 and not replace_sounds:
        app = bytearray(old[0x4000:pkg.FLASH_SIZE])
        pkg.sfc(app, 0, len(app), 0, pkg.KEY)
        _, previous = library(app)
        if previous != lib:
            base, first = with_library(base, rebind_displays(previous, lib))
    # Map 2 never owned the extra map 3 sectors. Do not resurrect stale
    # records from them even if their headers happen to be valid GFP1.
    source = old
    if meta['map'] == 2:
        source = bytearray(old)
        for s in (*range(0x97, 0xa3), *range(0xc8, 0xe0), *range(0xe5, 0xfc)):
            source[s*4096:(s+1)*4096] = ERASED
    files = sounds.projects(source, old_first)
    for key, work in files.items():
        if key <= 32:
            require(len(work) >= 12 and work[:4] == b'G1W1' and word(work, 4) in (3344, 3348)
                    and 12+word(work, 4)+word(work, 8) == len(work),
                    f'invalid G1 project {key}')
    flash = bytearray(old)
    flash[:first*4096] = base[:first*4096]
    for s, sector in compact(source, old_first, first, files, original=old).items():
        flash[s*4096:(s+1)*4096] = sector
    require(sounds.projects(flash, first) == files, 'logical migration verification failed')
    flash[0xe0000:0xe5000] = ERASED*5
    digest = sha256(old + flash).digest()
    struct.pack_into('<4sI16s256I', flash, 0xe0000, b'G1M4', 1, b'G4'+digest[:14],
                     *(crc32(old[s:s+4096]) for s in range(0, len(old), 4096)))
    print(f'G1FS: {(0xe0-first+26)*4} KiB raw from {first*4096:#x}, {len(files)} verified files')
    return pkg.ufw(flash, loader, product)


def with_library(base, data):
    _, app = layout(base)
    pos, _ = library(app)
    body = app[0x120:pos] + data + b'\xff'*(-len(data)%4)
    require(len(body) <= pkg.APP_SLOT, 'sound library too large')
    end = word(app, 8)
    cfg = app[end-383:end]
    block = 0x120+len(body)+len(cfg)
    new = app[:0x120]+body+cfg+app[end:end+719]
    new[32:64] = pkg.entry(pkg.crc16(body), 0x120, len(body), 0x82, 255, 0, 'app.bin')
    new[64:96] = pkg.entry(pkg.crc16(cfg), 0x120+len(body), len(cfg), 0x82, 255, 0, 'cfg_tool.bin')
    new[:32] = pkg.entry(pkg.crc16(new[32:block]), 0x02000120, block, 0x83, 255, 0, 'app_area_head')
    pkg.sfc(new, 0, len(new), 0, pkg.KEY)
    result = (base[:0x4000]+new).ljust(pkg.FLASH_SIZE, b'\xff')
    return result, layout(result)[0]


def verify(before, raw, after):
    old, _ = sounds.backup(before)
    new, meta = sounds.backup(after)
    first, _ = layout(new)
    expected = raw[1044:1044+1048576]
    require(meta['map'] == 4 and old[:0x4000] == new[:0x4000] and old[0xff000:] == new[0xff000:],
            'unexpected flash map, boot or factory contents')
    require(new[0x4000:first*4096] == expected[0x4000:first*4096], 'firmware readback mismatch')
    require(sounds.projects(new, first) == sounds.projects(expected, first), 'restored files differ')
    print('G1 Companion: firmware, sounds, files, boot and factory sector verified')


def install(raw, resume):
    # Never hand a map-4 image to a classic loader: it would stop at
    # 0x93000, losing every project above that boundary.
    from fm1_install import Updater, MidoBackend, Progress, product_of, logical_image
    updater = Updater(MidoBackend())
    dev = updater.find()
    require(dev is not None, 'G1 not found')
    step = Progress(sys.stdout)
    try:
        image = logical_image(raw)
        if not dev.id.loader:
            require(not resume and dev.id.text.startswith('FM-1_471'), 'expected G1 migration loader')
            dev = updater.check(dev, image, step)
        require(dev.id.text == 'ota-FM-1_904', 'refusing non-migration loader')
        updater.write(dev, image, step, classic=True)
        updater.verify(product_of(raw), step)
    finally:
        step.end()
        dev.link.close()


def persist(path, data):
    with path.open('xb') as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())


def run(args):
    job = args.job.resolve()
    cli = os.getenv('G1_CLI', str(ROOT/'target/release/g1-core'))
    before, package = job/SNAPSHOT, job/PACKAGE
    if args.command in ('plan', 'update'):
        job.mkdir(mode=0o700, parents=True)
        if args.command == 'plan':
            persist(before, args.backup.read_bytes())
        else:
            subprocess.run([cli, 'dump', before], check=True)
        raw = prepare(before, args.firmware, args.replace_sounds)
        persist(package, b'G1J4'+sha256(raw).digest()+raw)
        for folder in (job, job.parent):
            fd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
        print(f'Recovery directory: {job}', flush=True)
        if args.command == 'plan':
            return
    envelope = package.read_bytes()
    raw = envelope[36:]
    require(envelope[:4] == b'G1J4' and sha256(raw).digest() == envelope[4:36], 'damaged migration package')
    old, _ = sounds.backup(before)
    image = raw[1044:1044+1048576]
    require(sha256(raw[1044+1048576:]).hexdigest() == LOADER_SHA256 and
            len(image) == 1048576 and image[0xe0000:0xe0004] == b'G1M4' and
            all(word(image, 0xe0018+i*4) == crc32(old[i*4096:(i+1)*4096]) for i in range(256)),
            'recovery package belongs to another backup')
    if args.command != 'verify':
        require(not (job/'after.zip').exists(), 'readback exists; use verify')
        install(raw, args.command == 'resume')
    after = args.after if args.command == 'verify' else job/'after.zip'
    if args.command != 'verify':
        subprocess.run([cli, 'dump', after], check=True)
    verify(before, raw, after)


def main():
    parser = argparse.ArgumentParser(prog='g1-companion')
    commands = parser.add_subparsers(dest='command', required=True)
    for name in ('plan', 'update', 'resume', 'verify'):
        sub = commands.add_parser(name)
        if name in ('plan', 'update'):
            sub.add_argument('firmware', type=Path)
            if name == 'plan':
                sub.add_argument('backup', type=Path)
            sub.add_argument('--replace-sounds', action='store_true')
        sub.add_argument('job', type=Path)
        if name == 'verify':
            sub.add_argument('after', type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    try:
        with tempfile.TemporaryDirectory() as temp:
            os.environ['G1_TEMP'] = temp
            run(args)
    except (OSError, ValueError, subprocess.CalledProcessError, zipfile.BadZipFile,
            ImportError, KeyError, struct.error) as error:
        parser.exit(1, f'G1 Companion: {error}\n')


if __name__ == '__main__':
    main()
