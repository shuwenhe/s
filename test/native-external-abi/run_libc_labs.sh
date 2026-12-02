#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
compiler=${S_COMPILER:-"$root/bin/s"}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/s-external-labs.XXXXXX")
trap 'rm -f "$tmp/main.s" "$tmp/program"; rmdir "$tmp"' EXIT HUP INT TERM
cp "$root/test/native-external-abi/libc_labs.s" "$tmp/main.s"
(cd "$tmp" && "$compiler" build main.s -o program && ./program)
printf '%s\n' 'PASS libc labs external symbol, argument and result'
