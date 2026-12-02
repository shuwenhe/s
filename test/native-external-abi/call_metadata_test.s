package main
func main() int {
    mir_program_function ext1 = mir_program_function { symbol: "one.abs", external: true, external_library: "libone", external_symbol: "abs", calling_convention: "c" }
    mir_program_function ext2 = mir_program_function { symbol: "two.abs", external: true, external_library: "libtwo", external_symbol: "abs", calling_convention: "c" }
    mir_program_function ext3 = mir_program_function { symbol: "one.other", external: true, external_library: "libone", external_symbol: "other", calling_convention: "c" }
    mir_program_function inner = mir_program_function { symbol: "main.abs", external: false }
    mir_program_call[] mir = mir_program_append_call(mir_program_call[]{}, "main.main", ext1, 0, 1)
    mir = mir_program_append_call(mir, "main.main", ext2, 0, 2)
    mir = mir_program_append_call(mir, "main.main", inner, 0, 3)
    mir = mir_program_append_call(mir, "main.main", ext3, 0, 4)
    if len(mir) != 4 || !mir[0].external || mir[0].external_library != "libone" || mir[0].external_symbol != "abs" || mir[0].calling_convention != "c" { return 1 }
    if mir[1].callee != "two.abs" || mir[1].external_library != "libtwo" || mir[1].external_symbol != "abs" { return 2 }
    if mir[2].external || mir[2].callee != "main.abs" || mir[2].external_symbol != "" { return 3 }
    if mir[3].external_library != "libone" || mir[3].external_symbol != "other" { return 6 }
    function_ssa_call[] ssa = function_ssa_append_call(function_ssa_call[]{}, "main.main", ext1, 0, 7)
    ssa = function_ssa_append_call(ssa, "main.main", inner, 0, 8)
    if !ssa[0].external || ssa[0].external_library != "libone" || ssa[0].external_symbol != "abs" || ssa[0].calling_convention != "c" || ssa[0].callee != "one.abs" { return 4 }
    if ssa[1].external || ssa[1].callee != "main.abs" || ssa[1].external_library != "" { return 5 }
    return 0
}
