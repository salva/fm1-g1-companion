"""Offline Control conversions using the SDK fixture and the real CTL1 verifier."""
import struct
import unittest

from fm1 import updates as u, c4
import control_forth
import test_catalogue as catalogue
import test_updates as legacy


class Control(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        catalogue.Catalogue.setUpClass.__func__(cls)
        cls.legacy = cls.target
        image = legacy.Kernel.image(volume=cls.seed.volume, marker=b'G1CTL001G1CAT001')
        cls.target = legacy.Kernel.envelope(image, b'G1C4')
        cls.source = u.G1/'core/forth/projects.fs'
        cls.startup = cls.tmp/'control.fs'
        cls.startup.write_bytes(legacy.Kernel.startup.replace(
            b'\nengine\n', b'\n"browser.bc" control\nengine\n'))
        raw = u.prepare(cls.before, cls.target, startup=cls.startup, control_source=cls.source)
        flash = raw[1044:1044+1048576]
        cls.installed = legacy.Kernel.snapshot(flash, 'control')
        cls.control = c4.read(flash)

    def test_profile_and_inputs(self):
        self.assertEqual(len(u.template(self.target)[4]), 59)
        for marker in (b'G1CTL001xxxxG1CAT001', b'G1CTL001G1CAT001xxxx'):
            app = bytearray(512)
            struct.pack_into('<I', app, 40, len(marker))
            app[0x120:0x120+len(marker)] = marker
            self.assertFalse(u.is_control(app))
        for kwargs in (dict(startup=self.startup), dict(control_source=self.source)):
            with self.assertRaisesRegex(ValueError, '--startup and --control-source'):
                u.prepare(self.init, self.target, **kwargs)
        with self.assertRaisesRegex(ValueError, 'downgrade'):
            u.prepare(self.installed, self.legacy)
        with self.assertRaisesRegex(ValueError, '--control-source'):
            u.prepare(self.before, self.legacy, control_source=self.source)

    def test_reinstall_and_rename(self):
        row = self.control[self.control.find('browser.bc')]
        self.assertEqual((row.backing, row.flags), ('projects.bc', c4.MAP))
        self.assertEqual(row.data, control_forth.compile_device(self.source.read_text()))
        path = self.tmp/'renamed.fs'
        path.write_bytes(self.startup.read_bytes().replace(b'browser.bc', b'menu.bc'))
        rename = dict(op='rename', name='browser.bc', to='menu.bc')
        raw = u.prepare(self.installed, self.target, startup=path, edits=[rename])
        tree = c4.read(raw[1044:1044+1048576])
        self.assertEqual(tree[tree.find('menu.bc')], c4.replace(row, name='menu.bc'))
        for op in (dict(op='replace', name='menu.bc', source=self.source),
                   dict(op='delete', name='menu.bc')):
            with self.assertRaisesRegex(ValueError, '--control-source'):
                c4.edit(self.control, [rename, op])

    def test_explicit_recompile(self):
        source = self.tmp/'changed.fs'
        source.write_text(self.source.read_text().replace('STOP AND RETRY', 'TRY AGAIN'))
        raw = u.prepare(self.installed, self.target, control_source=source)
        data = c4.read(raw[1044:1044+1048576]).files()['browser.bc']
        self.assertNotEqual(data, self.control.files()['browser.bc'])
        self.assertEqual(data, control_forth.compile_device(source.read_text()))

    def test_offline_checks(self):
        i = self.control.find('browser.bc')
        row = self.control[i]
        for change, reason in [(dict(flags=c4.MAP | c4.ZIP), 'non-raw'),
                               (dict(name='other.bc'), 'visible Control'),
                               (dict(data=row.data[:-1]), 'CTL1')]:
            tree = c4.Tree(self.control)
            tree[i] = c4.replace(row, **change)
            with self.subTest(reason=reason), self.assertRaisesRegex(ValueError, reason):
                tree.dependencies()
