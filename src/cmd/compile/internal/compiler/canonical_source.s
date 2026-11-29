package compile.internal
import (
    "compile.internal.syntax"
    "compile.internal.semantic"
    "compile.internal.mono"
    "compile.internal.ir.lower"
)

extern "intrinsic" func __host_char_at(string source, int index) string
extern "intrinsic" func __host_slice(string source, int start, int end) string

func canonical_source_to_mir(string source) mir_program_result {
    return canonical_source_files_to_mir(source, 1)
}

func canonical_source_files_to_mir(string source, int file_count) mir_program_result {
    empty := mir_program { package_name: "", entry_symbol: "", functions: mir_program_function[](), calls: mir_program_call[](), enums: mir_program_enum[](), records: mir_program_record[](), globals: mir_program_global[]() }
    trace := runtime_env_get("S_CANONICAL_TRACE", "") == "1"
    progress := runtime_env_get("S_BOOTSTRAP_PROGRESS", "") == "1"
    if progress { eprintln("PARSING  0 / " + amd64_integer(file_count) + " files  current=combined source") }
    if trace { eprintln("canonical: parser begin") }
    parsed, parse_error := compile.internal.syntax.parse_source(source)
    if parse_error.message != "" { return mir_program_result { program: empty, error: "canonical parser:" + amd64_integer(parse_error.line) + ": " + parse_error.message } }
    if parsed.pkg == "" { return mir_program_result { program: empty, error: "canonical parser: missing package declaration" } }
    if progress { eprintln("PARSING  " + amd64_integer(file_count) + " / " + amd64_integer(file_count) + " files  current=done") }
    if trace { eprintln("canonical: parser complete") }
    checked := compile.internal.semantic.check_source_file_for_compile(parsed, source)
    if trace { eprintln("canonical: semantic complete") }
    if len(checked.errors) != 0 { return mir_program_result { program: empty, error: canonical_semantic_diagnostic(source, checked.errors[0]) } }
    annotated := compile.internal.mono.annotate_canonical_calls(parsed, checked, source)
    if annotated.error != "" { return mir_program_result { program: empty, error: "canonical annotation: " + annotated.error } }
    if trace { eprintln("canonical: semantic call annotation complete") }
    specialized := compile.internal.mono.monomorphize_file(annotated.file, checked)
    if specialized.error != "" { return mir_program_result { program: empty, error: "canonical monomorphization: " + specialized.error } }
    if specialized.invariant_errors != 0 { return mir_program_result { program: empty, error: "canonical monomorphization: unresolved generic function or call" } }
    if trace { eprintln("canonical: function specialization complete") }
    if trace { eprintln("canonical: type elaboration begin") }
    elaborated := compile.internal.mono.elaborate_generic_types(specialized.file)
    if elaborated.error != "" { return mir_program_result { program: empty, error: "canonical type elaboration: " + elaborated.error } }
    if trace { eprintln("canonical: type specialization complete") }
    if trace { eprintln("canonical: method lowering begin") }
    flattened := compile.internal.mono.flatten_canonical_methods(elaborated.file)
    if flattened.error != "" { return mir_program_result { program: empty, error: "canonical method lowering: " + flattened.error } }
    if trace { eprintln("canonical: MIR lowering begin") }
    lowered := compile.internal.ir.lower.lower_source_program(flattened.file)
    if lowered.error != "" { return mir_program_result { program: empty, error: lowered.error } }
    if lowered.program.package_name == "" || lowered.program.entry_symbol == "" {
        return mir_program_result { program: empty, error: "canonical MIR lowering produced empty program identity" }
    }
    if progress { eprintln("CHECK complete") }
    if trace { eprintln("canonical: MIR complete") }
    return lowered
}

func canonical_semantic_diagnostic(string source, compile.internal.semantic.semantic_error diagnostic) string {
    message := "canonical semantic:" + amd64_integer(diagnostic.line) + ":" + amd64_integer(diagnostic.column)
        + ": " + diagnostic.code + ": " + diagnostic.message
    if diagnostic.anchor != "" { message = message + " [anchor=" + diagnostic.anchor + "]" }
    context := canonical_source_line(source, diagnostic.line)
    if context != "" { message = message + "\n" + context }
    return message
}

func canonical_source_line(string source, int wanted_line) string {
    line := 1
    start := 0
    index := 0
    for index < len(source) {
        ch := __host_char_at(source, index)
        if ch == "\n" {
            if line == wanted_line { return __host_slice(source, start, index) }
            line = line + 1
            start = index + 1
        }
        index = index + 1
    }
    if line == wanted_line { return __host_slice(source, start, len(source)) }
    return ""
}
