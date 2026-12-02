#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
compiler=${S_COMPILER:-"$root/bin/s"}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/s-external-signature.XXXXXX")
trap 'rm -f "$tmp/main.s" "$tmp/program"; rmdir "$tmp"' EXIT HUP INT TERM
printf '%s\n' 'package main' > "$tmp/main.s"
for item in mir_program_parameter mir_program_instruction mir_program_block mir_program_function; do
    awk -v n="$item" '$0 == "struct " n " {" {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/mir/program.s" >> "$tmp/main.s"
done
awk '/^func program_signature_with_enums\(/ {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/ir/program_lower.s" | sed 's/std\.prelude\.char_at/__host_char_at/g' >> "$tmp/main.s"
sed '1d' "$root/test/native-external-abi/signature_metadata_test.s" >> "$tmp/main.s"
(cd "$tmp" && "$compiler" build main.s -o program && ./program)
printf '%s\n' 'PASS isolated AST to MIR signature metadata'
