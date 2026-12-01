#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d /tmp/s-native-allocator-trace.XXXXXX)
trap 'status=$?; if [ "$status" -eq 0 ]; then rm -rf "$work"; else echo "artifacts=$work" >&2; fi' EXIT
cat > "$work/min.s" <<'S'
package main
func main() int {
    x := [1, 2, 3]
    y := append(x, 4)
    if len(y) != 4 { return 1 }
    return 0
}
S
set +e
S_ALLOC_TRACE=1 "$root/bin/s_compiler" --compile-unit "$work/out.sasm" "$work/min.s" >"$work/run.log" 2>&1
rc=$?
set -e
if ! rg -q "ALLOCTRACE" "$work/run.log"; then
    cat "$work/run.log" >&2
    echo "allocator regression: S_ALLOC_TRACE=1 did not emit ALLOCTRACE diagnostics" >&2
    exit 1
fi
echo "allocator trace diagnostics emitted with S_ALLOC_TRACE=1 (rc=$rc): PASS"
