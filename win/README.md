# yap for windows

windows port of yap. one exe, no installer, no service. it listens to every
keyboard on the machine and plays a sound on each key press. the source is
win/yap.c, one file, built with mingw-w64 for windows 10 and 11 on x64.

## what it does

- listens through raw input with `RIDEV_INPUTSINK`, so keys from every keyboard count, not just the focused window. the linux side does the same through evdev.
- mixes every voice into one shared mode wasapi stream on the default output device. the mix format the device reports decides between 16 bit and float output.
- plays 16 bit mono pcm wav files, 8 khz to 96000 hz, first five seconds of each clip, leading silence trimmed.
- one pack at a time. `yap animalese` or `yap red` swaps it and the running copy reloads.
- a pack can be keyed by letter: a.wav to z.wav, plus space, enter and backspace when the pack has 29 clips. animalese is the only keyed pack in this tree.
- per keyboard packs by vid and pid. `yap device` lists what it sees, `yap device 2 blue` pins one board. the mapping survives a replug.
- volume, pitch and quiet change the running copy immediately, no restart. quiet silences yap while the default output device is muted.
- release sounds and mouse clicks are separate packs (`<pack>-release` and `mouse`), off by default, and they reload the engine when toggled.
- `yap selftest` checks the wav reader, the pack loader, the mixer, the event word and the state roundtrip, without opening audio.
- one engine per session, guarded by the named mutex `Local\yap-engine`. a second copy exits before it touches audio.
- keystroke counter in `count` and `count.day`, flushed every 32 keys.
- no network calls, no telemetry, no account.

## what it does not do

- no per app sounds, no typing test, no recorder, no pack export or upload, no layout command. those are linux only: `yap test`, `yap record`, `yap pack`, `yap layout`.
- no layering of two packs. the mix loop has a layer array, but nothing ever sets it, so one pack plays.
- no tray icon, no window, no qt ui, no plasma widget. the exe is a console program, and the login entry starts it with a hidden console.
- no sound while an elevated window has focus, on the uac secure desktop, or on the lock screen. raw input does not cross integrity levels. run yap elevated if you want to hear keys typed into admin windows.
- no device change or resume handling. the stream is opened once at startup, so after a sleep or an output device switch you may need `yap stop` and a fresh start.
- no wav formats other than 16 bit mono pcm. float, stereo, 24 bit and adpcm files are rejected when the pack loads.
- no privilege request. the manifest asks for `asInvoker`, so nothing prompts for admin.
- does not inject or block keys. it only listens, and it has no idea what app you are typing into.

## commands

this is the text `yap` prints with no arguments, copied from `usage()` in win/yap.c:

```
yap windows 0.4.0  every key makes a sound

yap                      run it, this is what starts at login
yap <pack>               pick a pack
yap list                 packs you have
yap volume [n]           master volume, 0 to 100
yap pitch [n]            pitch, 50 to 200
yap quiet on|off         silence while the sink is muted
yap release on|off       a sound when a key comes back up
yap mouse on|off         clicks and wheel ticks
yap device               keyboards it can see, and their packs
yap device <n> <pack>    one board gets its own pack
yap device auto          forget the per board packs
yap stats [reset]        keystrokes
yap stop                 stop the running copy
yap install              copy to LOCALAPPDATA, start with windows
yap uninstall            remove the login entry, keep your packs
yap selftest             packs, wav, mix and state, no audio
yap version              print the version
```

one correction to that list: with no arguments the exe prints the list and exits. the engine is `yap play`, which is what the login entry really runs. `yap -run` is the same thing, and `--version`, `--help` and `-h` work too.

## build

needs a mingw-w64 cross compiler. on debian or ubuntu it is the `mingw-w64` package, on fedora `mingw64-gcc`, on arch `mingw-w64-gcc`. on windows, an msys2 shell with `mingw-w64-x86_64-gcc` works as well, since the script only uses a posix shell.

from the repo root:

```
bash win/build.sh
```

the script moves to the repo root itself, so it can be called from any directory. it compiles win/yap.c with `-O2 -Wall -Wextra -Werror`, links `-lole32 -luuid -lshell32 -lcomctl32`, and when win/yap.rc is present it compiles that with `x86_64-w64-mingw32-windres`, which puts the icon, the version resource and the manifest into the exe. if the compiler is not in PATH it prints an error and exits non zero before writing anything.

the output is `build/yap.exe`. the last lines it prints are the sha256 and the size in bytes. `build/` is not tracked, and the exe is unsigned, so expect smart screen to complain about a downloaded copy.

## run from a zip

the exe needs a voices folder. unzip so the two sit next to each other:

```
yap.exe
voices\
```

then from that folder in cmd or powershell:

```
.\yap.exe selftest
.\yap.exe list
.\yap.exe animalese
.\yap.exe play
```

pack lookup order, from win/yap.c:

1. `%YAP_HOME%\voices` when `YAP_HOME` is set
2. `%LOCALAPPDATA%\yap\voices`
3. `voices` next to yap.exe, used when the second path does not exist

`voices` holds 225 folders and is about 12 mb. nothing is written next to the exe: `state.ini`, `voice`, `count` and `count.day` always go to `%LOCALAPPDATA%\yap`, or to `%YAP_HOME%` when that is set. so a zip run is only fully portable if you set `YAP_HOME` to the folder you unzipped into, otherwise your pack choice lands in localappdata.

## autostart

one registry value, no service and no scheduled task:

```
HKCU\Software\Microsoft\Windows\CurrentVersion\Run
  yap = "C:\Users\<you>\AppData\Local\yap\yap.exe" play
```

explorer reads it at login and starts the exe with `play`. the named mutex means a second start exits instead of opening a second stream. no admin rights are involved at any point.

`yap install` does this from inside the exe: copy to `%LOCALAPPDATA%\yap`, copy the voices folder next to it, write the Run value, start a detached copy.

`win\install.ps1` does the same from a build, and it stops a copy that is already running before it copies the new exe over the old one:

```
powershell -ExecutionPolicy Bypass -File win\install.ps1
powershell -ExecutionPolicy Bypass -File win\install.ps1 -Uninstall
```

both are non interactive and print every step. `-Uninstall` removes the Run value, stops the process, and leaves the exe, the packs and the state where they are.

to stop it without uninstalling, use `yap stop` (it asks the running copy to close) or end yap.exe in task manager. if you move the folder, run the installer again so the Run value points at the new path.

## state

everything lives in `%LOCALAPPDATA%\yap`, or in `%YAP_HOME%` when that is set:

- `state.ini`: `volume=`, `pitch=`, `quiet=`, `mouse=`, `release=`, plus `board.<vid:pid>=<pack>` for each pinned keyboard. written to a temp file and moved over the old one.
- `voice`: the selected pack, as `YAP_MODE=<pack>`.
- `count`: lifetime keystrokes. `count.day`: `<yyyy-mm-dd> <count>`. both flushed every 32 keys.
- `voices\<pack>\`: the wav files and a `pack.json` whose `gain` is read if present. `voices\mouse` is the click pack and is hidden from `yap list`.
- `yap.exe`: the installed copy.

there is no cache, no log and no database. deleting the folder resets every setting. packs are copies, not links, so keep the source `voices` folder if you care about them.

## untested

this was written on a linux box without the tools, so read it before trusting it:

- no mingw-w64 here, so win/yap.c has not been compiled at all by this setup. build.sh was checked with `bash -n` only.
- no windows machine and no wine, so nothing has run: not raw input capture, not wasapi, not the mute check, not the per keyboard mapping, not the reload path.
- no powershell here either, so win/install.ps1 has not been parsed or executed.
- win/yap.rc, win/yap.ico and win/yap.manifest have not been through windres. the manifest was parsed as xml and the ico as an icondir, nothing more. the version resource and the icon in explorer are unverified.
- the dpi awareness and long path flags in the manifest have not been checked on a real windows install.
- the port is not in the github actions workflow and no windows binary is published.
- run `yap selftest` first after building. if it fails, the audio path is not the problem yet.
