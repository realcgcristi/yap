# yap

[![license](https://img.shields.io/badge/license-mit-6d5dfc?style=flat-square)](LICENSE)
[![aur](https://img.shields.io/badge/aur-yap--typing-1793d1?style=flat-square&logo=archlinux&logoColor=white)](https://aur.archlinux.org/packages/yap-typing)
[![build](https://github.com/realcgcristi/yap/actions/workflows/ci.yml/badge.svg)](https://github.com/realcgcristi/yap/actions/workflows/ci.yml)
[![platform](https://img.shields.io/badge/linux-only-6d5dfc?style=flat-square&logo=linux&logoColor=white)](https://github.com/realcgcristi/yap)
[![made in romania](https://img.shields.io/badge/made_in-romania-002b7f?style=flat-square)](https://github.com/realcgcristi)

yap plays a sound for every key you press.

switch thocks, animal crossing bleeps, a typewriter, minecraft eating noises, a dial tone for your numbers row. 224 packs, one sound per key press, mixed into a single pipewire stream so the sound lands a few milliseconds after the key instead of a few hundred.

it started as "i want the animal crossing voice while i type" and turned into a whole thing: a live typing test, per-app sounds, a recorder that turns your own keyboard into a pack, and packs you can send to other people.

## what works

- 224 packs. cherry mx reds and blues, gateron, topre, buckling spring, real boards like the wooting and the aula f75, plus voices and meme sounds
- live typing test with wpm, accuracy, search and a sound browser, that's `yap test`
- record your own board with a mic and use it right away, `yap record <name>`
- per key bindings, per app sounds, volume, pitch, key release sounds, layering two packs together
- listens to every keyboard at once, and one board can get its own pack, `yap device`
- goes quiet while your sink is muted or you're in a call, `yap quiet on`
- lifetime keystrokes and best wpm, with a bar graph per day, `yap stats --graph`
- mouse clicks and scroll ticks as a separate pack, off until you ask for it, `yap mouse on`
- master volume, pitch and quiet land without restarting anything, so no gap in the sound. a per pack volume restarts the player once
- letter sounds follow your keyboard layout, so azerty and qwertz get the right letters, `yap layout`
- packs are one file you can hand to a friend, and one command sends yours upstream, `yap pack`
- a qt picker with search and a tray icon, plus a plasma widget, if you want a window instead of a terminal
- a service that survives unplugging the board, resume, and a usb port change, and that runs sandboxed with no network at all
- everything stays local. no account, no telemetry, no network calls in the background

## install

arch, cachyos, endeavour, manjaro:

```
yay -S yap-typing
yay -S yap-typing-qt     # optional, the qt picker and the plasma widget
```

the widget is a plasma 6 applet that ships in `yap-typing-qt`, see [plasmoid/README.md](plasmoid/README.md) for the two lines that add it to your panel.

it needs to read your keyboard device. the short way, no logout:

```
yap setup
```

or pick one of these:

```
sudo usermod -aG input $USER      # then log out and back in
```

or opt in to the udev rule that ships in `/usr/share/yap`, no logout needed:

```
sudo cp /usr/share/yap/60-yap-typing.rules /etc/udev/rules.d/
sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=input
```

then start it, `yap test` first so the data folder exists before the service wants it:

```
yap test
systemctl --user enable --now typing-sounds
```

from source, if you'd rather:

```
git clone https://github.com/realcgcristi/yap
cd yap
cc -O2 typing.c -o typing $(pkg-config --cflags --libs libpipewire-0.3 sndfile) -lm
install -Dm755 yap ~/.local/bin/yap
install -d ~/.local/share/typing-sounds
cp typing ~/.local/share/typing-sounds/typing
cp -r voices/* ~/.local/share/typing-sounds/
```

then drop `systemd/typing-sounds.service` into `~/.config/systemd/user/`, `systemctl --user daemon-reload` and enable it the same way.

## usage

```
yap                    pick a sound
yap test               try one out, live typing included
yap preview red        hear a pack without switching to it
yap record <name>      record your own keyboard
yap delete <name>      drop a pack you recorded or installed
yap list               the packs people actually pick
yap list variants      the other 141 recordings, keycaps and travel boards
yap device             the keyboards it can see, and which pack each one has
yap device 2 blue      that specific board gets its own pack
yap device auto        forget the per board packs, all boards follow the focused pack
yap quiet on|off       silence while muted or on a call
yap stats              lifetime keystrokes and best wpm
yap stats --graph      the same thing as bars, one per day, last three weeks
yap volume 70          master volume, live, nothing restarts
yap volume red 40      one pack quieter than the rest
yap pitch 1.2          pitch it up
yap mix red 70 cat 30  two packs at once
yap release on         sounds when you let go too
yap app konsole red    different sound per app
yap bind enter boom    different sound per key
yap fav / random       keep one around, or roll the dice
yap import <folder>    bring your own wavs
yap export             zip your settings and packs
yap pack list          every pack you have, and where it came from
yap pack export red    one .yap file you can send to someone
yap pack install x.yap folder, zip, tar.gz or a link
yap pack submit mine   opens a pull request with your pack
yap mouse on           clicks and wheel ticks, off by default
yap layout fr          tell it your layout instead of guessing
yap ui                 the qt picker, same thing as the tray icon
yap doctor             check why it is not making noise
yap setup              let your session read the keyboard, no logout, no group
yap bench              key to sound latency, p50 and p99, your own numbers
```

in `yap test`: `↑↓` adjust speed, `l` live typing, `/` search, `tab` browser, `f` favorite, `r` random, `1`-`4` speed presets, `+`/`-` preview volume, `enter` pick it, `esc` out.

## packs

a pack is a folder of 22050 hz mono wavs plus a `pack.json` with the title, the author and a license. that is it. no format to learn.

```
yap pack export red          # red.yap, a zip with a bow on it
yap pack install red.yap     # or a url, a folder, a zip, a tar.gz
yap pack check red.yap       # look before you install, takes a path
yap preview red              # and this one takes a pack name
yap pack submit mine         # needs gh, opens the pr for you
```

the registry is the `packages/` folder in this repo. one folder per pack, `packages/<name>/`, and a pull request adds it. `yap pack submit` shows you the title and the body first, lets you edit them, and only then does the clone, the branch, the commit, the push and the `gh pr create`. nothing leaves your machine before you say yes.

[PACKS.md](PACKS.md) has the rules, `tools/packcheck.py` enforces them.

if `yap doctor` says packs are missing on a package install, reinstall it, `yay -S yap-typing` or `sudo pacman -S yap-typing`. `yap update` is not the fix there: pacman owns `/usr/share/yap/voices`, bare `yap update` refuses on a packaged install, and even `yap update <source folder>` only rebuilds the engine and the cli, it never puts packs back. until then, `yap list` shows the packs you still have, and any of those plays.

## how it works

- a small c engine reads `/dev/input` directly, so it sees every key no matter which window has focus
- it opens every readable keyboard, remembers each one by vendor, product and serial, and rescans every 5 seconds, or every 3 while one is missing, so an unplug does not kill it and a replug comes back on its own
- one pipewire playback stream stays open and the engine mixes the clips itself. no process per keypress, no player startup cost
- the python cli is just the front end: it writes settings, picks packs, and talks to the engine over stdin
- live changes go through a fifo in the data folder, which is why `yap volume` does not restart the engine
- clips are plain 22050 hz mono wav, so a pack is just a folder with `0.wav`, `1.wav` and so on
- every pack is levelled to the same loudness on load, up to 12 db either way, under a peak ceiling, so switching packs does not jump. the spread across the 224 shipped packs was 15 db before that
- on one laptop, key to render is p50 1.6 ms and p99 4.4 ms, with whatever pipewire hands out on top. `yap bench` prints your own
- per-app sounds use a kwin script, which is why that part is plasma only

## privacy

yap reads raw key events, which means it can see anything you type, the same way a keylogger would. that is the whole trick and there is no way around it.

it does not record what you type. what it writes down is how many keys you pressed (`count`, `count.day`, `count.days`), your settings, and while per app sounds are on, a kwin script that maps app ids to packs. no history, no content, no window titles kept. no history, no content, no network calls from the player, no telemetry. the cli reaches the network only when you ask it to, for `yap pack install <url>` and `yap pack submit`. read the source if you want, it is two files.

the player runs sandboxed: no network namespace, no capabilities, no write access outside its own folder. `systemd-analyze security --user typing-sounds` says 2.9 ok. [SECURITY.md](SECURITY.md) has the threat model and three commands to check it yourself.

`yap import` does hand your audio files to ffmpeg, so don't run it on files from someone you don't trust.

## rough edges

- linux only. evdev and pipewire, no windows or mac version
- letter sounds follow the layout you tell it, or the one kde reports. a layout it cannot map falls back to random letters
- the packs are synthesized, not recordings of every real board. they're tuned to feel like the switch, not to be a sample library
- per-app sounds need plasma 6
- no man page yet, `yap help` is the manual
- the qt picker and the plasma widget need qt6. the cli does not
- mouse sounds need a readable mouse device, same deal as the keyboard

## contributing

issues and prs are welcome. if a pack sounds wrong or you have a better one, send it.

if you record your board and want it in the repo, run `yap pack check` on it, then `yap pack submit <name>` and let it open the pull request. or do it by hand, one folder under `packages/`. either way [PACKS.md](PACKS.md) is the spec.

## license

mit, see [LICENSE](LICENSE). the sounds in `voices/` are generated and covered by the same license.
