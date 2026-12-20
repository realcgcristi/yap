#!/usr/bin/python3
import argparse
import array
import json
import math
import re
import shutil
import sys
import tarfile
import tempfile
import wave
import zipfile
from pathlib import Path

NAME = re.compile(r'[a-z0-9][a-z0-9-]{0,59}')
SEMVER = re.compile(r'[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9a-z.-]+)?(?:\+[0-9a-z.-]+)?')
SPDX = set("""0BSD AGPL-3.0-only AGPL-3.0-or-later Apache-2.0 Artistic-2.0 BSD-2-Clause BSD-3-Clause
BSD-4-Clause C-UDA-1.0 CC-BY-1.0 CC-BY-2.0 CC-BY-2.5 CC-BY-3.0 CC-BY-4.0 CC-BY-NC-4.0
CC-BY-NC-ND-4.0 CC-BY-NC-SA-4.0 CC-BY-ND-4.0 CC-BY-SA-1.0 CC-BY-SA-2.0 CC-BY-SA-2.5
CC-BY-SA-3.0 CC-BY-SA-4.0 CC-PDDC CC0-1.0 CDLA-Permissive-2.0 EPL-2.0 GPL-2.0-only
GPL-2.0-or-later GPL-3.0-only GPL-3.0-or-later ISC LGPL-2.1-only LGPL-2.1-or-later
LGPL-3.0-only LGPL-3.0-or-later MIT MIT-0 MPL-2.0 ODC-By-1.0 ODbL-1.0 PDDL-1.0
Unlicense WTFPL Zlib""".split())
FIELDS = {'name', 'title', 'author', 'license', 'description', 'version', 'homepage', 'gain', 'keyed'}
TEXT = {'name', 'title', 'author', 'license', 'description', 'homepage', 'version'}
REQUIRED = {'name', 'title', 'author', 'license', 'description', 'version'}
RATE = 22050
SHORTEST = int(.005 * RATE)
LONGEST = 16384
LIMIT = 120 * RATE
CLIPS = 256
FILES = 512
BYTES = 16 * 1024 * 1024


def problems_of(folder, strict):
    problems = []
    clips = sorted(folder.glob('*.wav'), key=lambda clip: (len(clip.stem), clip.stem))
    others = [item.name for item in folder.iterdir() if item.suffix != '.wav' and item.name != 'pack.json']
    if others:
        problems.append(f'extra files in the pack, {", ".join(sorted(others))}')
    if not 1 <= len(clips) <= CLIPS:
        problems.append(f'{len(clips)} clips, a pack needs 1 to {CLIPS}')
    frames = 0
    loud = []
    loudest = 0
    stems = [clip.stem for clip in clips]
    numbered = sorted(int(stem) for stem in stems if stem.isdecimal())
    if len(numbered) == len(clips):
        if numbered != list(range(len(clips))):
            problems.append('clips must run from 0.wav to the last one with no gaps')
    elif sorted(stems) != list('abcdefghijklmnopqrstuvwxyz'):
        problems.append('clips must be 0.wav and up, or a.wav to z.wav')
    for clip in clips:
        if clip.is_symlink():
            problems.append(f'{clip.name} is a symlink')
            continue
        try:
            with wave.open(str(clip)) as handle:
                width = (handle.getnchannels(), handle.getsampwidth(), handle.getframerate())
                count = handle.getnframes()
                if width != (1, 2, RATE):
                    problems.append(f'{clip.name} is {width[2]}hz {width[0]}ch {width[1] * 8}bit, wanted {RATE}hz mono 16bit')
                    continue
                if not SHORTEST <= count <= LONGEST:
                    problems.append(f'{clip.name} is {count} frames, wanted {SHORTEST} to {LONGEST} frames')
                    continue
                raw = handle.readframes(count)
        except (OSError, EOFError, wave.Error) as error:
            problems.append(f'{clip.name} will not open, {error}')
            continue
        if len(raw) != count * 2:
            problems.append(f'{clip.name} is shorter than its header says')
            continue
        samples = array.array('h', raw)
        peak = max(map(abs, samples), default=0)
        loudest = max(loudest, peak)
        lead = 0
        while lead < len(samples) and abs(samples[lead]) < 262:
            lead += 1
        body = samples[lead:]
        if body:
            loud.append((sum(sample * sample for sample in body) / len(body)) ** .5)
        if peak >= 32767:
            problems.append(f'{clip.name} hits full scale, it will clip')
        if peak < 263:
            problems.append(f'{clip.name} is silent, peak {peak} of 32767')
        frames += count
    if frames > LIMIT:
        problems.append(f'the pack is {frames / RATE:.0f}s long, the cap is 120s')
    manifest = folder / 'pack.json'
    data = {}
    if manifest.is_file():
        try:
            data = json.loads(manifest.read_text())
        except (OSError, ValueError) as error:
            problems.append(f'pack.json will not parse, {error}')
            data = {}
        if not isinstance(data, dict):
            problems.append('pack.json must be an object')
            data = {}
    elif strict:
        problems.append('pack.json is missing, a registry pack needs one')
    for field in data:
        if field not in FIELDS:
            problems.append(f'pack.json has an unknown field, {field}')
    for field in TEXT:
        if field not in data:
            if strict and field in REQUIRED:
                problems.append(f'pack.json is missing {field}')
            continue
        if not isinstance(data[field], str):
            problems.append(f'pack.json {field} must be text')
        elif field == 'name' and not NAME.fullmatch(data[field]):
            problems.append('pack.json name must be lowercase letters, digits and hyphens')
        elif field == 'version' and not SEMVER.fullmatch(data[field]):
            problems.append('pack.json version must look like 1.0.0')
        elif field == 'license' and data[field] not in SPDX:
            problems.append(f'pack.json license {data[field]} is not an spdx id, see PACKS.md')
        elif field == 'homepage' and not data[field].startswith(('https://', 'http://')):
            problems.append('pack.json homepage must be a link')
        elif field == 'title' and not 1 <= len(data[field]) <= 80:
            problems.append('pack.json title is 1 to 80 characters')
        elif field in ('author', 'license') and not 1 <= len(data[field]) <= 80:
            problems.append(f'pack.json {field} is 1 to 80 characters')
        elif field == 'description' and not 1 <= len(data[field]) <= 200:
            problems.append('pack.json description is 1 to 200 characters')
        elif any(ord(letter) < 32 for letter in data[field]):
            problems.append(f'pack.json {field} has control characters')
    if 'gain' in data:
        gain = data['gain']
        if isinstance(gain, bool) or not isinstance(gain, (int, float)):
            problems.append('pack.json gain must be a number')
        elif not .1 <= gain <= 2:
            problems.append('pack.json gain is 0.1 to 2')
    if 'keyed' in data and not isinstance(data['keyed'], bool):
        problems.append('pack.json keyed must be true or false')
    if data.get('keyed') and len(clips) not in (26,29):
        problems.append(f'a keyed pack needs 26 or 29 clips, this one has {len(clips)}')
    level = sorted(loud)[len(loud) // 2] if loud else 0
    metrics = {'rms': decibel(level), 'peak': decibel(loudest)}
    return problems, clips, metrics


def decibel(value):
    return round(20 * math.log10(value / 32767), 1) if value > 0 else None


def unpack(path):
    path = Path(path)
    if path.is_dir():
        return path, None
    if path.suffix.lower() not in ('.zip', '.yap', '.tar', '.tgz', '.gz'):
        raise SystemExit(f'{path} is not a folder, .yap, .zip or .tar.gz')
    tmp = Path(tempfile.mkdtemp(prefix='packcheck-'))
    try:
        if path.suffix.lower() in ('.zip', '.yap'):
            with zipfile.ZipFile(path) as archive:
                items = archive.infolist()
                if len(items) > FILES + 8:
                    raise SystemExit('too many files in that archive')
                if sum(item.file_size for item in items) > BYTES:
                    raise SystemExit('that archive is too big')
                for item in items:
                    if item.filename.startswith('/') or '..' in Path(item.filename).parts:
                        raise SystemExit('that archive has unsafe paths')
                    if (item.external_attr >> 16) & 0o170000 == 0o120000:
                        raise SystemExit('that archive has symlinks')
                archive.extractall(tmp)
        else:
            with tarfile.open(path) as archive:
                items = archive.getmembers()
                if len(items) > FILES + 8:
                    raise SystemExit('too many files in that archive')
                if sum(item.size for item in items) > BYTES:
                    raise SystemExit('that archive is too big')
                for item in items:
                    if item.name.startswith('/') or '..' in Path(item.name).parts:
                        raise SystemExit('that archive has unsafe paths')
                    if item.issym() or item.islnk():
                        raise SystemExit('that archive has links')
                archive.extractall(tmp)
    except (zipfile.BadZipFile, tarfile.TarError) as error:
        shutil.rmtree(tmp, ignore_errors=True)
        raise SystemExit(f'broken archive, {error}')
    except BaseException:
        shutil.rmtree(tmp, ignore_errors=True)
        raise
    inside = list(tmp.iterdir())
    folder = next((item for item in inside if item.is_dir() and any(item.glob('*.wav'))), None)
    if folder is None and any(tmp.glob('*.wav')):
        folder = tmp
    if folder is None:
        shutil.rmtree(tmp, ignore_errors=True)
        raise SystemExit('no wav files in that archive')
    return folder, tmp


def main():
    parser = argparse.ArgumentParser(prog='packcheck.py',
                                    description='check a yap sound pack before you install or share it')
    parser.add_argument('path', nargs='+', help='pack folder, .yap, .zip or .tar.gz')
    parser.add_argument('--strict', action='store_true', help='also require the registry fields in pack.json')
    parser.add_argument('--json', action='store_true', help='print one json object per pack')
    options = parser.parse_args()
    report = []
    for target in options.path:
        try:
            folder, tmp = unpack(target)
        except SystemExit as error:
            report.append({'path': str(target), 'ok': False, 'problems': [str(error)], 'clips': 0,
                           'bytes': 0, 'rms': None, 'peak': None})
            if not options.json:
                print(f'{target}: {error}')
            continue
        try:
            problems, clips, metrics = problems_of(folder, options.strict)
            size = sum(clip.stat().st_size for clip in clips)
        finally:
            if tmp:
                shutil.rmtree(tmp, ignore_errors=True)
        label = Path(target).name if tmp else folder.name
        report.append({'path': str(target), 'name': label, 'ok': not problems,
                       'problems': problems, 'clips': len(clips), 'bytes': size, **metrics})
        if not options.json:
            for problem in problems:
                print(f'{target}: {problem}')
            state = 'ok' if not problems else 'needs work'
            level = f"{metrics['rms'] if metrics['rms'] is not None else '??'} dB rms, peak {metrics['peak']} dB"
            print(f'{state}  {Path(target).name}  {len(clips)} clips  {size / 1024:.0f}kb  {level}')
    if options.json:
        print(json.dumps(report, indent=2))
    sys.exit(0 if all(item['ok'] for item in report) else 1)


if __name__ == '__main__':
    main()
