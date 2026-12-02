#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
compiler=${S_COMPILER:-"$root/bin/s"}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/s-external-metadata.XXXXXX")
trap 'rm -f "$tmp/main.s" "$tmp/program"; rmdir "$tmp"' EXIT HUP INT TERM
printf '%s\n' 'package main' > "$tmp/main.s"
for item in mir_program_parameter mir_program_instruction mir_program_block mir_program_function; do
    awk -v n="$item" '$0 == "struct " n " {" {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/mir/program.s" >> "$tmp/main.s"
done
for item in function_ssa_value function_ssa_block function_ssa_function; do
    awk -v n="$item" '$0 == "struct " n " {" {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/ssa/program.s" >> "$tmp/main.s"
done
awk '/^func function_ssa_append_function\(/ {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/ssa/function_lower.s" >> "$tmp/main.s"
awk '/^func ssa_function_external\(/ {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/ssa/program.s" >> "$tmp/main.s"
sed '1d' "$root/test/function-ssa/external_metadata_test.s" >> "$tmp/main.s"
(cd "$tmp" && "$compiler" build main.s -o program && ./program)
printf '%s\n' 'PASS MIR to SSA external metadata preservation'
