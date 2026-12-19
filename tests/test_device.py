import fcntl
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fm1.device import capture, lease, select


class DeviceTests(unittest.TestCase):
    def test_shared_alsa_contract(self):
        with tempfile.TemporaryDirectory() as root:
            with lease("RtMidi 014:0", root):
                with self.assertRaisesRegex(ValueError, "ocupado"):
                    with lease("midir 14:0", root):
                        self.fail()
                with self.assertRaisesRegex(ValueError, "ocupado"):
                    with lease("unknown", root):
                        self.fail()
                with lease("midir 15:0", root):
                    with (Path(root) / "fm1-alsa-v1-14-0.lock").open() as pair:
                        with self.assertRaises(BlockingIOError):
                            fcntl.flock(pair, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with lease("unknown", root):
                with self.assertRaisesRegex(ValueError, "ocupado"):
                    with lease("midir 14:0", root):
                        self.fail()

    @patch("fm1.device.mido")
    def test_mismatch_and_duplicates_never_open(self, midi):
        midi.get_input_names.return_value = ["FM 14:0"]
        midi.get_output_names.return_value = ["FM 15:0"]
        with self.assertRaises(ValueError):
            capture("FM")
        midi.open_input.assert_not_called()
        with self.assertRaises(ValueError):
            select(["FM", "FM"], "FM")
