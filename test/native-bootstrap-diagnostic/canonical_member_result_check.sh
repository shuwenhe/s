#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
compiler=${1:-"$root/bin/s_compiler"}
work=$(mktemp -d /tmp/s-member-result.XXXXXX)
trap 'rm -rf "$work"' EXIT

cat >"$work/cross_package.s" <<'EOF'
package test.member
import ("test.member.child")
func main() int {
  info := test.member.child.make_info()
  info.name
  0
}
EOF

mkdir -p "$work/child"
cat >"$work/child/child.s" <<'EOF'
package test.member.child
struct Info { string name }
func make_info() Info { Info { name: "ok" } }
EOF

S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" stage5-name-resolution-proof "$work/cross_package.s" "$work/cross_package.sasm" 2>"$work/cross.log" || {
  echo "cross-package record member call failed unexpectedly" >&2
  cat "$work/cross.log" >&2
  exit 1
}

cat >"$work/illegal_member.s" <<'EOF'
package test.member
struct Info { string name }
func main() int {
  info := Info { name: "ok" }
  info.missing
  0
}
EOF

if S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/illegal_member.sasm" "$work/illegal_member.s" >"$work/illegal.log" 2>&1; then
  echo "illegal record member was accepted" >&2
  exit 1
fi
grep -q 'e3011.*unknown member' "$work/illegal.log"

echo "canonical cross-package member result: PASS"
