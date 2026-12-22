"""C4 wire, migration and offline transactions. Synthetic SDK, real NOR loader."""
from contextlib import ExitStack
import json
from pathlib import Path
import runpy
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from zlib import crc32

from fm1 import updates as u, c4
import catalogue
import test_updates as legacy


def project(size=3344, events=1, tempo=110):
    state = bytearray(size)
    state[:5] = b'H1H1\x09'
    state[12] = tempo
    loop = struct.pack('<4sBxHH2x', b'H1LP', 2, events, 480)
    loop += struct.pack('<H6B', 0, 60, 1, 1, 1, 100, 0)*events
    loop += b'H1SG'+bytes(2348)
    return struct.pack('<4sII', b'G1W1', size, len(loop))+state+loop


class Catalogue(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        stack = ExitStack()
        cls.addClassCleanup(stack.close)
        cls.tmp = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        kernel = legacy.Kernel
        stack.enter_context(patch.object(kernel, 'tmp', cls.tmp, create=True))
        stack.enter_context(patch.object(kernel, 'work', project()))
        stack.enter_context(patch.object(u, 'LOADER_SHA256', u.sha256(kernel.loader).hexdigest()))
        volume = legacy.migration_pair()[1]
        cls.files = u.gfx_files(volume)
        cls.seed = c4.Mapped(catalogue.pack({k: (v, k == 'moon.pi') for k, v in cls.files.items()}))
        cls.target = kernel.envelope(kernel.image(volume=cls.seed.volume, marker=u.CAT_MARKER), b'G1C4')
        # Match the NOR harness's synthetic device header. No SDK files needed.
        image = bytearray(kernel.image(kernel=False, volume=volume))
        blob = u.pkg.key_blob(u.pkg.KEY)
        image[0x1000:0x1000+len(blob)] = blob
        image[32:64] = u.pkg.entry(u.pkg.crc16(blob), 0x1000, len(blob), 2, 128, 0,
                                   'isd_config.ini')
        u.pkg.enc(image, 32, 32)
        cls.init = kernel.snapshot(bytes(image), 'init')
        cls.kernel = kernel.snapshot(kernel.image(volume=volume), 'kernel')
        cls.raw = u.prepare(cls.init, cls.target)
        cls.flash = cls.raw[1044:1044+1048576]
        cls.before = kernel.snapshot(cls.flash, 'catalogue')
        cls.tree = c4.read(cls.flash)

    def test_wire_and_internal_root(self):
        vectors = runpy.run_path(str(u.G1/'tests/c4_vectors.py'))
        self.assertEqual(c4.Mapped(vectors['GFX']), {'a': b'abababab'})
        self.assertEqual(c4.seal(bytearray(vectors['SECTOR'])), vectors['SECTOR'])
        for data, encoded in vectors['LZ']:
            self.assertEqual(catalogue.decompress(encoded, len(data)), data)
        for encoded, size in vectors['INVALID']:
            with self.assertRaises(ValueError):
                catalogue.decompress(encoded, size)
        tree = self.tree
        self.assertEqual(tree.files(), {**self.files, 'work.g1': legacy.Kernel.work,
                                        'startup.fs': legacy.Kernel.startup})
        self.assertEqual(set(tree.roles()), set(range(35)))
        self.assertEqual(tree.roles()[33].flags, 0)
        self.assertIsNone(tree.roles()[32].data)
        self.assertEqual(tree[tree.find('cozy.pr')].parent, tree.find('COZY'))
        pages = list(c4.pages(tree, self.seed, 4))
        root = pages[-1]
        self.assertEqual(struct.unpack_from('<Q', root, 40)[0], 0xdc70001cf314043)
        desc = list(struct.iter_unpack('<QHB', root[88:88+13*11]))
        self.assertEqual(len({d[0] for d in desc}), 13)
        self.assertEqual({d[1:] for d in desc}, {(221, 1)})

    def test_bijection_and_graph(self):
        journal = c4.records(self.flash, u.layout(self.flash)[0], True)
        data = journal[c4.CAT][1]
        tree = self.tree
        for row, name, parent, ref in [
                (1, 'Projects', 1, 0), (1, 'System', 0, 0), (1, 'Projects', 41, 0),
                (2, 'System', 42, 0), (41, 'extra.fs', 0, 0), (41, '', 1, 0),
                (43, '', 0, 0), (43, 'slot', 1, c4.pack_name('work.g1')+1),
                (43, 'slot', 1, c4.pack_name('01.g1')+1),
                (tree.find('moon.c'), '', 0, 0), (tree.find('moon.c'), 'moon.c', 0, c4.INDEX),
                (tree.find('startup.fs'), c4.CAT, 1, c4.pack_name('startup.fs')+1)]:
            broken = bytearray(data)
            c4.ROW.pack_into(broken, (row-1)*17, c4.pack_name(name) if name else 0, parent, ref)
            with self.subTest(row=row, name=name), self.assertRaises(ValueError):
                c4.decode(self.seed, {**journal, c4.CAT: (0, broken)})
        with self.assertRaises(ValueError):
            c4.decode(self.seed, {**journal, 'orphan': (0, b'x')})
        with self.assertRaisesRegex(ValueError, 'collision'):
            c4.import_legacy(self.files, journal, self.seed)
        broken = bytearray(self.seed.volume)
        broken[28] ^= 4
        struct.pack_into('<I', broken, 16, crc32(broken[:16]+broken[20:]))
        with self.assertRaises(ValueError):
            c4.Mapped(broken)

    def test_project_alignment_and_sharing(self):
        tree = c4.Tree(self.tree)
        for slot, length in [(0, 3348), (21, 3344)]:
            row = tree.roles()[slot]
            data = project(length, 1100, 94 if slot else 110)
            tree[tree.find(row.name)] = c4.replace(row, data=data)
        roots = {struct.unpack_from('<Q', p, 40)[0] & c4.MASK: p
                 for p in c4.pages(tree, self.seed, 0) if p[:5] == b'G1PG\2'}
        work, saved = (roots[c4.pack_name(n)] for n in ('work.g1', '21.g1'))
        self.assertEqual([struct.unpack_from('<H', r, 96)[0] for r in (work, saved)], [1640, 1636])
        self.assertNotEqual(work[88:121], saved[88:121])
        self.assertEqual(work[121:88+work[32]*11], saved[121:88+saved[32]*11])

    def test_project_payload_checks_apply_to_renamed_roles(self):
        source = self.tmp/'invalid-project'
        for slot, size in [(0, 3348), (1, 3344), (32, 3348)]:
            row = self.tree.roles()[slot]
            tree = c4.edit(self.tree, [dict(op='rename', name=row.name, to='take')])
            loop = 12+size
            for at, value in [(12, bytes(size)), (12, b'BAD!'), (16, b'\x08'), (loop, b'BAD!'),
                              (loop+4, b'\x03'), (loop+6, b'\x02'), (loop+8, b'\x17\0'),
                              (loop+12, b'\xe0\x01'), (loop+20, b'BAD!')]:
                damaged = bytearray(project(size))
                damaged[at:at+len(value)] = value
                source.write_bytes(damaged)
                op = 'create' if slot else 'replace'
                with self.subTest(slot=slot, at=at), self.assertRaisesRegex(ValueError, f'project {slot}'):
                    c4.edit(tree, [dict(op=op, name='take', source=source)])
        with self.assertRaisesRegex(ValueError, 'project 21'):
            u.prepare(self.before, self.target, projects={21: bytes(12+3344)})

    def test_project_parts_and_event_flags(self):
        data = bytearray(project())
        loop = 12+3344
        song = loop+20
        data[loop+15] = 0x81
        for version, valid, invalid in [(1, (0, 128, 239), (1, 127, 240, 255)),
                                        (2, (0, 1, 90, 143), (9, 81, 144, 255))]:
            data[loop+4] = version
            for part in valid:
                data[loop+16] = part
                c4.check_project(data, 0)
            for part in invalid:
                data[loop+16] = part
                with self.subTest(version=version, part=part), self.assertRaisesRegex(ValueError, 'event'):
                    c4.check_project(data, 0)
        data[loop+16] = 1
        for at in (loop+15, loop+19, 12+973, 12+3085, song+524, song+2060+15*16):
            bad = data.copy()
            bad[at] = 255
            with self.subTest(at=at), self.assertRaises(ValueError):
                c4.check_project(bad, 0)

    def test_empty_journal_rejected(self):
        path = self.tmp/'empty'
        path.write_bytes(b'')
        for op, name in [('create', 'note'), ('replace', 'startup.fs'), ('create', 'settings.cf')]:
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'empty'):
                c4.edit(self.tree, [dict(op=op, name=name, source=path)])

    def test_role_recreation_and_full_sparse_journal(self):
        song = self.tmp/'song'
        song.write_bytes(legacy.Kernel.work)
        tree = c4.edit(self.tree, [dict(op='create', name='21.g1', source=song),
                                   dict(op='rename', name='21.g1', to='take'),
                                   dict(op='delete', name='take'),
                                   dict(op='create', name='take', source=song)])
        self.assertEqual(tree.roles()[21].data, legacy.Kernel.work)
        self.assertEqual(tree.roles()[21].parent, tree.find('Projects'))
        for i in range(28):
            name = f'user{i}'
            tree[142+i] = c4.Node(name, 0, name, 0, b'data')
        # 35 role keys + startup + 28 dynamic keys, plus the internal ROOT.
        journal = {r.backing: (r.flags, r.data) for r in tree.values()
                   if r.data is not None and not r.flags & c4.MAP}
        journal[c4.CAT] = (0, tree.encode(self.seed))
        self.assertEqual(c4.decode(self.seed, journal), tree)
        with self.assertRaisesRegex(ValueError, 'too many'):
            c4.edit(tree, [dict(op='create', name='extra', source=song)])

    def test_transaction_replay_and_reinstall(self):
        batch = self.tmp/'batch.json'
        (self.tmp/'text').write_bytes(b'new contents')
        (self.tmp/'startup').write_bytes(legacy.Kernel.startup.replace(b'policy.bc', b'other.bc'))
        batch.write_text(json.dumps([
            dict(op='mkdir', name='Docs', parent='System'),
            dict(op='move', name='MOON', parent='Docs'),
            dict(op='rename', name='Docs', to='Source'),
            dict(op='create', name='a', source='text', storage='mapped'),
            dict(op='create', name='memo.tx', source='text', parent='Source'),
            dict(op='replace', name='cozy.js', source='text'),
            dict(op='delete', name='moon.c'),
            dict(op='rename', name='policy.bc', to='other.bc'),
            dict(op='replace', name='startup.fs', source='startup'),
            dict(op='rename', name='21.g1', to='saved.g1'),
        ]))
        raw = u.prepare(self.before, self.target, projects={21: legacy.Kernel.work},
                        edits=c4.batch(batch))
        job = self.tmp/'job'
        job.mkdir()
        (job/u.SNAPSHOT).write_bytes(self.before.read_bytes())
        envelope = u.job_envelope(raw)
        self.assertEqual(envelope[:4], b'G1Q4')
        (job/u.PACKAGE).write_bytes(envelope)
        subprocess.run([sys.executable, u.G1/'tests/migrate_loader.py', job], check=True)
        flash = (job/'emulated.bin').read_bytes()
        after = legacy.Kernel.snapshot(flash, 'simulated')
        u.verify(self.before, raw, after)
        for offset in (0xe0000, 0xe3fff, 0xe4e00, 0xe4fff):
            stale = bytearray(flash)
            stale[offset] = 0
            with self.subTest(offset=offset), self.assertRaisesRegex(ValueError, 'staging'):
                u.verify(self.before, raw, legacy.Kernel.snapshot(stale, 'stale'))
        tree = c4.read(flash)
        files = self.tree.files()
        files['other.bc'] = files.pop('policy.bc')
        del files['moon.c']
        files['startup.fs'] = (self.tmp/'startup').read_bytes()
        files['a'] = files['memo.tx'] = files['cozy.js'] = b'new contents'
        files['saved.g1'] = legacy.Kernel.work
        self.assertEqual(tree.files(), files)
        self.assertEqual(tree[tree.find('MOON')].parent, tree.find('Source'))
        self.assertEqual(tree[tree.find('other.bc')].backing, 'policy.bc')
        self.assertEqual(tree.roles()[21].name, 'saved.g1')
        self.assertEqual(c4.read(u.prepare(after, self.target)[1044:1044+1048576]), tree)
        with self.assertRaisesRegex(ValueError, 'offline'):
            u.install(raw, True)

    def test_k4_startup_and_downgrade(self):
        path = self.tmp/'edited.fs'
        path.write_bytes(legacy.Kernel.startup.replace(b'midi-out stems', b''))
        raw = u.prepare(self.kernel, self.target, startup=path)
        self.assertEqual(c4.read(raw[1044:1044+1048576]).files()['startup.fs'], path.read_bytes())
        with self.assertRaisesRegex(ValueError, 'downgrade'):
            u.prepare(self.before, legacy.Kernel.envelope(u.snapshot_data(self.kernel)[0][:u.pkg.FLASH_SIZE]))

    def test_fail_closed(self):
        source = self.tmp/'bad'
        source.write_bytes(b'bad')
        for change in (dict(op='delete', name='Projects'), dict(op='delete', name='work.g1'),
                       dict(op='rename', name='cozy.pr', to='lost.pr'),
                       dict(op='rename', name='cozy.js', to=c4.CAT),
                       dict(op='move', name='Sounds', parent='MOON'),
                       dict(op='replace', name='moon.pi', source=source),
                       dict(op='replace', name='buttons.bc', source=source),
                       dict(op='replace', name='startup.fs', source=source),
                       dict(op='create', name='startup.fs', source=source),
                       dict(op='delete', name='moon.fs', typo=True)):
            with self.subTest(change=change), self.assertRaises(ValueError):
                c4.edit(self.tree, [change]).dependencies(self.seed)
        self.assertIn('moon.fs', self.tree.files())
        self.assertIn('cozy.pr', self.tree.files())
