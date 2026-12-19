#!/usr/bin/python3
import json
import re
import sys
from pathlib import Path

repo = Path(__file__).resolve().parent.parent
found = {}

cli = (repo/'yap').read_text()
match = re.search(r"^version = '([0-9.]+)'$", cli, re.M)
found['yap'] = match[1] if match else 'missing'

pkgbuild = repo/'packaging/aur/PKGBUILD'
if pkgbuild.is_file():
    match = re.search(r'^pkgver=(.+)$', pkgbuild.read_text(), re.M)
    found['PKGBUILD'] = match[1].strip() if match else 'missing'

srcinfo = repo/'packaging/aur/.SRCINFO'
if srcinfo.is_file():
    match = re.search(r'^\tpkgver = (.+)$', srcinfo.read_text(), re.M)
    found['.SRCINFO'] = match[1].strip() if match else 'missing'

metadata = repo/'plasmoid/metadata.json'
if metadata.is_file():
    found['plasmoid'] = json.loads(metadata.read_text())['KPlugin']['Version']

expected = found['yap']
wrong = {name:value for name,value in found.items() if value != expected}
for name,value in sorted(found.items()):
    print('ok  ' if value == expected else 'FAIL', name, value, sep='  ')
if wrong:
    print(f'version mismatch, yap says {expected}')
sys.exit(1 if wrong else 0)
