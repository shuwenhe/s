#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d /tmp/s-native-target-arch-autodetect.XXXXXX)
trap 'status=$?; if [ "$status" -eq 0 ]; then rm -rf "$work"; else echo "artifacts=$work" >&2; fi' EXIT
cat > "$work/main.s" <<'S'
package main
func main() int { return 0 }
S
set +e
env -u S_TARGET_ARCH -u S_TARGET_OS "$root/bin/s" build "$work/main.s" -o "$work/main" >"$work/build.log" 2>&1
status=$?
set -e
if [ "$status" -ne 0 ]; then
    cat "$work/build.log" >&2
    echo "native target autodetect failed without S_TARGET_ARCH/S_TARGET_OS" >&2
    exit 1
fi
if grep -q "unrecognized option '--64'" "$work/build.log"; then
    cat "$work/build.log" >&2
    echo "autodetect still selected amd64 assembler flags on non-amd64 host" >&2
    exit 1
fi
arch=$(uname -m)
if [ "$arch" = "aarch64" ] || [ "$arch" = "arm64" ]; then
    file "$work/main" | grep -Eq 'ARM aarch64|ARM64'
elif [ "$arch" = "x86_64" ] || [ "$arch" = "amd64" ]; then
    file "$work/main" | grep -Eq 'x86-64|x86_64'
fi
echo 'native build autodetects host architecture when S_TARGET_ARCH is unset: PASS'
