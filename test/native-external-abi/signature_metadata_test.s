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
    function_decl d = function_decl { sig: test_signature { name: "foreign_labs", params: test_parameter[]{ test_parameter { name: "value", type_name: "int" } }, return_type: test_option_string { present: true, value: "int" } }, body: test_option_body { present: false }, extern_library: "libc:labs" }
    mir_program_function actual = program_signature_with_enums("main", d, mir_program_enum[]{})
    if actual.symbol != "main.foreign_labs" || !actual.external { return 1 }
    if actual.external_library != "libc" || actual.external_symbol != "labs" || actual.calling_convention != "c" { return 2 }
    if len(actual.params) != 1 || actual.params[0].type_name != "int" || len(actual.result_types) != 1 || actual.result_types[0] != "int" { return 3 }
    d.body.present = true
    actual = program_signature_with_enums("main", d, mir_program_enum[]{})
    if actual.external || actual.external_library != "" || actual.external_symbol != "" || actual.calling_convention != "" { return 4 }
    return 0
}
