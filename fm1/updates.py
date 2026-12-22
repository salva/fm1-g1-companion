"""G1 Companion: offline migration, full USB update and interrupted-install retry."""
import argparse
import io
import json
from hashlib import sha256
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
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
FACTORY_KEY = 34
FACTORY = '/system/factory.bin'
RECOVERY = '/system/recovery.bin'
# Only this reviewed RAM loader understands the migration receipt and map 4.
LOADER_SHA256 = 'f5ff86050faead5a90b9725da3fabe262df60ae37fe303db843d65432bf3c3f5'
NAME_MASK = (1 << 60) - 1
INIT_MARKER = b'G1INIT01'
KERNEL_MARKER = b'G1KERN01'
CAT_MARKER = b'G1CAT001'
CONTROL_MARKER = b'G1CTL001'+CAT_MARKER
STARTUP = (1 << 60) | sounds.packed_name('startup.fs')
GFX_ENTRY = struct.Struct('<QIIII')
OWNERS = (*sounds.ENGINES, 'moon')
BANKS = {'mixed.sm': 83276, 'drums.sm': 25696}
SOURCES = {f'{o}/config.json': o+'.js' for o in OWNERS}
SOURCES.update({'moon/display.fs': 'moon.fs', 'moon/extension.c': 'moon.c'})
# Admit exactly the stock + Moon profile. Sorting by identity also excludes
# malformed names, duplicates and all reserved journal slots.
GFX_NAMES = sorted([*BANKS, *SOURCES.values(), 'moon.pi', 'transprt.bc', 'buttons.bc',
                    'policy.bc', *(o+ext for o in OWNERS for ext in ('.bc', '.pr'))],
                   key=sounds.packed_name)
DRAWERS = ('Projects', 'System', 'Samples', 'Sounds', *(o.upper() for o in OWNERS))


def require(ok, message):
    if not ok:
        raise ValueError(message)


def word(data, at):
    return struct.unpack_from('<I', data, at)[0]


def dump_zip(path):
    """Keep the original binary and matching m-flasher receipt together."""
    sidecar = path.with_suffix('.json')
    require(path.stat().st_size == 1048576 and sidecar.stat().st_size <= 65536,
            'expected a complete dump and matching JSON receipt')
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, 'w') as archive:
        archive.write(path, 'unit.bin')
        archive.write(sidecar, 'unit.json')
    return buf.getvalue()


def snapshot_data(path):
    """Only migration planning accepts an external, full m-flasher dump.
    Never reinterpret a failed G1 manifest as a foreign backup."""
    if path.suffix == '.bin':
        path = io.BytesIO(dump_zip(path))
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        if 'manifest.json' not in names:
            require(len(names) == 2, 'expected a complete FM-1 dump')
            bins = [n for n in names if n.endswith('.bin')]
            require(len(bins) == 1, 'expected one flash image')
            name = bins[0]
            sidecar = name[:-4]+'.json'
            require(sidecar in names and archive.getinfo(sidecar).file_size <= 65536 and
                    archive.getinfo(name).file_size == 1048576, 'invalid FM-1 dump size')
            meta = json.loads(archive.read(sidecar))
            flash = archive.read(name)
            require(isinstance(meta, dict) and meta.get('model') == 'FM-1' and
                    str(meta.get('tool', '')).startswith('m-flasher ') and
                    str(meta.get('firmware', '')).startswith('FM-1 ') and
                    not meta['firmware'].startswith('FM-1 471') and
                    sha256(flash).hexdigest() == meta.get('sha256'), 'invalid non-G1 backup')
            return flash, None
    return sounds.backup(path)


def system_files(flash, meta):
    """Immutable views in a checked snapshot; never expose physical writes."""
    if meta is not None:
        yield RECOVERY, flash[0xe0000:0xe5000]
    factory = flash[0xff000:]
    if meta is not None and meta['map'] == 4:
        first, app = layout(flash)
        if is_catalogue(app):
            factory = c4.read(flash, first, gfx_profile(app, gfx_tail(app))).roles()[34].data
            if factory is None:
                return
        else:
            factory = sounds.projects(flash, first).get(FACTORY_KEY, factory)
    if factory != ERASED:
        yield FACTORY, factory


def is_catalogue(app):
    end = 0x120+word(app, 40)
    return end >= 0x128 and app[end-8:end] == CAT_MARKER


def is_control(app):
    end = 0x120+word(app, 40)
    return end >= 0x130 and app[end-16:end] == CONTROL_MARKER


def kernel_offset(app):
    """Offset relative to the SDK mapping at 0x4000, never a magic search."""
    end = 0x120+word(app, 40)
    if end >= 0x128 and app[end-8:end] in (KERNEL_MARKER, CAT_MARKER):
        return (end+1102+31) & ~31
    return None


def layout(flash):
    """Validate the compact JLFS block, including its SDK trailer."""
    require(len(flash) >= pkg.FLASH_SIZE, 'short SDK flash')
    app = bytearray(flash[0x4000:pkg.FLASH_SIZE])
    pkg.sfc(app, 0, len(app), 0, pkg.KEY)
    size = word(app, 40)
    block = word(app, 8)
    require(0 < size <= pkg.APP_SLOT and not size % 4 and block == 0x120+size+383
            and word(app, 68) == size+0x120 and word(app, 72) == 383
            and block+719 <= len(app) and word(app, block+8) == 64+655, 'invalid SDK layout')
    for pos in (0, 32, 64, block, block+32):
        require(pkg.crc16(app[pos+2:pos+32]) == int.from_bytes(app[pos:pos+2], 'little'),
                'bad SDK entry')
    require(pkg.crc16(app[32:block]) == int.from_bytes(app[2:4], 'little'), 'bad application CRC')
    end = 0x4120 + size + 1102
    first = (end+4095)//4096
    offset = kernel_offset(app)
    if offset is not None:
        require(size > 8 and first < 0x50, 'invalid G1K4 SDK boundary')
        require(word(app, 4) == 0x02000120 and app[12:16] == b'\x83\xff\0\0' and
                app[16:30] == b'app_area_head\0' and app[44:48] == b'\x82\xff\0\0' and
                word(app, 36) == 0x120 and app[48:56] == b'app.bin\0' and
                word(app, block+4) == 32 and word(app, block+36) == 64 and
                word(app, block+40) == 655, 'invalid G1K4 SDK entries')
        require(flash[end:0x4000+offset] == b'\xff'*(-end % 32), 'invalid G1K4 alignment gap')
        for start, stop, entry in ((0x120, 0x120+size, 32), (0x120+size, block, 64),
                                   (block+32, block+719, block), (block+64, block+719, block+32)):
            require(pkg.crc16(app[start:stop]) == int.from_bytes(app[entry+2:entry+4], 'little'),
                    'bad G1K4 SDK payload CRC')
        volume = gfx_tail(app)
        gfx_profile(app, volume)
        first = (0x4000+offset+len(volume)+4095)//4096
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


def unpackbits(data, size):
    out = bytearray()
    pos = 0
    while pos < len(data):
        token = data[pos]
        n = (token & 127)+1
        end = pos+1+(1 if token & 128 else n)
        require(end <= len(data) and len(out)+n <= size, 'invalid GFX1 PackBits token')
        out.extend(data[pos+1:end] * (n if token & 128 else 1))
        pos = end
    return bytes(out)


def drawer_suffix():
    """Canonical DRW1 tree, in packed directory order, with one-based parents."""
    instruments = {owner: i for i, owner in enumerate(OWNERS, 5)}
    names = struct.pack('<21Q', *(sounds.packed_name(n) for n in DRAWERS))
    parents = bytes(4) + bytes([4])*len(OWNERS)
    journal = bytes([1, 2, 1])
    immutable = bytes(3 if n in BANKS else instruments.get(n.partition('.')[0], 2)
                      for n in GFX_NAMES)
    data = b'DRW1'+names+parents+journal+immutable
    return data+bytes(-len(data) % 4)


class GfxFiles(dict):
    """A snapshot has no update envelope; infer its layout from the payload."""
    def __init__(self, files, suffix):
        require(not suffix or suffix == drawer_suffix(), 'invalid GFX1 drawer suffix')
        super().__init__(files)
        self.drawers = bool(suffix)


def gfx_files(data):
    count = len(GFX_NAMES)
    at = 20 + count*GFX_ENTRY.size
    require(len(data) >= at and not len(data) % 4 and data[:8] == b'G1FSGFX1' and
            word(data, 8) == count and word(data, 12) == len(data) and
            word(data, 16) == crc32(data[:16]+data[20:]), 'invalid GFX1 header or CRC')
    files = {}
    for i, name in enumerate(GFX_NAMES):
        entry, offset, stored, size, crc = GFX_ENTRY.unpack_from(data, 20+i*GFX_ENTRY.size)
        compressed = bool(entry & (1 << 60))
        require(entry & NAME_MASK == sounds.packed_name(name) and
                entry >> 61 == (3 if name == 'moon.pi' else 2) and
                not (compressed and name in BANKS), f'{name}: invalid GFX1 name or flags')
        end = at+stored
        require(offset == at and end <= len(data) and 0 < stored <= size <= pkg.APP_SLOT and
                compressed == (stored < size) and size == BANKS.get(name, size),
                f'{name}: invalid GFX1 extent')
        raw = data[at:end]
        logical = unpackbits(raw, size) if compressed else raw
        at = (end+3) & ~3
        require(not any(data[end:at]) and len(logical) == size and crc32(logical) == crc,
                f'{name}: invalid GFX1 padding, size or CRC')
        files[name] = logical
    require(files['mixed.sm'][-4:] == bytes(4) and
            len(files['moon.pi']) <= 2048, 'invalid GFX1 payload')
    for owner in OWNERS:
        record = files[owner+'.pr']
        display = 255 if owner == 'moon' else sounds.ENGINES.index(owner)
        native = sounds.packed_name('moon.pi') if owner == 'moon' else 0
        require(len(record) == 44 and record[18] == display and
                record[24:] == struct.pack('<IQQ', crc32(owner.encode()),
                                           sounds.packed_name(owner+'.bc'), native),
                f'{owner}: invalid GFX1 preset identity or reference')
    require(files['moon.bc'] == sounds.compile_display(files['moon.fs'].decode(), True),
            'GFX1 custom display differs from source')
    return GfxFiles(files, data[at:])


def gfx_tail(app):
    offset = kernel_offset(app)
    if offset is not None:
        require(offset+20 <= len(app), 'missing detached GFX1 header')
        size = word(app, offset+12)
        require(20 <= size <= len(app)-offset, 'invalid detached GFX1 size')
        return bytes(app[offset:offset+size])
    # The executable can itself contain the magic as a string literal.
    end = 0x120+word(app, 40)
    pos = app.rfind(b'G1FSGFX1', 0x120, end)
    while pos >= 0:
        if not pos % 4 and pos+20 <= end and pos+word(app, pos+12) == end:
            return bytes(app[pos:end])
        pos = app.rfind(b'G1FSGFX1', 0x120, pos)
    return None


def gfx_profile(app, volume):
    if is_catalogue(app):
        require(c4 is not None, 'C4 needs the offline Companion tools')
        return c4.Mapped(volume, control=is_control(app))
    files = gfx_files(volume)
    pos = 0x120+word(app, 40)-len(volume)
    files.kernel = kernel_offset(app) is not None
    files.volume = volume
    files.startup = files.kernel or (pos >= 0x128 and app[pos-8:pos] == INIT_MARKER)
    require(not files.startup or files.drawers, 'startup marker requires GFX1 drawers')
    return files


def startup_names(source, *, control=False, program=None):
    """Run the firmware parser without assuming physical names are visible."""
    require(0 < len(source) < 1640, 'invalid startup.fs size')
    checker = G1/'tools/check_startup.c'
    with tempfile.TemporaryDirectory(dir=os.getenv('G1_TEMP')) as temp:
        exe = G1/'tools/check-startup'
        if control:
            import control_forth
            exe = Path(temp)/'check_control'
            (Path(temp)/'control_abi.h').write_text(control_forth.device_header(), encoding='ascii')
            subprocess.run(['cc', '-O2', '-DG1_CTL_VM=1', '-I', temp, checker, '-o', exe], check=True)
            if program is not None:
                require(subprocess.run([exe, 'verify'], input=program).returncode == 0,
                        'invalid CTL1 program')
        elif not exe.is_file():
            require(checker.is_file(), 'missing G1 startup checker')
            exe = Path(temp)/'check_startup'
            subprocess.run(['cc', '-O2', checker, '-o', exe], check=True)
        result = subprocess.run([exe], input=source, stdout=subprocess.PIPE)
    count = 39 if control else 38
    require(result.returncode == 0 and len(result.stdout) == count*8, 'invalid startup.fs')
    return struct.unpack(f'<{count}Q', result.stdout)


def check_startup(source):
    names = startup_names(source)
    # gfx1.configure: SYS2 panel order followed by the stock engine table.
    programs = ('transprt', 'buttons', 'policy', *sounds.ENGINES)
    require(names[:19] == tuple(sounds.packed_name(n+'.bc') for n in programs) and
            set(names[19:36]) == {sounds.packed_name(n+'.pr') for n in OWNERS} and
            names[36:] == tuple(map(sounds.packed_name, BANKS)), 'invalid startup.fs bindings')


def legacy_asset(data, size):
    """Decode bounded SND2 LSB-first 12:4 LZSS, including overlapping matches."""
    out = bytearray()
    pos = 0
    while pos < len(data):
        flags = data[pos]
        pos += 1
        require(pos < len(data), 'empty SND2 token group')
        for bit in range(8):
            if pos == len(data):
                break
            if flags & (1 << bit):
                require(pos+2 <= len(data), 'short SND2 match')
                token, = struct.unpack_from('<H', data, pos)
                pos += 2
                distance = (token & 4095)+1
                require(distance <= len(out), 'invalid SND2 match')
                for _ in range(3+(token >> 12)):
                    out.append(out[-distance])
            else:
                out.append(data[pos])
                pos += 1
            require(len(out) <= size, 'oversized SND2 asset')
    require(len(out) == size, 'short SND2 asset')
    return bytes(out)


def check_snd2(previous, files):
    """Prove a lossless transition without executing or relinking backup code."""
    _, programs = sounds.stock_files(previous)
    _, _, _, count, samples, drums, start, _ = sounds.HEADER.unpack_from(previous)
    require(count == len(OWNERS) and previous[samples:drums] == files['mixed.sm'] and
            previous[drums:drums+25696] == files['drums.sm'], 'incompatible SND2 bank or samples')
    stream = zlib.decompressobj()
    try:
        raw = stream.decompress(previous[start:], 1048576)
    except zlib.error as error:
        raise ValueError('invalid SND2 sources') from error
    require(stream.eof and not stream.unused_data, 'invalid SND2 source archive')
    pairs = json.loads(raw, object_pairs_hook=tuple)
    require(isinstance(pairs, tuple) and len(pairs) == len(SOURCES) and
            dict(pairs) == {path: files[name].decode() for path, name in SOURCES.items()},
            'incompatible SND2 source files')
    owners = {crc32(o.encode()): o for o in OWNERS}
    for i in range(count):
        pos = sounds.HEADER.size + i*sounds.ENTRY.size
        identity, program, native, packed, size = sounds.ENTRY.unpack_from(previous, pos)[-5:]
        owner = owners.pop(identity, None)
        require(owner and previous[pos:pos+28] == files[owner+'.pr'][:28],
                'incompatible SND2 preset identity or metadata')
        if owner != 'moon':
            require(not any((program, native, packed, size)), 'unexpected SND2 custom asset')
            continue
        require(program == programs and program+4 <= start and native+packed == start and
                0 < size <= 2048, 'invalid SND2 module geometry')
        length, coded = struct.unpack_from('<HH', previous, program)
        require(program+4+coded == native and
                legacy_asset(previous[program+4:native], length) == files['moon.bc'],
                'incompatible SND2 custom display')
        # Native addresses belong to the target linker. Validate the old
        # stream but bind the new RAM module by source and preset references.
        legacy_asset(previous[native:start], size)


def check_namespace(files, immutable):
    live = {sounds.packed_name(sounds.default_name(k)) if k < 64 else k & NAME_MASK
            for k in files}
    for name in (*immutable, *DRAWERS):
        require(sounds.packed_name(name) not in live, f'GFX1 name collision: {name}')


def template(path):
    data = path.read_bytes()
    raw = data[36:]
    named = data[:4] in (b'G1N4', b'G1X4', b'G1D4', b'G1I4', b'G1K4', b'G1C4')
    require(len(raw) > 1044+pkg.FLASH_SIZE and (named or data[:4] == b'G1U4') and
            sha256(data[:4]+raw if named else raw).digest() == data[4:36], 'damaged G1 update')
    product = ''.join(chr(raw[48*i+47]-i-1) for i in range(20) if raw[48*i+47] != 125)
    flash = raw[1044:1044+pkg.FLASH_SIZE]
    loader = raw[1044+pkg.FLASH_SIZE:]
    require(sha256(loader).hexdigest() == LOADER_SHA256, 'unsupported migration loader')
    require(product.startswith('FM-1_471') and 64 < len(loader) <= 0x4d00 and
            pkg.ufw(flash, loader, product) == raw, 'invalid G1 update package')
    first, app = layout(flash)
    gfx = gfx_tail(app)
    require(is_catalogue(app) == (data[:4] == b'G1C4'), 'G1C4 marker mismatch')
    if is_catalogue(app):
        files = gfx_profile(app, gfx)
        files.check_seed()
        return flash, loader, product, first, files, named
    require((kernel_offset(app) is not None) == (data[:4] == b'G1K4'), 'G1K4 marker mismatch')
    if data[:4] in (b'G1X4', b'G1D4', b'G1I4', b'G1K4'):
        require(gfx, 'missing or misplaced GFX1 volume')
        files = gfx_profile(app, gfx)
        require(files.drawers == (data[:4] != b'G1X4'), 'GFX1 drawer layout mismatch')
        require(files.startup == (data[:4] in (b'G1I4', b'G1K4')), 'GFX1 startup marker mismatch')
        return flash, loader, product, first, files, named
    require(gfx is None, 'GFX1 requires G1X4, G1D4 or G1I4')
    pos, lib = library(app)
    sounds.stock_files(lib)
    require((pos+len(lib)+3) & ~3 == word(app, 40)+0x120, 'unexpected SND2 placement')
    return flash, loader, product, first, lib, named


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


def packbits(data):
    """GFP1 resource encoding, identical to fs_pack in app/g1fs.h."""
    out = bytearray()
    i = lit = 0
    while i < len(data):
        run = 1
        while run < 128 and i+run < len(data) and data[i+run] == data[i]:
            run += 1
        if run >= 3:
            out.extend((127+run, data[i]))
            i += run
            lit = 0
        else:
            if not lit:
                out.append(0)
            out[-lit-1] = lit
            out.append(data[i])
            i += 1
            lit = (lit+1) % 128
    return out


def resource_pages(key, data, epoch):
    """Publish a new immutable compressed file, with its root last."""
    require((0 <= key <= 32 or key in (FACTORY_KEY, STARTUP)) and
            0 < len(data) <= 24576, 'invalid migration resource')
    root = bytearray(ERASED[:256])
    parts = (len(data)+1639)//1640
    for i in range(parts):
        chunk = data[i*1640:(i+1)*1640]
        coded = packbits(chunk)
        epoch += 1
        struct.pack_into('<QHB', root, 88+11*i, epoch, len(chunk), (len(coded)+231)//232)
        for j in range(0, len(coded), 232):
            part = coded[j:j+232]
            p = bytearray(ERASED[:256])
            struct.pack_into('<4sBBHQHH', p, 0, b'G1PG', 1, 1, len(part), epoch, j//232, 65535)
            p[24:24+len(part)] = part
            yield seal(p)
    if key == STARTUP:
        struct.pack_into('<Q', root, 40, key)
        key = 65535
    struct.pack_into('<4sBBHQHH', root, 0, b'G1PG', 2, 1, 64+11*parts, epoch+1, 0, key)
    struct.pack_into('<IIB', root, 24, len(data), crc32(data), parts)
    yield seal(root)


def root_format(page, named):
    """Translate only during offline compaction; DATA and revision IDs survive."""
    if page[:5] != b'G1PG\x02':
        return page
    key = struct.unpack_from('<H', page, 18)[0]
    if key == 65535:
        require(named, 'older firmware cannot mount named G1FS files')
        return page
    if not named:
        return page
    require(key < 64, 'invalid legacy key')
    entry = sounds.packed_name(sounds.default_name(key))
    if key < 48 and key != 33:
        entry |= 1 << 60
    p = bytearray(page)
    struct.pack_into('<H', p, 18, 65535)
    struct.pack_into('<Q', p, 40, entry)
    return seal(p)


def startup_root(page):
    return (page[:5] == b'G1PG\x02' and word(page, 16) == 0xffff0000 and
            struct.unpack_from('<Q', page, 40)[0] & NAME_MASK == STARTUP & NAME_MASK)


def without_startup(pages):
    return without_roots(pages, startup_root)


def without_roots(pages, remove):
    # DATA is keyed by chunk revision, not filename. Copies can share chunks.
    kept = [p for p in pages if not remove(p)]
    referenced = {p[i:i+8] for p in kept if p[:5] == b'G1PG\x02'
                  for i in range(88, 88+11*p[32], 11)}
    return [p for p in kept if p[:5] != b'G1PG\x01' or p[8:16] in referenced]


def compact(old, old_first, first, files, *, original, fresh=False, named=False,
            startup=None, preserve_startup=False, projects=None, retire=None):
    live = b'' if fresh else sounds.read_records(old, old_first, 'pages')
    sectors = [*range(first, 0xe0), *range(0xe5, 0xff)]
    wear, pages, epoch = {}, [], 0
    for i in range(0, len(live), 256):
        p = live[i:i+256]
        epoch = max(epoch, int.from_bytes(p[8:16], 'little'))
        if p[:4] == b'G1FS':
            sector = word(p, 24)
            wear[sector] = word(p, 16)
            # The live export omits tombstones and abandoned transactions.
            # Never reuse their revisions for a new publication.
            for j in range(1, 15):
                at = sector*4096 + j*256
                record = old[at:at+256]
                if record[:4] == b'G1PG' and seal(bytearray(record)) == record:
                    epoch = max(epoch, int.from_bytes(record[8:16], 'little'))
        else:
            pages.append(p)
    if startup is not None:
        require(named, 'startup.fs requires named files')
        pages = without_startup(pages)
        files[STARTUP] = startup
        pages.extend(resource_pages(STARTUP, startup, epoch))
        epoch = int.from_bytes(pages[-1][8:16], 'little')
    elif preserve_startup:
        roots = [p for p in pages if startup_root(p)]
        require(len(roots) == 1 and roots[0][32] == 1 and struct.unpack_from('<Q', roots[0], 40)[0] == STARTUP,
                'invalid startup.fs flags or fragments; supply --startup')
    require(sum(k >= 35 for k in files) <= 29, 'G1FS journal exceeds 29 dynamic names')
    if retire:
        # Compare the complete prior project, never delete by slot alone.
        for slot, expected in retire.items():
            require(named and not fresh and 1 <= slot <= 32 and slot in files
                    and files[slot] == expected, f'project changed or missing: {slot}')
        names = {sounds.packed_name(sounds.default_name(k)) for k in retire}
        pages = without_roots(pages, lambda p: p[:5] == b'G1PG\x02' and
                              (struct.unpack_from('<Q', root_format(p, True), 40)[0] & NAME_MASK) in names)
        for slot in retire:
            del files[slot]
    for slot, song in sorted((projects or {}).items()):
        require(named and not fresh and 1 <= slot <= 32 and slot not in files,
                f'project slot unavailable: {slot}')
        pages.extend(resource_pages(slot, song, epoch))
        epoch = int.from_bytes(pages[-1][8:16], 'little')
        files[slot] = song
    if fresh:
        cli = os.getenv('G1_CLI', str(ROOT/'target/release/g1-core'))
        files[0] = subprocess.check_output([cli, 'factory-work'])
        pages.extend(resource_pages(0, files[0], epoch))
        epoch = int.from_bytes(pages[-1][8:16], 'little')
    factory = original[0xff000:]
    if factory and factory != ERASED:
        require(len(factory) == SECTOR, 'short factory sector')
        require(files.get(FACTORY_KEY, factory) == factory, 'factory archive conflict at key 34')
        if FACTORY_KEY not in files:
            files[FACTORY_KEY] = factory
            pages.extend(resource_pages(FACTORY_KEY, factory, epoch))
            epoch = int.from_bytes(pages[-1][8:16], 'little')
        print('G1FS: preserved nonblank factory sector as '+FACTORY)
    elif fresh:
        print('G1FS: factory sector erased; no factory file needed')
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
                sector[j*256:(j+1)*256] = root_format(p, named)
            del pages[:14]
        result[s] = sector
    require(not pages, 'migration overflow')
    return result


def prepare(snapshot, update, replace_sounds=False, startup=None, *, projects=None, retire=None,
            edits=None, control_source=None):
    old, meta = snapshot_data(snapshot)
    fresh = meta is None
    base, loader, product, first, lib, named = template(update)
    require(control_source is None or getattr(lib, 'control', False),
            '--control-source requires Control firmware')
    gfx = isinstance(lib, dict)
    old_first = None
    old_gfx = None
    installed = False
    if not fresh and meta['map'] == 4:
        old_first, app = layout(old)
        old_gfx = gfx_tail(app)
        require(not is_catalogue(app) or (c4 and isinstance(lib, c4.Mapped)), 'cannot downgrade G1C4')
    if c4 and isinstance(lib, c4.Mapped):
        require(old_gfx and not replace_sounds, 'G1C4 requires I4/K4/C4 without replacement')
        previous = gfx_profile(app, old_gfx)
        require(previous.startup, 'G1C4 requires I4/K4/C4')
        flash, first, count = c4.migrate(old, old_first, previous, base, lib, startup,
                                         projects, retire, edits, control_source)
        return receipt(old, flash, first, count, loader, product)
    require(edits is None, 'edits require G1C4')
    if gfx and lib.kernel:
        require(old_gfx and gfx_profile(app, old_gfx).startup, 'G1K4 requires a G1I4 or G1K4 source')
        require(not replace_sounds, 'G1K4 forbids sound replacement')
        # Exact decoded equality includes every program, native module, and
        # directory byte. The checked seed is already encoded at the new address.
        require(old_gfx == lib.volume, 'incompatible G1K4 installed volume')
        installed = True
    elif old_gfx:
        require(gfx, 'cannot downgrade GFX1 sound library')
        previous = gfx_profile(app, old_gfx)
        require(not previous.kernel, 'cannot downgrade G1K4')
        installed = previous.startup
        require(not installed or lib.startup, 'cannot downgrade GFX1 startup')
        require(not previous.drawers or lib.drawers, 'cannot downgrade GFX1 drawers')
        for name, data in previous.items():
            if name == 'moon.bc' or not name.endswith(('.bc', '.pi')):
                require(lib[name] == data, f'incompatible GFX1 asset: {name}')
    elif not fresh and meta['map'] >= 3 and (gfx or not replace_sounds):
        if old_first is None:
            app = bytearray(old[0x4000:pkg.FLASH_SIZE])
            pkg.sfc(app, 0, len(app), 0, pkg.KEY)
        pos, previous = library(app)
        if gfx:
            require((pos+len(previous)+3) & ~3 == word(app, 40)+0x120,
                    'unexpected source SND2 placement')
            check_snd2(previous, lib)
        elif previous != lib:
            base, first = with_library(base, rebind_displays(previous, lib))
    # Map 2 never owned the extra map 3 sectors. Do not resurrect stale
    # records from them even if their headers happen to be valid GFP1.
    source = old
    if not fresh and meta['map'] == 2:
        source = bytearray(old)
        for s in (*range(0x97, 0xa3), *range(0xc8, 0xe0), *range(0xe5, 0xfc)):
            source[s*4096:(s+1)*4096] = ERASED
    files = {} if fresh else sounds.projects(source, old_first)
    if gfx:
        check_namespace(files, lib)
        if lib.kernel:
            require(old[0xff000:] == ERASED or FACTORY_KEY in files,
                    'G1K4 cannot implicitly add a factory archive')
    replacement = None
    if gfx and lib.startup:
        if not installed:
            require(STARTUP not in files, 'G1FS name collision: startup.fs')
            require(startup is not None, 'conversion requires --startup')
        if startup is not None:
            with startup.open('rb') as f:
                replacement = f.read(1640)
            check_startup(replacement)
        else:
            require(STARTUP in files, 'missing startup.fs' if lib.kernel else
                    'missing startup.fs; supply --startup to repair')
            check_startup(files[STARTUP])
    else:
        require(startup is None, '--startup requires G1I4 firmware')
    flash = bytearray(old)
    flash[0x4000:first*4096] = base[0x4000:first*4096]
    if projects or retire:
        require(installed and first == old_first and flash[:first*4096] == old[:first*4096]
                and replacement is None, 'project import requires the installed G1I4 or G1K4 build')
    sectors = compact(source, old_first, first, files, original=old, fresh=fresh,
                      named=named, startup=replacement, preserve_startup=installed and startup is None,
                      projects=projects, retire=retire)
    for s, sector in sectors.items():
        flash[s*4096:(s+1)*4096] = sector
    for key, work in files.items():
        if key <= 32:
            require(len(work) >= 12 and work[:4] == b'G1W1' and word(work, 4) in (3344, 3348)
                    and 12+word(work, 4)+word(work, 8) == len(work),
                    f'invalid G1 project {key}')
    require(sounds.projects(flash, first) == files, 'logical migration verification failed')
    return receipt(old, flash, first, len(files), loader, product)


def receipt(old, flash, first, count, loader, product):
    flash[0xe0000:0xe5000] = ERASED*5
    digest = sha256(old + flash).digest()
    struct.pack_into('<4sI16s256I', flash, 0xe0000, b'G1M4', 1, b'G4'+digest[:14],
                     *(crc32(old[s:s+4096]) for s in range(0, len(old), 4096)))
    print(f'G1FS: {(0xe0-first+26)*4} KiB raw from {first*4096:#x}, {count} verified files')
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
    old, _ = snapshot_data(before)
    new, meta = sounds.backup(after)
    first, app = layout(new)
    expected = raw[1044:1044+1048576]
    require(meta['map'] == 4 and old[:0x4000] == new[:0x4000] and old[0xff000:] == new[0xff000:],
            'unexpected flash map, boot or factory contents')
    require(new[0x4000:first*4096] == expected[0x4000:first*4096], 'firmware readback mismatch')
    if is_catalogue(app):
        # The migration table belongs to the transport. The completed offline
        # loader leaves all five staging sectors erased, including its receipt.
        require(new[0xe0000:0xe5000] == ERASED*5, 'uncleared C4 staging or receipt')
        mapped = gfx_profile(app, gfx_tail(app))
        require(c4.read(new, first, mapped) == c4.read(expected, first, mapped),
                'restored catalogue or files differ')
    else:
        require(sounds.projects(new, first) == sounds.projects(expected, first), 'restored files differ')
    print('G1 Companion: firmware, sounds, files, boot and factory sector verified')


def install(raw, resume):
    # Never hand a map-4 image to a classic loader: it would stop at
    # 0x93000, losing every project above that boundary.
    if len(raw) >= 1044+1048576:
        _, app = layout(raw[1044:1044+1048576])
        require(kernel_offset(app) is None, 'experimental G1K4/G1C4 jobs are offline only')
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


def job_envelope(raw):
    # Older resume commands know only G1J4 and do not inspect the SDK.
    _, app = layout(raw[1044:1044+1048576])
    tag = b'G1Q4' if kernel_offset(app) is not None else b'G1J4'
    return tag+sha256(raw).digest()+raw


def persist(path, data):
    with path.open('xb') as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())


def run(args):
    if args.command == 'startup':
        flash, meta = snapshot_data(args.backup)
        require(meta and meta['map'] == 4, 'expected G1I4 or G1K4 backup')
        first, app = layout(flash)
        volume = gfx_tail(app)
        require(volume and gfx_profile(app, volume).startup, 'missing G1 startup marker')
        if is_catalogue(app):
            tree = c4.read(flash, first, gfx_profile(app, volume))
            persist(args.output, tree.files()['startup.fs'])
            return
        files = sounds.projects(flash, first)
        require(STARTUP in files, 'missing startup.fs')
        persist(args.output, files[STARTUP])
        return
    if args.command == 'system':
        files = dict(system_files(*snapshot_data(args.backup)))
        if args.extract:
            name, destination = args.extract
            require(name in files, 'system file not found')
            persist(Path(destination), files[name])
        else:
            for name, data in files.items():
                print(f'ro {len(data):5d} {name}')
        return
    job = args.job.resolve()
    cli = os.getenv('G1_CLI', str(ROOT/'target/release/g1-core'))
    before, package = job/SNAPSHOT, job/PACKAGE
    if args.command in ('plan', 'edit', 'update'):
        if args.command == 'update':
            require(args.firmware.read_bytes()[:4] not in (b'G1K4', b'G1C4'),
                    'experimental G1K4/G1C4 jobs are offline only')
        job.mkdir(mode=0o700, parents=True)
        if args.command != 'update':
            persist(before, dump_zip(args.backup) if args.backup.suffix == '.bin' else args.backup.read_bytes())
        else:
            subprocess.run([cli, 'dump', before], check=True)
        edits = c4.batch(args.batch) if args.command == 'edit' else None
        raw = prepare(before, args.firmware, args.replace_sounds, args.startup, edits=edits,
                      control_source=vars(args).get('control_source'))
        persist(package, job_envelope(raw))
        for folder in (job, job.parent):
            fd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
        print(f'Recovery directory: {job}', flush=True)
        if args.command != 'update':
            return
    envelope = package.read_bytes()
    raw = envelope[36:]
    require(envelope[:4] == b'G1J4' or (args.command == 'verify' and envelope[:4] == b'G1Q4'),
            'unsupported or offline migration package')
    require(envelope == job_envelope(raw), 'damaged migration package')
    old, _ = snapshot_data(before) if args.command == 'verify' else sounds.backup(before)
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
    system = commands.add_parser('system', help='list or extract read-only system files')
    system.add_argument('backup', type=Path)
    system.add_argument('--extract', nargs=2, metavar=('FILE', 'OUTPUT'))
    startup = commands.add_parser('startup', help='extract startup.fs from an I4/K4/C4 backup')
    startup.add_argument('backup', type=Path)
    startup.add_argument('output', type=Path)
    for name in ('plan', 'edit', 'update', 'resume', 'verify'):
        if name == 'edit' and not c4:
            continue
        sub = commands.add_parser(name, description=c4.batch.__doc__ if name == 'edit' else None)
        if name in ('plan', 'edit', 'update'):
            sub.add_argument('firmware', type=Path)
            if name != 'update':
                sub.add_argument('backup', type=Path)
                if c4:
                    sub.add_argument('--control-source', type=Path, help='compile a Control Forth program')
            if name == 'edit':
                sub.add_argument('batch', type=Path)
                sub.set_defaults(replace_sounds=False)
            else:
                sub.add_argument('--replace-sounds', action='store_true')
            sub.add_argument('--startup', type=Path, help='install or replace startup.fs')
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


if not Path(__file__).with_name('c4.py').is_file():  # legacy desktop distribution
    c4 = None
elif __package__:
    from . import c4
else:
    import c4

if __name__ == '__main__':
    main()
