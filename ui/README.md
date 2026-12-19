# yap ui

a small qt6 window for yap. search packs, preview one, use it, set the volume. a tray icon keeps it around.

## what it needs

- `yap` in `PATH`, with `yap --json packs`, `yap preview <name>`, `yap <name>`, `yap volume` and `yap volume <n>`
- qt6-base, g++, pkg-config and make
- a status notifier host for the tray icon. without one, closing the window quits the app.

## build

```
make -C ui
```

the binary lands in `ui/yap-ui`. packagers get `CXXFLAGS`, `CPPFLAGS`, `LDFLAGS` and `PKG_CONFIG` from the environment, no optimization flags are forced.

```
make -C ui install DESTDIR="$pkgdir" PREFIX=/usr
```

## run

```
./ui/yap-ui
```

previews are debounced by 250 ms and volume writes by 200 ms, so a held arrow key or a slider drag does not spawn a process per step. clicking preview always replays.

mute in the tray menu runs `yap volume 0`, not `yap mute`, which stops the service. unmute restores the last non zero volume with `yap volume <n>`. master volume goes over the fifo at `$YAP_HOME/control`, so neither of them restarts the service and nothing gaps.

## plasmoid

the plasma 6 applet is `org.yap.quick`. it needs plasma5support for the executable data source.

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
