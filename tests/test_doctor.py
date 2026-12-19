import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from helpers import Case

CHECK_NAMES = {'device', 'engine', 'ffmpeg', 'headers', 'pipewire', 'packs', 'boards', 'service'}


class DoctorTests(Case):
    def test_doctor_json_is_one_object_and_fails_on_an_inactive_service(self):
        done = self.run_yap('doctor', '--json')
        self.assertEqual(done.returncode, 1, done.stderr)
        self.assertEqual(len(done.stdout.splitlines()), 1)
        report = json.loads(done.stdout)
        self.assertEqual(set(report), {'ok', 'checks', 'missing'})
        self.assertIs(report['ok'], False)
        self.assertIsInstance(report['missing'], list)
        self.assertTrue(report['missing'])
        self.assertTrue(all(isinstance(name, str) for name in report['missing']))
        self.assertEqual(set(report['checks']), CHECK_NAMES)
        for name, check in report['checks'].items():
            self.assertEqual(set(check), {'ok', 'detail', 'fix'}, name)
            self.assertIsInstance(check['ok'], bool)
            self.assertIsInstance(check['detail'], str)
            self.assertIsInstance(check['fix'], str)
        self.assertIs(report['checks']['service']['ok'], False)
        self.assertIn('missing', report['checks']['service']['detail'])
        self.assertEqual(report['ok'], all(check['ok'] for check in report['checks'].values()))

    def test_doctor_still_reports_when_systemctl_is_missing(self):
        done = self.run_yap('doctor', path=str(self.bare_bin()))
        self.assertEqual(done.returncode, 1)
        self.assertIn('service', done.stdout)
        self.assertIn('missing', done.stdout)
        self.assertNotIn('Traceback', done.stderr)


if __name__ == '__main__':
    unittest.main()
