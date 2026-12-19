import array
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
YAP = REPO / 'yap'
TIMEOUT = 120
WAV_FRAMES = 1103

SYSTEMCTL = '''#!/bin/sh
for arg in "$@"; do
    case "$arg" in
        is-enabled|is-active) exit 1 ;;
    esac
done
exit 0
'''

ACTIVE_SYSTEMCTL = '''#!/bin/sh
printf '%s\\n' "$*" >> {log}
for arg in "$@"; do
    case "$arg" in
        is-enabled|is-active) exit 0 ;;
    esac
done
exit 0
'''

SETXKBMAP = '''#!/bin/sh
exit 1
'''


def slug(text):
    return re.sub('[^a-z0-9]+', '-', text.lower()).strip('-')


def write_wav(path, frames=WAV_FRAMES, tone=440):
    path = Path(path)
    samples = array.array('h')
    for index in range(frames):
        fade = 1 - index / frames
        samples.append(int(6000 * math.sin(2 * math.pi * tone * index / 22050) * fade))
    with wave.open(str(path), 'wb') as clip:
        clip.setnchannels(1)
        clip.setsampwidth(2)
        clip.setframerate(22050)
        clip.writeframes(samples.tobytes())
    return path


def make_pack(folder, title='Fixture Clicks', clips=3):
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    for number in range(clips):
        write_wav(folder / f'{number}.wav')
    info = {'title': title, 'author': 'yap tests',
            'description': 'fixture pack', 'license': 'mit'}
    (folder / 'pack.json').write_text(json.dumps(info, indent=2) + '\n')
    return folder


class Case(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix='yap-tests-'))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.bin = self.tmp / 'bin'
        self.bin.mkdir()
        for name, body in (('systemctl', SYSTEMCTL), ('setxkbmap', SETXKBMAP)):
            stub = self.bin / name
            stub.write_text(body)
            stub.chmod(0o755)
        self.user = self.tmp / 'user'
        self.user.mkdir()
        self.log = self.tmp / 'systemctl.log'
        self.home = self.new_home()

    def new_home(self):
        return Path(tempfile.mkdtemp(prefix='home-', dir=self.tmp))

    def active_bin(self):
        folder = self.tmp / 'live-bin'
        if not folder.exists():
            folder.mkdir()
            stub = folder / 'systemctl'
            stub.write_text(ACTIVE_SYSTEMCTL.format(log=self.log))
            stub.chmod(0o755)
        return folder

    def bare_bin(self):
        folder = self.tmp / 'bare-bin'
        folder.mkdir(exist_ok=True)
        return folder

    def systemctl_calls(self):
        return self.log.read_text().splitlines() if self.log.is_file() else []

    def env(self, home=None, path=None):
        env = {key: value for key, value in os.environ.items() if not key.startswith('YAP_')}
        env.pop('XKB_DEFAULT_LAYOUT', None)
        search = path if path is not None else str(self.bin) + os.pathsep + env.get('PATH', '')
        env.update({'HOME': str(self.user),
                    'YAP_HOME': str(home or self.home),
                    'YAP_PREFIX': str(self.tmp / 'prefix'),
                    'PATH': str(search),
                    'NO_COLOR': '1', 'TERM': 'dumb'})
        return env

    def run_yap(self, *args, home=None, path=None, timeout=None):
        return subprocess.run([str(YAP), *args], cwd=str(self.tmp), env=self.env(home, path),
                              stdin=subprocess.DEVNULL, capture_output=True, text=True,
                              timeout=timeout or TIMEOUT)

    def ok(self, *args, home=None, path=None, timeout=None):
        done = self.run_yap(*args, home=home, path=path, timeout=timeout)
        self.assertEqual(done.returncode, 0,
                         f'yap {" ".join(args)} exited {done.returncode}: {done.stdout}{done.stderr}')
        return done

    def fails(self, *args, home=None, path=None, timeout=None, expect=''):
        done = self.run_yap(*args, home=home, path=path, timeout=timeout)
        self.assertNotEqual(done.returncode, 0,
                            f'yap {" ".join(args)} should have failed: {done.stdout}')
        if expect:
            self.assertIn(expect, done.stdout + done.stderr)
        return done

    def json_of(self, *args, home=None):
        return json.loads(self.ok(*args, home=home).stdout)

    def settings(self, home=None):
        path = Path(home or self.home) / 'settings.json'
        return json.loads(path.read_text()) if path.exists() else {}

    def install_fixture(self, title='Fixture Clicks', home=None):
        folder = make_pack(self.tmp / slug(title), title=title)
        self.ok('pack', 'install', str(folder), home=home)
        return slug(title)

    def mouse_clip(self, home=None):
        folder = Path(home or self.home) / 'mouse'
        folder.mkdir(exist_ok=True)
        return write_wav(folder / '0.wav')

    def keymap(self, layout):
        code = (
            'import contextlib, io, json, runpy, sys\n'
            'sys.argv = ["yap", "--json", "packs"]\n'
            'sink = io.StringIO()\n'
            'with contextlib.redirect_stdout(sink):\n'
            f'    space = runpy.run_path({str(YAP)!r})\n'
            f'print(json.dumps({{str(number): letter for number, letter in space["keymap"]({layout!r}).items()}}))\n'
        )
        done = subprocess.run([sys.executable, '-c', code], cwd=str(self.tmp), env=self.env(),
                              stdin=subprocess.DEVNULL, capture_output=True, text=True,
                              timeout=TIMEOUT)
        if done.returncode != 0:
            self.fail(f'keymap probe exited {done.returncode}: {done.stderr}')
        return {int(number): letter for number, letter in json.loads(done.stdout).items()}
