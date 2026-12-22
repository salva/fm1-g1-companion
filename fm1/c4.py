"""Offline C4 namespace. read(flash) returns row id -> Node including absent roles.

Tree.files() exposes only live visible files. Backing names and row numbers
survive edits; mapped references are regenerated after sorting the final pack.
"""
from dataclasses import dataclass, replace
import json
from pathlib import Path
import struct
from zlib import crc32

if __package__:
    from . import updates as u
else:  # g1-companion invokes fm1/updates.py directly
    import __main__ as u

require = u.require
pack_name = u.sounds.packed_name
MASK = u.NAME_MASK
ZIP, EXEC, MAP, INDEX = (1 << n for n in range(60, 64))
CAT = 'catlog.g2'
ROW = struct.Struct('<QBQ')
ROLES = {u.sounds.default_name(k): k for k in range(35)}
RESERVED = set(ROLES) | {CAT}
PANEL = ('transprt.bc', 'buttons.bc', 'policy.bc')
RAW = set(PANEL) | set(u.BANKS)
CONTROL = 'projects.bc'


def text(key):
    alphabet = ' abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_'
    chars = ''.join(alphabet[key >> (6*i) & 63] for i in range(10))
    name = (chars[:8].rstrip()+'.'+chars[8:].rstrip()).rstrip('.')
    require(pack_name(name) == key, 'invalid packed name')
    return name


class Mapped(dict):
    """Verified logical bytes keyed by physical GFX2 name in extent order."""
    startup = kernel = True

    def __init__(self, volume, *, control=False):
        import catalogue
        self.control = control
        self.volume = volume
        self.flags = {}
        require(len(volume) >= 20 and volume[:8] == b'G1FSGFX2', 'missing GFX2')
        count, total, checksum = struct.unpack_from('<III', volume, 8)
        at = 20+24*count
        require(1 <= count <= 64 and at <= total == len(volume) and not total % 4 and
                crc32(volume[:16]+volume[20:]) == checksum, 'invalid GFX2 header or CRC')
        previous = 0
        for i in range(count):
            entry, offset, stored, size, crc = u.GFX_ENTRY.unpack_from(volume, 20+24*i)
            key, flags = entry & MASK, entry & ~MASK
            name = text(key)
            end = at+stored
            require(key > previous and name not in RESERVED and flags & MAP and not flags & INDEX
                    and offset == at and end <= total and 0 < stored <= size <= u.pkg.APP_SLOT
                    and bool(flags & ZIP) == (stored < size) and not (flags & ZIP and name in RAW),
                    f'invalid GFX2 extent: {name}')
            stored_data = bytes(volume[at:end])
            data = catalogue.decompress(stored_data, size) if flags & ZIP else stored_data
            at = (end+3) & ~3
            require(not any(volume[end:at]) and len(data) == size and crc32(data) == crc,
                    f'invalid GFX2 payload: {name}')
            self[name], self.flags[name] = data, flags
            previous = key
        require(at == total, 'trailing GFX2 data')

    def check_seed(self):
        require(list(self) == u.GFX_NAMES and
                [n for n in self if self.flags[n] & EXEC] == ['moon.pi'] and
                len(self['moon.pi']) <= 2048 and self['mixed.sm'][-4:] == bytes(4) and
                all(len(self[n]) == size for n, size in u.BANKS.items()),
                'unsupported C4 seed')


@dataclass(frozen=True)
class Node:
    name: str
    parent: int
    backing: str = ''
    flags: int = 0
    data: bytes | None = None


# H1State v9 and H1SG use counted parts. Zero means no part; only LAVA
# has a ninth algorithm. H1LP v1 instead tags 14 eight-algorithm instruments.
PARTS = {0, 90} | {1+9*i+a for i in range(16) for a in range(8)}
OLD_PARTS = {0, *range(0x80, 0xf0)}


def check_project(data, slot):
    """Validate G1W1 before publishing a work ROOT or a loadable numbered slot."""
    error = f'invalid G1 project {slot}'
    require(len(data) >= 12 and data[:4] == b'G1W1', error)
    state, length = struct.unpack_from('<II', data, 4)
    require(state in (3344, 3348) and 12+state+length == len(data) and
            data[12:17] == b'H1H1\x09' and 40 <= data[24] <= 240 and data[25] <= 100,
            error+' state')
    h1 = data[12:12+3344]
    require(PARTS.issuperset(h1[973:1485]) and PARTS.issuperset(h1[3085:3341:16]),
            error+' state part')
    # work_load skips the optional four-byte sound identity before h1_loop_load.
    loop = data[12+state:]
    require(12 <= length <= 16396+2352 and loop[:4] == b'H1LP' and loop[4] in (1, 2),
            error+' loop')
    count, ticks = struct.unpack_from('<HH', loop, 6)
    split = 12+8*count
    require(count <= 2048 and 24 <= ticks <= 61440 and split <= length, error+' loop bounds')
    # Refuse events the firmware would silently discard or mask on load.
    parts = OLD_PARTS if loop[4] == 1 else PARTS
    for tick, note, flags, part, layer, velocity, reserved in struct.iter_unpack('<H6B', loop[12:split]):
        # Bit 7 is the recorder's transient played-this-pass marker.
        require(tick < ticks and note < 128 and not flags & ~0x81 and part in parts and
                layer <= 16 and velocity < 128 and not reserved, error+' event')
    song = loop[split:]
    # h1_loop_load also recognizes loop-only and pre-arrangement records.
    if not song:
        return
    require(len(song) in (2316, 2352) and song[:4] == b'H1SG' and song[4] <= 1 and
            song[5] <= 7 and song[6] < 5 and song[8] <= 2 and song[10] <= 1, error+' song')
    if len(song) == 2352:
        require(song[2316] <= 1 and song[2316] <= song[2317] <= 16, error+' arrangement')
    require(PARTS.issuperset(song[524:1036]) and PARTS.issuperset(song[2060:2316:16]),
            error+' song part')
    for i, note in enumerate(song[12:524]):
        require(not note or (note <= 128 and song[1036+i] <= 127 and song[1548+i] <= 16),
                error+' step')


class Tree(dict):
    def __init__(self, rows=(), *, control=None):
        super().__init__(rows)
        self.control = getattr(rows, 'control', False) if control is None else control

    def files(self):
        return {r.name: r.data for r in self.values() if r.data is not None}

    def roles(self):
        return {ROLES[r.backing]: r for r in self.values() if r.backing in ROLES}

    def find(self, name):
        for i, row in self.items():
            if row.name == name:
                return i
        raise ValueError(f'missing catalogue entry: {name}')

    def validate(self):
        names, keys = {CAT}, {CAT}
        mapped = journal = 0
        for i, r in self.items():
            require(1 <= i <= 169 and bool(r.backing) == (i > 41), 'wrong catalogue row class')
            require(pack_name(r.name) and r.name not in names, f'name collision: {r.name}')
            names.add(r.name)
            seen = {i}
            p = r.parent
            while p:
                require(1 <= p <= 41 and p in self and p not in seen, 'orphan or cycle')
                seen.add(p)
                p = self[p].parent
            if not r.backing:
                require(not r.flags and '.' not in r.name and r.data is None, 'invalid drawer')
                continue
            require(pack_name(r.backing) and r.backing not in keys and not r.flags & ~(ZIP|EXEC|MAP),
                    'invalid or duplicate backing')
            keys.add(r.backing)
            if r.flags & MAP:
                mapped += 1
                require(r.backing not in RESERVED and r.data and len(r.data) <= u.pkg.APP_SLOT,
                        'invalid mapped file')
            else:
                journal += 1
                require(r.data is None or 0 < len(r.data) <= 24576,
                        'empty or oversized journal file')
                if r.backing in ROLES:
                    slot = ROLES[r.backing]
                    require(r.flags == (0 if slot == 33 else ZIP), 'invalid role flags')
                    if slot <= 32 and r.data is not None:
                        check_project(r.data, slot)
                else:
                    require(r.data is not None, 'absent non-role binding')
        roles = self.roles()
        require(len(roles) == 35 and roles[0].data is not None, 'missing work or role binding')
        require(mapped <= 64 and journal <= 64, 'too many mapped or journal keys')

    def encode(self, mapped):
        self.validate()
        out = bytearray(169*ROW.size)
        refs = {key: INDEX+i for i, key in enumerate(mapped, 1)}
        for i, r in self.items():
            ref = 0
            if r.flags & MAP:
                ref = refs.pop(r.backing, None)
                require(ref and mapped.flags[r.backing] == r.flags and mapped[r.backing] == r.data,
                        'mapped binding mismatch')
            elif r.backing:
                ref = pack_name(r.backing)+1
            ROW.pack_into(out, (i-1)*ROW.size, pack_name(r.name)|r.flags, r.parent, ref)
        require(not refs, 'unreferenced mapped file')
        return bytes(out)

    def dependencies(self, seed=None):
        """Bind visible names only. Check executable bytes against the target ABI."""
        visible = {r.name: r for r in self.values() if r.data is not None}
        startup = visible.get('startup.fs')
        require(startup and not startup.flags & (MAP|EXEC), 'missing or invalid startup.fs')
        if self.control:
            row = next((r for r in visible.values() if r.backing == CONTROL), None)
            require(row and row.flags == MAP, 'missing or non-raw Control program')
            bindings = u.startup_names(startup.data, control=True, program=row.data)
            require(text(bindings[-1]) == row.name, 'invalid visible Control binding')
            bindings = bindings[:-1]
        else:
            bindings = u.startup_names(startup.data)
        names = [text(k) for k in bindings]

        def asset(name, original=None, *, raw=False, executable=False):
            r = visible.get(name)
            require(r and r.flags & MAP and bool(r.flags & EXEC) == executable and
                    not (raw and r.flags & ZIP), f'invalid visible dependency: {name}')
            if seed is not None and original:
                require(r.data == seed[original], f'incompatible program: {name}')
            return r.data

        for i, original in enumerate((*PANEL, *(o+'.bc' for o in u.sounds.ENGINES))):
            asset(names[i], original, raw=i < 3)
        for name, size in zip(names[36:], u.BANKS.values()):
            data = asset(name, raw=True)
            require(name.endswith('.sm') and len(data) == size and
                    (size != 83276 or data[-4:] == bytes(4)), f'invalid sample bank: {name}')
        owners = {crc32(o.encode()): o for o in u.OWNERS}
        for name in names[19:36]:
            preset = asset(name)
            require(name.endswith('.pr') and len(preset) == 44, f'invalid preset: {name}')
            identity, program, module = struct.unpack_from('<IQQ', preset, 24)
            owner = owners.pop(identity, None)
            stem = name[:-3]
            require(owner and program == pack_name(stem+'.bc') and
                    module == (pack_name(stem+'.pi') if owner == 'moon' else 0) and
                    (seed is None or preset[:28] == seed[owner+'.pr'][:28]),
                    f'incompatible preset or references: {name}')
            asset(text(program), owner+'.bc')
            if module:
                asset(text(module), 'moon.pi', executable=True)
        for r in visible.values():
            if r.flags & EXEC:
                require(r.flags & MAP and (seed is None or r.data == seed['moon.pi']),
                        'unverified native module')


def decode(mapped, journal):
    """journal maps physical names to (flags, logical bytes), including catlog.g2."""
    journal = journal.copy()
    flags, data = journal.pop(CAT, (None, None))
    require(flags == 0 and len(data) == 169*ROW.size, 'invalid internal catalogue')
    tree = Tree(control=mapped.control)
    keys = list(mapped)
    for i, (entry, parent, ref) in enumerate(ROW.iter_unpack(data), 1):
        if not (entry or parent or ref):
            continue
        name, flags = text(entry & MASK), entry & ~MASK
        key, payload = '', None
        if ref & INDEX:
            require(INDEX < ref <= INDEX+len(keys) and flags & MAP, 'invalid mapped reference')
            key = keys[ref-INDEX-1]
            payload = mapped[key]
        elif ref:
            key = text(ref-1)
            actual, payload = journal.pop(key, (flags, None))
            require(flags == actual and not flags & MAP, 'journal flag mismatch')
        tree[i] = Node(name, parent, key, flags, payload)
    require(not journal and tree.encode(mapped) == data, 'incomplete catalogue bijection')
    return tree


def records(flash, first, catalogue):
    data = u.sounds.read_records(flash, first, catalogue=catalogue)
    files = {}
    while data:
        require(len(data) >= 12, 'truncated journal header')
        entry, size = struct.unpack_from('<QI', data)
        key = text(entry & MASK)
        require(size <= len(data)-12 and key not in files, 'invalid journal extraction')
        files[key] = entry & ~MASK, data[12:12+size]
        data = data[12+size:]
    return files


def read(flash, first=None, mapped=None, *, seed=None):
    """Read a 1 MiB C4 flash image. Pass a checked update seed for code comparison."""
    if mapped is None:
        first, app = u.layout(flash)
        require(u.is_catalogue(app), 'expected G1C4 flash')
        mapped = u.gfx_profile(app, u.gfx_tail(app))
    tree = decode(mapped, records(flash, first, True))
    tree.dependencies(seed)
    # The boot sink consumes exactly one fragment. The files export alone
    # cannot distinguish two short fragments with the same concatenation.
    startup = tree[tree.find('startup.fs')]
    key = pack_name(startup.backing)|startup.flags
    live = u.sounds.read_records(flash, first, 'pages', catalogue=True)
    require([live[i+32] for i in range(0, len(live), 256)
             if live[i:i+5] == b'G1PG\2' and struct.unpack_from('<Q', live, i+40)[0] == key]
            == [1], 'invalid startup.fs fragments')
    return tree


def import_legacy(previous, journal, seed):
    require(CAT not in journal, 'internal catalogue name collision')
    tree = Tree({i: Node(name, 0 if i <= 4 else 4) for i, name in enumerate(u.DRAWERS, 1)})
    for i, key in enumerate([*ROLES, *sorted(journal.keys()-ROLES.keys())], 42):
        flags, data = journal.get(key, (0, None))
        if key in ROLES:
            require(not flags & ~ZIP, 'invalid legacy role flags')
            flags = 0 if ROLES[key] == 33 else ZIP
        tree[i] = Node(key, 2 if ROLES.get(key) in (33, 34) else 1, key, flags, data)
    for i, (key, data) in enumerate(previous.items(), max(tree)+1):
        owner = key.partition('.')[0]
        parent = 3 if key in u.BANKS else 5+u.OWNERS.index(owner) if owner in u.OWNERS else 2
        tree[i] = Node(key, parent, key, seed.flags[key], data)
    tree.validate()
    tree.dependencies(seed)
    return tree


def batch(path):
    """Offline C4 JSON array. Each object has op and name (global, case-sensitive).
    mkdir: optional parent (null=root); create: source and optional parent, storage
    (journal or mapped); replace: source; move: parent; rename: to; delete: no
    extra fields. Sources are relative to the batch file. Example:
    [{"op":"mkdir","name":"Docs"},{"op":"create","name":"note.tx",
    "source":"note.txt","parent":"Docs"}]. Update referring files in the same batch."""
    def unique(pairs):
        require(len(dict(pairs)) == len(pairs), 'duplicate JSON field')
        return dict(pairs)

    edits = json.loads(path.read_text(), object_pairs_hook=unique)
    require(isinstance(edits, list) and edits, 'expected nonempty JSON edit array')
    for op in edits:
        require(isinstance(op, dict), 'expected edit object')
        if 'source' in op:
            require(isinstance(op['source'], str), 'expected source path')
            op['source'] = path.parent/op['source']
    return edits


def edit(tree, operations):
    result = Tree(tree)
    fields = {'mkdir': {'parent'}, 'create': {'source', 'parent', 'storage'},
              'replace': {'source'}, 'rename': {'to'}, 'move': {'parent'}, 'delete': set()}
    for op in operations:
        kind, name = op.get('op'), op.get('name')
        require(isinstance(kind, str) and kind in fields and isinstance(name, str) and
                op.keys()-{'op', 'name'} <= fields[kind], 'invalid edit operation or fields')
        if kind in ('mkdir', 'create', 'move'):
            require(kind != 'move' or 'parent' in op, 'missing destination parent')
            parent = 0 if op.get('parent') is None else result.find(op['parent'])
            require(parent <= 41, 'destination is not a drawer')
        if kind in ('create', 'replace'):
            require(isinstance(op.get('source'), (str, Path)), 'missing file source')
            with Path(op['source']).open('rb') as f:
                data = f.read(u.pkg.APP_SLOT+1)
        absent = next((i for i, r in result.items() if r.name == name and
                       r.backing in ROLES and r.data is None), None)
        if kind == 'create' and absent:
            require(op.get('storage', 'journal') == 'journal', 'roles require journal storage')
            row = result[absent]
            result[absent] = replace(row, data=data, parent=parent if 'parent' in op else row.parent)
        elif kind in ('mkdir', 'create'):
            indices = range(1, 42) if kind == 'mkdir' else range(42, 170)
            i = next((k for k in indices if k not in result), None)
            require(i, 'catalogue full')
            if kind == 'mkdir':
                result[i] = Node(name, parent)
            else:
                storage = op.get('storage', 'journal')
                require(storage in ('journal', 'mapped'), 'invalid storage class')
                used = {r.backing for r in result.values()} | RESERVED
                key = name if name not in used else next(f'file{k}' for k in range(170)
                                                        if f'file{k}' not in used)
                result[i] = Node(name, parent, key, MAP if storage == 'mapped' else ZIP, data)
        else:
            i = result.find(name)
            row = result[i]
            require(not (result.control and row.backing == CONTROL and kind in ('replace', 'delete')),
                    'Control program requires --control-source')
            if kind == 'rename':
                require(isinstance(op.get('to'), str), 'missing new name')
                result[i] = replace(row, name=op['to'])
            elif kind == 'move':
                result[i] = replace(row, parent=parent)
            elif kind == 'replace':
                require(row.data is not None and not row.flags & EXEC,
                        'cannot replace absent file, drawer or native code')
                result[i] = replace(row, data=data)
            elif row.backing in ROLES:
                require(row.data is not None, 'role already absent')
                result[i] = replace(row, data=None)
            else:
                del result[i]
        result.validate()
    return result


def seal(page, seed=0x32504647):
    page[20:24] = bytes(4)
    struct.pack_into('<I', page, 20, crc32(page, seed))
    return bytes(page)


def pages(tree, mapped, epoch):
    """Deduplicate fragments by codec + logical content, never catalogue leaves."""
    import catalogue
    shared = {}
    reused = 0
    journal = [r for r in tree.values() if r.data is not None and not r.flags & MAP]
    journal.append(Node(CAT, 0, CAT, 0, tree.encode(mapped)))
    for r in journal:
        internal = r.backing == CAT
        step = 221 if internal else 1640
        # Align the sequence tail of short-state projects with canonical work
        # without modifying their original state, header or payload.
        shift = 4 if ROLES.get(r.backing, 35) <= 32 and u.word(r.data, 4) == 3344 else 0
        root = bytearray(u.ERASED[:256])
        parts = (len(r.data)+shift+step-1)//step
        require(parts <= 15, 'too many fragments')
        for i in range(parts):
            chunk = r.data[max(0, i*step-shift):(i+1)*step-shift]
            identity = (r.flags & ZIP, chunk)
            if internal or identity not in shared:
                coded = catalogue.compress(chunk) if r.flags & ZIP else chunk
                require(len(coded) <= 232*8, 'fragment overflow')
                epoch += 1
                descriptor = struct.pack('<QHB', epoch, len(chunk), (len(coded)+231)//232)
                if not internal:
                    shared[identity] = descriptor
                for j in range(0, len(coded), 232):
                    part = coded[j:j+232]
                    page = bytearray(u.ERASED[:256])
                    struct.pack_into('<4sBBHQHH', page, 0, b'G1PG', 1, 1, len(part),
                                     epoch, j//232, 65535)
                    page[24:24+len(part)] = part
                    yield seal(page)
            else:
                descriptor = shared[identity]
                reused += 1
            root[88+11*i:99+11*i] = descriptor
        epoch += 1
        struct.pack_into('<4sBBHQHH4xIIB', root, 0, b'G1PG', 2, 1, 64+11*parts, epoch,
                         0, 65535, len(r.data), crc32(r.data), parts)
        struct.pack_into('<Q', root, 40, pack_name(r.backing)|r.flags)
        yield seal(root)
    print(f'GFP2: {reused} shared fragment references reused')


def sectors(first):
    return [*range(first, 0xe0), *range(0xe5, 0xff)]


def history(old, first, catalogue):
    """Include obsolete/tombstoned revisions, even if not in the live export."""
    wear, high = {}, 0
    seed = 0x32504647 if catalogue else 0x31504647
    for s in sectors(first):
        at = s*4096
        header = old[at:at+256]
        if header == u.ERASED[:256]:
            continue
        require(header[:8] == (b'G1FSGFP2' if catalogue else b'G1FSGFP1') and
                seal(bytearray(header), seed) == header and u.word(header, 24) == s,
                'mixed journal or incomplete sector')
        wear[s] = u.word(header, 16)
        for i in range(15):
            p = old[at+256*i:at+256*(i+1)]
            if not i or (p[:4] == b'G1PG' and seal(bytearray(p), seed) == p):
                high = max(high, int.from_bytes(p[8:16], 'little'))
    require(high < (1 << 64)-8192, 'revision overflow')
    return wear, high


def repack(old, old_first, catalogue, base, tree):
    from catalogue import pack
    files = {r.backing: (r.data, bool(r.flags & EXEC)) for r in tree.values() if r.flags & MAP}
    mapped = Mapped(pack(files), control=tree.control)
    for i, r in tree.items():
        if r.flags & MAP:
            require(mapped.flags[r.backing] & ~ZIP == r.flags & ~ZIP, 'changed extent flags')
            tree[i] = replace(r, flags=mapped.flags[r.backing])
    _, app = u.layout(base)
    offset = 0x4000+u.kernel_offset(app)
    stop = offset+len(mapped.volume)
    first = (stop+4095)//4096
    require(0x50 <= first <= 0x71, 'C4 needs at least 137 journal sectors')
    flash = bytearray(old)
    flash[0x4000:offset] = base[0x4000:offset]
    flash[offset:stop] = mapped.volume
    u.pkg.sfc(flash, offset, len(mapped.volume), 0x4000, u.pkg.KEY)
    flash[stop:first*4096] = b'\xff'*(-stop % 4096)
    wear, epoch = history(old, old_first, catalogue)
    pending = list(pages(tree, mapped, epoch))
    epoch = int.from_bytes(pending[-1][8:16], 'little')
    targets = sectors(first)
    require(len(pending)+121 <= 10*len(targets), 'not enough room for files and autosave reserve')
    for s in sorted(targets, key=lambda x: (wear.get(x, 0), x)):
        sector = bytearray(u.ERASED)
        if pending or s in wear:
            epoch += 1
            h = bytearray(u.ERASED[:256])
            require(wear.get(s, 0) < 0xffffffff, 'wear overflow')
            struct.pack_into('<8sQI4xI', h, 0, b'G1FSGFP2', epoch, wear.get(s, 0)+1, s)
            sector[:256] = seal(h)
            for j, p in enumerate(pending[:14], 1):
                sector[j*256:(j+1)*256] = p
            del pending[:14]
        flash[s*4096:(s+1)*4096] = sector
    require(not pending, 'C4 journal overflow')
    return flash, first


def migrate(old, old_first, previous, base, seed, startup, projects, retire, edits, control_source=None):
    catalogue = isinstance(previous, Mapped)
    installed = catalogue and previous.control
    require(not installed or seed.control, 'cannot downgrade Control firmware')
    if seed.control and not installed:
        require(startup is not None and control_source is not None,
                'Control conversion requires --startup and --control-source')
    if catalogue:
        tree = read(old, old_first, previous, seed=seed)
    else:
        tree = import_legacy(previous, records(old, old_first, False), seed)
    if edits is not None:
        original = tree[tree.find('startup.fs')]
        tree = edit(tree, edits)
        if startup is not None:
            current = tree[tree.find('startup.fs')]
            require((original.backing, original.data) == (current.backing, current.data),
                    'conflicting startup.fs changes')
    if startup is not None:
        i = tree.find('startup.fs')
        with startup.open('rb') as f:
            tree[i] = replace(tree[i], data=f.read(1640))
    if control_source is not None:
        import control_forth
        program = control_forth.compile_device(control_source.read_text(encoding='ascii'))
        if installed:
            i = next(i for i, row in tree.items() if row.backing == CONTROL)
            tree[i] = replace(tree[i], data=program)
        else:
            name = text(u.startup_names(tree[tree.find('startup.fs')].data, control=True)[-1])
            i = next((i for i in range(42, 170) if i not in tree), None)
            require(i, 'catalogue full')
            tree[i] = Node(name, tree[tree.find('startup.fs')].parent, CONTROL, MAP, program)
            tree.control = True
    for slot, expected in (retire or {}).items():
        require(1 <= slot <= 32, 'invalid project slot')
        row = tree.roles()[slot]
        require(row.data is not None and row.data == expected, f'project changed or missing: {slot}')
        tree[tree.find(row.name)] = replace(row, data=None)
    for slot, song in (projects or {}).items():
        require(1 <= slot <= 32 and tree.roles()[slot].data is None,
                f'project slot unavailable: {slot}')
        row = tree.roles()[slot]
        tree[tree.find(row.name)] = replace(row, data=song)
    tree.validate()
    tree.dependencies(seed)
    flash, first = repack(old, old_first, catalogue, base, tree)
    require(read(flash, seed=seed) == tree, 'C4 topology or logical migration verification failed')
    return flash, first, len(tree.files())
