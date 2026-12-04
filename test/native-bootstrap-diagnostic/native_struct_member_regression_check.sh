#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
work="$root/.bootstrap/native-struct-member-regression"
mkdir -p "$work"

cat > "$work/basic.s" <<'EOF'
package repro

struct R {
    int a
    string b
}

func make() R {
    return R { a: 1, b: "x" }
}

func main() int {
    r := make()
    if r.a == 1 { return 0 }
    return 1
}
EOF

"$root/bin/s_seed" --compile-unit "$work/seed-basic.sasm" "$work/basic.s" >"$work/seed-basic.log" 2>&1
test -s "$work/seed-basic.sasm"

if [ -x "$root/.bootstrap/native-imports/stage1" ]; then
    set +e
    "$root/.bootstrap/native-imports/stage1" --compile-unit "$work/stage1-basic.sasm" "$work/basic.s" >"$work/stage1-basic.log" 2>&1
    stage1_status=$?
    set -e
    printf 'seed=PASS stage1_status=%d\n' "$stage1_status"
    if [ "$stage1_status" -ne 0 ]; then
        exit "$stage1_status"
    fi
    test -s "$work/stage1-basic.sasm"
else
    printf 'seed=PASS stage1=UNAVAILABLE\n'
fi
