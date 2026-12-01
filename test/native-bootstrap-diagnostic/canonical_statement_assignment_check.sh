#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d /tmp/s-canonical-stmt-assignment.XXXXXX)
trap 'status=$?; if [ "$status" -eq 0 ]; then rm -rf "$work"; else echo artifacts=$work; fi' EXIT
emit_flag=--emit-standalone-amd64
case "$(uname -m)" in
    aarch64|arm64) emit_flag=--emit-standalone-arm64 ;;
esac
cat > "$work/main.s" <<'S'
package compile.internal.syntax

func eprintln(string text) int { return 0 }

func parse_ok(string source) bool {
    _, err := parse_source(source)
    return err.message == ""
}

func main() int {
    if !parse_ok("package main\nfunc main() int {\n    x := 10\n    return x\n}\n") { return 1 }
    if !parse_ok("package main\nfunc main() int {\n    int x = 10\n    return x\n}\n") { return 2 }
    if !parse_ok("package main\nfunc main() int {\n    int x = 1\n    x = 10\n    return x\n}\n") { return 3 }
    if !parse_ok("package main\nfunc main() int {\n    int x = 10\n    return x\n}\n") { return 4 }
    return 0
}
S
"$root/bin/s_seed" --compile-native-unit "$work/check.ir" \
  "$root/src/option/option.s" \
  "$root/src/result/result.s" \
  "$root/src/prelude/prelude.s" \
  "$root/src/fs/fs.s" \
  "$root/src/cmd/compile/internal/ast/ast.s" \
  "$root/src/cmd/compile/internal/parser/syntax/syntax.s" \
  "$root/src/cmd/compile/internal/parser/syntax/canonical_parser.s" \
  "$work/main.s"
S_SOURCE_ROOT="$root" "$root/bin/s_seed" "$emit_flag" "$work/check.ir" "$work/check"
"$root/misc/scripts/verify_true_selfhost.sh" "$work/check"
status=0; "$work/check" || status=$?
test "$status" -eq 0
echo 'canonical parser accepts declaration/assignment/return statement forms natively: PASS'
