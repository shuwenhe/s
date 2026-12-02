#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
compiler=${S_COMPILER:-"$root/bin/s_compiler"}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/s-e1003.XXXXXX")
trap 'rm -f "$tmp/out.sasm" "$tmp/error.log"; rmdir "$tmp"' EXIT HUP INT TERM
if "$compiler" --compile-unit "$tmp/out.sasm" "$root/test/native-external-abi/e1003_duplicate_intrinsic.s" > "$tmp/error.log" 2>&1; then
    echo 'unexpected success: inspect semantic resolution' >&2
    exit 1
fi
cat "$tmp/error.log"
grep -q 'e1003: ambiguous overload \[anchor=runtime_env_get\]' "$tmp/error.log"
printf '%s\n' 'PASS e1003 duplicate intrinsic reproduced (not a fix)'
