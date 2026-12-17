package main
struct mir_program_parameter {
    int value_id
    string name
    string type_name
}
struct mir_program_instruction {
    string[] field_names
    string op
    int[] result_ids
    string[] result_types
    int[] operands
    int integer_value
    string symbol
}
struct mir_program_block {
    int[] successors
    int id
    mir_program_instruction[] instructions
    string terminator
    int[] return_values
}
struct mir_program_function {
    string symbol
    mir_program_parameter[] params
    string[] result_types
    mir_program_block[] blocks
    bool external
    string external_library
    string external_symbol
    string calling_convention
}
struct function_ssa_value {
    string symbol
    string[] field_names
    int id
    string op
    // Phi operands correspond to the owning block's predecessor order.
    int[] operands
    int block_id
    string type_name
    int integer_value
    int parameter_index
}
struct function_ssa_block {
    int id
    string label
    function_ssa_value[] values
    int[] predecessors
    int[] successors
    string terminator
    int[] terminator_values
}
struct function_ssa_function {
    string symbol
    string[] parameter_types
    string[] result_types
    function_ssa_block[] blocks
    int entry_block
    int exit_block
    string external_library
    string external_symbol
    string calling_convention
}
func program_signature_with_enums(string package_name, function_decl declaration, mir_program_enum[] enums) mir_program_function {
    params := mir_program_parameter[]()
    i := 0
    for i < len(declaration.sig.params) {
        parameter := declaration.sig.params[i]
        params = append(params, mir_program_parameter {
            value_id: i, name: parameter.name, type_name: program_enum_type(parameter.type_name, package_name, enums),
        })
        i = i + 1
    }
    results := string[]()
    if declaration.sig.return_type.is_some() {
        result_type := declaration.sig.return_type.unwrap()
        if result_type != "" { results = append(results, program_enum_type(result_type, package_name, enums)) }
    }
    library := ""
    external_symbol := ""
    convention := ""
    if declaration.body.is_none() {
        library = declaration.extern_library
        external_symbol = declaration.sig.name
        position := 0
        for position < len(library) {
            if __host_char_at(library, position) == ":" {
                external_symbol = __host_slice(library, position + 1, len(library))
                library = __host_slice(library, 0, position)
                break
            }
            position = position + 1
        }
        if library == "libc" || library == "c" || library == "sqlite3" { convention = "c" }
        if library == "intrinsic" { convention = "intrinsic" }
    }
    return mir_program_function {
        symbol: package_name + "." + declaration.sig.name, params: params,
        result_types: results, blocks: mir_program_block[](), external: declaration.body.is_none(),
        external_library: library, external_symbol: external_symbol, calling_convention: convention,
    }
}
func function_ssa_append_function(function_ssa_function[] functions, mir_program_function source_function, string[] parameter_types, function_ssa_block[] blocks) function_ssa_function[] {
    exit := -1
    count := 0
    b := 0
    for b < len(blocks) {
        if blocks[b].terminator == "return" { exit = blocks[b].id; count = count + 1 }
        b = b + 1
    }
    if count != 1 { exit = -1 }
    entry := -1
    if !source_function.external { entry = source_function.blocks[0].id }
    functions.push(function_ssa_function {
        symbol: source_function.symbol, parameter_types: parameter_types,
        result_types: source_function.result_types, blocks: blocks,
        entry_block: entry, exit_block: exit,
        external_library: source_function.external_library, external_symbol: source_function.external_symbol, calling_convention: source_function.calling_convention,
    })
    return functions
}
struct test_option_string { bool present; string value }
func (test_option_string o) is_some() bool { return o.present }
func (test_option_string o) unwrap() string { return o.value }
struct test_option_body { bool present }
func (test_option_body o) is_none() bool { return !o.present }
struct test_parameter { string name; string type_name }
struct test_signature { string name; test_parameter[] params; test_option_string return_type }
struct function_decl { test_signature sig; test_option_body body; string extern_library }
struct mir_program_enum { string symbol }
func program_enum_type(string type_name, string pkg, mir_program_enum[] enums) string { return type_name }
extern "intrinsic" func __host_char_at(string text, int index) string
extern "intrinsic" func __host_slice(string text, int start, int end) string
func main() int {
    types := ["i32", "u32", "i64", "u64"]
    i := 0
    for i < len(types) {
        d := function_decl { sig: test_signature { name: "foreign", params: [test_parameter { name: "value", type_name: types[i] }], return_type: test_option_string { present: true, value: types[i] } }, body: test_option_body { present: false }, extern_library: "libc:foreign" }
        mir := program_signature_with_enums("main", d, mir_program_enum[]{})
        if len(mir.params) != 1 || mir.params[0].type_name != types[i] || mir.result_types[0] != types[i] { return 1 }
        lowered := function_ssa_append_function(function_ssa_function[]{}, mir, [mir.params[0].type_name], function_ssa_block[]{})
        if lowered[0].parameter_types[0] != types[i] || lowered[0].result_types[0] != types[i] { return 2 }
        i = i + 1
    }
    return 0
}
