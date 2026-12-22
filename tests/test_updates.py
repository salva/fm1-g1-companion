"""Offline update admission and recovery; no hardware or SDK required."""
import unittest
from unittest.mock import patch, Mock

from fm1 import updates
import fm1_install


class Migration(unittest.TestCase):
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
