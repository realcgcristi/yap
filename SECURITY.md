# security

yap plays a sound when you press a key. to do that it reads raw keyboard events, the same stream a keylogger reads. so the question is not whether it can see what you type, it can, the question is what it keeps and what it can reach when something in it breaks.

this file is the answer, plus the commands to check me on it.

## what yap reads

- up to 16 readable keyboard event nodes, read only. the player walks `/dev/input/event*`, keeps the ones that report `a`, `b`, `space` and `enter`, and watches all of them at once. it rescans every three to five seconds. disconnected devices free their slots so another keyboard can reuse the same event path.
- optionally one mouse node, off by default. `yap mouse on` enables one mouse. auto mode looks for readable `*-event-mouse` nodes in `/dev/input/by-path` then `/dev/input/by-id` and retries after a disconnect. the player receives the event stream and uses three buttons and the wheel direction.
- device labels from sysfs: the name, and `vendor:product` plus the serial when the kernel exposes one. that is what `yap device` lists.
- never `/dev/uinput`. there is no code that opens or creates one, nothing injects keys, and event nodes are only ever opened `O_RDONLY`.
- never the tty. the player opens no terminal and reads no stdin from you. the commands you run by hand do read what you type into them, the way any command does.
- never the clipboard. no clipboard library is linked, nothing calls `wl-paste` or `xclip`, and there is no code for it in the repo.
- never window titles. per app sounds use a kwin script that matches the window's resource class or desktop file name locally. it sends the selected pack number over dbus and the cli passes that number to the player on stdin. this part is plasma only because it needs kwin scripting.

the input callback passes key codes, pack selections and timing to the audio callback in memory. up to 64 events can be waiting. each audio block clears the pending events it reads and uses at most the newest 16, dropping events 30 ms old or older. the player does not build text or save a key history.

## what it stores

all of it is under `$YAP_HOME`, which is `~/.local/share/typing-sounds` unless you move it.

- `settings.json`: volume, pitch, key and app bindings, mix, favorites, the keyboard you picked, and the `vendor:product` and optional serial of boards you set a pack for. no keystroke history or window titles.
- `settings.lock` stays in the data folder. it holds no data and coordinates concurrent saves.
- `voice`: one line, `YAP_MODE=red`, which pack is active.
- `count`: one number, how many keys you have pressed in total. pending counts are flushed every 16 presses, on periodic rescans and on clean shutdown.
- `count.day`: today's date and today's number.
- `count.days`: one line per past day, date and number, appended when the date rolls over. this is what `yap stats --graph` draws.
- `control`: a named pipe. live volume and pitch changes go in while the player runs. the player reads bytes from it and interprets them, it never executes anything from it. yap creates it mode 600 when it is not there, and the unit's umask does the same for anything else it writes. a `control` file that already exists is used as it is, yap never re-checks or fixes its mode, so read the 600 as a promise about the file yap makes, not about one you or an older install left behind.
- pack folders: the wavs and `pack.json` for what you recorded or installed. on an arch package install the 224 shipped packs and the `mouse` folder link to `/usr/share/yap/voices`. source installs copy the folders.

a source install also keeps the engine binary `typing` and its source `typing.c` in that folder. that is code, not a record of you. no log file, no record of what you typed, no cache of it, with one exception you switch on yourself: `yap bench` writes per keystroke timing lines to a 600 temp file in `$TMPDIR` and deletes it when it prints the numbers. `yap stats` also keeps the best and last wpm it measured in `settings.json`, which is a number about how fast you type, so it travels with an export. one generated file shows up if you use per app sounds, `focus.js`, the kwin script yap writes with your app rules in it. it holds app ids, not titles.

`yap export` writes settings, the selected voice, and custom pack manifests and wavs to a zip. it refuses to overwrite an existing file. check the contents before sharing, especially app ids, device ids and recordings.

none of it is encrypted. `settings.json` is written through a private temp file with mode 600 before it is renamed into place, and the unit's umask 077 covers `count`, `count.day` and `count.days` when the service writes them. a hand run of `yap --play` gets your own umask instead.

## what leaves the machine

nothing, unless you ask.

the player has no network code at all. no telemetry, no update check, no dns, no crash report. the unit it runs in cannot open an internet socket even if that changed (see below).

the cli uses the network only on request.

- `yap update --check` and the picker update button ask github for the latest release. `yap update --latest` on a source install asks before downloading code. it compares the archive to the sha256 digest from github before building. this trusts the github release and its publisher.
- `yap pack install <url>` fetches one http or https link. it refuses a link that does not end in `.yap`, `.zip`, `.tar`, `.tgz` or `.gz`, stops at 16 mb, unpacks into a temp folder, and validates before anything lands in your packs folder.
- `yap pack submit <name>` clones the registry, forks it with `gh`, pushes a branch and opens a pull request. it prints the title and the body, asks `[enter] open the pr [e] edit [n] cancel`, and only touches the network after you press enter. `--dry-run` stops before contacting github. it can read your local git author name.

everything else is local: `yap record` uses your mic through `pw-record` or `parecord`, `yap quiet` talks to `pactl` over its unix socket, `yap layout` reads kde layout settings or queries `setxkbmap`, `yap update` compiles `typing.c` on your machine, `yap import` hands your files to ffmpeg. none of that is a network call.

## the sandbox

the player runs from `systemd/typing-sounds.service`. this is the `[Service]` block as it ships in 0.5.0:

```
[Service]
ExecStart=%h/.local/bin/yap --play
Environment=YAP_HOME=%h/.local/share/typing-sounds
Restart=on-failure
RestartSec=3
NoNewPrivileges=yes
PrivateTmp=yes
PrivateNetwork=yes
PrivateDevices=no
ProtectSystem=strict
ProtectHome=read-only
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
ReadWritePaths=-%h/.local/share/typing-sounds
MemoryMax=256M
DeviceAllow=char-input r
RestrictAddressFamilies=AF_UNIX
RestrictNamespaces=yes
RestrictSUIDSGID=yes
LockPersonality=yes
SystemCallArchitectures=native
CapabilityBoundingSet=
AmbientCapabilities=
UMask=0077
```

what each line buys:

- `ExecStart`: the only thing that starts. the arch package ships the same file with this rewritten to `/usr/bin/yap`.
- `Environment`: the state folder, and the one folder the service may write.
- `Restart`, `RestartSec`: supervision, not security. it waits three seconds before retrying so a pipewire outage can outlast the default start limit.
- `NoNewPrivileges`: the process can never gain privileges from a setuid file or a file capability. one way only.
- `PrivateTmp`: its own `/tmp` and `/var/tmp`, so its temp files are not yours and yours are not its.
- `PrivateNetwork`: its own network namespace with only a loopback interface.
- `PrivateDevices=no`: deliberately off. it would replace `/dev` with a stub without `/dev/input`, and reading keyboards is the whole job.
- `ProtectSystem=strict`: the entire filesystem read only, except the paths reopened below.
- `ProtectHome=read-only`: your home is readable, not writable, again except the one path below.
- `ProtectKernelTunables`: cannot write `/proc/sys` or `/sys`.
- `ProtectKernelModules`: cannot load or read kernel modules.
- `ProtectKernelLogs`: cannot read or write the kernel log buffer.
- `ProtectControlGroups`: cannot edit the cgroup tree it sits in.
- `ProtectClock`: cannot set the system or hardware clock.
- `ProtectHostname`: cannot change the hostname or domain name.
- `ReadWritePaths`: the exception to the two read only lines, and only `~/.local/share/typing-sounds`.
- `MemoryMax`: 256 mb cap, so a runaway loop dies instead of eating the desk.
- `DeviceAllow=char-input r`: names the input character devices as read only. see the note below, as written it has no teeth.
- `RestrictAddressFamilies=AF_UNIX`: unix sockets only. `AF_INET`, `AF_INET6`, `AF_NETLINK` and `AF_PACKET` calls fail. pipewire is a unix socket, so audio still works.
- `RestrictNamespaces`: cannot create any kind of namespace.
- `RestrictSUIDSGID`: cannot create setuid or setgid files, so it cannot plant one for later.
- `LockPersonality`: cannot switch the execution personality, which closes the 32 bit interpreter tricks.
one line is deliberately absent: `MemoryDenyWriteExecute`. quiet mode and per app sounds hand python callbacks to glib, and older libffi builds need writable and executable memory for those, so the unit leaves it off instead of breaking those modes.
- `SystemCallArchitectures=native`: only native syscalls, no 32 bit entry points.
- `CapabilityBoundingSet=` and `AmbientCapabilities=`: empty, so zero root powers, not even `CAP_DAC_READ_SEARCH`.
- `UMask=0077`: files it creates are 0600, which is why your `count` files are yours alone.

before this hardening `systemd-analyze security --user typing-sounds` gave `8.6 EXPOSED`, after it gives `2.9 OK`. i re-checked the 2.9 against the file in this repo, offline, without touching a running session:

```
systemd-analyze security --offline=yes --user systemd/typing-sounds.service
```

that prints `2.9 OK` at the end on systemd 262.2. the 8.6 is from the live run before the hardening, so it is a before and after on the same machine, not something you can replay from this tree. for scale: copy the file, delete every hardening line, and the same offline run says `9.2 UNSAFE`, which is what a player like this looks like with no work done.

three things in that list cost points on purpose:

- `PrivateDevices=no`: without it the engine cannot see a keyboard. 0.2.
- `RestrictAddressFamilies=AF_UNIX`: unix sockets have to stay open for pipewire. 0.1.
- `ProtectHome=read-only`: the engine and its packs live under your home. 0.1.

and one line buys nothing yet: `DeviceAllow=char-input r` only takes effect together with `DevicePolicy=closed`, which this unit does not set. the analyzer says `service has no device ACL` and charges 0.2 for it. add `DevicePolicy=closed` to a copy and the same run reports `a device ACL with some special devices: char-rtc:r char-input:r`. i left the line in as the statement of intent and i have not changed the unit here, this file only describes it.

the rest of the 2.9 is: no system call filter yet, so seccomp costs the largest part, plus `PrivateUsers`, `ProtectProc`, `ProcSubset`, `KeyringMode`, `IPAddressDeny`, `RestrictRealtime` and `RootDirectory`. none of those is a network path. the network is closed twice over, by `PrivateNetwork` and by `RestrictAddressFamilies`.

what the sandbox does not do: it does not stop the engine from reading keys, that is its job, and it does not save you if the binary itself is replaced. it sits under your uid, in your input group or with your udev rule, and a program you run can always do what you can do. the point is that a bug in playback cannot be turned into a phone home.

## three proofs

copy, paste, look at the output.

1. the score, on the unit systemd actually loaded:

```
systemd-analyze security --user typing-sounds
```

the last line is the number, `2.9 OK` on 0.5.0 with the hardening above. if yours is worse, the lines marked with a cross at the top tell you which setting is missing. the offline variant above works without a session if you just want to score the file.

2. the sandbox is really applied, not just written down:

```
systemctl --user show typing-sounds -p PrivateNetwork -p RestrictAddressFamilies
```

look for both settings in the output.

```
PrivateNetwork=yes
RestrictAddressFamilies=AF_UNIX
```

if `PrivateNetwork` says no, you are looking at a different unit than the one in this repo. `systemctl --user cat typing-sounds` shows what got loaded, drop-ins included, and `pacman -Q yap-typing` shows which version shipped it.

3. nothing goes out while you type:

```
pid=$(pgrep -x typing)
ps -o pid,args -p "$pid"
sudo strace -f -e trace=socket,connect -p "$pid" -o /tmp/yap-sockets.txt
```

leave that running, type a sentence, then ctrl-c. now:

```
grep -E 'AF_INET|AF_INET6' /tmp/yap-sockets.txt
```

you want no output. `ps` is there to prove the pid is the player and not something else called typing: the player's argv is the pack list, `typing <how many packs> <pack>:<clips>:<gain>:<keyed>:<bound keys>`, so it is easy to recognise. the trace file may hold pipewire's unix socket lines if the player started while you were attached, and that is fine. the claim is not that the file is empty, it is that nothing in it uses an address family that can leave the machine. if `pgrep` prints nothing the service is not running, `systemctl --user status typing-sounds` says why.

## scope

in scope, and what i want a report about:

- the engine, `typing.c`: device handling, event parsing, the mixing loop, the count files.
- the cli, `yap`: settings, the control fifo, app and key bindings, recording, import, export, update, the kwin script it writes.
- the pack loader: unpacking zip and tar, validation, install, export. it rejects absolute paths, `..`, symlinks and hard links in archives, caps files at 512 and bytes at 16 mb, and checks every wav is 22050 hz mono 16 bit and 110 to 16384 frames.
- the qt app in `ui/` runs `yap` through `QProcess`. clicking check for updates invokes `yap update --check`, which contacts github.
- the plasmoid in `plasmoid/`: it runs `yap --json packs`, `yap --json status`, `yap preview`, `yap <name>`, `yap volume` and `yap ui`, and only accepts pack names matching `[a-z0-9][a-z0-9-]{0,59}`.

out of scope, and i will say so politely:

- your kernel, evdev and udev. if your own rules hand every user read access to every input node, that is your rules, not yap. same for `input` group membership and the optional uaccess rule. that rule ships as `/usr/share/yap/60-yap-typing.rules` and nothing loads it on install: `yap setup` copies it into `/etc/udev/rules.d/` and reloads udev for you when you ask it to, or you do the same two commands by hand.
- third party packs. yap checks the shape of a pack, not the intent of whoever made it. a pack cannot run anything, it is wavs and a json file, but it is still a file your audio stack parses and a name you chose to trust.
- ffmpeg, pipewire, wireplumber, pactl, kwin and gh. they do their own thing.
- the arch build, the packaging and your distro. the sha256 in the PKGBUILD is the release tarball.
- your account, root access, and anything already running as you.

## reporting

do not open a public issue for a security bug. yap reads raw key events, so a hole in that path is a keylogger, and it gets a quiet fix and a release note, not a thread.

open a private advisory instead:

https://github.com/realcgcristi/yap/security/advisories/new

include:

- the output of `yap --version`.
- what you got and how you got it. a test case, a pack, a unit file, whatever reproduces it.
- which yap you run, the arch package or a source build, and what your systemd version is.
- `systemctl --user cat typing-sounds` so i can see your real unit and any drop-ins.
- `yap doctor --json` if the bug is about it not making noise.
- what you think the impact is, and whether you want credit.

i answer there and we keep it there until there is a fix and a release. i credit you in the advisory and the release note unless you tell me not to.

anything that is not a security bug goes in the normal issue tracker or discussions, this is only for the ones that need to stay quiet.

## how this was checked

- the `[Service]` block above is byte for byte from `systemd/typing-sounds.service` in this tree, checked with `diff`.
- `2.9 OK` is from `systemd-analyze security --offline=yes --user systemd/typing-sounds.service` on systemd 262.2, run against the file, not against a session.
- `9.2 UNSAFE` is the same offline command on a copy with the hardening lines removed.
- the file facts are from the source: no `socket()` in `typing.c`, `O_RDONLY` on every device open, no direct network calls in `ui/` or `plasmoid/`, `urllib` in `pack install` and explicit github updates, and `git` and `gh` reaching the network only in `pack submit`, after the prompt. `git config user.name` is read locally for the author name.
- i did not run `systemd-analyze security --user typing-sounds`, `systemctl --user show` or `strace` while writing this. those three are yours to run against your own session, and proof 1 can be replaced by the offline line if you do not want to touch the running unit at all.
- the `8.6 EXPOSED` number is from the run before the hardening. it is not reproducible from this tree, i can only show you the shape of it with the 9.2 experiment.
