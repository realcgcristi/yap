import io
import json
import sys
import tarfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from helpers import Case, make_pack


class PackTests(Case):
    def test_export_check_and_install_round_trip(self):
        name = self.install_fixture()
        self.assertEqual(name, 'fixture-clicks')
        self.assertTrue((self.home / name / 'pack.json').is_file())
        exported = self.tmp / f'{name}.yap'
        printed = self.ok('pack', 'export', name, str(exported))
        self.assertEqual(printed.stdout.strip(), str(exported.resolve()))
        self.assertTrue(zipfile.is_zipfile(exported))
        with zipfile.ZipFile(exported) as archive:
            members = archive.namelist()
        self.assertIn('pack.json', members)
        self.assertEqual(len([member for member in members if member.endswith('.wav')]), 3)
        checked = self.ok('pack', 'check', str(exported))
        self.assertIn('ok', checked.stdout.splitlines()[0].split())
        self.assertIn('3 clips', checked.stdout)
        self.assertIn('title Fixture Clicks', checked.stdout)
        second = self.new_home()
        installed = self.ok('pack', 'install', str(exported), home=second)
        self.assertIn(f'installed {name} with 3 clips', installed.stdout)
        self.assertEqual(len(list((second / name).glob('*.wav'))), 3)
        self.assertTrue((second / name / 'pack.json').is_file())
        rows = {row['name']: row for row in self.json_of('--json', 'packs', home=second)}
        self.assertTrue(rows[name]['local'])
        self.assertEqual(rows[name]['clips'], 3)
        self.assertEqual(rows[name]['title'], 'Fixture Clicks')
        self.assertEqual(rows[name]['license'], 'mit')

    def test_install_refuses_a_zip_with_a_parent_member(self):
        archive = self.tmp / 'escape.zip'
        with zipfile.ZipFile(archive, 'w') as bundle:
            bundle.writestr('pack.json', json.dumps({'title': 'escape pack'}))
            bundle.writestr('../escape.wav', b'\x00\x00' * 64)
        done = self.fails('pack', 'install', str(archive), expect='refusing a pack with unsafe paths')
        self.assertEqual(done.returncode, 1)
        self.assertEqual([entry.name for entry in self.home.iterdir()], [])
        self.assertFalse((self.tmp / 'escape.wav').exists())

    def test_install_refuses_a_tar_with_a_symlink(self):
        archive = self.tmp / 'linked.tar'
        payload = b'\x00\x00' * 1103
        with tarfile.open(archive, 'w') as bundle:
            clip = tarfile.TarInfo('0.wav')
            clip.size = len(payload)
            bundle.addfile(clip, io.BytesIO(payload))
            link = tarfile.TarInfo('link.wav')
            link.type = tarfile.SYMTYPE
            link.linkname = '/etc/passwd'
            bundle.addfile(link)
        done = self.fails('pack', 'install', str(archive), expect='refusing a pack with links')
        self.assertEqual(done.returncode, 1)
        self.assertEqual([entry.name for entry in self.home.iterdir()], [])

    def test_install_rejects_a_name_that_collides_with_a_command(self):
        folder = make_pack(self.tmp / 'collision', title='stats')
        done = self.fails('pack', 'install', str(folder), expect='that name collides with a yap command')
        self.assertEqual(done.returncode, 1)
        self.assertEqual([entry.name for entry in self.home.iterdir()], [])
        self.assertFalse((self.home / 'stats').exists())

    def test_unknown_pack_name_exits_non_zero_with_a_message(self):
        done = self.fails('not-a-real-pack', expect='unknown sound')
        self.assertEqual(done.returncode, 1)
        self.assertIn('unknown sound, see yap list', done.stderr)
        self.fails('pack', 'export', 'not-a-real-pack', str(self.tmp / 'nope.yap'),
                   expect='unknown sound')
        self.fails('pack', 'check', str(self.tmp / 'missing.yap'), expect='no such pack')

    def test_selecting_a_pack_writes_the_mode_file(self):
        name = self.install_fixture()
        selected = self.ok(name)
        self.assertEqual(selected.stdout.strip().splitlines()[-1], name)
        self.assertEqual((self.home / 'voice').read_text(), f'YAP_MODE={name}\n')
        self.assertEqual(self.json_of('--json', 'status')['mode'], name)
        rows = {row['name']: row for row in self.json_of('--json', 'packs')}
        self.assertTrue(rows[name]['current'])
        self.assertTrue(rows[name]['local'])


if __name__ == '__main__':
    unittest.main()
