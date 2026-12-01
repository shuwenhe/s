#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d /tmp/s-native-allocator-7file.XXXXXX)
trap 'status=$?; if [ "$status" -eq 0 ]; then rm -rf "$work"; else echo "artifacts=$work" >&2; fi' EXIT
cat > "$work/sources.txt" <<'SOURCES'
src/cmd/compile/internal/codegen/amd64_program.s
src/cmd/compile/internal/codegen/arm64_program.s
src/cmd/compile/internal/compiler/canonical_source.s
src/cmd/compile/internal/compiler/frontend.s
src/cmd/compile/internal/compiler/frontend_core.s
src/cmd/compile/internal/compiler/frontend_stages.s
src/cmd/compile/internal/core/backend.s
SOURCES
args=("$root/bin/s_compiler" --compile-unit "$work/out.sasm")
while IFS= read -r source; do
    args+=("$root/$source")
done < "$work/sources.txt"
set +e
timeout -k 5s 45s "${args[@]}" >"$work/run.log" 2>&1
rc=$?
set -e
if [ "$rc" -eq 139 ]; then
    cat "$work/run.log" >&2
    echo "allocator regression: 7-file parser reproducer still segfaults" >&2
    exit 1
fi
echo "allocator regression: 7-file parser reproducer no longer segfaults (rc=$rc): PASS"
