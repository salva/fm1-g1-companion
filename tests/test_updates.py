"""Offline update admission and recovery; no hardware or SDK required."""
import unittest
import json
import tempfile
from pathlib import Path
from unittest.mock import patch, Mock

from fm1 import updates
import fm1_install


class Migration(unittest.TestCase):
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
