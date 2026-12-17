package main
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
