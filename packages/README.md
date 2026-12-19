# packages

community packs, one folder per pack. this folder is how packs get shared: nothing here is installed automatically, and `yap` does not look in here on its own. you install a pack from its folder or its `.yap` file, and a pull request is how it lands here.

## layout

```
packages/
  example-clicks/
    pack.json
    0.wav
    1.wav
    2.wav
```

one folder per pack, `packages/<name>/`, with `pack.json` and the wavs at the top level. no subfolders, no readme, no cover art.

the manifest is required and it has to be the full one: name, title, author, license, version and a one line description. ci runs `python3 tools/packcheck.py --strict packages/*/`, and `--strict` is the gate, so a folder without a complete `pack.json` does not merge.

## sharing

`yap pack export <name>` writes `<name>.yap`, the pack in one file with the same manifest in it. that is the file to hand to someone, and `yap pack install <file>` takes it.

## naming

the folder name is the pack id: lowercase letters, digits and hyphens, 1 to 60 characters, no spaces, capitals or underscores. it has to be the slug of the title, because `yap pack install` takes the install name from the title: `Example Clicks` installs as `example-clicks`. keep away from names that are `yap` commands (`test`, `list`, `volume` and the rest) and names that already ship with yap.

## review

a reviewer runs `python3 tools/packcheck.py --strict packages/<name>` and listens to the pack before merging. expect questions about where the audio came from, about gain and about the name.

- audio you are allowed to share, with the source written down
- a real SPDX license and a real author
- no copyrighted rips
- no huge files, no symlinks, no extra files
- one pack per pull request

`PACKS.md` has the clip format, the manifest fields, the limits, the license rules and the steps for `yap pack submit`.

`example-clicks/` is a generated three clip example. copy it as a starting point.
