#!/bin/sh
set -eu



script_path=$(readlink -f -- "$0")
script_dir=$(CDPATH= cd -- "$(dirname -- "$script_path")" && pwd)

if [ -f "$script_dir/../makefile" ]; then

    root=$(CDPATH= cd -- "$script_dir/.." && pwd)

else

    root=$(CDPATH= cd -- "$script_dir/../.." && pwd)

fi

compiler="$root/bin/s_compiler"

if [ -z "${S_TARGET_OS:-}" ]; then
    S_TARGET_OS=linux
    export S_TARGET_OS
fi

if [ -z "${S_TARGET_ARCH:-}" ]; then
    case "$(uname -m)" in
        x86_64|amd64) S_TARGET_ARCH=amd64 ;;
        aarch64|arm64) S_TARGET_ARCH=arm64 ;;
    esac
    if [ -n "${S_TARGET_ARCH:-}" ]; then
        export S_TARGET_ARCH
    fi
fi

trace_authority() {

    if [ "${S_DRIVER_AUTHORITY_TRACE:-}" = "1" ]; then

        echo "$1" >&2

    fi

}



usage() {

    echo 'usage:' >&2

    echo '  s <input.s>' >&2

    echo '  s <input.s> -o <output>' >&2

    echo '  s -o <output> <input.s>' >&2

    echo '  s build <input.s> -o <output>' >&2
    echo '  s --version' >&2
    echo '  s run <input.s> [-- <program arguments>...]' >&2
    echo '  s test [<test.s>...]  (default: ./*_test.s; exit 0 passes)' >&2
    echo '  s build --legacy <input.s> -o <output>' >&2

    echo '  s --emit-c <input.s> <output.c>' >&2
    echo '  s --emit-amd64 <input.s> <output.s>' >&2
    echo '  s --emit-native-object <input.s> <output.o>' >&2
    echo '  s --emit-lowered-view <input.s> <output.view>' >&2
    echo '  s --emit-mir <input.s> <output.mir>' >&2
    echo '  s --emit-mir-after-drop <input.s> <output.mir>' >&2
    echo '  s --emit-mir-place <input.s> <output.mir>' >&2
    echo '  s --emit-mir-movepath <input.s> <output.mir>' >&2
    echo '  s --emit-mir-partial-move <input.s> <output.mir>' >&2
    echo '  s --emit-mir-reinit <input.s> <output.mir>' >&2
    echo '  s --emit-mir-partial-drop <input.s> <output.mir>' >&2
    echo '  s --emit-mir-place-borrow <input.s> <output.mir>' >&2
    echo '  s --emit-mir-reference-liveness <input.s> <output.mir>' >&2
    echo '  s --emit-mir-loan-liveness <input.s> <output.mir>' >&2
    echo '  s --emit-mir-region-constraints <input.s> <output.mir>' >&2
    echo '  s --emit-mir-region-solver <input.s> <output.mir>' >&2
    echo '  s --emit-mir-nll-borrow-check <input.s> <output.mir>' >&2
    echo '  s --emit-mir-nll-shadow <input.s> <output.mir>' >&2
    echo '  s --emit-mir-nll-real-cfg <input.s> <output.mir>' >&2
    echo '  s --emit-mir-ownership-solver-check <input.s> <output.mir>' >&2
    echo '  s --emit-mir-nll-ownership <input.s> <output.mir>' >&2

    echo '  s --seed <input.s> <output.ir>' >&2

    echo '  s --seed --emit-bin <input.ir> <output.bin>' >&2

}



default_output() {

    case "$1" in

        *.s) printf '%s\n' "${1%.*}" ;;

        *) printf '%s.out\n' "$1" ;;

    esac

}



ensure_compiler() {

    if [ ! -x "$compiler" ]; then
        if [ -d "$root/.git" ] || [ -f "$root/.git" ]; then
            make -C "$root" compiler >/dev/null
        else
            echo 's: compiler binary missing; reinstall the distribution' >&2
            exit 1
        fi

    fi

}

build_native() {
    python3 "$root/misc/scripts/s-build.py" "$root" "$1" "$2" ${3:+--single-entry}
}

if [ "$#" -eq 1 ] && [ "$1" = "--version" ]; then
    version=dev-unknown
    if [ -f "$root/VERSION" ]; then
        version=$(cat "$root/VERSION")
    elif revision=$(git -C "$root" rev-parse --short=9 HEAD 2>/dev/null); then
        version="dev-$revision"
    fi
    printf 'S compiler %s\n' "$version"
    if [ -f "$root/BUILD-INFO" ]; then
        cat "$root/BUILD-INFO"
    elif command -v git >/dev/null 2>&1 && git -C "$root" rev-parse --verify HEAD >/dev/null 2>&1; then
        printf 'source-revision %s\n' "$(git -C "$root" rev-parse HEAD)"
        if [ -n "$(git -C "$root" status --porcelain --untracked-files=no)" ]; then
            echo 'working-tree modified'
        fi
    fi
    exit 0
fi

if [ "$#" -ge 2 ] && [ "$1" = "run" ]; then
    shift
    source=$1
    shift
    if [ "$#" -gt 0 ] && [ "$1" = "--" ]; then shift; fi
    ensure_compiler
    work=$(mktemp -d "${TMPDIR:-/tmp}/s-run.XXXXXXXX")
    trap 'rm -rf "$work"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    build_native "$source" "$work/program"
    "$work/program" "$@"
    exit 0
fi

if [ "$#" -ge 1 ] && [ "$1" = "test" ]; then
    shift
    if [ "$#" -eq 0 ]; then set -- ./*_test.s; fi
    ensure_compiler
    work=$(mktemp -d "${TMPDIR:-/tmp}/s-test.XXXXXXXX")
    trap 'rm -rf "$work"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    status=0
    for source do
        if [ ! -f "$source" ]; then
            echo "s test: no test file: $source" >&2
            status=1
        elif build_native "$source" "$work/program" test; then
            if "$work/program"; then
                printf 'PASS %s\n' "$source"
            else
                result=$?
                printf 'FAIL %s (exit %s)\n' "$source" "$result" >&2
                status=1
            fi
        else
            printf 'FAIL %s (compilation)\n' "$source" >&2
            status=1
        fi
    done
    exit "$status"
fi



emit_binary_legacy() {

    input=$1

    output=$2

    input_abs=$(cd "$(dirname -- "$input")" && pwd)/$(basename -- "$input")

    output_dir=$(dirname -- "$output")

    output_base=$(basename -- "$output")

    mkdir -p "$output_dir"

    output_abs=$(cd "$output_dir" && pwd)/$output_base

    if [ "$input_abs" = "$output_abs" ] || [ "$input" -ef "$output" ]; then

        echo "s: output path must not overwrite input source" >&2

        exit 2

    fi

    ensure_compiler

    work=$(mktemp -d "${TMPDIR:-/tmp}/s-nogc.XXXXXXXX")

    trap 'rm -rf "$work"' EXIT HUP INT TERM

    "$compiler" --emit-c "$input" "$work/program.c"

    "${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Werror ${S_COMPILER_CFLAGS:-} \
        -I "$root/src/runtime" "$work/program.c" -o "$work/program"

    cp "$work/program" "$output"

    chmod +x "$output"

}



emit_binary() {

    input=$1

    output=$2

    trace_authority "driver-dispatch=production-build"

    if [ ! -f "$input" ]; then

        echo "s: input file not found: $input" >&2

        return 1

    fi

    ensure_compiler
    trace_authority "production-compiler-entry=bin/s_compiler"
    trace_authority "native-codegen-authority=function-mir-ssa"
    trace_authority "implicit-legacy-fallback=NO"
    exec python3 "$root/misc/scripts/s-build.py" "$root" "$input" "$output"

}



if [ "$#" -eq 1 ] && [ "$1" = "--help" ]; then

    trace_authority "driver-dispatch=help"

    usage

    exit 0

fi



if [ "$#" -ge 1 ] && [ "$1" = "--seed" ]; then

    shift

    export S_SOURCE_ROOT="$root"

    exec "$root/bin/s_seed" "$@"

fi



if [ "$#" -eq 3 ] && [ "$1" = "--emit-c" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && { [ "$1" = "--emit-amd64" ] || [ "$1" = "--emit-amd64-executable" ] || [ "$1" = "--emit-native-object" ]; }; then
    ensure_compiler
    exec "$compiler" "$@"
fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-lowered-view" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-after-drop" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-place" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-movepath" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-partial-move" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-reinit" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-partial-drop" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-place-borrow" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-reference-liveness" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-loan-liveness" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-region-constraints" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-region-solver" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-nll-borrow-check" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-nll-shadow" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-nll-real-cfg" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-ownership-solver-check" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi

if [ "$#" -eq 3 ] && [ "$1" = "--emit-mir-nll-ownership" ]; then

    ensure_compiler

    exec "$compiler" "$@"

fi



if [ "$#" -eq 1 ]; then

    emit_binary "$1" "$(default_output "$1")"

    exit 0

fi



if [ "$#" -eq 3 ] && [ "$2" = "-o" ]; then

    emit_binary "$1" "$3"

    exit 0

fi



if [ "$#" -eq 3 ] && [ "$1" = "-o" ]; then

    emit_binary "$3" "$2"

    exit 0

fi



if [ "$#" -eq 4 ] && [ "$1" = "build" ] && [ "$3" = "-o" ]; then

    emit_binary "$2" "$4"

    exit 0

fi



if [ "$#" -eq 5 ] && [ "$1" = "build" ] && [ "$2" = "--legacy" ] && [ "$4" = "-o" ]; then

    trace_authority "driver-dispatch=explicit-legacy"

    emit_binary_legacy "$3" "$5"

    exit 0

fi



usage

exit 2
