# yap ui

a small qt6 window for yap. search packs, preview one, use it, set the volume. a tray icon keeps it around.

## what it needs

- `yap` next to `yap-ui` or in `PATH`, with `yap --json packs`, `yap --json status`, `yap preview <name>`, `yap <name>`, `yap volume <n>` and `yap update --check`
- qt6-base, g++, pkg-config and make
- a status notifier host for the tray icon. without one, closing the window quits the app.

## build

```
make -C ui
```

run the build and install commands from the repo root. the binary lands in `ui/yap-ui`. packagers get `CXXFLAGS`, `CPPFLAGS`, `LDFLAGS` and `PKG_CONFIG` from the environment, no optimization flags are forced.

```
make -C ui install DESTDIR="$pkgdir" PREFIX=/usr
```

the install target also writes `yap.desktop` and the matching icon.

## run

```
./ui/yap-ui
```

the picker reads the current mode and master volume from `yap --json status`, including when shuffle or a mix is active.

previews are debounced by 250 ms and volume writes by 200 ms, so a held arrow key or a slider drag does not spawn a process per step. clicking preview always replays.

mute in the tray menu runs `yap volume 0`, not `yap mute`, which stops the service. unmute restores the last non zero volume with `yap volume <n>`. master volume uses the fifo at `$YAP_HOME/control` when available.

check for updates asks the cli to check github and show the result. it never installs an update automatically.

## plasmoid

the plasma 6 applet is `org.yap.quick`. it needs plasma5support for the executable data source. the arch qt package includes it. for a source install, run the following from the repo root.

```
kpackagetool6 --type Plasma/Applet --install plasmoid
```

upgrade after edits:

```
kpackagetool6 --type Plasma/Applet --upgrade plasmoid
```

remove:

```
kpackagetool6 --type Plasma/Applet --remove org.yap.quick
```

add `--global` for a system wide install. then add yap from "add widgets". the compact view is an icon, the full view has the pack picker and the volume slider.
