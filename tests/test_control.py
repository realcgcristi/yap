import os
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from helpers import Case

MASTER_FRAME = bytes([252, 30])


class ControlTests(Case):
    def fifo(self):
        pipe = self.home / 'control'
        os.mkfifo(pipe, 0o600)
        return pipe

    def test_volume_returns_quickly_when_nobody_reads_the_fifo(self):
        self.fifo()
        started = time.monotonic()
        done = self.ok('volume', '30', path=self.active_bin(), timeout=5)
        self.assertLess(time.monotonic() - started, 5)
        self.assertIn('master 30%', done.stdout)
        self.assertEqual(self.settings()['volumes']['master'], 30)
        self.assertTrue(any('restart' in call for call in self.systemctl_calls()))

    def test_volume_writes_the_master_frame_when_a_reader_is_waiting(self):
        pipe = self.fifo()
        reader = os.open(pipe, os.O_RDONLY | os.O_NONBLOCK)
        self.addCleanup(os.close, reader)
        done = self.ok('volume', '30', path=self.active_bin(), timeout=5)
        try:
            frame = os.read(reader, 8)
        except BlockingIOError:
            frame = b''
        self.assertEqual(frame, MASTER_FRAME)
        self.assertIn('master 30%', done.stdout)
        self.assertEqual(self.settings()['volumes']['master'], 30)
        self.assertFalse(any('restart' in call for call in self.systemctl_calls()))


if __name__ == '__main__':
    unittest.main()
