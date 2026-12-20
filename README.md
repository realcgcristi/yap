<h1 align="center"><img src=".github/art/yap.webp" alt="yap" width="100%"></h1>

<p align="center">
  <a href="#install"><img alt="linux" src=".github/art/linux.svg"></a>
  <a href="#packs"><img alt="224 packs" src=".github/art/packs.svg"></a>
  <a href="LICENSE"><img alt="MIT code" src=".github/art/mit.svg"></a>
  <a href="https://github.com/realcgcristi"><img alt="made in romania" src=".github/art/romania.svg"></a>
</p>

<p align="center">
  <a href="#install">install</a> ·
  <a href="#usage">usage</a> ·
  <a href="#packs">packs</a> ·
  <a href="#privacy">privacy</a> ·
  <a href="https://github.com/realcgcristi/yap/actions/workflows/ci.yml">ci</a>
</p>

yap plays a sound for every key you press.

switch thocks, animal crossing bleeps, a typewriter, minecraft eating noises, a dial tone for your numbers row. 224 packs, one sound per key press, mixed into a single pipewire stream.

it started as "i want the animal crossing voice while i type" and turned into a whole thing: a live typing test, per-app sounds, a recorder that turns your own keyboard into a pack, and packs you can send to other people.

[![yap test with animalese. i ran top. i was not on the list.](.github/art/test.svg)](.github/art/demo.mp3)

**[hear the same line five ways](.github/art/demo.mp3)** · 22 seconds · animalese, wallhack-k-001, villager, gateron red, typewriter

## what works

- 224 packs. cherry mx reds and blues, gateron, topre, buckling spring, real boards like the wooting and the aula f75, plus voices and meme sounds
- live typing test with wpm, accuracy, search and a sound browser, that's `yap test`
- record your own board with a mic and use it right away, `yap record <name>`
- per key bindings, per app sounds, volume, pitch, key release sounds, layering up to four packs together
- listens to up to 16 readable keyboards at once, and one board can get its own pack, `yap device`
- goes quiet while your sink is muted or audio capture is active, `yap quiet on` (needs pactl and python-gobject)
- lifetime keystrokes and best wpm, with a bar graph per day, `yap stats --graph`
- mouse clicks and scroll ticks as a separate pack, off until you ask for it, `yap mouse on`
- master volume and pitch change live. changing a pack volume or toggling quiet mode restarts the player once
- letter sounds follow your keyboard layout, so azerty and qwertz get the right letters, `yap layout`
- packs are one file you can hand to a friend, and `yap pack submit <name>` opens a pull request after confirmation
- a qt picker with search and a tray icon, plus a plasma widget, if you want a window instead of a terminal
- a service that survives unplugging the board, resume, and a usb port change, and that runs sandboxed with no network at all
- everything stays local. no account, no telemetry, no network calls in the background

## install

on x86_64 arch, cachyos, endeavour or manjaro, use the recipe from github with git and base-devel installed. no aur account or helper needed.

```
git clone https://github.com/realcgcristi/yap
cd yap/packaging/aur
makepkg -si
```

this builds both packages from the matching github release and verifies the archive against the recipe. the qt package includes the picker and the [plasma widget](plasmoid/README.md). the command conflicts with the yap prolog compiler. check pacman's prompt before replacing anything.

from source on linux, with git, python 3.10+, a c compiler, pkg-config, linux input headers, pipewire and libsndfile development files, and a systemd user session

```
git clone https://github.com/realcgcristi/yap
cd yap
cc -O2 typing.c -o typing $(pkg-config --cflags --libs libpipewire-0.3 sndfile) -lm
install -Dm755 yap ~/.local/bin/yap
export PATH="$HOME/.local/bin:$PATH"
install -d ~/.local/share/typing-sounds
install -m755 typing ~/.local/share/typing-sounds/
install -m644 typing.c ~/.local/share/typing-sounds/
cp -r voices/* ~/.local/share/typing-sounds/
install -Dm644 systemd/typing-sounds.service ~/.config/systemd/user/typing-sounds.service
```

keep `~/.local/bin` in your path after logging back in. for the optional picker install qt6 widgets, make and a c++ compiler, then run `make -C ui install PREFIX="$HOME/.local"`.

use one install method per account. the local engine and user service take priority over the packaged ones.

for either install, give yap keyboard access and start it at login. for a source install run `./yap setup` from the checkout in place of `yap setup` so it can find the udev rule.

```
yap setup
systemctl --user daemon-reload
yap test
systemctl --user enable --now typing-sounds
```

`yap setup` can ask for sudo to install a keyboard udev rule. in the test, press enter twice to use a sound. run `yap doctor` to check the service, automatic restart count and optional tools.

## updates

`yap update --check` or the picker's check for updates button asks github for the latest stable version. nothing runs in the background.

- arch packages, run `git pull --ff-only` in the checkout and repeat `makepkg -si` in `packaging/aur` for the new version. restart a running player with `systemctl --user restart typing-sounds`.
- source installs, `yap update --latest` asks before downloading, verifies the archive against github's sha256 digest and rebuilds the cli, engine and any adjacent picker. reopen the picker after updating. packs and settings stay in place.
- `yap update` rebuilds the saved engine locally. `yap update <dir>` uses local sources and checks their `SHA256SUMS` when present. only use a directory you trust. a checksum in the same folder can catch corruption but cannot prove who wrote the code.

## usage

```
yap                    list sounds and commands
yap test               try one out, live typing included
yap preview red        hear a pack without switching to it
yap record <name>      record your own keyboard
yap delete <name>      drop a pack you recorded or installed
yap list               the main packs
yap list variants      show switch variants, keycaps and travel boards
yap device             the keyboards it can see, and which pack each one has
yap device 2 blue      that specific board gets its own pack
yap device auto        forget the per board packs, all boards follow the focused pack
yap quiet on           silence while muted or recording audio
yap stats              lifetime keystrokes and best wpm
yap stats --graph      the same thing as bars, one per day, last three weeks
yap volume 70          master volume, live, nothing restarts
yap volume red 40      one pack quieter than the rest
yap pitch 1.2          pitch it up
yap mix red 70 cat 30  two packs at once
yap release on         sounds when you let go too
yap app konsole red    different sound per app
yap bind enter boom    different sound per key
yap fav red            toggle a favorite
yap random             pick a random sound
yap import <folder>    bring your own wavs
yap export             zip settings, selection and custom packs
yap pack list          every pack you have, and where it came from
yap pack export mine   export a custom pack to mine.yap
yap pack install x.yap folder, zip, tar.gz or a link
yap pack submit mine   opens a pull request with your pack via git and gh
yap mouse on           clicks and wheel ticks, off by default
yap layout fr          tell it your layout instead of guessing
yap ui                 the qt picker, same thing as the tray icon
yap doctor             check why it is not making noise
yap setup              check keyboard access and offer a udev rule
yap bench              key to render latency, p50 and p99
```

in `yap test`: `↑↓` adjust speed, `l` live typing, `/` search, `tab` browser, `f` favorite (`ctrl-f` while searching or browsing), `r` random, `1`-`4` speed presets, `+`/`-` preview volume, `enter` twice to pick it, `esc` out.

## packs

a pack is a folder of 22050 hz mono wavs plus a `pack.json` with the title, the author and a license. that is it. no format to learn.

```
yap pack check mine.yap      # check a pack someone sent you
yap pack install mine.yap    # or a url, a folder, a zip, a tar.gz
yap preview mine             # use the installed pack name
yap pack export mine copy.yap
yap pack submit mine --dry-run
```

installing a pack with a name you already have fails, including shipped names like `red`.

the registry is the `packages/` folder in this repo. one folder per pack, `packages/<name>/`, and a pull request adds it. `yap pack submit` shows you the title and the body first, lets you edit them, and only then does the clone, the branch, the commit, the push and the `gh pr create`. nothing leaves your machine before you say yes.

[PACKS.md](PACKS.md) has the rules, `tools/packcheck.py` enforces them.

if `yap doctor` says packs are missing on a package install, reinstall the package. pacman owns `/usr/share/yap/voices`. use `yap pack list` to check clip counts.

## how it works

- a small c engine reads `/dev/input` directly, so it sees every key no matter which window has focus
- it opens up to 16 readable keyboards, remembers each one by vendor, product and serial when available, and rescans every 3 to 5 seconds, so an unplug does not kill it and a replug comes back on its own
- one pipewire playback stream stays open and the engine mixes the clips itself. no process per keypress, no player startup cost
- the python cli is just the front end: it writes settings, picks packs, and talks to the engine over stdin
- master volume and pitch use a fifo in the data folder. if that pipe is unavailable, the cli restarts the running service to apply the change
- clips are plain 22050 hz mono wav, so a pack is just a folder with `0.wav`, `1.wav` and so on
- every pack is levelled to the same loudness on load, up to 12 db either way, under a peak ceiling, so switching packs does not jump. the spread across the 224 shipped packs was 15 db before that
- on one laptop, key to render is p50 1.6 ms and p99 4.4 ms, with whatever pipewire hands out on top. `yap bench` prints your own
- per-app sounds use a kwin script, which is why that part is plasma only

## privacy

yap reads raw key events, which means it can see anything you type, the same way a keylogger would. that is the whole trick and there is no way around it.

it does not record what you type. what it writes down is how many keys you pressed (`count`, `count.day`, `count.days`), your settings, and while per app sounds are on, a kwin script that maps app ids to packs. no typed text, no window titles, no network calls from the player, no telemetry. the cli reaches the network only when you ask it to, for pack downloads, submissions and explicit github update checks or downloads. read the source if you want, the core is in [yap](yap) and [typing.c](typing.c).

the supplied service isolates the player in a private network namespace, restricts sockets to unix and drops capabilities. `systemd-analyze security --user typing-sounds` says 2.9 ok. [SECURITY.md](SECURITY.md) has the threat model and three commands to check it yourself.

`yap import` does hand your audio files to ffmpeg, so don't run it on files from someone you don't trust.

## rough edges

- linux only. evdev and pipewire, no windows or mac version
- letter sounds follow the layout you tell it, or the one kde reports. unmapped keys fall back to physical us letter positions or a random letter
- some packs are different takes from the same keyboard. the pack count includes those variations
- per-app sounds need plasma 6, python-dbus and python-gobject. if kwin starts late or restarts, yap plays your usual pack until it reconnects
- no man page yet, `yap help` is the manual
- the qt picker and the plasma widget need qt6. the cli does not
- mouse sounds need a readable mouse device, same deal as the keyboard

## contributing

issues and prs are welcome. if a pack sounds wrong or you have a better one, send it.

if you record your board and want it in the repo, run `yap pack check ~/.local/share/typing-sounds/mine` for a pack named `mine`, then `yap pack submit <name>` and let it open the pull request. or do it by hand, one folder under `packages/`. either way [PACKS.md](PACKS.md) is the spec.

## license

the code is MIT, see [LICENSE](LICENSE). the audio includes third-party recordings. some clip sources and license labels are still under review. check the original terms before sharing a pack.

<p align="center">
  <img src=".github/art/esc.webp" alt="the goose asleep on the escape key" width="190"><br>
  <sub>yap off</sub>
</p>
