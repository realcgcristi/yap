# yap plasmoid

a plasma 6 widget for yap. it shows the current pack, plays a short preview when you click it, and switches packs without a terminal.

## what it does

- compact panel icon: click plays `yap preview <pack>`, the wheel goes to the next or previous pack, middle click opens the full view
- tooltip: current pack, volume, and whether the typing sounds service is running
- right click menu: open yap ui, preview the current pack, next pack, previous pack, refresh
- full view: the pack list with preview and use, plus a volume slider
- settings: turn the wheel shortcut off, hide the volume slider

it reads `yap --json packs` and `yap --json status`, then runs `yap preview <name>`, `yap <name>`, `yap volume <n>` and `yap ui`. no dbus service is involved and the widget runs nothing in the background. volume goes over the fifo at `$YAP_HOME/control`, so a slider drag does not restart the service.

## install

```
kpackagetool6 --type Plasma/Applet --install plasmoid/
```

then right click the desktop or panel, enter edit mode, open add widgets and add yap.

upgrade after an edit:

```
kpackagetool6 --type Plasma/Applet --upgrade plasmoid/
```

remove:

```
kpackagetool6 --type Plasma/Applet --remove org.yap.quick
```

gui route: zip the contents of `plasmoid/` so `metadata.json` sits at the top of the archive, then use add widgets > get new widgets > install widget from local file.

```
cd plasmoid
zip -r ../org.yap.quick.plasmoid .
```

or copy the folder to `~/.local/share/plasma/plasmoids/org.yap.quick/` by hand.

## needs

- plasma 6.0 or newer
- `yap` in `PATH`
- `plasma5support`, which ships with plasma and provides the executable data source
- `yap-ui` in `PATH` or `~/.local/bin` for the open yap ui action, which stays hidden without it

## safety

pack names come from `yap --json packs` and are only used after they match `[a-z0-9][a-z0-9-]{0,59}`. nothing else is passed into a command, and there is no dbus api to talk to, everything goes through the yap cli.

## settings

- change packs with the mouse wheel, on by default
- show the volume slider in the full view, on by default
