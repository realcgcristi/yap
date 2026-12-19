import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from helpers import Case


class DeviceTests(Case):
    def listing(self):
        done = self.run_yap('device')
        if done.returncode != 0:
            self.assertIn('no keyboards found', done.stdout + done.stderr)
            self.skipTest('no keyboards under /dev/input to bind a pack to')
        rows = []
        for line in done.stdout.splitlines():
            found = re.match(r'^[* ] (\d+)  ', line)
            if found:
                words = line.split()
                rows.append((int(found.group(1)), words[-2], words[-1]))
        self.assertTrue(rows, done.stdout)
        return rows

    def test_device_pack_round_trips_into_settings(self):
        usable = [(index, key) for index, key, _ in self.listing() if key != '-']
        if not usable:
            self.skipTest('no keyboard here exposes a vendor:product id')
        index, key = usable[0]
        name = self.install_fixture()
        done = self.ok('device', str(index), name)
        self.assertEqual(done.stdout.split(), [key, name])
        self.assertEqual(self.settings()['boards'], {key: name})
        assigned = {(number, item): pack for number, item, pack in self.listing()}
        self.assertEqual(assigned[(index, key)], name)
        self.assertIsInstance(self.json_of('--json', 'status'), dict)


if __name__ == '__main__':
    unittest.main()
