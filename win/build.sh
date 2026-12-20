#!/usr/bin/env bash
set -eu

cd "$(dirname "$0")/.."

cc=x86_64-w64-mingw32-gcc
windres=x86_64-w64-mingw32-windres
exe=build/yap.exe

if ! command -v "$cc" >/dev/null 2>&1; then
	printf 'error: %s not found in PATH\n' "$cc" >&2
	printf 'error: the mingw-w64 package provides it, nothing was built\n' >&2
	exit 1
fi

mkdir -p build

extra=
if [ -f win/yap.rc ]; then
	if ! command -v "$windres" >/dev/null 2>&1; then
		printf 'error: %s not found in PATH, win/yap.rc needs it\n' "$windres" >&2
		exit 1
	fi
	( cd win && "$windres" -O coff -o ../build/yap.rc.o yap.rc )
	extra=build/yap.rc.o
fi

"$cc" -O2 -mwindows -Wall -Wextra -Werror -o "$exe" win/yap.c $extra -lole32 -luuid -lshell32 -lcomctl32 -lgdi32

if [ ! -f "$exe" ]; then
	printf 'error: %s was not written\n' "$exe" >&2
	exit 1
fi

size=$(wc -c < "$exe" | tr -d ' ')
if command -v sha256sum >/dev/null 2>&1; then
	sum=$(sha256sum "$exe")
	sum=${sum%% *}
elif command -v shasum >/dev/null 2>&1; then
	sum=$(shasum -a 256 "$exe")
	sum=${sum%% *}
elif command -v openssl >/dev/null 2>&1; then
	sum=$(openssl dgst -sha256 "$exe")
	sum=${sum##* }
else
	printf 'error: no sha256 tool in PATH, cannot print a digest\n' >&2
	exit 1
fi

printf 'built  %s\n' "$exe"
printf 'sha256 %s\n' "$sum"
printf 'size   %s bytes\n' "$size"
