from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import mido

from fm1.cli import main
from fm1.loop import PREFIX, decode
from fm1.music import midi


RAW = (Path(__file__).parent / "fixtures/export.syx").read_bytes()


class LoopTests(unittest.TestCase):
    def test_simulator_to_midi(self):
        song = mido.MidiFile(file=BytesIO(midi(decode(RAW))))
        self.assertEqual((song.type, song.ticks_per_beat, len(song.tracks)), (1, 96, 4))
        self.assertAlmostEqual(song.length, 8 * 60 / 112, places=5)
        for track, count in zip(song.tracks[1:], [2, 1, 48]):
            self.assertEqual(sum(m.type == "note_on" for m in track), count)
            self.assertEqual(sum(m.type == "note_off" for m in track), count)

    def test_damaged_transfer(self):
        damaged = bytearray(RAW)
        first = RAW.index(PREFIX + b"D")
        damaged[first + 24] ^= 1
        second = RAW.index(PREFIX + b"D", first + 1)
        for raw in [damaged, RAW[:-1], RAW[:first] + RAW[second:], RAW + RAW, PREFIX + b"X\xf7"]:
            with self.subTest(length=len(raw)), self.assertRaises(ValueError):
                decode(raw)

    @patch("fm1.cli.capture")
    def test_backup_only_publishes_valid_new_files(self, capture):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "loop.syx"
            args = ["backup", "--port", "fm-1", str(path)]
            capture.return_value = RAW[:-1]
            with patch("builtins.print"):
                self.assertEqual(main(args), 1)
                self.assertFalse(path.exists())
                capture.return_value = RAW
                self.assertEqual(main(args), 0)
                self.assertEqual(path.read_bytes(), RAW)
                self.assertEqual(main(args), 1)
                self.assertEqual(path.read_bytes(), RAW)
