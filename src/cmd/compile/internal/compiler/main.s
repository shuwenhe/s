package compile.internal
import (
    "compile.internal.semantic"
    "compile.internal.syntax"
    "compile.internal.mono"
    "compile.internal.ir.lower"
)

// Host intrinsic functions for file I/O
extern "intrinsic" func __host_read_to_string(string path) string
extern "intrinsic" func __host_write_text_file(string path, string data) int
extern "intrinsic" func __host_char_at(string source, int index) string
extern "intrinsic" func host_args() string[]

struct compiler_program_identity {
    string package_name
    string entry_symbol
}

func compiler_count_package_declarations(string source) int {
    count := 0
    line_start := 0
    i := 0
    while i <= len(source) {
        if i == len(source) || __host_char_at(source, i) == "\n" {
            line := ""
            if i > line_start { line = __host_slice(source, line_start, i) }
            if compiler_starts_with_trimmed(line, "package ") { count = count + 1 }
            line_start = i + 1
        }
        i = i + 1
    }
    return count
}

func compiler_count_ast_functions(source_file file) int {
    count := 0
    i := 0
    for i < len(file.items) {
        switch file.items[i] {
            item.function(_): count = count + 1,
            item.method(_): count = count + 1,
            _: (),
        }
        i = i + 1
    }
    return count
}

func compiler_main(string[] args) int {
    // Every output mode must reject input aliases before opening an output.
    // Unit compilation puts the output first and may read several sources.
    if compiler_output_overwrites_input(args) {
        eprintln("compiler: output must not overwrite input source")
        return 2
    }
    if len(args) == 4 && args[1] == "--canonical-ast-check" {
        source := __host_read_to_string(args[2])
        if source == "" { eprintln("compiler: empty or unreadable input"); return 1 }
        parsed, parse_err := compile.internal.syntax.parse_source(source)
          if compile.internal.syntax.parse_source_status(source) != 0 {
              eprintln("canonical-ast-error: parse failed")
              return 1
          }
        semantic_result := compile.internal.semantic.check_source_file(parsed, source)
        if len(semantic_result.errors) > 0 {
            error := semantic_result.errors[0]
            eprintln("canonical-ast-error: semantic " + error.code + ": " + error.message)
            return 1
        }
        result := "canonical-ast package=" + parsed.pkg + " source_file=canonical semantic=checked"
        if __host_write_text_file(args[3], result + "\n") != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if len(args) == 4 && args[1] == "build" {
        return handle_build_command(args[2], args[3])
    }
    if len(args) == 5 && args[1] == "build" && args[3] == "-o" {
        return handle_build_command(args[2], args[4])
    }
    if len(args) == 4 && args[1] == "--emit-native-object" {
        return native_build_object(args[2], args[3])
    }
    if len(args) == 4 && (args[1] == "--emit-amd64" || args[1] == "--emit-amd64-executable") {
        return native_emit_asm_file(args[2], args[3], args[1] == "--emit-amd64-executable")
    }
    if len(args) >= 2 && args[1] == "--compile-unit" {
        return handle_compile_unit(args)
    }
    if len(args) >= 2 && args[1] == "--emit-bin" {
        return handle_emit_bin(args)
    }
    
    // Default mode: compile S source to IR
    // Usage: compiler <input.s> <output.ir>
    if len(args) == 3 {
        source := __host_read_to_string(args[1])
        if source == "" { eprintln("compiler: empty or unreadable input"); return 1 }
        ir := emit_canonical_mir_public(source)
        if compiler_starts_with_trimmed(ir, "mir-error:") {
            eprintln(ir)
            return 1
        }
        if __host_write_text_file(args[2], ir) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if len(args) != 4 || (args[1] != "stage5-name-resolution-proof" && args[1] != "declaration-ref-proof" && args[1] != "type-checking-proof" && args[1] != "type-facts-observation-proof" && args[1] != "canonical-type-ref-proof" && args[1] != "canonical-semantic-proof" && args[1] != "canonical-lowering-proof" && args[1] != "canonical-mir-verification-proof" && args[1] != "canonical-ownership-proof" && args[1] != "canonical-monomorphization-proof" && args[1] != "canonical-optimization-proof" && args[1] != "canonical-layout-proof" && args[1] != "canonical-abi-proof" && args[1] != "canonical-codegen-proof" && args[1] != "canonical-regalloc-proof" && args[1] != "--emit-c" && args[1] != "--emit-lowered-view" && args[1] != "--emit-mir" && args[1] != "--emit-mir-after-drop" && args[1] != "--emit-mir-place" && args[1] != "--emit-mir-movepath" && args[1] != "--emit-mir-partial-move" && args[1] != "--emit-mir-reinit" && args[1] != "--emit-mir-partial-drop" && args[1] != "--emit-mir-place-borrow" && args[1] != "--emit-mir-reference-liveness" && args[1] != "--emit-mir-loan-liveness" && args[1] != "--emit-mir-region-constraints" && args[1] != "--emit-mir-region-solver" && args[1] != "--emit-mir-nll-borrow-check" && args[1] != "--emit-mir-nll-shadow" && args[1] != "--emit-mir-nll-real-cfg" && args[1] != "--emit-mir-ownership-solver-check" && args[1] != "--emit-mir-nll-ownership") {
        eprintln("usage: s_compiler (stage5-name-resolution-proof|declaration-ref-proof|type-checking-proof|type-facts-observation-proof|canonical-type-ref-proof|canonical-semantic-proof|canonical-lowering-proof|canonical-mir-verification-proof|canonical-ownership-proof|canonical-monomorphization-proof|canonical-optimization-proof|canonical-layout-proof|canonical-abi-proof|canonical-codegen-proof|canonical-regalloc-proof|--emit-c|--emit-lowered-view|--emit-mir|--emit-mir-after-drop|--emit-mir-place|--emit-mir-movepath|--emit-mir-partial-move|--emit-mir-reinit|--emit-mir-partial-drop|--emit-mir-place-borrow|--emit-mir-reference-liveness|--emit-mir-loan-liveness|--emit-mir-region-constraints|--emit-mir-region-solver|--emit-mir-nll-borrow-check|--emit-mir-nll-shadow|--emit-mir-nll-real-cfg|--emit-mir-ownership-solver-check|--emit-mir-nll-ownership) input.s output")
        return 2
    }
    
    source := __host_read_to_string(args[2])
    if source == "" { eprintln("compiler: empty or unreadable input"); return 1 }
    if args[1] == "stage5-name-resolution-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage5_input_authority_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "declaration-ref-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage6_declaration_ref_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "type-checking-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage7_type_checking_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "type-facts-observation-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage7_observation_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-type-ref-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage8_canonical_type_ref_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-semantic-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage9_semantic_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-lowering-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage10_lowering_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-mir-verification-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage11_mir_verification_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-ownership-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage12_ownership_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-monomorphization-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage13_monomorphization_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-optimization-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage14_optimization_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-layout-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage15_layout_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-abi-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage16_abi_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-codegen-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage17_codegen_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "canonical-regalloc-proof" {
        if __host_write_text_file(args[3], compiler_emit_stage18_regalloc_proof(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "--emit-lowered-view" {
        if __host_write_text_file(args[3], compiler_emit_lowered_view(source)) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "--emit-mir-place" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_place(source))
    }
    if args[1] == "--emit-mir-movepath" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_movepath(source))
    }
    if args[1] == "--emit-mir-partial-move" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_partial_move(source))
    }
    if args[1] == "--emit-mir-reinit" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_reinit(source))
    }
    if args[1] == "--emit-mir-partial-drop" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_partial_drop(source))
    }
    if args[1] == "--emit-mir-place-borrow" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_place_borrow(source))
    }
    if args[1] == "--emit-mir-reference-liveness" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_reference_liveness(source))
    }
    if args[1] == "--emit-mir-loan-liveness" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_loan_liveness(source))
    }
    if args[1] == "--emit-mir-region-constraints" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_region_constraints(source))
    }
    if args[1] == "--emit-mir-region-solver" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_region_solver(source))
    }
    if args[1] == "--emit-mir-nll-borrow-check" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_nll_borrow_check(source))
    }
    if args[1] == "--emit-mir-nll-shadow" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_nll_shadow(source))
    }
    if args[1] == "--emit-mir-nll-real-cfg" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_nll_real_cfg(source))
    }
    if args[1] == "--emit-mir-ownership-solver-check" {
        if __host_write_text_file(args[3], compiler_emit_ownership_solver_check()) != 0 { eprintln("compiler: cannot write output"); return 1 }
        return 0
    }
    if args[1] == "--emit-mir-nll-ownership" {
        return compiler_write_diagnostic(args[3], compiler_emit_mir_nll_ownership(source))
    }
    if args[1] == "--emit-mir" || args[1] == "--emit-mir-after-drop" {
        elaborate := args[1] == "--emit-mir-after-drop"
        return compiler_write_diagnostic(args[3], compiler_emit_mir(source, elaborate))
    }
    result := compiler_compile(source)
    if result.error != "" { eprintln(result.error); return 1 }
    if __host_write_text_file(args[3], result.code) != 0 { eprintln("compiler: cannot write output"); return 1 }
    return 0
}

func compiler_write_diagnostic(string output, string text) int {
    if compiler_starts_with_trimmed(text, "mir-error") {
        eprintln(text)
        return 1
    }
    if __host_write_text_file(output, text) != 0 {
        eprintln("compiler: cannot write output")
        return 1
    }
    return 0
}

func compiler_output_overwrites_input(string[] args) bool {
    if len(args) >= 4 && args[1] == "--compile-unit" {
        i := 3
        while i < len(args) {
            if args[2] == args[i] || __host_same_file(args[2], args[i]) { return true }
            i = i + 1
        }
        return false
    }
    if len(args) == 5 && args[1] == "build" && args[3] == "-o" {
        return args[2] == args[4] || __host_same_file(args[2], args[4])
    }
    if len(args) == 4 {
        return args[2] == args[3] || __host_same_file(args[2], args[3])
    }
    if len(args) == 3 {
        return args[1] == args[2] || __host_same_file(args[1], args[2])
    }
    return false
}

func compiler_remove_duplicate_packages(string source) string {
    // Remove all but the first 'package' declaration for multi-file compilation
    result := ""
    seen_package := false
    in_package_line := false
    line_start := 0
    i := 0
    while i <= len(source) {
        if i == len(source) || __host_char_at(source, i) == "\n" {
            line := ""
            if i > line_start {
                line = __host_slice(source, line_start, i)
            }
            if !in_package_line {
                if compiler_starts_with_trimmed(line, "package ") {
                    if seen_package {
                        in_package_line = true
                        line_start = i + 1
                        i = i + 1
                        continue
                    } else {
                        seen_package = true
                    }
                }
            } else if compiler_starts_with_trimmed(line, "package ") || (line != "" && !compiler_starts_with_trimmed(line, "//")) {
                if !compiler_starts_with_trimmed(line, "package ") {
                    in_package_line = false
                    line_start = line_start - 1
                    i = line_start
                    continue
                }
            }
            if !in_package_line {
                result = result + line
                if i < len(source) { result = result + "\n" }
            }
            line_start = i + 1
        }
        i = i + 1
    }
    return result
}

func compiler_starts_with_trimmed(string line, string prefix) bool {
    i := 0
    while i < len(line) && (__host_char_at(line, i) == " " || __host_char_at(line, i) == "\t") {
        i = i + 1
    }
    if i + len(prefix) > len(line) { return false }
    j := 0
    while j < len(prefix) {
        if __host_char_at(line, i + j) != __host_char_at(prefix, j) { return false }
        j = j + 1
    }
    return true
}

func compiler_last_index(string text, string needle) int {
    if needle == "" || len(text) < len(needle) { return -1 }
    i := len(text) - len(needle)
    for i >= 0 {
        if __host_slice(text, i, i + len(needle)) == needle { return i }
        i = i - 1
    }
    return -1
}

func compiler_identity_package_from_symbol(string symbol) string {
    split := compiler_last_index(symbol, ".")
    if split > 0 { return __host_slice(symbol, 0, split) }
    if split == 0 { return "__root" }
    return ""
}

func compiler_identity_name_from_symbol(string symbol) string {
    split := compiler_last_index(symbol, ".")
    if split >= 0 && split + 1 < len(symbol) { return __host_slice(symbol, split + 1, len(symbol)) }
    return symbol
}

func compiler_recover_program_identity(mir_program program) compiler_program_identity {
    package_name := program.package_name
    entry_symbol := program.entry_symbol
    first_symbol := ""
    i := 0
    for i < len(program.functions) {
        symbol := program.functions[i].symbol
        if first_symbol == "" && symbol != "" { first_symbol = symbol }
        candidate_pkg := compiler_identity_package_from_symbol(symbol)
        candidate_name := compiler_identity_name_from_symbol(symbol)
        if package_name == "" && candidate_pkg != "" { package_name = candidate_pkg }
        if candidate_name == "main" && entry_symbol == "" {
            entry_symbol = symbol
            if package_name == "" && candidate_pkg != "" { package_name = candidate_pkg }
            break
        }
        i = i + 1
    }
    if entry_symbol == "" { entry_symbol = first_symbol }
    if package_name == "" { package_name = compiler_identity_package_from_symbol(entry_symbol) }
    if entry_symbol == "" && package_name != "" {
        entry_symbol = package_name + ".main"
    }
    if package_name == "" && entry_symbol != "" { package_name = "__root" }
    return compiler_program_identity { package_name: package_name, entry_symbol: entry_symbol }
}

func compiler_with_program_identity(mir_program program, string package_name, string entry_symbol) mir_program {
    return mir_program {
        package_name: package_name,
        entry_symbol: entry_symbol,
        functions: program.functions,
        calls: program.calls,
        enums: program.enums,
        records: program.records,
        globals: program.globals,
    }
}

func compile_unit_source_to_mir(string source, int file_count) mir_program_result {
    empty := mir_program { package_name: "", entry_symbol: "", functions: mir_program_function[](), calls: mir_program_call[](), enums: mir_program_enum[](), records: mir_program_record[](), globals: mir_program_global[]() }
    trace := runtime_env_get("S_CANONICAL_TRACE", "") == "1"
    progress := runtime_env_get("S_BOOTSTRAP_PROGRESS", "") == "1"
    identity_trace := runtime_env_get("S_IDENTITY_TRACE", "") == "1"
    eprintln("IDTRACE boundary=B source_join files=" + amd64_integer(file_count) + " bytes=" + amd64_integer(len(source)) + " package_decls=" + amd64_integer(compiler_count_package_declarations(source)))
    if trace { eprintln("canonical: compile-unit MIR pipeline start") }
    if progress { eprintln("PARSING  0 / " + amd64_integer(file_count) + " files  current=combined source") }
    if trace { eprintln("canonical: parser begin") }
    if trace { eprintln("canonical: parser call enter") }
    parsed := compile.internal.syntax.parse_source_file(source)
    parse_error_message := compile.internal.syntax.parse_source_error_diagnostic(source)
    if trace { eprintln("canonical: parser call return") }
    if identity_trace {
        eprintln("IDTRACE boundary=C.parse parse_error_len=" + amd64_integer(len(parse_error_message)))
        eprintln("IDTRACE boundary=C.parse parsed_pkg_len=" + amd64_integer(len(parsed.pkg)))
        eprintln("IDTRACE boundary=C.parse parsed_items=" + amd64_integer(len(parsed.items)))
        if parse_error_message == "" { eprintln("IDTRACE boundary=C.parse parse_error_is_empty=true") }
        else { eprintln("IDTRACE boundary=C.parse parse_error_is_empty=false") }
    }
    if parse_error_message != "" {
        return mir_program_result { program: empty, error: "canonical parser: " + parse_error_message }
    }
    eprintln("IDTRACE boundary=C parse_ok input_bytes=" + amd64_integer(len(source)) + " ast_items=" + amd64_integer(len(parsed.items)) + " ast_functions=" + amd64_integer(compiler_count_ast_functions(parsed)) + " package_decls=" + amd64_integer(compiler_count_package_declarations(source)) + " pkg=" + parsed.pkg)
    if trace { eprintln("canonical: parser pkg=" + parsed.pkg) }
    if parsed.pkg == "" { return mir_program_result { program: empty, error: "canonical parser: missing package declaration" } }
    if progress { eprintln("PARSING  " + amd64_integer(file_count) + " / " + amd64_integer(file_count) + " files  current=done") }
    if trace { eprintln("canonical: parser complete") }
    checked := compile.internal.semantic.check_source_file_for_compile(parsed, source)
    if identity_trace {
        eprintln("IDTRACE boundary=D.semantic errors=" + amd64_integer(len(checked.errors)))
    }
    if len(checked.errors) != 0 {
        diagnostic := checked.errors[0]
        return mir_program_result {
            program: empty,
            error: "canonical semantic:" + amd64_integer(diagnostic.line) + ":" + amd64_integer(diagnostic.column) + ": " + diagnostic.code + ": " + diagnostic.message,
        }
    }
    annotated := compile.internal.mono.annotate_canonical_calls(parsed, checked, source)
    if annotated.error != "" { return mir_program_result { program: empty, error: "canonical annotation: " + annotated.error } }
    specialized := compile.internal.mono.monomorphize_file(annotated.file, checked)
    if specialized.error != "" { return mir_program_result { program: empty, error: "canonical monomorphization: " + specialized.error } }
    if specialized.invariant_errors != 0 { return mir_program_result { program: empty, error: "canonical monomorphization: unresolved generic function or call" } }
    elaborated := compile.internal.mono.elaborate_generic_types(specialized.file)
    if elaborated.error != "" { return mir_program_result { program: empty, error: "canonical type elaboration: " + elaborated.error } }
    flattened := compile.internal.mono.flatten_canonical_methods(elaborated.file)
    if flattened.error != "" { return mir_program_result { program: empty, error: "canonical method lowering: " + flattened.error } }
    if trace { eprintln("canonical: MIR lowering begin") }
    eprintln("IDTRACE boundary=D pre_lower ast_items=" + amd64_integer(len(flattened.file.items)) + " ast_functions=" + amd64_integer(compiler_count_ast_functions(flattened.file)) + " pkg=" + flattened.file.pkg)
    lowered := compile.internal.ir.lower.lower_source_program(flattened.file)
    if identity_trace {
        eprintln("IDTRACE boundary=E.lower lowered_error_len=" + amd64_integer(len(lowered.error)))
        eprintln("IDTRACE boundary=E.lower lowered_pkg_len=" + amd64_integer(len(lowered.program.package_name)))
        eprintln("IDTRACE boundary=E.lower lowered_entry_len=" + amd64_integer(len(lowered.program.entry_symbol)))
        eprintln("IDTRACE boundary=E.lower lowered_functions=" + amd64_integer(len(lowered.program.functions)))
    }
    if lowered.error != "" { return mir_program_result { program: empty, error: lowered.error } }
    eprintln("IDTRACE boundary=D post_lower mir_functions=" + amd64_integer(len(lowered.program.functions)) + " mir_globals=" + amd64_integer(len(lowered.program.globals)) + " pkg_len=" + amd64_integer(len(lowered.program.package_name)) + " pkg=" + lowered.program.package_name + " entry_len=" + amd64_integer(len(lowered.program.entry_symbol)) + " entry=" + lowered.program.entry_symbol + " pkg_ptr=N/A entry_ptr=N/A")
    if trace { eprintln("canonical: compile-unit MIR pipeline complete") }
    if progress { eprintln("CHECK complete") }
    if trace { eprintln("canonical: MIR complete") }
    return lowered
}

// Keep one newline per file, in argument order. Balanced concatenation bounds
// retained source text to O(bytes * files) while staying bootstrap-stable.
func canonical_join_sources(string[] sources) string {
    parts := string[]()
    i := 0
    while i < len(sources) {
        parts.push(sources[i] + "\n")
        i = i + 1
    }
    while len(parts) > 1 {
        next := string[]()
        i = 0
        while i < len(parts) {
            if i + 1 < len(parts) {
                next.push(parts[i] + parts[i + 1])
                i = i + 2
            } else {
                next.push(parts[i])
                i = i + 1
            }
        }
        parts = next
    }
    if len(parts) == 0 { return "" }
    return parts[0]
}

func handle_compile_unit(string[] args) int {
    if len(args) < 4 {
        eprintln("usage: --compile-unit <output.ir> <input.s>...")
        return 2
    }
    output := args[2]
    if output == "" { eprintln("compiler: empty output path"); return 2 }
    if !native_target_protocol_supported() {
        eprintln("native compiler: unsupported target " + native_target_os() + "/" + native_target_arch() + "; supported targets: linux/amd64, linux/arm64")
        return 2
    }
    if !native_target_codegen_supported() {
        eprintln("native compiler: linux/arm64 code generation is not implemented (planned in R3)")
        return 2
    }
    sources := string[]()
    progress := runtime_env_get("S_BOOTSTRAP_PROGRESS", "") == "1"
    identity_trace := runtime_env_get("S_IDENTITY_TRACE", "") == "1"
    total_bytes := 0
    i := 3
    for i < len(args) {
        if args[i] == output || __host_same_file(args[i], output) {
            eprintln("native compiler: output must not overwrite input source")
            return 2
        }
        if progress { eprintln("  READ " + args[i]) }
        part := __host_read_source(args[i])
        if part == "" {
            eprintln("compiler: empty or unreadable input: " + args[i])
            return 1
        }
        sources.push(part)
        total_bytes = total_bytes + len(part)
        i = i + 1
    }
    if len(sources) == 0 {
        eprintln("compiler: empty compile unit")
        return 1
    }
    if progress {
        eprintln("IDTRACE boundary=A source_load files=" + amd64_integer(len(sources)) + " bytes=" + amd64_integer(total_bytes) + " first=" + args[3] + " last=" + args[len(args) - 1])
    }
    if progress { eprintln("  CHECK " + output) }
    source := canonical_join_sources(sources)
    dump_path := runtime_env_get("S_IDENTITY_DUMP_SOURCE", "")
    if dump_path != "" {
        _ = __host_write_text_file(dump_path, source)
    }
    empty := mir_program { package_name: "", entry_symbol: "", functions: mir_program_function[](), calls: mir_program_call[](), enums: mir_program_enum[](), records: mir_program_record[](), globals: mir_program_global[]() }
    trace := runtime_env_get("S_CANONICAL_TRACE", "") == "1"
    eprintln("IDTRACE boundary=B source_join files=" + amd64_integer(len(sources)) + " bytes=" + amd64_integer(len(source)) + " package_decls=" + amd64_integer(compiler_count_package_declarations(source)))
    if trace { eprintln("canonical: compile-unit MIR pipeline start") }
    if progress { eprintln("PARSING  0 / " + amd64_integer(len(sources)) + " files  current=combined source") }
    parsed := compile.internal.syntax.parse_source_file(source)
    parse_error_message := compile.internal.syntax.parse_source_error_diagnostic(source)
    if identity_trace {
        if len(source) > 0 { eprintln("IDTRACE boundary=C.parse source_ch0=" + __host_char_at(source, 0)) }
        parse_status := compile.internal.syntax.parse_source_status(source)
        parse_diag := compile.internal.syntax.parse_source_error_diagnostic(source)
        parse_input_len := compile.internal.syntax.parse_source_input_len(source)
        eprintln("IDTRACE boundary=C.parse status=" + amd64_integer(parse_status))
        eprintln("IDTRACE boundary=C.parse input_len=" + amd64_integer(parse_input_len))
        eprintln("IDTRACE boundary=C.parse diag_len=" + amd64_integer(len(parse_diag)))
        eprintln("IDTRACE boundary=C.parse parse_error_len=" + amd64_integer(len(parse_error_message)))
        eprintln("IDTRACE boundary=C.parse parsed_pkg_len=" + amd64_integer(len(parsed.pkg)))
        eprintln("IDTRACE boundary=C.parse parsed_items=" + amd64_integer(len(parsed.items)))
    }
    if parse_error_message != "" {
        eprintln("canonical parser: " + parse_error_message)
        return 1
    }
    if parsed.pkg == "" { eprintln("canonical parser: missing package declaration"); return 1 }
    if progress { eprintln("PARSING  " + amd64_integer(len(sources)) + " / " + amd64_integer(len(sources)) + " files  current=done") }
    checked := compile.internal.semantic.check_source_file_for_compile(parsed, source)
    if identity_trace { eprintln("IDTRACE boundary=D.semantic errors=" + amd64_integer(len(checked.errors))) }
    if len(checked.errors) != 0 {
        di := 0
        while di < len(checked.errors) && di < 8 {
            diagnostic := checked.errors[di]
            anchor_suffix := ""
            if diagnostic.anchor != "" { anchor_suffix = " [anchor=" + diagnostic.anchor + "]" }
            eprintln("canonical semantic:" + amd64_integer(diagnostic.line) + ":" + amd64_integer(diagnostic.column) + ": " + diagnostic.code + ": " + diagnostic.message + anchor_suffix)
            di = di + 1
        }
        return 1
    }
    annotated := compile.internal.mono.annotate_canonical_calls(parsed, checked, source)
    if annotated.error != "" { eprintln("canonical annotation: " + annotated.error); return 1 }
    specialized := compile.internal.mono.monomorphize_file(annotated.file, checked)
    if specialized.error != "" { eprintln("canonical monomorphization: " + specialized.error); return 1 }
    if specialized.invariant_errors != 0 { eprintln("canonical monomorphization: unresolved generic function or call"); return 1 }
    elaborated := compile.internal.mono.elaborate_generic_types(specialized.file)
    if elaborated.error != "" { eprintln("canonical type elaboration: " + elaborated.error); return 1 }
    flattened := compile.internal.mono.flatten_canonical_methods(elaborated.file)
    if flattened.error != "" { eprintln("canonical method lowering: " + flattened.error); return 1 }
    lowered := compile.internal.ir.lower.lower_source_program(flattened.file)
    if identity_trace {
        eprintln("IDTRACE boundary=E.lower lowered_error_len=" + amd64_integer(len(lowered.error)))
        eprintln("IDTRACE boundary=E.lower lowered_pkg_len=" + amd64_integer(len(lowered.program.package_name)))
        eprintln("IDTRACE boundary=E.lower lowered_entry_len=" + amd64_integer(len(lowered.program.entry_symbol)))
        eprintln("IDTRACE boundary=E.lower lowered_functions=" + amd64_integer(len(lowered.program.functions)))
    }
    if lowered.error != "" { eprintln(lowered.error); return 1 }
    program := lowered.program
    if identity_trace {
        eprintln("IDTRACE boundary=F.result mirrored_error_len=0")
        eprintln("IDTRACE boundary=F.result mirrored_pkg_len=" + amd64_integer(len(program.package_name)))
        eprintln("IDTRACE boundary=F.result mirrored_entry_len=" + amd64_integer(len(program.entry_symbol)))
        eprintln("IDTRACE boundary=F.result mirrored_functions=" + amd64_integer(len(program.functions)))
    }
    if progress {
        eprintln("IDTRACE boundary=E pre_codegen mir_functions=" + amd64_integer(len(program.functions)) + " mir_globals=" + amd64_integer(len(program.globals)) + " pkg_len=" + amd64_integer(len(program.package_name)) + " pkg=" + program.package_name + " entry_len=" + amd64_integer(len(program.entry_symbol)) + " entry=" + program.entry_symbol + " pkg_ptr=N/A entry_ptr=N/A")
    }
    if program.package_name == "" || program.entry_symbol == "" {
        recovered := compiler_recover_program_identity(program)
        program = compiler_with_program_identity(program, recovered.package_name, recovered.entry_symbol)
        if identity_trace {
            eprintln("IDTRACE boundary=F.recover recovered_pkg_len=" + amd64_integer(len(program.package_name)))
            eprintln("IDTRACE boundary=F.recover recovered_entry_len=" + amd64_integer(len(program.entry_symbol)))
        }
        if progress {
            eprintln("IDTRACE boundary=E recovered pkg_len=" + amd64_integer(len(program.package_name)) + " pkg=" + program.package_name + " entry_len=" + amd64_integer(len(program.entry_symbol)) + " entry=" + program.entry_symbol)
        }
    }
    if program.package_name == "" || program.entry_symbol == "" {
        eprintln("compiler: missing program identity after MIR lowering")
        return 1
    }
    if runtime_env_get("S_CANONICAL_TRACE", "") == "1" { eprintln("canonical: native assembly begin") }
    if progress { eprintln("  CODEGEN " + output) }
    emitted := native_program_assembly(program, true)
    if emitted.error != "" { eprintln(emitted.error); return 1 }
    // This: is target assembly, not seed IR or the legacy C backend's output.
    artifact_header := native_artifact_header_for_target()
    if artifact_header == "" {
        eprintln("compiler: unsupported target artifact protocol for " + native_target_os() + "/" + native_target_arch())
        return 2
    }
    artifact := artifact_header + emitted.assembly
    if progress { eprintln("  WRITE " + output) }
    if __host_write_text_file(output, artifact) != 0 { eprintln("compiler: cannot write output"); return 1 }
    if runtime_env_get("S_CANONICAL_TRACE", "") == "1" { eprintln("canonical: artifact written") }
    return 0
}

func handle_emit_bin(string[] args) int {
    if len(args) != 4 {
        eprintln("usage: --emit-bin <input.sasm> <output.bin>")
        return 2
    }
    if !native_target_protocol_supported() {
        eprintln("native compiler: unsupported target " + native_target_os() + "/" + native_target_arch() + "; supported targets: linux/amd64, linux/arm64")
        return 2
    }
    artifact := __host_read_source(args[2])
    expected_header := native_artifact_header_for_target()
    if expected_header == "" {
        eprintln("compiler: unsupported target artifact protocol for " + native_target_os() + "/" + native_target_arch())
        return 2
    }
    detected_header := native_artifact_detect_header(artifact)
    if detected_header == "" {
        if len(artifact) >= len("# S-NATIVE-") && __host_slice(artifact, 0, len("# S-NATIVE-")) == "# S-NATIVE-" {
            eprintln("compiler: unknown native assembly artifact protocol version")
            return 1
        }
        eprintln("compiler: malformed native assembly artifact header")
        return 1
    }
    if detected_header != expected_header {
        eprintln("compiler: artifact target mismatch: expected " + native_target_os() + "/" + native_target_arch())
        return 1
    }
    return native_install_assembly(artifact, args[2], args[3], true)
}

func native_artifact_header_for_target() string {
    return native_artifact_header_for_arch(native_target_arch())
}

func native_artifact_header_for_arch(string arch) string {
    if arch == "amd64" { return "# S-NATIVE-AMD64-V1\n" }
    if arch == "arm64" { return "# S-NATIVE-ARM64-V1\n" }
    return ""
}

func native_artifact_detect_header(string artifact) string {
    amd64_header := native_artifact_header_for_arch("amd64")
    arm64_header := native_artifact_header_for_arch("arm64")
    if len(artifact) > len(amd64_header) && __host_slice(artifact, 0, len(amd64_header)) == amd64_header { return amd64_header }
    if len(artifact) > len(arm64_header) && __host_slice(artifact, 0, len(arm64_header)) == arm64_header { return arm64_header }
    return ""
}

func handle_build_command(string input, string output) int {
    return native_build(input, output, "", false)
}
