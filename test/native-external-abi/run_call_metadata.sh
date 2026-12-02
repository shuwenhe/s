#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
compiler=${S_COMPILER:-"$root/bin/s"}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/s-external-call.XXXXXX")
trap 'rm -f "$tmp/main.s" "$tmp/program"; rmdir "$tmp"' EXIT HUP INT TERM
printf '%s\n' 'package main' > "$tmp/main.s"
for item in mir_program_parameter mir_program_instruction mir_program_block mir_program_function mir_program_call; do
    awk -v n="$item" '$0 == "struct " n " {" {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/mir/program.s" >> "$tmp/main.s"
done
awk '$0 == "struct function_ssa_call {" {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/ssa/program.s" >> "$tmp/main.s"
awk '/^func mir_program_append_call\(/ {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/mir/program.s" >> "$tmp/main.s"
awk '/^func function_ssa_append_call\(/ {p=1} p {print} p && /^}/ {exit}' "$root/src/cmd/compile/internal/ssa/function_lower.s" >> "$tmp/main.s"
sed '1d' "$root/test/native-external-abi/call_metadata_test.s" >> "$tmp/main.s"
(cd "$tmp" && "$compiler" build main.s -o program && ./program)
printf '%s\n' 'PASS isolated MIR and SSA call metadata'
