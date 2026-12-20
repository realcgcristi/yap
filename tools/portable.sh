#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/bin" "$stage/lib/yap" "$stage/share/yap"
cc -std=gnu11 -O2 -Wall -Wextra -Werror typing.c -o "$stage/lib/yap/typing" $(pkg-config --cflags --libs libpipewire-0.3 sndfile | sed 's@-I@-isystem @g') -lm
cp tools/portable.py "$stage/__main__.py"
cp yap "$stage/bin/"
cp -r voices udev/60-yap-typing.rules LICENSE "$stage/share/yap/"
python3 -m zipapp "$stage" -c -p '/usr/bin/python3 -I' -o "$1"
