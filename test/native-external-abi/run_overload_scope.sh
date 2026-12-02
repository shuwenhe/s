#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
compiler=${S_COMPILER:-"$root/bin/s_compiler"}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/s-overload-scope.XXXXXX")
trap 'rm -f "$tmp/a.s" "$tmp/b.s" "$tmp/c.s" "$tmp/a.out" "$tmp/b.out" "$tmp/c.out" "$tmp/error"; rmdir "$tmp"' EXIT HUP INT TERM
cat > "$tmp/a.s" <<'S'
package first
func choose(int value) int { value }
package second
func choose(int value) int { value }
package main
func main() int { choose(42) }
S
cat > "$tmp/b.s" <<'S'
package first
func choose(int value) int { value }
package second
func choose(string value) int { 2 }
package main
func main() int { choose(42) }
S
cat > "$tmp/c.s" <<'S'
package main
func choose(int value) int { value }
func choose(string value) int { 2 }
func main() int { choose(42) }
S
if "$compiler" --compile-unit "$tmp/a.out" "$tmp/a.s" > "$tmp/error" 2>&1; then exit 1; fi
grep -q 'e1003' "$tmp/error"
"$compiler" --compile-unit "$tmp/b.out" "$tmp/b.s"
if "$compiler" --compile-unit "$tmp/c.out" "$tmp/c.s" > "$tmp/error" 2>&1; then exit 1; fi
grep -q 'e3010' "$tmp/error"
printf '%s\n' 'PASS cross-package ambiguity, distinct signatures, local duplicate rejection'
