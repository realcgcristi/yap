#!/usr/bin/python3
import json
import sys
import wave
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))

from packcheck import SPDX

voices = Path(__file__).resolve().parent.parent / 'voices'
problems = []
packs = 0


def manifest(pack):
    found = []
    info = pack / 'pack.json'
    if not info.is_file():
        return ['pack.json is missing']
    try:
        data = json.loads(info.read_text())
    except (OSError, ValueError) as error:
        return [f'pack.json will not parse, {error}']
    if not isinstance(data, dict):
        return ['pack.json must be an object']
    name = data.get('name')
    if not isinstance(name, str):
        found.append('pack.json name is missing')
    elif name != pack.name:
        found.append(f'pack.json name is {name}, wanted {pack.name}')
    title = data.get('title')
    if not isinstance(title, str) or not title.strip():
        found.append('pack.json title is missing')
    license = data.get('license')
    if not isinstance(license, str):
        found.append('pack.json license is missing')
    elif license not in SPDX:
        found.append(f'pack.json license {license} is not an spdx id')
    return found


for pack in sorted(voices.iterdir()):
    if not pack.is_dir():
        continue
    packs += 1
    problems.extend(f'{pack.name}: {line}' for line in manifest(pack))
    clips = sorted(pack.glob('*.wav'),key=lambda clip:int(clip.stem) if clip.stem.isdigit() else clip.stem)
    if not 1 <= len(clips) <= 256:
        problems.append(f'{pack.name}: {len(clips)} clips')
        continue
    if pack.name == 'animalese':
        wanted = [f'{chr(97+i)}.wav' for i in range(len(clips))]
    else:
        wanted = [f'{i}.wav' for i in range(len(clips))]
    if [clip.name for clip in clips] != wanted:
        problems.append(f'{pack.name}: clip names are not sequential')
    for clip in clips:
        try:
            with wave.open(str(clip)) as handle:
                shape = (handle.getnchannels(), handle.getsampwidth(), handle.getframerate())
                if shape != (1, 2, 22050) or handle.getnframes() < 200:
                    problems.append(f'{clip.relative_to(voices)}: {shape} {handle.getnframes()} frames')
        except Exception as error:
            problems.append(f'{clip.relative_to(voices)}: {error}')

print(f'{packs} packs, {len(problems)} problems')
for line in problems[:25]:
    print(line)
sys.exit(1 if problems else 0)
