# tests

run the suite from the repo root with `python3 -m unittest discover -s tests -v`. every test drives the real
`yap` script through `subprocess` in a throwaway `YAP_HOME` from `tempfile.mkdtemp`, with stub `systemctl` and
`setxkbmap` binaries first on `PATH`, so no audio hardware, no `/dev/input` access and no tty are needed and
your user service is never touched. only state commands run, playback paths are never opened. the layout check
skips itself when `libxkbcommon` is missing, the rest runs on any python 3.10 or newer.

what the files cover:

- `test_json.py`, `test_packs.py` and `test_state.py` hold the long standing json, pack and state tests
- `test_cli.py` checks `yap --version` and its two aliases, the recovery of an unreadable `settings.json`, the
  five `yap --complete pack` subcommands, that no `completions` file appears in `YAP_HOME`, and the 21 dated
  lines from `yap stats --graph`
- `test_doctor.py` checks that `yap doctor --json` prints one object with `ok`, `checks` and `missing`, and
  exits non zero while the stub reports the service as inactive
- `test_control.py` checks the control fifo: a volume change with nobody reading the fifo returns in under five
  seconds, and with a reader waiting it writes the two byte master frame 252 and 30
- `test_device.py` checks that `yap device <n> <pack>` lands in `settings.json` under `boards` and that
  `yap --json status` still parses
- `test_fallback.py` checks that a settings mix naming a pack whose folder is gone falls back to red, prints the
  fallback line on stderr and still writes `voice`

the release string the version test wants sits in `RELEASE` at the top of `test_cli.py`, bump it with the
version.

`test_control.py` needs a service that looks active, so it swaps in a second stub whose `is-active` and
`is-enabled` exit 0, and points `PATH` at nothing but that folder, so the real `systemctl` is never reachable.
the stub appends its arguments to a log, which is how the tests see that a live volume change skipped the
restart.

`test_device.py` reads sysfs through the cli, the same way `yap device` does, and never opens a device node. on a
machine or container with no keyboards under `/dev/input` it skips itself, and it also skips when no discovered
keyboard exposes a vendor:product id to bind a pack to.

`yap doctor` asks `shutil.which('systemctl')` before it calls it, so with no `systemctl` on `PATH` the report
still prints and `test_doctor_still_reports_when_systemctl_is_missing` passes like the rest. nothing in the suite
is marked `unittest.expectedFailure` and the suite is green as it stands.

the corrupt settings backup is `settings.json.broken`: the cli appends the suffix to the name instead of
replacing it. if that file is already there it counts up, `settings.json.broken-2`, `settings.json.broken-3` and
so on. the stderr line names the file it settled on, and `test_cli.py` reads the name from that line, so the test
never pins a spelling.
