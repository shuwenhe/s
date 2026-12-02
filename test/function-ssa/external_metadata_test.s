package compile.internal
func main() int {
    mir_program_function source = mir_program_function {
        symbol: "main.foreign_labs", params: mir_program_parameter[]{}, result_types: string[]{"int"}, blocks: mir_program_block[]{}, external: true,
        external_library: "libc", external_symbol: "labs", calling_convention: "c",
    }
    function_ssa_function[] lowered = function_ssa_append_function(function_ssa_function[]{}, source, string[]{}, function_ssa_block[]{})
    if len(lowered) != 1 { return 1 }
    if lowered[0].symbol != "main.foreign_labs" { return 2 }
    if lowered[0].external_library != "libc" { return 3 }
    if lowered[0].external_symbol != "labs" { return 4 }
    if lowered[0].calling_convention != "c" { return 5 }
    if !ssa_function_external(lowered[0]) { return 6 }
    return 0
}
