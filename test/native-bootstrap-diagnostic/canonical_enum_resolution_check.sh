#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
compiler=${1:-"$root/bin/s_compiler"}
work=$(mktemp -d /tmp/s-enum-resolution.XXXXXX)
trap 'rm -rf "$work"' EXIT

cat >"$work/plain.s" <<'EOF'
package demo.enum
enum Code { ident, int, str }
func main() int {
  if true { return 1 }
  0
}
EOF
S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/plain.sasm" "$work/plain.s"

cat >"$work/member_collision.s" <<'EOF'
package demo.enum
enum value { int(int), string(string), bool(bool), none }
struct binary_expr { value expr; string op }
struct expr { binary_expr binary }
func main() int { 0 }
EOF
S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/member_collision.sasm" "$work/member_collision.s"

cat >"$work/payload.s" <<'EOF'
package demo.enum
enum Option[T] { some(T), none }
func main() int { 0 }
EOF
S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/payload.sasm" "$work/payload.s"

echo "canonical enum resolution: PASS"
