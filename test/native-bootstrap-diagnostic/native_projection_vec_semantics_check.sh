#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d /tmp/s-native-projection-vec.XXXXXX)
trap 'rm -rf "$work"' EXIT

cat > "$work/main.s" <<'S'
package main
enum State { idle, busy }
struct Inner { int count; string name; State st }
struct Outer { Inner item; Inner[] items }
func main() int {
    info := Inner { count: 1, name: "ok", st: State.busy }
    holder := Outer { item: info, items: Inner[]() }
    if holder.item.count != 1 { return 1 }
    holder.item.count = 7
    if holder.item.count != 7 { return 2 }
    if holder.item.name != "ok" { return 3 }
    if holder.item.st != State.busy { return 4 }
    if len(holder.items) != 0 { return 5 }
    holder.items.push(info)
    if len(holder.items) != 1 { return 6 }
    replacement := Inner { count: 9, name: "go", st: State.idle }
    holder.items.set(0, replacement)
    if holder.items[0].count != 9 { return 7 }
    if holder.items[0].name != "go" { return 8 }
    if holder.items[0].st != State.idle { return 9 }
    return 42
}
S

"$root/bin/s_seed" --compile-native-unit "$work/main.ir" "$work/main.s"

host_arch=$(uname -m)
case "$host_arch" in
    x86_64) host_arch=amd64 ;;
    aarch64|arm64) host_arch=arm64 ;;
esac

for arch in amd64 arm64; do
    output="$work/main-$arch"
    if [ "$arch" = amd64 ]; then
        if ! "$root/bin/s_seed" --emit-standalone-amd64 "$work/main.ir" "$output"; then
            if [ "$arch" = "$host_arch" ]; then
                echo "native projection/vec semantics [$arch]: emit failed on host arch" >&2
                exit 1
            fi
            echo "native projection/vec semantics [$arch]: emit skipped (toolchain unavailable)"
            continue
        fi
    else
        if ! "$root/bin/s_seed" --emit-standalone-arm64 "$work/main.ir" "$output"; then
            if [ "$arch" = "$host_arch" ]; then
                echo "native projection/vec semantics [$arch]: emit failed on host arch" >&2
                exit 1
            fi
            echo "native projection/vec semantics [$arch]: emit skipped (toolchain unavailable)"
            continue
        fi
    fi

    runner=
    if [ "$arch" = "$host_arch" ]; then
        runner=
    elif [ "$arch" = amd64 ] && command -v qemu-x86_64 >/dev/null 2>&1; then
        runner=qemu-x86_64
    elif [ "$arch" = arm64 ] && command -v qemu-aarch64 >/dev/null 2>&1; then
        runner=qemu-aarch64
    else
        echo "native projection/vec semantics [$arch]: compile-only (no runner)"
        continue
    fi

    status=0
    if [ -n "$runner" ]; then
        "$runner" "$output" || status=$?
    else
        "$output" || status=$?
    fi
    test "$status" -eq 42
    echo "native projection/vec semantics [$arch]: PASS"
done
