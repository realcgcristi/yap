# packs

a pack is a folder with a `pack.json` and a handful of wav clips, one clip per key press. the engine mixes them in one pipewire stream.

you can share a pack as a folder in this repo under `packages/<name>/`, or as a `.yap` file from `yap pack export <name>` that someone installs with `yap pack install`. a zip or tar.gz works too.

## the folder

```
my-board/
  pack.json
  0.wav
  1.wav
  2.wav
```

- the folder name is the pack name, and it has to match `name` in the manifest
- the folder holds `pack.json` and the wav clips. nothing else: no readme, no cover art, no `.DS_Store`, no subfolders, no symlinks
- 1 to 256 clips, `0.wav` up to `N-1.wav`, no gaps. three clips is `0.wav 1.wav 2.wav`, never `0.wav 1.wav 3.wav`
- a keyed pack can use letters instead: `a.wav` to `z.wav`, all 26, and the manifest needs `"keyed": true`. the engine tries `0.wav` first and falls back to the letter for the first 26 clips

`pack.json` is required, in `packages/` and in the shipped packs under `voices/` alike. it is the one place the name, the title, the author, the license, the version and the one line description live.

## the clips

- mono, 16 bit pcm, 22050 hz. plain wav, no float, no extensible, no 24 bit
- at least 110 frames (5 ms) and at most 16384 frames (744 ms), which is what the engine keeps in memory per clip. these are keypress sounds, 60 to 300 ms is the sweet spot
- not silent. a clip with an absolute peak below 263 or at least 32767 is rejected, so normalise before you ship it
- `yap import <folder>` already writes clips this way: mono 22050 s16, trimmed, faded, normalised to about 20000 peak

converting a folder of takes with ffmpeg:

```
mkdir -p my-board
i=0
for take in takes/*.wav; do
  ffmpeg -nostdin -v error -i "$take" -ac 1 -ar 22050 -c:a pcm_s16le -t 0.4 "my-board/$i.wav"
  i=$((i + 1))
done
```

## pack.json

```json
{
  "name": "my-board",
  "title": "My Board",
  "author": "your name",
  "license": "CC-BY-4.0",
  "description": "a soft thock recorded on a lubed board, one clip per row",
  "version": "1.0.0",
  "gain": 1,
  "keyed": false
}
```

- `name`: the folder name. lowercase letters, digits and hyphens, 1 to 60, starts with a letter or a digit. no spaces, no underscore, no capitals
- `title`: what the picker shows, 1 to 80 characters
- `author`: who gets credit, 1 to 80 characters
- `license`: an spdx id for the audio, see licensing below
- `description`: one line, 1 to 200 characters, no newlines
- `version`: semver, `1.0.0`. bump it whenever the clips change
- `gain`: optional, 0.1 to 2.0, default 1
- `keyed`: optional, true or false, default false
- `homepage`: optional, an `https://` or `http://` link

the first six are required, and `packcheck.py --strict` says so. nothing else is allowed in the file. no `source`, no `comments`, the checker rejects unknown fields.

`name` also can't be a `yap` command or alias, start with `mx-` or `cherry-mx-`, or clash with an installed or shipped pack.

### gain

`gain` is a multiplier on top of the engine level, the pack volume and the master volume. 1 means "leave it alone", 0.5 halves the signal amplitude, 2 doubles it.

yap matches every pack to the same loudness when it loads it, 12 db either way and under a peak ceiling, so you do not have to normalise before you ship. use `gain` for taste. `tools/packcheck.py` prints the rms and peak of the pack, which is the number to look at when you decide.

### keyed

by default a key press draws the next clip from a shuffled bag, so a 4 clip pack sounds varied and a 26 clip pack cycles through everything.

`"keyed": true` picks the clip from the key instead. `a` always plays `0.wav`, `b` plays `1.wav`, and so on up to `z`. a keyed pack needs 26 clips. with 29 clips the last three are space, enter and backspace, in that order:

```
26.wav  space
27.wav  enter
28.wav  backspace
```

that is how the animalese and the 29 clip board packs work. the engine rejects a keyed pack under 26 clips, and the checker wants exactly 26 or 29.

## limits

- 1 to 256 clips
- clip: mono, 16 bit, 22050 hz, 110 to 16384 frames (5 ms to 744 ms), absolute peak 263 to 32766
- pack: up to 120 seconds of audio in total
- archive: 16 mb and 512 members at most for `tools/packcheck.py` and `yap pack install`

## archives

a zip or tar.gz holds either the pack folder (`my-board/0.wav`) or the files at the top of the archive (`0.wav`). one pack per archive, no extra files at the top level.

that means `zip -r my-board.zip my-board` and `zip -j my-board.zip my-board/*` both work.

`yap pack export <name>` writes the same shape with a `.yap` suffix: `pack.json` and the wavs at the top. the manifest carries the pack metadata. install it on a machine where that name is available.

## licensing

only audio you have the right to redistribute.

- you recorded it yourself: you own it, pick a license. CC0-1.0 is the easiest, CC-BY-4.0 if you want credit
- it came from a sample pack, a game, a film or a video: it is almost never redistributable. game rips, meme clips off youtube and "found it on the internet" are not. the pull request gets closed
- it came from someone else's free sample pack: follow that license, and say where the samples came from in `description` or `author`
- you are reusing another contributor's pack: keep their `license` and their `author`

the code is MIT. audio has its own terms. some shipped clips come from other projects and their license labels are under review. `yap import` and `yap record` write MIT by default. verify the original terms, author and attribution before sharing. the checker validates the license id only.

use one spdx id, exactly as written:

```
0BSD AGPL-3.0-only AGPL-3.0-or-later Apache-2.0 Artistic-2.0 BSD-2-Clause BSD-3-Clause
BSD-4-Clause C-UDA-1.0 CC-BY-1.0 CC-BY-2.0 CC-BY-2.5 CC-BY-3.0 CC-BY-4.0 CC-BY-NC-4.0
CC-BY-NC-ND-4.0 CC-BY-NC-SA-4.0 CC-BY-ND-4.0 CC-BY-SA-1.0 CC-BY-SA-2.0 CC-BY-SA-2.5
CC-BY-SA-3.0 CC-BY-SA-4.0 CC-PDDC CC0-1.0 CDLA-Permissive-2.0 EPL-2.0 GPL-2.0-only
GPL-2.0-or-later GPL-3.0-only GPL-3.0-or-later ISC LGPL-2.1-only LGPL-2.1-or-later
LGPL-3.0-only LGPL-3.0-or-later MIT MIT-0 MPL-2.0 ODC-By-1.0 ODbL-1.0 PDDL-1.0
Unlicense WTFPL Zlib
```

that list is short on purpose. if your license is missing, open an issue and say which one.

## where packs live

installed packs live in `~/.local/share/typing-sounds/<name>`, one folder per pack. an arch package install links shipped packs there on first run. the source instructions copy them there.

use `yap pack install <folder>` for a new pack. it validates the files, copies them in, writes a manifest and adds the pack to your list. dropping a folder in by hand does not register it.

`yap export` saves settings, the selected voice and custom pack manifests and wavs in one zip. it refuses to overwrite an existing file. this backup cannot be installed as one pack. a pack goes out with `yap pack export <name>`, which writes `<name>.yap`.

## the pull request

1. fork the repo on github and clone your fork
2. add `packages/<name>/` with `pack.json` and the wavs. the folder name is the pack name
3. run the checker from the repo root:

```
python3 tools/packcheck.py --strict packages/<name>
```

4. fix everything it prints, one line per problem, until it says `ok`
5. commit, push to your fork, open a pull request against `realcgcristi/yap` using the pack template. if the template does not show up, paste this into the body:

```
## pack

- name:
- title:
- author:
- license:
- where the audio comes from:
- clips:
- gain:
- keyed:

## checks

- [ ] python3 tools/packcheck.py --strict packages/<name> passes
- [ ] i have the right to redistribute every clip
- [ ] the pack plays after `yap pack install <folder>`
```

`yap pack submit <name>` does the whole pull request for you: it writes the full manifest, asks for a one line description when the pack has none, defaults the license to MIT, and opens the pr. `--dry-run` shows the title and the body without pushing anything.

reviewers run `python3 tools/packcheck.py --strict packages/<name>` on the branch and listen to the pack before merging. expect comments on gain, on a name that is already taken, and on where the audio came from.

sharing outside the repo is the same idea: `yap pack export my-board`, then `python3 tools/packcheck.py my-board.yap` if you want it looked at, then hand the file over. the checker looks at the bytes, so a folder, a `.yap`, a zip and a tar.gz all go through the same gate.

## what the checker rejects

- a missing manifest in strict mode, invalid json, a non-object manifest or unknown fields
- a name that is not lowercase letters, digits and hyphens, or is longer than 60 characters. matching the folder name is checked for the shipped packs and by review for the registry
- a license that is not one of the ids above, a version that is not semver, a gain outside 0.1 to 2.0
- no clips, more than 256 clips, gaps in the numbering, mixed names, extra files, subfolders, symlinks
- a clip that is stereo, 8 or 24 bit, not 22050 hz, under 110 frames, over 16384 frames, truncated, silent or hitting full scale
- a pack over 120 seconds of audio
- archives with absolute paths, `..` traversal, symlinks, hard links, more than 512 members or over 16 MB

it prints one problem per line, then a summary with the clip count, size, rms and peak, and exits 0 only when the pack is clean. `--json` gives a list of reports with a `problems` array for each path. `--strict` adds the required manifest fields and is the gate for `packages/`. ci runs `python3 tools/packcheck.py voices/*` and `python3 tools/packcheck.py --strict packages/*/` on every pr.
