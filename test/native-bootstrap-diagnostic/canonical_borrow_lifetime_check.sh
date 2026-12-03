#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
compiler=${1:-"$root/bin/s_compiler"}
work=$(mktemp -d /tmp/s-borrow-lifetime.XXXXXX)
trap 'rm -rf "$work"' EXIT

cat >"$work/borrow_ends_ok.s" <<'EOF'
package demo.lifetime
struct Box { int n }
func read_box(&Box box) int { box.n }
func take(Box box) int { box.n }
func main() int {
  box := Box { n: 1 }
  read_box(&box)
  take(box)
}
EOF

S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/borrow_ends_ok.sasm" "$work/borrow_ends_ok.s"

cat >"$work/array_constructor_ok.s" <<'EOF'
package demo.array
struct Box { int n }
func main() int {
  boxes := Box[]()
  boxes.push(Box { n: 1 })
  boxes.len()
}
EOF

S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/array_constructor_ok.sasm" "$work/array_constructor_ok.s"

cat >"$work/array_call_reuse_ok.s" <<'EOF'
package demo.array
func consume(string[] values) int { values.len() }
func main() int {
  values := string[]()
  consume(values)
  values = append(values, "ok")
  values.len()
}
EOF

S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/array_call_reuse_ok.sasm" "$work/array_call_reuse_ok.s"

cat >"$work/string_call_reuse_ok.s" <<'EOF'
package demo.string
func first(string value) bool { value != "" }
func second(string value) int { len(value) }
func main() int {
  text := "ok"
  first(text)
  second(text)
}
EOF

S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/string_call_reuse_ok.sasm" "$work/string_call_reuse_ok.s"

cat >"$work/append_element_reuse_ok.s" <<'EOF'
package demo.append
struct Box { int n }
func main() int {
  boxes := Box[]()
  box := Box { n: 1 }
  boxes = append(boxes, box)
  box.n
}
EOF

S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/append_element_reuse_ok.sasm" "$work/append_element_reuse_ok.s"

cat >"$work/move_while_borrowed_fail.s" <<'EOF'
package demo.lifetime
struct Box { int n }
func take(&Box borrowed, Box value) int { borrowed.n }
func main() int {
  box := Box { n: 1 }
  take(&box, box)
}
EOF

if S_TARGET_OS=linux S_TARGET_ARCH=arm64 "$compiler" --compile-unit "$work/move_while_borrowed_fail.sasm" "$work/move_while_borrowed_fail.s" >"$work/fail.log" 2>&1; then
  echo "illegal move while borrowed was accepted" >&2
  exit 1
fi
grep -q 'e3057.*cannot move a value while it is borrowed' "$work/fail.log"

echo "canonical borrow lifetime: PASS"
