# contributing

the engine is c and the cli is python. if you can read c or python you can work here. keep it small and keep it quiet, that is the design.

## build from source

arch and friends:

```
sudo pacman -S --needed base-devel pipewire libsndfile python libxkbcommon qt6-base ffmpeg linux-api-headers
```

for a source install, start from the repo root. skip these install steps if you already use the arch package, since a local engine and user unit take priority.

```
cc -O2 typing.c -o typing $(pkg-config --cflags --libs libpipewire-0.3 sndfile) -lm
install -Dm755 yap ~/.local/bin/yap
export PATH="$HOME/.local/bin:$PATH"
install -d ~/.local/share/typing-sounds
install -m755 typing ~/.local/share/typing-sounds/
install -m644 typing.c ~/.local/share/typing-sounds/
cp -r voices/* ~/.local/share/typing-sounds/
install -Dm644 systemd/typing-sounds.service ~/.config/systemd/user/typing-sounds.service
systemctl --user daemon-reload
./yap setup
systemctl --user enable --now typing-sounds
```

the engine reads `/dev/input` directly. `./yap setup` checks keyboard access and can use sudo to install the udev rule from the checkout.

the unit is sandboxed: no capabilities, no network, a read only home, and only the data folder writable. `SECURITY.md` has the threat model and the commands to check it yourself, so read that before you loosen a line.

the engine opens up to 16 readable keyboards and rescans every 3 to 5 seconds, so an unplug does not kill it and a replug comes back on its own. `yap device <n> <pack>` gives one board its own pack, by id like `0001:0001` or `0001:0001:SERIAL`.

master volume and pitch reach the running engine over the fifo at `$YAP_HOME/control`. toggling quiet mode restarts the player. a setting with no frame there still restarts the service, so keep those rare.

`yap --version` should answer and `yap doctor` should print ok on every line once that is done.

## checks

run these before a pr. ci runs the same ones.

```
cc -O2 -Wall -Wextra -Werror typing.c -o /tmp/typing $(pkg-config --cflags --libs libpipewire-0.3 sndfile) -lm
make -C ui
python3 -m py_compile yap tools/check.py tools/packcheck.py tools/version.py
python3 tools/version.py
python3 tools/check.py
python3 -m unittest discover -s tests -v
```

compiler warnings are errors here. if `-Werror` yells, fix the warning, do not drop the flag.

the tests run the real cli against a throwaway `YAP_HOME`, so they never touch your own packs or the running service. if you change a command, add a test for the new output.

every pack carries a `pack.json`, the shipped ones under `voices/` too, and ci runs both gates:

```
python3 tools/packcheck.py voices/*
python3 tools/packcheck.py --strict packages/*/
```

for one pack, point the same command at `voices/<name>` or `packages/<name>`. `--strict` wants the full manifest, so name, title, author, license, description and version. sounds are still a listening test, so say what you listened to in the pr.

## commands

the cli is one python file and `yap help` is the short version. these are the ones worth knowing as a contributor:

- `yap --version` prints `yap 0.5.0`, and `tools/version.py` fails ci when the cli, the PKGBUILD, the .SRCINFO or the plasmoid metadata disagree
- `yap doctor --json` is `yap doctor` as one object, with `ok`, `missing` and a detail and a fix per check, and it exits 1 when a check fails
- `yap device` lists the boards, `yap device <n> <pack>` binds a pack to one board by id, `0001:0001` or `0001:0001:SERIAL`
- `yap layout [code [variant]]` prints the layout it is using, or pins one
- `yap mouse on|off` and `yap mouse device <path>` for the click pack
- `yap stats --graph` draws a bar per day for the last three weeks, `yap stats --json` is the same numbers as an object
- `yap preview <name>` plays a pack without switching to it

if you add an option, teach `yap --complete` about it, and add the matching branch to the three thin shell wrappers: `completions/_yap`, `completions/yap.fish`, `completions/yap.bash`. they ask `yap --complete` on every tab, so there is no cache file to refresh and nothing to regenerate.

## no comments

no comments, anywhere. no `#`, no `//`, no `/* */`, no docstrings. c, python, yml, all of it.

if a line needs a comment the name is bad or the line does too much. rename it, split it, make the function smaller. a future reader has the code, what they do not have is your comment staying true.

delete dead code, do not comment it out and leave it.

## packs

a pack is a folder in `voices/<name>/`, a `pack.json` and the wavs next to it. nothing else.

```
{
  "name": "gat-oil-brass",
  "title": "Gateron oil king on brass",
  "author": "your name",
  "license": "CC0-1.0",
  "description": "one line about the sound",
  "version": "1.0.0"
}
```

`name` has to match the folder, `version` is semver, and `license` is an spdx id from the list packcheck takes. `CC0-1.0` is the easy one for your own recordings, `CC-BY-4.0` if you want your name kept on it. `gain` and `keyed` are optional.

- 22050 hz mono 16 bit wav
- `0.wav` through the last clip, no gaps in the numbering, 1 to 256 clips
- clips sit in the pack folder, no subfolders and no symlinks
- one sound per key press. no music, no loops, no jokes longer than the key press
- trim the silence off the front, the sound has to land right after the key
- keep clips between 110 and 16384 frames so the whole sound fits in the player
- lowercase letters, digits and dashes for the folder name, `gat-oil-brass` not `Gat Oil Brass`
- keep the pack at 120 seconds of audio or less in total, that is the cap the checker enforces
- if the board is not yours, say whose it is and that they are fine with it

keyed packs take 26 or 29 clips. `animalese` uses the 26-letter naming option, `a.wav` to `z.wav`, with `"keyed": true`.

`voices/mouse` is the mouse click pack. it ships off by default: `yap mouse on` turns it on, `yap mouse off` puts it back, `yap mouse device <path>` picks the mouse.

the flow is: folder ready, `python3 tools/packcheck.py voices/<name>` prints ok, one pr with the folder. one pack per pr, it makes the check easy to trust.

a pack you want to share with everyone goes under `packages/<name>/` instead, with the full manifest, and `python3 tools/packcheck.py --strict packages/<name>` has to pass. `yap pack submit <name>` writes the full manifest, asks for a one line description when the pack has none, defaults the license to MIT, and opens the pr.

## commits

one line, short, lowercase, what it does:

```
add gat-oil-brass pack
fix device pick when two boards share a name
```

no trailers. no signed-off-by, no co-authored-by, no generated-with. no body explaining the diff either, the diff is the diff. if it needs a paragraph it is two commits.

## security

do not open a public issue for this. yap reads raw key events, so a hole in that path is a keylogger, and it gets a quiet fix and a release note.

open a private advisory instead:

https://github.com/realcgcristi/yap/security/advisories/new

say what you got, how you got it, and what version. i will answer there and credit you when the fix ships, unless you say no.
