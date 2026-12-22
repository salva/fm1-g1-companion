"""Offline update admission and recovery; no hardware or SDK required."""
import unittest
import json
import struct
import tempfile
import zlib
from pathlib import Path
from unittest.mock import patch, Mock

from fm1 import updates
import fm1_install
import gfx1
import sounds


def migration_pair(drawers=True):
    """Tiny synthetic programs, real sample geometry and firmware packer."""
    owners = [*sounds.ENGINES, 'moon']
    sources = {o+'/config.json': '{"name":"'+o+'"}' for o in owners}
    sources.update({'moon/display.fs': ': draw ( -- ) ;', 'moon/extension.c': '/* native */'})
    samples = 32+len(owners)*sounds.ENTRY.size
    data = bytearray(samples)
    data.extend(bytes(83276+25696))
    data.extend(sounds.art_block(dict.fromkeys(sounds.ENGINES, b'\1\0\1\0x'), len(data)))
    program = len(data)
    data.extend(struct.pack('<HH', 1, 2)+b'\0\0')
    native = len(data)
    data.extend(b'\0old')
    start = len(data)
    data.extend(zlib.compress(json.dumps(sources).encode()))
    files = {'mixed.sm': bytes(83276), 'drums.sm': bytes(25696), 'moon.pi': b'new',
             'moon.fs': sources['moon/display.fs'].encode(), 'moon.c': b'/* native */',
             'transprt.bc': b'a', 'policy.bc': b'b', 'buttons.bc': b'c'}
    for i, owner in enumerate(owners):
        moon = owner == 'moon'
        pos = 32+i*sounds.ENTRY.size
        assets = (program, native, 4, 3) if moon else (0, 0, 0, 0)
        sounds.ENTRY.pack_into(data, pos, owner.encode(), 0, 255, 255 if moon else i,
                               1, 2, 3, 4, 1, zlib.crc32(owner.encode()), *assets)
        files[owner+'.pr'] = bytes(data[pos:pos+28])+struct.pack(
            '<QQ', sounds.packed_name(owner+'.bc'), sounds.packed_name('moon.pi') if moon else 0)
        files[owner+'.js'] = sources[owner+'/config.json'].encode()
        files[owner+'.bc'] = b'\0' if moon else b'x'*300
    sounds.HEADER.pack_into(data, 0, b'G1FS', b'SND2', len(data), len(owners),
                            samples, samples+83276, start, 0)
    struct.pack_into('<I', data, 28, zlib.crc32(data[:28]+data[32:]))
    return data, gfx1.pack({n: (v, n == 'moon.pi') for n, v in files.items()}, drawers=drawers)


def gfx_app(volume):
    app = bytearray(0x120)+b'G1FSGFX1'+volume
    struct.pack_into('<I', app, 40, len(app)-0x120)
    return app


class Extents(unittest.TestCase):
    def test_snd2_equivalence_and_relink(self):
        old, volume = migration_pair()
        files = updates.gfx_files(volume)
        updates.check_snd2(old, files)
        for name in ('moon.c', 'moon.fs', 'cozy.js', 'moon.bc', 'mixed.sm', 'drums.sm',
                     'moon.pr', 'cozy.pr'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                updates.check_snd2(old, {**files, name: b'!'+files[name][1:]})

    def test_directory_checks_survive_resealed_volume(self):
        _, volume = migration_pair()
        size = len(volume)
        for offset in (8, 12, 16, 20, 28, 32, 36, 40, size-1):
            with self.subTest(offset=offset), self.assertRaises(ValueError):
                damaged = bytearray(volume)
                damaged[offset] ^= 1
                if offset != 16:
                    struct.pack_into('<I', damaged, 16, zlib.crc32(damaged[:16]+damaged[20:]))
                updates.gfx_files(damaged)
        for flag in (1, 2, 4, 8):
            damaged = bytearray(volume)
            damaged[27] ^= flag << 4
            struct.pack_into('<I', damaged, 16, zlib.crc32(damaged[:16]+damaged[20:]))
            with self.subTest(flag=flag), self.assertRaises(ValueError):
                updates.gfx_files(damaged)

    def test_resealed_drawer_suffix(self):
        _, volume = migration_pair()
        start = volume.rindex(b'DRW1')
        for offset in (0, 4, 171, 172, 176, 193, 194, 195, 196, 254, 255):
            with self.subTest(offset=offset), self.assertRaisesRegex(ValueError, 'drawer'):
                damaged = bytearray(volume)
                damaged[start+offset] ^= 1
                struct.pack_into('<I', damaged, 16, zlib.crc32(damaged[:16]+damaged[20:]))
                updates.gfx_files(damaged)
        for damaged in (bytearray(volume[:-4]), bytearray(volume+bytes(4))):
            struct.pack_into('<I', damaged, 12, len(damaged))
            struct.pack_into('<I', damaged, 16, zlib.crc32(damaged[:16]+damaged[20:]))
            with self.assertRaisesRegex(ValueError, 'drawer'):
                updates.gfx_files(damaged)

    def test_placement_and_masked_namespace(self):
        _, volume = migration_pair()
        app = gfx_app(volume)
        self.assertEqual(updates.gfx_tail(app), volume)
        app.extend(bytes(4))
        struct.pack_into('<I', app, 40, len(app)-0x120)
        self.assertIsNone(updates.gfx_tail(app))
        names = updates.gfx_files(volume)
        updates.check_namespace({0, 33, 34, (1 << 60) | sounds.packed_name('other.js')}, names)
        for name in ('moon.pi', 'Projects', 'System', 'Samples', 'Sounds', 'COZY', 'MOON'):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'collision'):
                updates.check_namespace({(1 << 60) | sounds.packed_name(name)}, names)


class Startup(unittest.TestCase):
    source = updates.G1/'core/forth/startup.fs'

    def test_parser_and_bindings(self):
        src = self.source.read_bytes()
        def swap(a, b):
            return src.replace(a, b'@').replace(b, a).replace(b'@', b)
        updates.check_startup(swap(b'cozy.pr', b'moon.pr'))
        for bad in (src+b' invalid', src.ljust(1640), swap(b'cozy.bc', b'orbit.bc'),
                    src.replace(b'cozy.bc', b'moon.bc'), src.replace(b'cozy.pr', b'moon.pr'),
                    swap(b'mixed.sm', b'drums.sm')):
            with self.assertRaises(ValueError):
                updates.check_startup(bad)
        with tempfile.TemporaryDirectory() as tmp, patch.object(updates, 'G1', Path(tmp)):
            with self.assertRaisesRegex(ValueError, 'missing'):
                updates.check_startup(src)

    def test_shared_chunk_and_name_budget(self):
        pages = list(updates.resource_pages(updates.STARTUP, bytes(2000), 50))
        shared = bytearray(pages[-1])
        struct.pack_into('<Q', shared, 40, sounds.packed_name('other.fs') | (1 << 60))
        shared[32] = 1
        other = updates.seal(shared)
        self.assertEqual(updates.without_startup(pages+[other]), [pages[0], other])
        with patch.object(sounds, 'read_records', return_value=b''.join(pages)):
            with self.assertRaisesRegex(ValueError, 'fragments'):
                updates.compact(b'', 0x6d, 0x6d, {}, original=b'', named=True,
                                preserve_startup=True)
        with patch.object(sounds, 'read_records', return_value=b''):
            with self.assertRaisesRegex(ValueError, '29 dynamic names'):
                updates.compact(b'', 0x6d, 0x6d, dict.fromkeys(range(35, 64)),
                                original=b'', named=True, startup=b'x')

    def test_conversion_repair_preservation_and_extraction(self):
        tree = gfx_app(migration_pair()[1])
        init = tree.copy()
        init[0x120:0x128] = b'G1INIT01'
        image = bytearray(b'\xff'*1048576)
        work = struct.pack('<4sII', b'G1W1', 3344, 0)+bytes(3344)
        with patch.object(updates.subprocess, 'check_output', return_value=work):
            sectors = updates.compact(None, None, 0x6d, {}, original=image, fresh=True, named=True)
        for s, sector in sectors.items():
            image[s*4096:(s+1)*4096] = sector
        loader = bytes(128)
        raw = updates.pkg.ufw(image[:updates.pkg.FLASH_SIZE], loader, 'FM-1_471000200')

        def envelope(tag):
            return Mock(read_bytes=Mock(return_value=tag+updates.sha256(tag+raw).digest()+raw))

        with (tempfile.TemporaryDirectory() as tmp,
              patch.object(updates, 'LOADER_SHA256', updates.sha256(loader).hexdigest()),
              patch.object(updates, 'layout') as layout,
              patch.object(updates, 'snapshot_data') as snapshot):
            def migrate(old, app, source=None, tag=b'G1I4'):
                snapshot.return_value = old, {'map': 4}
                layout.side_effect = [(0x6d, init if tag == b'G1I4' else tree), (0x6d, app)]
                package = updates.prepare(None, envelope(tag), startup=source)
                return package[1044:1044+1048576]

            for tag, app in ((b'G1D4', init), (b'G1I4', tree)):
                layout.return_value = 0x6d, app
                with self.assertRaisesRegex(ValueError, 'marker'):
                    updates.template(envelope(tag))
            with self.assertRaisesRegex(ValueError, 'conversion requires'):
                migrate(image, tree)
            with self.assertRaisesRegex(ValueError, 'missing startup'):
                migrate(image, init)
            installed = migrate(image, tree, self.source)
            self.assertEqual(sounds.projects(installed, 0x6d),
                             {0: work, updates.STARTUP: self.source.read_bytes()})
            with self.assertRaisesRegex(ValueError, 'collision'):
                migrate(installed, tree, self.source)
            with self.assertRaisesRegex(ValueError, 'downgrade'):
                migrate(installed, init, tag=b'G1D4')
            self.assertEqual(migrate(image, init, self.source), installed)
            saved = migrate(installed, init)
            output = Path(tmp)/'startup.fs'
            snapshot.return_value = saved, {'map': 4}
            layout.side_effect = None
            layout.return_value = 0x6d, init
            updates.run(Mock(command='startup', backup=None, output=output))
            self.assertEqual(output.read_bytes(), self.source.read_bytes())
            output.write_bytes(output.read_bytes()+b'\n')
            replaced = migrate(saved, init, output)
            self.assertEqual(sounds.projects(replaced, 0x6d),
                             {0: work, updates.STARTUP: output.read_bytes()})
            def root(flash):
                return next(flash[i:i+256] for i in range(0x6d000, 0xe0000, 256)
                            if updates.startup_root(flash[i:i+256]))
            self.assertEqual(root(installed), root(saved))
            self.assertGreater(int.from_bytes(root(replaced)[8:16], 'little'),
                               int.from_bytes(root(saved)[8:16], 'little'))
            self.assertNotIn(root(saved), replaced)


class Migration(unittest.TestCase):
    def test_retire_checks_content_and_keeps_shared_work(self):
        song = b'G1W1'+bytes(4000)
        pages = list(updates.resource_pages(18, song, 50))
        work = bytearray(pages[-1])
        struct.pack_into('<Q', work, 8, 99)
        struct.pack_into('<H', work, 18, 0)
        pages.append(updates.seal(work))
        with patch.object(sounds, 'read_records', return_value=b''.join(pages)):
            def retire(expected):
                return updates.compact(b'', 113, 113, {0:song,18:song}, original=b'',
                                       named=True, retire=expected)
            for expected in ({0:song}, {19:song}, {18:song+b'x'}):
                with self.assertRaisesRegex(ValueError, 'changed or missing'):
                    retire(expected)
            data = b''.join(retire({18:song}).values())
            self.assertEqual(data.count(b'G1PG\x02'), 1)
            for page in pages[:-2]:
                self.assertIn(page, data)

    def test_import_only_free_numbered_projects(self):
        work = struct.pack('<4sII', b'G1W1', 3344, 0) + bytes(3344)
        with patch.object(sounds, 'read_records', return_value=b''):
            for key in (0, 7, 33):
                with self.assertRaisesRegex(ValueError, 'unavailable'):
                    updates.compact(b'', 0x71, 0x71, {7: work}, original=b'',
                                    named=True, projects={key: work})
            sectors = updates.compact(b'', 0x71, 0x71, {}, original=b'',
                                      named=True, projects={1: work, 32: work})
        roots = [s[j:j+256] for s in sectors.values() for j in range(256,3840,256)
                 if s[j:j+5] == b'G1PG\2']
        self.assertEqual([struct.unpack_from('<Q', p, 40)[0] for p in roots],
                         [sounds.packed_name(n) | (1 << 60) for n in ('01.g1', '32.g1')])

    def test_drawer_template_and_flat_upgrade(self):
        flat = gfx_app(migration_pair(drawers=False)[1])
        tree = gfx_app(migration_pair()[1])
        image = bytearray(b'\xff'*1048576)
        work = struct.pack('<4sII', b'G1W1', 3344, 0)+bytes(3344)
        with patch.object(updates.subprocess, 'check_output', return_value=work):
            sectors = updates.compact(None, None, 0x6d, {}, original=image, fresh=True, named=True)
        for s, sector in sectors.items():
            image[s*4096:(s+1)*4096] = sector
        loader = bytes(128)
        raw = updates.pkg.ufw(image[:updates.pkg.FLASH_SIZE], loader, 'FM-1_471000200')

        def template(tag):
            return Mock(read_bytes=Mock(return_value=tag+updates.sha256(tag+raw).digest()+raw))

        legacy, current = template(b'G1X4'), template(b'G1D4')
        with (patch.object(updates, 'LOADER_SHA256', updates.sha256(loader).hexdigest()),
              patch.object(updates, 'layout') as layout,
              patch.object(updates, 'snapshot_data', return_value=(image, {'map': 4}))):
            for envelope, app in ((current, flat), (legacy, tree)):
                layout.return_value = (0x6d, app)
                with self.assertRaisesRegex(ValueError, 'drawer layout'):
                    updates.template(envelope)
            layout.side_effect = [(0x6d, tree), (0x6d, flat)]
            package = updates.prepare(None, current)
            self.assertEqual(package[1044+0xe0000:1044+0xe0004], b'G1M4')
            layout.side_effect = [(0x6d, flat), (0x6d, tree)]
            with self.assertRaisesRegex(ValueError, 'downgrade'):
                updates.prepare(None, legacy, replace_sounds=True)

    def test_named_upgrade_and_downgrade_guard(self):
        image = bytearray(b'\xff'*1048576)
        files = {}
        with patch.object(updates.subprocess, 'check_output', return_value=b'work'):
            sectors = updates.compact(None, None, 0x6d, files, original=image, fresh=True, named=True)
        for s, sector in sectors.items():
            image[s*4096:(s+1)*4096] = sector
        self.assertIn((0x1d870000002d23d7).to_bytes(8, 'little'), image)
        self.assertEqual(updates.sounds.projects(image, 0x6d), {0:b'work'})
        with self.assertRaisesRegex(ValueError, 'older firmware'):
            updates.compact(image, 0x6d, 0x6d, files, original=image)

    def test_foreign_dump_requires_matching_receipt(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'unit.bin'
            raw = b'\xff'*1048575+b'\0'
            path.write_bytes(raw)
            meta = dict(model='FM-1', firmware='FM-1 481', tool='m-flasher 0.12.1',
                        sha256=updates.sha256(raw).hexdigest())
            path.with_suffix('.json').write_text(json.dumps(meta))
            self.assertEqual(dict(updates.system_files(*updates.snapshot_data(path))),
                             {updates.FACTORY: raw[-4096:]})
            path.write_bytes(b'\xff'*1048576)
            with self.assertRaisesRegex(ValueError, 'invalid non-G1'):
                updates.snapshot_data(path)

    def test_factory_roundtrip_and_conflict(self):
        # Exercise the actual firmware reader with a mix of erased,
        # repeating and uncompressible bytes, across fragment boundaries.
        factory = b'\xff'*512 + bytes(range(256))*14
        image = bytearray(b'\xff'*1048576)
        image[-4096:] = factory
        files = {}
        with patch.object(updates.subprocess, 'check_output', return_value=b'work'):
            sectors = updates.compact(None, None, 0x6d, files, original=image, fresh=True)
        for s, sector in sectors.items():
            image[s*4096:(s+1)*4096] = sector
        restored = updates.sounds.projects(image, 0x6d)
        self.assertEqual(restored, {0:b'work', 34:factory})
        image[-1] ^= 1
        with self.assertRaisesRegex(ValueError, 'factory archive conflict'):
            updates.compact(image, 0x6d, 0x6d, restored, original=image)

    def test_erased_factory_uses_no_file(self):
        with patch.object(updates.subprocess, 'check_output', return_value=b'work'):
            files = {}
            updates.compact(None, None, 0x6d, files, original=b'\xff'*1048576, fresh=True)
            self.assertEqual(files, {0:b'work'})

    def test_refuse_classic_loader(self):
        device = Mock()
        device.id.loader = True
        device.id.text = 'ota-FM-1_900'
        with patch.object(fm1_install, 'MidoBackend'), patch.object(fm1_install, 'Updater') as factory:
            updater = factory.return_value
            updater.find.return_value = device
            with self.assertRaisesRegex(ValueError, 'non-migration'):
                updates.install(bytes(2048), True)
            updater.write.assert_not_called()
            device.link.close.assert_called_once()

    def test_resume_never_restarts_from_running_firmware(self):
        device = Mock()
        device.id.loader = False
        device.id.text = 'FM-1_471000200'
        with patch.object(fm1_install, 'MidoBackend'), patch.object(fm1_install, 'Updater') as factory:
            updater = factory.return_value
            updater.find.return_value = device
            with self.assertRaisesRegex(ValueError, 'expected G1'):
                updates.install(bytes(2048), True)
            updater.check.assert_not_called()
            updater.write.assert_not_called()

    def test_reserve_space_for_autosave_even_when_records_fit(self):
        # 103 sectors: 1442 physical record pages, 909 admitted live pages.
        with patch.object(updates.sounds, 'read_records', return_value=bytes(256*910)):
            with self.assertRaisesRegex(ValueError, 'autosave reserve'):
                updates.compact(b'', 0x93, 0x93, {}, original=b'')
