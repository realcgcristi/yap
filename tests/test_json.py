import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from helpers import Case

PACK_KEYS = {'name', 'title', 'author', 'description', 'license', 'gain', 'keyed',
             'local', 'current', 'favorite', 'volume', 'clips'}
STATUS_KEYS = {'mode', 'quiet', 'device', 'mouse', 'layout', 'active', 'volume'}


class JsonTests(Case):
    def test_packs_json_has_the_documented_rows(self):
        rows = self.json_of('--json', 'packs')
        self.assertIsInstance(rows, list)
        self.assertGreater(len(rows), 100)
        seen = set()
        for row in rows:
            self.assertEqual(set(row), PACK_KEYS, row.get('name'))
            self.assertRegex(row['name'], r'^[a-z0-9][a-z0-9-]*$')
            seen.add(row['name'])
            for field in ('title', 'author', 'description', 'license'):
                self.assertIsInstance(row[field], str)
            self.assertIsInstance(row['gain'], (int, float))
            self.assertGreaterEqual(row['gain'], 0.1)
            self.assertLessEqual(row['gain'], 2)
            for field in ('keyed', 'local', 'current', 'favorite'):
                self.assertIsInstance(row[field], bool)
            self.assertIsInstance(row['volume'], int)
            self.assertGreaterEqual(row['volume'], 0)
            self.assertLessEqual(row['volume'], 100)
            self.assertIsInstance(row['clips'], int)
            self.assertGreaterEqual(row['clips'], 0)
        self.assertEqual(len(seen), len(rows))

    def test_packs_json_on_an_empty_home(self):
        rows = self.json_of('--json', 'packs')
        self.assertEqual([row['name'] for row in rows if row['local']], [])
        self.assertTrue(all(row['clips'] == 0 for row in rows))
        self.assertTrue(all(not row['favorite'] for row in rows))
        current = [row['name'] for row in rows if row['current']]
        self.assertEqual(current, [self.json_of('--json', 'status')['mode']])

    def test_status_json_has_the_documented_keys(self):
        status = self.json_of('--json', 'status')
        self.assertIsInstance(status, dict)
        self.assertEqual(set(status), STATUS_KEYS)
        self.assertRegex(status['mode'], r'^[a-z0-9][a-z0-9-]*$')
        for field in ('quiet', 'mouse', 'active'):
            self.assertIsInstance(status[field], bool)
        for field in ('device', 'layout'):
            self.assertIsInstance(status[field], str)
        self.assertIsInstance(status['volume'], int)
        self.assertFalse(status['quiet'])
        self.assertFalse(status['mouse'])
        self.assertFalse(status['active'])
        self.assertEqual(status['device'], 'auto')
        self.assertEqual(status['layout'], 'us')
        self.assertEqual(status['volume'], 100)


if __name__ == '__main__':
    unittest.main()
