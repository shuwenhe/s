package compile.internal


// Host tool boundary only. These primitives never execute the input S program.
// Native applications contain the selected instructions and Linux startup only.
extern "intrinsic" func __host_run_argv(string[] args) int
extern "intrinsic" func __host_same_file(string left, string right) bool
extern "intrinsic" func __host_rename_file(string from, string to) int
extern "intrinsic" func __host_make_temp_dir_in(string directory) string
extern "intrinsic" func __host_read_source(string path) string

func native_target_supported() bool {
    return native_target_protocol_supported()
}

func native_target_os() string {
    return runtime_env_get("S_TARGET_OS", "linux")
}

func native_detect_host_arch() string {
    host := runtime_env_get("HOSTTYPE", "")
    if host == "" {
        host = runtime_env_get("MACHTYPE", "")
    }
    if host == "x86_64" || host == "amd64" || host == "x64" || host == "x86_64-pc-linux-gnu" || host == "x86_64-unknown-linux-gnu" {
        return "amd64"
    }
    if host == "aarch64" || host == "arm64" || host == "aarch64-unknown-linux-gnu" {
        return "arm64"
    }
    return "amd64"
}

func native_target_arch() string {
    target := runtime_env_get("S_TARGET_ARCH", "")
    if target != "" {
        return target
    }
    return native_detect_host_arch()
}

func native_target_protocol_supported() bool {
    os := native_target_os()
    arch := native_target_arch()
    if os != "linux" { return false }
    return arch == "amd64" || arch == "arm64"
}

func native_target_codegen_supported() bool {
    return native_target_os() == "linux" && (native_target_arch() == "amd64" || native_target_arch() == "arm64")
}

func native_target_install_supported() bool {
    return native_target_os() == "linux" && (native_target_arch() == "amd64" || native_target_arch() == "arm64")
}

func native_program_assembly(mir_program program, bool executable) amd64_program_result {
    lowered := lower_function_mir_to_ssa(program)
    if lowered.error != "" { return amd64_program_result { assembly: "", error: lowered.error } }
    target_arch := native_target_arch()
    if executable {
        if target_arch == "arm64" {
            error := arm64_validate_program(lowered.program)
            if error != "" { return amd64_program_result { assembly: "", error: error } }
        } else {
            error := amd64_validate_program(lowered.program)
            if error != "" { return amd64_program_result { assembly: "", error: error } }
        }
        lowered.program = ssa_executable_program(lowered.program)
    }
    emitted := amd64_program_result { assembly: "", error: "native compiler: unsupported target architecture for code generation: " + target_arch }
    if target_arch == "arm64" {
        emitted = emit_function_ssa_arm64(lowered.program)
    } else {
        emitted = emit_function_ssa_amd64(lowered.program)
    }
    if emitted.error != "" { return emitted }
    if executable {
        startup := amd64_program_result { assembly: "", error: "native compiler: unsupported target architecture for startup: " + target_arch }
        if target_arch == "arm64" {
            startup = arm64_executable_startup(lowered.program)
        } else {
            startup = amd64_executable_startup(lowered.program)
        }
        if startup.error != "" { return startup }
        return amd64_program_result { assembly: emitted.assembly + startup.assembly, error: "" }
    }
    return emitted
}

func native_emit_asm_file(string input, string output, bool executable) int {
    if !native_target_protocol_supported() {
        eprintln("native compiler: unsupported target " + native_target_os() + "/" + native_target_arch() + "; supported targets: linux/amd64, linux/arm64")
        return 2
    }
    if !native_target_codegen_supported() {
        eprintln("native compiler: target code generation is unsupported for " + native_target_os() + "/" + native_target_arch())
        return 2
    }
    if input == output || __host_same_file(input, output) {
        eprintln("native compiler: output must not overwrite input source")
        return 2
    }
    source := __host_read_source(input)
    if source == "" { eprintln("native compiler: empty or unreadable input"); return 1 }
    mirrored := canonical_source_to_mir(source)
    if mirrored.error != "" { eprintln(mirrored.error); return 1 }
    emitted := native_program_assembly(mirrored.program, executable)
    if emitted.error != "" { eprintln(emitted.error); return 1 }
    if __host_write_text_file(output, emitted.assembly) != 0 {
        eprintln("native compiler: cannot write assembly: " + output)
        return 1
    }
    return 0
}

func native_output_directory(string output) string {
    last := -1
    i := 0
    for i < len(output) {
        if __host_char_at(output, i) == "/" { last = i }
        i = i + 1
    }
    if last < 0 { return "." }
    if last == 0 { return "/" }
    return __host_slice(output, 0, last)
}

func native_remove_temporary(string directory) int {
    return __host_run_argv(["rm", "-rf", "--", directory])
}

func native_install_program(mir_program program, string input, string output, string ssa_margin_override, bool executable) int {
    if output == "" || input == output || __host_same_file(input, output) {
        eprintln("native compiler: output must not overwrite input source")
        return 2
    }
    if !native_target_protocol_supported() {
        eprintln("native compiler: unsupported target " + native_target_os() + "/" + native_target_arch() + "; supported targets: linux/amd64, linux/arm64")
        return 2
    }
    if !native_target_codegen_supported() {
        eprintln("native compiler: target code generation is unsupported for " + native_target_os() + "/" + native_target_arch())
        return 2
    }
    if ssa_margin_override != "" {
        eprintln("native compiler: SSA tuning overrides are not supported in P0")
        return 2
    }
    emitted := native_program_assembly(program, executable)
    if emitted.error != "" { eprintln(emitted.error); return 1 }
    external_libc := false
    f := 0
    for f < len(program.functions) {
        if program.functions[f].external && (program.functions[f].external_library == "libc" || program.functions[f].external_library == "c") {
            external_libc = true
        }
        f = f + 1
    }
    return native_install_assembly_with_libc(emitted.assembly, input, output, executable, external_libc)
}

// Assembly is a separate artifact boundary: emission does not re-read source
// or invoke the seed compiler. Only the selected assembler and linker run here.
func native_install_assembly(string assembly, string input, string output, bool executable) int {
    return native_install_assembly_with_libc(assembly, input, output, executable, false)
}

func native_install_assembly_with_libc(string assembly, string input, string output, bool executable, bool external_libc) int {
    if output == "" || input == output || __host_same_file(input, output) {
        eprintln("native compiler: output must not overwrite input artifact")
        return 2
    }
    if !native_target_protocol_supported() {
        eprintln("native compiler: unsupported target " + native_target_os() + "/" + native_target_arch() + "; supported targets: linux/amd64, linux/arm64")
        return 2
    }
    if !native_target_install_supported() {
        eprintln("native compiler: target installation is unsupported for " + native_target_os() + "/" + native_target_arch())
        return 2
    }
    directory := native_output_directory(output)
    if __host_run_argv(["mkdir", "-p", "--", directory]) != 0 {
        eprintln("native compiler: cannot create output directory")
        return 1
    }
    temporary := __host_make_temp_dir_in(directory)
    if temporary == "" { eprintln("native compiler: cannot create temporary directory"); return 1 }
    if temporary == directory || __host_same_file(temporary, directory) {
        eprintln("native compiler: host must create a private temporary directory")
        return 1
    }
    assembly_path := temporary + "/program.s"
    object_path := temporary + "/program.o"
    binary_path := temporary + "/program"
    if __host_write_text_file(assembly_path, assembly) != 0 {
        native_remove_temporary(temporary)
        eprintln("native compiler: cannot write temporary assembly")
        return 1
    }
    assembler := runtime_env_get("S_AS", "as")
    assemble_status := 1
    if native_target_arch() == "amd64" {
        assemble_status = __host_run_argv([assembler, "--64", "-o", object_path, assembly_path])
    } else if native_target_arch() == "arm64" {
        assemble_status = __host_run_argv([assembler, "-o", object_path, assembly_path])
    }
    if assemble_status != 0 {
        native_remove_temporary(temporary)
        eprintln("native compiler: assembler failed")
        return 1
    }
    final_path := object_path
    if executable {
        linker := runtime_env_get("S_LD", "ld")
        link_status := 1
        if native_target_arch() == "amd64" {
            if external_libc {
                dynamic_linker := runtime_env_get("S_DYNAMIC_LINKER", "/lib64/ld-linux-x86-64.so.2")
                link_status = __host_run_argv([linker, "-m", "elf_x86_64", "-dynamic-linker", dynamic_linker, "-o", binary_path, object_path, "-lc"])
            } else {
                link_status = __host_run_argv([linker, "-m", "elf_x86_64", "-nostdlib", "-o", binary_path, object_path])
            }
        } else if native_target_arch() == "arm64" {
            link_status = __host_run_argv([linker, "-m", "aarch64linux", "-nostdlib", "-e", "_start", "-o", binary_path, object_path])
        }
        if link_status != 0 {
            native_remove_temporary(temporary)
            eprintln("native compiler: linker failed")
            return 1
        }
        final_path = binary_path
    }
    // The temporary artifact shares the destination filesystem. Install only
    // after every stage succeeds; failed compilation leaves prior output intact.
    if __host_rename_file(final_path, output) != 0 {
        native_remove_temporary(temporary)
        eprintln("native compiler: cannot install executable: " + output)
        return 1
    }
    native_remove_temporary(temporary)
    if native_target_arch() == "amd64" {
        eprintln("native-codegen=structured-mir-to-ssa-to-amd64")
    } else if native_target_arch() == "arm64" {
        eprintln("native-install=artifact-to-linux-arm64-elf")
    }
    return 0
}

func native_build_program(mir_program program, string input, string output, string ssa_margin_override, bool nostdlib) int {
    // Startup remains libc-free; external libc declarations require linking libc.
    return native_install_program(program, input, output, ssa_margin_override, true)
}

func native_build_object_program(mir_program program, string input, string output, string ssa_margin_override) int {
    return native_install_program(program, input, output, ssa_margin_override, false)
}

func native_build_object(string input, string output) int {
    if input == output || __host_same_file(input, output) {
        eprintln("native compiler: output must not overwrite input source")
        return 2
    }
    source := __host_read_source(input)
    if source == "" { eprintln("native compiler: empty or unreadable input"); return 1 }
    mirrored := canonical_source_to_mir(source)
    if mirrored.error != "" { eprintln(mirrored.error); return 1 }
    return native_build_object_program(mirrored.program, input, output, "")
}

func native_build(string input, string output, string ssa_margin_override, bool nostdlib) int {
    if input == output || __host_same_file(input, output) {
        eprintln("native compiler: output must not overwrite input source")
        return 2
    }
    source := __host_read_source(input)
    if source == "" { eprintln("native compiler: empty or unreadable input"); return 1 }
    mirrored := canonical_source_to_mir(source)
    if mirrored.error != "" { eprintln(mirrored.error); return 1 }
    return native_build_program(mirrored.program, input, output, ssa_margin_override, nostdlib)
}
