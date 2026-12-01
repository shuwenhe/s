#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d /tmp/s-native-large-add.XXXXXX)
trap 'status=$?; if [ "$status" -eq 0 ]; then rm -rf "$work"; else echo artifacts=$work; fi' EXIT
emit_flag=--emit-standalone-amd64
case "$(uname -m)" in
    aarch64|arm64) emit_flag=--emit-standalone-arm64 ;;
esac
cat > "$work/main.s" <<'S'
package main
func main() int {
    i := 65536
    i = i + 1
    if i != 65537 { return 1 }
    limit := 70000
    n := 0
    while n < limit {
        n = n + 1
    }
    if n != limit { return 2 }
    return 0
}
S
"$root/bin/s_seed" "$work/main.s" "$work/main.ir"
S_SOURCE_ROOT="$root" "$root/bin/s_seed" "$emit_flag" "$work/main.ir" "$work/main"
"$root/misc/scripts/verify_true_selfhost.sh" "$work/main"
status=0; "$work/main" || status=$?
test "$status" -eq 0
echo 'native integer addition and loop counters remain stable beyond 65536: PASS'
