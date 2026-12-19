import datetime
import json
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from helpers import Case
from test_json import STATUS_KEYS

RELEASE = 'yap ' + re.search(r"^version = '([0-9.]+)'$",
                           (Path(__file__).resolve().parent.parent/'yap').read_text(), re.M)[1]


class CliTests(Case):
    def test_version_prints_the_release_and_exits_zero(self):
        done = self.run_yap('--version')
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(done.stdout, RELEASE + '\n')
        self.assertNotIn('unknown sound', done.stdout + done.stderr)
        self.assertEqual(list(self.home.iterdir()), [])

    def test_version_alias_flags_agree(self):
        for flag in ('-V', 'version'):
            done = self.run_yap(flag)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual(done.stdout, RELEASE + '\n')

    def test_unreadable_settings_is_moved_aside(self):
        broken = self.home / 'settings.json'
        original = '{"bindings":'
        broken.write_text(original)
        done = self.run_yap('--json', 'status')
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn('settings.json was unreadable', done.stderr)
        self.assertEqual(set(json.loads(done.stdout)), STATUS_KEYS)
        self.assertFalse(broken.exists())
        moved = re.search(r'moved it to (\S+)$', done.stderr, re.M)
        self.assertIsNotNone(moved, done.stderr)
        backup = self.home / moved.group(1)
        self.assertTrue(backup.is_file(), moved.group(1))
        self.assertEqual(backup.read_text(), original)

    def test_complete_pack_lists_the_five_subcommands(self):
        listed = self.ok('--complete', 'pack')
        self.assertEqual(listed.stdout.split(), ['check', 'export', 'install', 'list', 'submit'])
        self.assertEqual(listed.stderr, '')
        self.ok('--complete')
        self.ok('--complete', 'stats')
        self.assertFalse((self.home / 'completions').exists())
        self.assertEqual(list(self.home.iterdir()), [])

    def test_stats_graph_prints_21_date_lines(self):
        graph = self.ok('stats', '--graph')
        lines = graph.stdout.splitlines()
        dated = [line for line in lines if re.match(r'\d{4}-\d{2}-\d{2}  ', line)]
        self.assertEqual(len(dated), 21)
        today = datetime.date.today()
        expected = [(today - datetime.timedelta(days=back)).isoformat() for back in range(20, -1, -1)]
        self.assertEqual([line[:10] for line in dated], expected)
        self.assertEqual(lines[21], 'total 0   best 0 wpm   tests 0')


if __name__ == '__main__':
    unittest.main()
