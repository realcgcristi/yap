import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from helpers import Case, make_pack


class FallbackTests(Case):
    def home_with_a_deleted_pack(self):
        make_pack(self.home / 'red', title='Red')
        (self.home / 'settings.json').write_text(
            json.dumps({'imports': ['gone-pack'], 'mix': {'gone-pack': 70, 'cat': 30}}) + '\n')

    def test_selecting_a_deleted_pack_falls_back_to_red(self):
        self.home_with_a_deleted_pack()
        done = self.ok('gone-pack', timeout=20)
        self.assertEqual(done.stderr, 'gone-pack is gone, falling back to red\n')
        self.assertEqual((self.home / 'voice').read_text(), 'YAP_MODE=gone-pack\n')
        self.assertEqual(self.json_of('--json', 'status')['mode'], 'gone-pack')

    def test_mix_naming_a_deleted_pack_falls_back_to_red(self):
        self.home_with_a_deleted_pack()
        done = self.ok('mix', 'gone-pack', '70', 'cat', '30', timeout=20)
        self.assertEqual(done.stderr, 'mix is gone, falling back to red\n')
        self.assertEqual((self.home / 'voice').read_text(), 'YAP_MODE=mix\n')
        self.assertEqual(self.settings()['mix'], {'gone-pack': 70, 'cat': 30})


if __name__ == '__main__':
    unittest.main()
