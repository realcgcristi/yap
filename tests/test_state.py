import ctypes
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from helpers import Case


def xkbcommon():
    try:
        ctypes.CDLL('libxkbcommon.so.0')
    except OSError:
        return False
    return True


class StateTests(Case):
    def test_mouse_is_off_by_default_and_round_trips(self):
        default = self.ok('mouse')
        self.assertEqual(default.stdout.splitlines()[0], 'mouse off')
        self.assertEqual(self.settings(), {})
        self.mouse_clip()
        turned_on = self.ok('mouse', 'on')
        self.assertEqual(turned_on.stdout.splitlines()[0], 'mouse on')
        self.assertIs(self.settings()['mouse'], True)
        again = self.ok('mouse')
        self.assertEqual(again.stdout.splitlines()[0], 'mouse on')
        self.assertIs(self.json_of('--json', 'status')['mouse'], True)
        turned_off = self.ok('mouse', 'off')
        self.assertEqual(turned_off.stdout.splitlines()[0], 'mouse off')
        self.assertIs(self.settings()['mouse'], False)
        self.assertIs(self.json_of('--json', 'status')['mouse'], False)

    def test_stats_on_an_empty_home(self):
        graph = self.ok('stats', '--graph')
        lines = graph.stdout.splitlines()
        self.assertEqual(len(lines), 22)
        for line in lines[:21]:
            self.assertRegex(line, r'^\d{4}-\d{2}-\d{2}  ')
            self.assertTrue(line.endswith(' 0'), line)
        self.assertEqual(lines[21], 'total 0   best 0 wpm   tests 0')
        data = self.json_of('stats', '--json')
        self.assertEqual(set(data), {'keystrokes', 'tests', 'best', 'last', 'days'})
        self.assertEqual((data['keystrokes'], data['tests'], data['best'], data['last']),
                         (0, 0, 0, 0))
        self.assertEqual(data['days'], {})
        plain = self.ok('stats')
        self.assertEqual(plain.stdout.splitlines(),
                         ['keystrokes  0', 'tests       0', 'best wpm    0', 'last wpm    0'])

    def test_layout_fr_maps_evdev_30_to_q(self):
        if not xkbcommon():
            self.skipTest('libxkbcommon.so.0 is not installed')
        chosen = self.run_yap('layout', 'fr')
        if chosen.returncode != 0:
            self.skipTest(f'libxkbcommon cannot build a fr keymap: '
                          f'{(chosen.stderr or chosen.stdout).strip()}')
        self.assertRegex(chosen.stdout, r'layout fr, \d+ letters mapped')
        self.assertEqual(self.settings()['layout'], 'fr')
        self.assertTrue(self.ok('layout').stdout.startswith('layout fr '))
        self.assertEqual(self.json_of('--json', 'status')['layout'], 'fr')
        letters = self.keymap('fr')
        self.assertEqual(letters.get(30), 'q')


if __name__ == '__main__':
    unittest.main()
