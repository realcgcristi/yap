**what changed**

one or two lines. what it does now that it did not do before.

**how it was tested**

what you ran, on what, what you saw. audio bugs need `yap doctor` output, paste it.

**for packs**

delete this part if it is not a pack.

```
python3 tools/packcheck.py voices/<name>
python3 tools/packcheck.py --strict packages/<name>
```

the first one is for a shipped pack, the second is the registry gate and the one ci runs.

license line, the spdx id from `pack.json`, like `CC0-1.0` or `CC-BY-4.0`, and where the audio came from. no license, no merge.

**checklist**

- [ ] built locally and it runs
- [ ] no new dependencies, or the ones i added are explained above
- [ ] `python3 tools/packcheck.py voices/<name>` prints ok, for packs
