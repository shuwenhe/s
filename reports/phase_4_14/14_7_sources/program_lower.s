package compile.internal.ir.lower

import (
    "compile.internal.ast"
    "compile.internal.mir"
    "compile.internal.typesys"
    "std"
    "std.option"
    "std.prelude"
)

extern "intrinsic" func runtime_env_get(string key, string fallback) string

struct program_store_step {
    string kind
    int container
    int selector
    string type_name
    string value_type
}

struct program_continue_edge {
    int target
    int block
    int[] values
}
struct program_break_edge {
    int target
    int block
    int[] values
}
struct program_borrow_writeback {
    string root
    program_store_step[] steps
    int reference
    string type_name
}

struct program_lower_state {
    bool in_loop
    int continue_target
    program_continue_edge[] continue_edges
    int break_target
    program_break_edge[] break_edges
    program_payload_layout[] payloads
    program_environment environment
    string[] expanding_constants
    string store_root
    program_store_step[] store_steps
    bool borrow_writeback
    mir_program_block[] blocks
    int block_id
    int created_block
    bool terminated
    mir_program_record[] records
    mir_program_enum[] enums
    mir_program_function signature
    mir_program_instruction[] instructions
    string[] binding_names
    int[] binding_values
    int next_value
    int expression_value
    string error
}

struct program_function_lower_result {
    mir_program_record[] records
    mir_program_function function_value
    string error
}

func program_item_package(source_file src, int index) string {
    if index < len(src.item_packages) && src.item_packages[index] != "" {
        return src.item_packages[index]
    }
    return src.pkg
}

func program_primary_package(source_file src) string {
    if src.pkg != "" { return src.pkg }
    i := 0
    for i < len(src.item_packages) {
        if src.item_packages[i] != "" { return src.item_packages[i] }
        i = i + 1
    }
    return ""
}

// Repeated declarations of one external contract do not define another
// function. Compare canonical signature types; conflicting declarations and
// ordinary definitions still reach the independent duplicate-symbol gate.
func program_repeated_external_contract(source_file src, int index, function_decl current, mir_program_enum[] enums, mir_program_record[] records) bool {
    if current.body.is_some() { return false }
    pkg := program_item_package(src, index)
    signature := program_signature_with_records(pkg, current, enums, records)
    previous := 0
    for previous < index {
        switch src.items[previous] {
            item.function(declaration): {
                if declaration.body.is_none() && declaration.extern_library == current.extern_library
                    && declaration.sig.name == current.sig.name && program_item_package(src, previous) == pkg
                    && len(declaration.sig.generics) == len(current.sig.generics) {
                    candidate := program_signature_with_records(pkg, declaration, enums, records)
                    same := len(candidate.params) == len(signature.params) && len(candidate.result_types) == len(signature.result_types)
                    p := 0
                    for same && p < len(signature.params) { if candidate.params[p].type_name != signature.params[p].type_name { same = false }
                        p = p + 1 }
                    p = 0
                    for same && p < len(signature.result_types) { if candidate.result_types[p] != signature.result_types[p] { same = false }
                        p = p + 1 }
                    p = 0
                    for same && p < len(current.sig.generics) { if declaration.sig.generics[p] != current.sig.generics[p] { same = false }
                        p = p + 1 }
                    if same { return true }
                }
            }
            _: (),
        }
        previous = previous + 1
    }
    return false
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
            if std.prelude.char_at(library, position) == ":" {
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

func program_binding_index(program_lower_state state, string name) int {
    i := len(state.binding_names)
    for i > 0 {
        i = i - 1
        if state.binding_names[i] == name { return i }
    }
    return -1
}

func program_expression_type(program_lower_state state, mir_program_function signature, int id) string {
    i := 0
    for i < len(signature.params) {
        if signature.params[i].value_id == id { return signature.params[i].type_name }
        i = i + 1
    }
    instr_idx := 0
    for instr_idx < len(state.instructions) {
        instruction := state.instructions[instr_idx]
        r := 0
        for r < len(instruction.result_ids) {
            if instruction.result_ids[r] == id { return instruction.result_types[r] }
            r = r + 1
        }
        instr_idx = instr_idx + 1
    }
    b := 0
    for b < len(state.blocks) {
        n := 0
        for n < len(state.blocks[b].instructions) {
            instruction := state.blocks[b].instructions[n]
            r := 0
            for r < len(instruction.result_ids) {
                if instruction.result_ids[r] == id { return instruction.result_types[r] }
                r = r + 1
            }
            n = n + 1
        }
        b = b + 1
    }
    return ""
}

func program_callee_path(expr callee) string {
    switch callee {
        expr.name(name): { return name.name }
        expr.member(member) : {
            root := program_callee_path(member.target.value)
            if root == "" { return "" }
            return root + "." + member.member
        }
        _ : { return "" },
    }
}

func program_is_qualified(string name) bool {
    i := 0
    for i < len(name) {
        if std.prelude.char_at(name, i) == "." { return true }
        i = i + 1
    }
    return false
}

func program_emit_integer(program_lower_state state, string literal) program_lower_state {
    value := 0
    i := 0
    if literal == "" { state.error = "empty integer literal"; return state }
    negative := std.prelude.char_at(literal, 0) == "-"
    start := 0
    for start + 1 < len(literal) && std.prelude.char_at(literal, start) == "0" { start = start + 1 }
    digits := __host_slice(literal, start, len(literal))
    if !negative && (len(digits) > 19 || (len(digits) == 19 && digits > "9223372036854775807")) {
        hi := 0
        lo := 0
        j := 0
        for j < len(digits) {
            ch := std.prelude.char_at(digits, j)
            digit := -1
            if ch == "0" { digit = 0 }
            if ch == "1" { digit = 1 }
            if ch == "2" { digit = 2 }
            if ch == "3" { digit = 3 }
            if ch == "4" { digit = 4 }
            if ch == "5" { digit = 5 }
            if ch == "6" { digit = 6 }
            if ch == "7" { digit = 7 }
            if ch == "8" { digit = 8 }
            if ch == "9" { digit = 9 }
            if digit < 0 { state.error = "unsupported unsigned integer spelling: " + literal; return state }
            expanded := lo * 10 + digit
            hi = hi * 10 + expanded / 4294967296
            lo = expanded % 4294967296
            if hi > 4294967295 { state.error = "integer literal exceeds uint64: " + literal; return state }
            j = j + 1
        }
        // Construct the two's-complement bit pattern without overflowing signed arithmetic.
        if hi >= 2147483648 { value = (hi - 4294967296) * 4294967296 + lo }
        else { value = hi * 4294967296 + lo }
        id := state.next_value
        state.next_value = id + 1
        state.instructions = append(state.instructions, mir_program_instruction { op: "const_int", result_ids: [id], result_types: ["u64"], operands: int[](), integer_value: value, symbol: "" })
        state.expression_value = id
        return state
    }
    last_digit := 7
    if negative { i = 1; last_digit = 8 }
    if i == len(literal) { state.error = "unsupported integer spelling: " + literal; return state }
    for i < len(literal) {
        ch := std.prelude.char_at(literal, i)
        digit := -1
        if ch == "0" { digit = 0 }
        if ch == "1" { digit = 1 }
        if ch == "2" { digit = 2 }
        if ch == "3" { digit = 3 }
        if ch == "4" { digit = 4 }
        if ch == "5" { digit = 5 }
        if ch == "6" { digit = 6 }
        if ch == "7" { digit = 7 }
        if ch == "8" { digit = 8 }
        if ch == "9" { digit = 9 }
        if digit < 0 { state.error = "unsupported integer spelling: " + literal; return state }
        // Accumulate negatively so the minimum signed value is representable.
        if value < -922337203685477580 || (value == -922337203685477580 && digit > last_digit) {
            state.error = "integer literal exceeds int64: " + literal
            return state
        }
        value = value * 10 - digit
        i = i + 1
    }
    if !negative { value = 0 - value }
    id := state.next_value
    state.next_value = id + 1
    state.instructions = append(state.instructions, mir_program_instruction {
        op: "const_int", result_ids: int[]{id}, result_types: string[]{"int"},
        operands: int[](), integer_value: value, symbol: "",
    })
    state.expression_value = id
    return state
}

func program_binary_opcode(string op) string {
    if op == "+" { return "add" }
    if op == "-" { return "sub" }
    if op == "*" { return "mul" }
    if op == "/" { return "div" }
    if op == "%" { return "mod" }
    if op == "&" { return "bit_and" }
    if op == "|" { return "bit_or" }
    if op == "^" { return "bit_xor" }
    if op == "<<" { return "shl" }
    if op == ">>" { return "shr" }
    if op == "==" { return "cmp_eq" }
    if op == "!=" { return "cmp_ne" }
    if op == "<" { return "cmp_lt" }
    if op == "<=" { return "cmp_le" }
    if op == ">" { return "cmp_gt" }
    if op == ">=" { return "cmp_ge" }
    return ""
}

func program_lower_expression(expr expression, string package_name, mir_program_function[] signatures, program_lower_state initial_state) program_lower_state {
    state := initial_state
    if state.error != "" { return state }
    switch expression {
        expr.tuple(tuple): {
            operands := int[]()
            names := string[]()
            type_name := "("
            tuple_idx := 0
            for tuple_idx < len(tuple.items) {
                state = program_lower_expression(tuple.items[tuple_idx], package_name, signatures, state)
                if state.error != "" { return state }
                operands = append(operands, state.expression_value)
                names = append(names, "_" + std.prelude.to_string(tuple_idx))
                if tuple_idx > 0 { type_name = type_name + "," }
                type_name = type_name + program_expression_type(state, state.signature, state.expression_value)
                tuple_idx = tuple_idx + 1
            }
            type_name = type_name + ")"
            state.records = program_add_tuple_record(type_name, state.records)
            id := state.next_value
            state.next_value = id + 1
            state.instructions = append(state.instructions, mir_program_instruction { op: "record_new", result_ids: [id], result_types: [type_name], operands: operands, symbol: type_name, field_names: names })
            state.expression_value = id
            return state
        }
        expr.string(literal): {
            id := state.next_value
            state.next_value = id + 1
            state.instructions = append(state.instructions, mir_program_instruction { op: "const_string", result_ids: [id], result_types: ["string"], operands: int[](), symbol: literal.value })
            state.expression_value = id
            return state
        }
        expr.int(literal) : {
            if program_float_literal(literal.value) || (literal.inferred_type.is_some() && literal.inferred_type.unwrap() == "float") { return program_emit_float(state, literal.value) }
            return program_emit_integer(state, literal.value)
        }
        expr.bool(literal): {
            id := state.next_value
            state.next_value = id + 1
            value := 0
            if literal.value { value = 1 }
            state.instructions = append(state.instructions, mir_program_instruction { op: "const_bool", result_ids: [id], result_types: ["bool"], operands: int[](), integer_value: value })
            state.expression_value = id
            return state
        }
        expr.if(value): { return program_lower_if(value, package_name, signatures, state) }
        expr.switch(value): { return program_lower_switch(value, package_name, signatures, state) }
        expr.block(value): {
            names := state.binding_names
            count := len(names)
            state = program_lower_block(value, package_name, signatures, state)
            values := int[]()
            val_idx := 0
            for val_idx < count { values = append(values, state.binding_values[val_idx]); val_idx = val_idx + 1 }
            state.binding_names = names
            state.binding_values = values
            return state
        }
        expr.while(value): { return program_lower_loop(option.some(value.condition.value), value.body, package_name, signatures, state) }
        expr.for(value): {
            if value.iterable.is_some() || len(value.names) != 0 { state.error = "for form requires explicit lowering"; return state }
            
            if value.init.is_some() || value.post.is_some() {
                return program_lower_three_part_for(value, package_name, signatures, state)
            }
            
            condition := option[expr].none
            if value.condition.is_some() { condition = option.some(value.condition.unwrap().value) }
            return program_lower_loop(condition, value.body, package_name, signatures, state)
        }
        expr.array(value): {
            array_type := ""
            if value.type_text.is_some() { array_type = program_record_type(value.type_text.unwrap(), package_name, state.records, state.enums) }
            operands := int[]()
            item_idx := 0
            for item_idx < len(value.items) {
                state = program_lower_expression(value.items[item_idx], package_name, signatures, state)
                if state.error != "" { return state }
                if array_type != "" { state = program_coerce_float(state, mir_program_array_element(array_type)) }
                operands = append(operands, state.expression_value)
                if array_type == "" { array_type = program_expression_type(state, state.signature, state.expression_value) + "[]" }
                item_idx = item_idx + 1
            }
            if mir_program_array_element(array_type) == "" { state.error = "empty array literal requires an explicit element type"; return state }
            return program_emit_array(state, "array_new", array_type, array_type, operands)
        }
        expr.index(value): {
            state = program_lower_expression(value.target.value, package_name, signatures, state)
            if state.error != "" { return state }
            target := state.expression_value
            state = program_read_reference(state)
            target = state.expression_value
            array_type := program_expression_type(state, state.signature, target)
            element := mir_program_array_element(array_type)
            if element == "" {
                if array_type == "string" {
                    state = program_lower_expression(value.index.value, package_name, signatures, state)
                    if state.error != "" { return state }
                    index := state.expression_value
                    id := state.next_value
                    state.next_value = id + 1
                    state.instructions = append(state.instructions, mir_program_instruction { op: "string_byte_at", result_ids: [id], result_types: ["int"], operands: [target, index] })
                    state.expression_value = id
                    return state
                }
                state.error = "index requires an array"; return state
            }
            state = program_lower_expression(value.index.value, package_name, signatures, state)
            if state.error != "" { return state }
            index := state.expression_value
            return program_emit_array(state, "array_get", array_type, element, [target, index])
        }
        expr.record(value): {
            symbol := program_record_type(value.type_name, package_name, state.records, state.enums)
            if mir_program_record_index(state.records, symbol) < 0 { state.error = "unknown record type: " + symbol; return state }
            operands := int[]()
            field_idx := 0
            for field_idx < len(value.field_values) {
                state = program_lower_expression(value.field_values[field_idx], package_name, signatures, state)
                if state.error != "" { return state }
                record := state.records[mir_program_record_index(state.records, symbol)]
                field := mir_program_record_field_index(record, value.field_names[field_idx])
                if field >= 0 { state = program_coerce_float(state, record.field_types[field]) }
                operands = append(operands, state.expression_value)
                field_idx = field_idx + 1
            }
            id := state.next_value
            state.next_value = id + 1
            state.instructions = append(state.instructions, mir_program_instruction { op: "record_new", result_ids: [id], result_types: [symbol], operands: operands, symbol: symbol, integer_value: 0, field_names: value.field_names })
            state.expression_value = id
            return state
        }
        expr.member(member): {
            root := program_root_name(member.target.value)
            if root != "" && program_binding_index(state, root) < 0 {
                path := program_callee_path(expression)
                constant := program_environment_constant(state.environment, package_name, path)
                if constant >= 0 { return program_lower_constant(constant, signatures, state) }
                global := program_environment_global(state.environment, package_name, path)
                if global >= 0 { return program_read_global(global, state) }
                if !program_environment_prefix(state.environment, package_name, path) {
                if program_payload_has_path(state.payloads, package_name, path) { return program_payload_constructor(path, expr[](), package_name, signatures, state) }
                if path != "" { return program_enum_constant(state, package_name, path) }
                }
            }
            state = program_lower_expression(member.target.value, package_name, signatures, state)
            if state.error != "" { return state }
            target := state.expression_value
            state = program_read_reference(state)
            target = state.expression_value
            target_type := program_expression_type(state, state.signature, target)
            record_index := mir_program_record_index(state.records, target_type)
            if record_index < 0 { state.error = "member target is not a record: " + target_type; return state }
            record := state.records[record_index]
            field := mir_program_record_field_index(record, member.member)
            if field < 0 { state.error = "unknown record field: " + member.member; return state }
            id := state.next_value
            state.next_value = id + 1
            field_type := record.field_types[field]
            state.instructions = append(state.instructions, mir_program_instruction { op: "record_get", result_ids: [id], result_types: [field_type], operands: [target], symbol: target_type, integer_value: field })
            state.expression_value = id
            return state
        }
        expr.name(name) : {
            if name.name == "()" { return program_emit_unit(state) }
            binding := program_binding_index(state, name.name)
            if binding >= 0 { state.expression_value = state.binding_values[binding]; return state }
            constant := program_environment_constant(state.environment, package_name, name.name)
            if constant >= 0 { return program_lower_constant(constant, signatures, state) }
            global := program_environment_global(state.environment, package_name, name.name)
            if global >= 0 { return program_read_global(global, state) }
            if name.name == "unit" {
                if name.inferred_type.is_none() || name.inferred_type.unwrap() == "()" { return program_emit_unit(state) }
            }
            if program_is_qualified(name.name) { return program_enum_constant(state, package_name, name.name) }
            state.error = "undefined binding: " + name.name
            return state
        }
        expr.binary(binary) : {
            if binary.op == "&&" || binary.op == "||" { return program_lower_short_circuit(binary, package_name, signatures, state) }
            op := program_binary_opcode(binary.op)
            if op == "" { state.error = "unsupported binary operation: " + binary.op; return state }
            state = program_lower_expression(binary.left.value, package_name, signatures, state)
            if state.error != "" { return state }
            left := state.expression_value
            state = program_lower_expression(binary.right.value, package_name, signatures, state)
            if state.error != "" { return state }
            right := state.expression_value
            left_type := program_expression_type(state, state.signature, left)
            right_type := program_expression_type(state, state.signature, right)
            if (op == "cmp_eq" || op == "cmp_ne") && ((left_type == "i64" && right_type == "int") || (left_type == "int" && right_type == "i64")) {
                source := right
                if left_type == "int" { source = left }
                converted := state.next_value
                state.next_value = converted + 1
                state.instructions = append(state.instructions, mir_program_instruction { op: "int_to_i64", result_ids: [converted], result_types: ["i64"], operands: [source] })
                if left_type == "int" { left = converted } else { right = converted }
            }
            if left_type == "float" && right_type == "int" {
                state = program_promote_float(state, right)
                right = state.expression_value
            }
            if left_type == "int" && right_type == "float" {
                state = program_promote_float(state, left)
                left = state.expression_value
            }
            id := state.next_value
            state.next_value = id + 1
            result_type := "int"
            if (op == "add" || op == "sub") && left_type == "u64" && right_type == "u64" { result_type = "u64" }
            if binary.op == "+" && program_expression_type(state, state.signature, left) == "string" {
                op = "string_concat"
                result_type = "string"
            }
            if program_expression_type(state, state.signature, left) == "string" {
                if op == "cmp_eq" { op = "string_eq" }
                if op == "cmp_ne" { op = "string_ne" }
                if op == "cmp_lt" { op = "string_lt" }
                if op == "cmp_le" { op = "string_le" }
                if op == "cmp_gt" { op = "string_gt" }
                if op == "cmp_ge" { op = "string_ge" }
                if op != "string_concat" { result_type = "bool" }
            }
            if op == "cmp_eq" || op == "cmp_ne" || op == "cmp_lt" || op == "cmp_le" || op == "cmp_gt" || op == "cmp_ge" { result_type = "bool" }
            if program_expression_type(state, state.signature, left) == "float" {
                if result_type != "bool" { result_type = "float" }
                op = "float_" + op
            }
            state.instructions = append(state.instructions, mir_program_instruction {
                op: op, result_ids: int[]{id}, result_types: string[]{result_type},
                operands: int[]{left, right}, integer_value: 0, symbol: "",
            })
            state.expression_value = id
            return state
        }
        expr.call(call) : {
            if len(call.type_args) != 0 { state.error = "generic call requires monomorphization"; return state }
            if call.resolved_callee.is_none() {
                switch call.callee.value {
                    expr.member(member): {
                        if member.member == "push" || member.member == "set" || member.member == "len" {
                            return program_array_method(member, call.args, package_name, signatures, state)
                        }
                        if member.member == "is_ok" || member.member == "is_err" || member.member == "unwrap" || member.member == "unwrap_err" {
                            receiver := program_lower_expression(member.target.value, package_name, signatures, state)
                            if receiver.error != "" || receiver.terminated { return receiver }
                            receiver = program_read_reference(receiver)
                            target := receiver.expression_value
                            type_name := program_expression_type(receiver, receiver.signature, target)
                            if len(program_tuple_types(type_name)) > 0 {
                                return program_lower_tuple_result_method(member.member, len(call.args), target, type_name, receiver)
                            }
                        }
                    },
                    _: (),
                }
            }
            path := program_callee_path(call.callee.value)
            if path == "" { state.error = "call requires a resolved direct callee"; return state }
            if program_payload_has_path(state.payloads, package_name, path) { return program_payload_constructor(path, call.args, package_name, signatures, state) }
            if path == "__host_byte_at" || path == "__host_char_at" || path == "__host_slice" {
                count := 2
                op := "string_byte_at"
                result := "int"
                if path == "__host_char_at" { op = "string_char_at"; result = "string" }
                if path == "__host_slice" { op = "string_slice"; result = "string"; count = 3 }
                if len(call.args) != count { state.error = "string intrinsic argument count"; return state }
                operands := int[]()
                arg_index := 0
                for arg_index < count {
                    state = program_lower_expression(call.args[arg_index], package_name, signatures, state)
                    if state.error != "" { return state }
                    operands = append(operands, state.expression_value)
                    arg_index = arg_index + 1
                }
                id := state.next_value
                state.next_value = id + 1
                state.instructions = append(state.instructions, mir_program_instruction { op: op, result_ids: [id], result_types: [result], operands: operands })
                state.expression_value = id
                return state
            }
            if path == "make" {
                if len(call.args) != 2 { state.error = "make expects type and length"; return state }
                array_type := program_record_type(program_callee_path(call.args[0]), package_name, state.records, state.enums)
                if mir_program_array_element(array_type) == "" { state.error = "make requires array type"; return state }
                state = program_lower_expression(call.args[1], package_name, signatures, state)
                if state.error != "" { return state }
                count := state.expression_value
                return program_emit_array(state, "array_make", array_type, array_type, [count])
            }
            if path == "byte" {
                if len(call.args) != 1 { state.error = "byte expects one argument"; return state }
                state = program_lower_expression(call.args[0], package_name, signatures, state)
                if state.error != "" { return state }
                source := state.expression_value
                state = program_emit_integer(state, "255")
                mask := state.expression_value
                id := state.next_value
                state.next_value = id + 1
                state.instructions = append(state.instructions, mir_program_instruction { op: "bit_and", result_ids: [id], result_types: ["int"], operands: [source, mask] })
                state.expression_value = id
                return state
            }
            if path == "len" || path == "append" {
                if len(call.args) < 1 || (path == "len" && len(call.args) != 1) || (path == "append" && len(call.args) < 2) { state.error = "array builtin argument count: " + path; return state }
                state = program_lower_expression(call.args[0], package_name, signatures, state)
                if state.error != "" { return state }
                target := state.expression_value
                array_type := program_expression_type(state, state.signature, target)
                if path == "len" && array_type == "string" {
                    id := state.next_value
                    state.next_value = id + 1
                    state.instructions = append(state.instructions, mir_program_instruction { op: "string_len", result_ids: [id], result_types: ["int"], operands: [target] })
                    state.expression_value = id
                    return state
                }
                if mir_program_array_element(array_type) == "" { state.error = "builtin requires an array: " + path; return state }
                if path == "len" { return program_emit_array(state, "array_len", array_type, "int", [target]) }
                arg_idx := 1
                for arg_idx < len(call.args) {
                    state = program_lower_expression(call.args[arg_idx], package_name, signatures, state)
                    if state.error != "" { return state }
                    state = program_coerce_float(state, mir_program_array_element(array_type))
                    element := state.expression_value
                    state = program_emit_array(state, "array_append", array_type, array_type, [target, element])
                    target = state.expression_value
                    arg_idx = arg_idx + 1
                }
                return state
            }
            if path == "float" || path == "f64" || path == "f32" || path == "float64" || path == "float32" {
                if len(call.args) != 1 { state.error = "float conversion expects one argument"; return state }
                state = program_lower_expression(call.args[0], package_name, signatures, state)
                if state.error != "" { return state }
                source := state.expression_value
                source_type := program_expression_type(state, state.signature, source)
                if source_type == "float" { return state }
                if source_type != "int" { state.error = "float conversion requires int"; return state }
                id := state.next_value
                state.next_value = id + 1
                state.instructions = append(state.instructions, mir_program_instruction { op: "int_to_float", result_ids: [id], result_types: ["float"], operands: [source] })
                state.expression_value = id
                return state
            }
            if path == "int" {
                if len(call.args) != 1 { state.error = "int conversion expects one argument"; return state }
                state = program_lower_expression(call.args[0], package_name, signatures, state)
                if state.error != "" { return state }
                source_id := state.expression_value
                source_type := program_expression_type(state, state.signature, source_id)
                if source_type == "int" { return state }
                if source_type == "float" {
                    id := state.next_value
                    state.next_value = id + 1
                    state.instructions = append(state.instructions, mir_program_instruction { op: "float_to_int", result_ids: [id], result_types: ["int"], operands: [source_id] })
                    state.expression_value = id
                    return state
                }
                if source_type == "bool" {
                    id := state.next_value
                    state.next_value = id + 1
                    state.instructions = append(state.instructions, mir_program_instruction { op: "bool_to_int", result_ids: [id], result_types: ["int"], operands: [source_id] })
                    state.expression_value = id
                    return state
                }
                if mir_program_enum_index(state.enums, source_type) < 0 { state.error = "int conversion requires a scalar enum"; return state }
                id := state.next_value
                state.next_value = id + 1
                state.instructions = append(state.instructions, mir_program_instruction { op: "enum_to_int", result_ids: [id], result_types: ["int"], operands: [source_id], integer_value: 0, symbol: "" })
                state.expression_value = id
                return state
            }
            symbol := ""
            if call.resolved_callee.is_some() { symbol = call.resolved_callee.unwrap() }
            if program_is_qualified(path) {
                if mir_program_function_index(signatures, path) >= 0 {
                    symbol = path
                } else if symbol != "" && mir_program_function_index(signatures, symbol) >= 0 {
                    // Use the resolved callee
                } else if symbol == "" {
                    // This might be a method call - try to find it in signatures
                    symbol = path
                } else {
                    state.error = "qualified call requires package identity: " + path
                    return state
                }
            } else {
                if symbol == "" { symbol = path }
                if !program_is_qualified(symbol) { symbol = package_name + "." + symbol }
            }
            if (path == "eprintln" || path == "println" || path == "panic") && mir_program_function_index(signatures, package_name + "." + path) < 0 {
                symbol = "__native_builtin." + path
            }
            target := mir_program_function_index(signatures, symbol)
            if target < 0 { state.error = "unknown callee: " + symbol; return state }
            args := int[]()
            writebacks := program_borrow_writeback[]()
            borrowed_roots := string[]()
            borrowed_mutable := bool[]()
            pending_borrow := false
            call_idx := 0
            for call_idx < len(call.args) {
                if call_idx >= len(signatures[target].params) { state.error = "call argument count"; return state }
                expected := signatures[target].params[call_idx].type_name
                reference := mir_program_reference_element(expected) != ""
                root := program_root_name(call.args[call_idx])
                switch call.args[call_idx] { expr.borrow(value): root = program_root_name(value.target.value), _: (), }
                if pending_borrow && !reference && !program_borrow_argument_pure(call.args[call_idx]) { state.error = "effectful argument after a borrow"; return state }
                if reference {
                    if root == "" { state.error = "borrow requires a named local place"; return state }
                    j := 0
                    for j < len(borrowed_roots) {
                        if borrowed_roots[j] == root && (borrowed_mutable[j] || mir_program_reference_mutable(expected)) { state.error = "overlapping borrowed call arguments"; return state }
                        j = j + 1
                    }
                    j = 0
                    for j < len(call.args) {
                        if j != call_idx && program_expression_uses_root(call.args[j], root) {
                            other_reference := j < len(signatures[target].params) && mir_program_reference_element(signatures[target].params[j].type_name) != ""
                            if !other_reference || mir_program_reference_mutable(expected) || mir_program_reference_mutable(signatures[target].params[j].type_name) { state.error = "overlapping borrowed call arguments"; return state }
                        }
                        j = j + 1
                    }
                    borrowed_roots.push(root)
                    borrowed_mutable.push(mir_program_reference_mutable(expected))
                    pending_borrow = true
                    state = program_lower_reference_argument(call.args[call_idx], expected, package_name, signatures, state)
                    if state.borrow_writeback { writebacks.push(program_borrow_writeback { root: state.store_root, steps: state.store_steps, reference: state.expression_value, type_name: mir_program_reference_element(expected) }) }
                } else { state = program_lower_expression(call.args[call_idx], package_name, signatures, state) }
                if state.error != "" { return state }
                state = program_coerce_float(state, expected)
                if expected == "i64" && state.expression_value >= 0 && program_expression_type(state, state.signature, state.expression_value) == "int" {
                    source := state.expression_value
                    id := state.next_value
                    state.next_value = id + 1
                    state.instructions = append(state.instructions, mir_program_instruction { op: "int_to_i64", result_ids: [id], result_types: ["i64"], operands: [source] })
                    state.expression_value = id
                }
                args = append(args, state.expression_value)
                call_idx = call_idx + 1
            }
            result_types := signatures[target].result_types
            if len(result_types) > 1 { state.error = "multiple-result expression requires explicit binding"; return state }
            result_ids := int[]()
            state.expression_value = -1
            if len(result_types) == 1 {
                state.expression_value = state.next_value
                result_ids = append(result_ids, state.next_value)
                state.next_value = state.next_value + 1
            }
            state.instructions = append(state.instructions, mir_program_instruction {
                op: "call", result_ids: result_ids, result_types: result_types,
                operands: args, integer_value: 0, symbol: symbol,
            })
            call_value := state.expression_value
            w := 0
            for w < len(writebacks) {
                writeback := writebacks[w]
                reference_id := writeback.reference
                state = program_emit_reference(state, "reference_get", writeback.type_name, writeback.type_name, [reference_id])
                state = program_update_place(writeback.root, writeback.steps, state.expression_value, package_name, state)
                if state.error != "" { return state }
                w = w + 1
            }
            state.expression_value = call_value
            if symbol == "__native_builtin.panic" {
                return program_finish_block(state, "unreachable", int[](), int[]())
            }
            if call_value < 0 { return program_emit_unit(state) }
            return state
        }
        _ : { state.error = "unsupported P1: expression"; return state },
    }
}

func program_lower_function_with_records(string package_name, function_decl declaration, mir_program_function signature, mir_program_function[] signatures, mir_program_enum[] enums, mir_program_record[] records) program_function_lower_result {
    return program_lower_function_with_layouts(package_name, declaration, signature, signatures, enums, records, program_payload_layout[]())
}

func program_lower_function_with_layouts(string package_name, function_decl declaration, mir_program_function signature, mir_program_function[] signatures, mir_program_enum[] enums, mir_program_record[] records, program_payload_layout[] payloads) program_function_lower_result {
    return program_lower_function_with_environment(package_name, declaration, signature, signatures, enums, records, payloads, program_environment {})
}

func program_lower_function_with_environment(string package_name, function_decl declaration, mir_program_function signature, mir_program_function[] signatures, mir_program_enum[] enums, mir_program_record[] records, program_payload_layout[] payloads, program_environment environment) program_function_lower_result {
    output := program_function_lower_result { function_value: signature, records: records, error: "" }
    if len(declaration.sig.generics) != 0 { output.error = "generic function requires monomorphization: " + signature.symbol; return output }
    if declaration.body.is_none() {
        intrinsic_name := declaration.sig.name
        if declaration.intrinsic_name != "" { intrinsic_name = declaration.intrinsic_name }
        if declaration.extern_library == "intrinsic" && (mir_native_intrinsic_result(intrinsic_name) != "?" || intrinsic_name == "__runtime_len") {
            intrinsic := signature
            if intrinsic_name == "__runtime_len" { intrinsic = program_native_length_function(signature) }
            else { intrinsic = program_native_intrinsic_function(signature, intrinsic_name) }
            if intrinsic.external { output.error = "native intrinsic declaration signature: " + intrinsic_name; return output }
            output.function_value = intrinsic
        }
        return output
    }
    state := program_lower_state {
        payloads: payloads, environment: environment,
        instructions: mir_program_instruction[](), binding_names: string[](), binding_values: int[](), enums: enums, records: records, signature: signature,
        next_value: len(signature.params), expression_value: -1, error: "",
    }
    i := 0
    for i < len(signature.params) {
        state.binding_names = append(state.binding_names, signature.params[i].name)
        state.binding_values = append(state.binding_values, signature.params[i].value_id)
        i = i + 1
    }
    state.blocks = append(state.blocks, mir_program_block { id: 0, instructions: mir_program_instruction[](), terminator: "unreachable", return_values: int[](), successors: int[]() })
    state.block_id = 0
    state = program_lower_block(declaration.body.unwrap(), package_name, signatures, state)
    if state.error != "" { output.error = state.error; return output }
    if !state.terminated {
        returns := int[]()
        if len(signature.result_types) == 1 {
            // A unit ("()") function must always return the unit value, even when
            // its body ends in an expression statement whose result would
            // otherwise be treated as an implicit return (s_seed emits unit in
            // this case). Emitting unit here preserves the trailing expression's
            // side-effect instructions while discarding its value.
            if signature.result_types[0] == "()" { state = program_emit_unit(state) }
            if state.expression_value < 0 { output.error = "missing return value: " + signature.symbol; return output }
            state = program_coerce_float(state, signature.result_types[0])
            returns = append(returns, state.expression_value)
        }
        state = program_finish_block(state, "return", returns, int[]())
    }
    output.records = state.records
    output.function_value.blocks = state.blocks
    return output
}

func lower_source_program(source_file initial) mir_program_result {
    progress := runtime_env_get("S_BOOTSTRAP_PROGRESS", "") == "1"
    trace := runtime_env_get("S_CANONICAL_TRACE", "") == "1"
    if progress {
        eprintln("IDTRACE boundary=D.lower enter initial_items=" + amd64_integer(len(initial.items)) + " initial_item_packages=" + amd64_integer(len(initial.item_packages)) + " initial_pkg_len=" + amd64_integer(len(initial.pkg)) + " initial_pkg=" + initial.pkg)
    }
    if trace { eprintln("canonical: MIR globals begin") }
    src := program_with_global_initializers(initial)
    if progress {
        eprintln("IDTRACE boundary=D.lower after_globals items=" + amd64_integer(len(src.items)) + " item_packages=" + amd64_integer(len(src.item_packages)) + " pkg_len=" + amd64_integer(len(src.pkg)) + " pkg=" + src.pkg)
    }
    if src.pkg == "" { src.pkg = program_primary_package(src) }
    entry_package := ""
    entry_index := 0
    for entry_index < len(src.items) {
        switch src.items[entry_index] {
            item.function(declaration): {
                if declaration.sig.name == "main" {
                    if entry_package != "" { return mir_program_result { error: "ambiguous entry: multiple main declarations" } }
                    entry_package = program_item_package(src, entry_index)
                }
            }
            _: (),
        }
        entry_index = entry_index + 1
    }
    if entry_package != "" { src.pkg = entry_package }
    if src.pkg == "" { return mir_program_result { error: "missing package declaration" } }
    empty := mir_program { package_name: src.pkg, entry_symbol: src.pkg + ".main", functions: mir_program_function[](), calls: mir_program_call[]() }
    result := mir_program_result { program: empty, error: "" }
    if len(src.item_packages) != 0 && len(src.item_packages) != len(src.items) {
        result.error = "source item package count mismatch"
        return result
    }
    if trace { eprintln("canonical: MIR layouts begin") }
    enumeration_result := program_collect_enums(src)
    if enumeration_result.error != "" { result.error = enumeration_result.error; return result }
    enums := enumeration_result.enums
    payloads := program_collect_payloads(src)
    records := program_collect_records(src, enums)
    environment := program_collect_environment(src, records, enums)
    if environment.error != "" { result.error = environment.error; return result }
    tuple_index := 0
    for tuple_index < len(src.items) {
        switch src.items[tuple_index] {
            item.function(declaration): {
                package_name := program_item_package(src, tuple_index)
                if declaration.sig.return_type.is_some() { records = program_add_tuple_record(program_record_type(declaration.sig.return_type.unwrap(), package_name, records, enums), records) }
                p := 0
                for p < len(declaration.sig.params) { records = program_add_tuple_record(program_record_type(declaration.sig.params[p].type_name, package_name, records, enums), records); p = p + 1 }
            }
            _: (),
        }
        tuple_index = tuple_index + 1
    }
    if trace { eprintln("canonical: MIR record validation begin") }
    record_error := mir_program_records_error(records, enums)
    if record_error != "" { result.error = record_error; return result }
    r := 0
    for r < len(src.items) {
        switch src.items[r] {
            item.struct(declaration): { if len(declaration.generics) != 0 { result.error = "generic record requires monomorphization: " + declaration.name; return result } }
            _ : (),
        }
        r = r + 1
    }
    if trace { eprintln("canonical: MIR signatures begin") }
    signatures := mir_program_function[]()
    i := 0
    for i < len(src.items) {
        switch src.items[i] {
            item.function(declaration) : {
                if !program_repeated_external_contract(src, i, declaration, enums, records) {
                    signatures = append(signatures, program_signature_with_records(program_item_package(src, i), declaration, enums, records))
                }
            }
            item.enum(_): (),
            item.struct(_): (),
            item.const(_): (),
            item.var(_): (),
            _ : { result.error = "requires explicit lowering for this declaration"; return result },
        }
        i = i + 1
    }
    builtin_names := ["eprintln", "println", "panic"];
    builtin_functions := mir_program_function[]()
    builtin_index := 0
    for builtin_index < len(builtin_names) {
        builtin_name := builtin_names[builtin_index]
        parameter := mir_program_parameter { value_id: 0, name: "text", type_name: "string" }
        signature := mir_program_function { symbol: "__native_builtin." + builtin_name, params: [parameter], result_types: string[](), external: true }
        signatures = append(signatures, signature)
        builtin_functions = append(builtin_functions, program_native_intrinsic_function(signature, builtin_name))
        builtin_index = builtin_index + 1
    }
    function_total := len(signatures) - len(builtin_functions)
    functions := mir_program_function[]()
    i = 0
    for i < len(src.items) {
        switch src.items[i] {
            item.function(declaration) : {
                if !program_repeated_external_contract(src, i, declaration, enums, records) {
                    mir_work_progress(progress, "MIR LOWERING", len(functions), function_total, "functions", signatures[len(functions)].symbol)
                    if trace { eprintln("canonical: MIR function " + signatures[len(functions)].symbol) }
                    lowered := program_lower_function_with_environment(program_item_package(src, i), declaration, signatures[len(functions)], signatures, enums, records, payloads, environment)
                    if lowered.error != "" { result.error = lowered.error + " in " + program_item_package(src, i) + "." + declaration.sig.name; return result }
                    records = lowered.records
                    functions = append(functions, lowered.function_value)
                }
            }
            _ : (),
        }
        i = i + 1
    }
    mir_work_progress(progress, "MIR LOWERING", len(functions), function_total, "functions", "bodies complete; validating MIR")
    builtin_index = 0
    for builtin_index < len(builtin_functions) {
        if program_has_call(functions, builtin_functions[builtin_index].symbol) {
            functions = append(functions, builtin_functions[builtin_index])
        }
        builtin_index = builtin_index + 1
    }
    if trace { eprintln("canonical: MIR verification begin") }
    lowered := lower_mir_program_with_globals(src.pkg, src.pkg + ".main", functions, enums, records, environment.globals)
    if progress {
        eprintln("IDTRACE boundary=D.lower exit mir_functions=" + amd64_integer(len(lowered.program.functions)) + " mir_globals=" + amd64_integer(len(lowered.program.globals)) + " pkg_len=" + amd64_integer(len(lowered.program.package_name)) + " pkg=" + lowered.program.package_name + " entry_len=" + amd64_integer(len(lowered.program.entry_symbol)) + " entry=" + lowered.program.entry_symbol + " error=" + lowered.error)
    }
    return lowered
}

func program_signature(string package_name, function_decl declaration) mir_program_function {
    return program_signature_with_enums(package_name, declaration, mir_program_enum[]())
}

func program_lower_function(string package_name, function_decl declaration, mir_program_function signature, mir_program_function[] signatures) program_function_lower_result {
    return program_lower_function_with_enums(package_name, declaration, signature, signatures, mir_program_enum[]())
}

func program_root_name(expr value) string {
    switch value {
        expr.name(name): { return name.name }
        expr.member(member): { return program_root_name(member.target.value) }
        expr.index(index): { return program_root_name(index.target.value) }
        expr.borrow(borrow): { return program_root_name(borrow.target.value) }
        _ : { return "" },
    }
}

func program_record_type(string type_name, string package_name, mir_program_record[] records, mir_program_enum[] enums) string {
    normalized := compile.internal.typesys.parse_type(type_name)
    if normalized == "int" || normalized == "float" { return normalized }
    referent := mir_program_reference_element(normalized)
    if referent != "" {
        prefix := "&"
        if mir_program_reference_mutable(normalized) { prefix = "&mut" }
        return prefix + program_record_type(referent, package_name, records, enums)
    }
    tuple := program_tuple_types(type_name)
    if len(tuple) > 1 {
        result := "("
        i := 0
        for i < len(tuple) { if i > 0 { result = result + "," }
            result = result + program_record_type(tuple[i], package_name, records, enums); i = i + 1 }
        return result + ")"
    }
    element := mir_program_array_element(type_name)
    if element != "" { return program_record_type(element, package_name, records, enums) + "[]" }
    if mir_program_record_index(records, package_name + "." + type_name) >= 0 { return package_name + "." + type_name }
    if mir_program_record_index(records, type_name) >= 0 { return type_name }
    if mir_program_enum_index(enums, package_name + "." + type_name) >= 0 { return package_name + "." + type_name }
    if mir_program_enum_index(enums, type_name) >= 0 { return type_name }
    // Imported names must carry their defining identity into MIR and SSA.
    // Resolve a unique suffix only; duplicate short names stay unresolved.
    match := -1
    i := 0
    suffix := "." + type_name
    for i < len(records) {
        symbol := records[i].symbol
        if len(symbol) > len(suffix) && __host_slice(symbol, len(symbol) - len(suffix), len(symbol)) == suffix {
            if match >= 0 { return type_name }
            match = i
        }
        i = i + 1
    }
    if match >= 0 { return records[match].symbol }
    return program_enum_type(type_name, package_name, enums)
}

func program_collect_records(source_file source, mir_program_enum[] enums) mir_program_record[] {
    records := mir_program_record[]()
    packages := string[]()
    i := 0
    for i < len(source.items) {
        switch source.items[i] {
            item.struct(declaration): {
                names := string[]()
                types := string[]()
                f := 0
                for f < len(declaration.fields) {
                    names = append(names, declaration.fields[f].name)
                    types = append(types, declaration.fields[f].type_name)
                    f = f + 1
                }
                package_name := program_item_package(source, i)
                records = append(records, mir_program_record { symbol: package_name + "." + declaration.name, field_names: names, field_types: types })
                packages = append(packages, package_name)
            }
            _ : (),
        }
        i = i + 1
    }
    payloads := program_collect_payloads(source)
    i = 0
    for i < len(payloads) {
        names := ["__variant"];
        types := ["int"];
        v := 0
        for v < len(payloads[i].variants) {
            if payloads[i].payload_types[v] != "" {
                names.push("__payload_" + payloads[i].variants[v])
                types.push(payloads[i].payload_types[v])
            }
            v = v + 1
        }
        records.push(mir_program_record { symbol: payloads[i].symbol, field_names: names, field_types: types })
        package_name := payloads[i].package_name
        packages = append(packages, package_name)
        i = i + 1
    }
    i = 0
    for i < len(records) {
        // Package identities were captured with each layout. Rescanning source
        // items here repeatedly copies unrelated function bodies during matching.
        package_name := packages[i]
        f := 0
        for f < len(records[i].field_types) {
            records[i].field_types[f] = program_record_type(records[i].field_types[f], package_name, records, enums)
            f = f + 1
        }
        i = i + 1
    }
    return records
}

func program_signature_with_records(string package_name, function_decl declaration, mir_program_enum[] enums, mir_program_record[] records) mir_program_function {
    signature := program_signature_with_enums(package_name, declaration, enums)
    i := 0
    for i < len(signature.params) {
        signature.params[i].type_name = program_record_type(signature.params[i].type_name, package_name, records, enums)
        i = i + 1
    }
    i = 0
    for i < len(signature.result_types) {
        signature.result_types[i] = program_record_type(signature.result_types[i], package_name, records, enums)
        i = i + 1
    }
    return signature
}

func program_lower_function_with_enums(string package_name, function_decl declaration, mir_program_function signature, mir_program_function[] signatures, mir_program_enum[] enums) program_function_lower_result {
    return program_lower_function_with_records(package_name, declaration, signature, signatures, enums, mir_program_record[]())
}

func program_emit_array(program_lower_state initial, string op, string array_type, string result_type, int[] operands) program_lower_state {
    state := initial
    id := state.next_value
    state.next_value = id + 1
    state.instructions = append(state.instructions, mir_program_instruction { op: op, result_ids: [id], result_types: [result_type], operands: operands, symbol: array_type, integer_value: 0 })
    state.expression_value = id
    return state
}

func program_emit_reference(program_lower_state initial, string op, string referent, string result_type, int[] operands) program_lower_state {
    state := initial
    id := state.next_value
    state.next_value = id + 1
    state.instructions.push(mir_program_instruction { op: op, result_ids: [id], result_types: [result_type], operands: operands, symbol: referent })
    state.expression_value = id
    return state
}

func program_read_reference(program_lower_state state) program_lower_state {
    type_name := program_expression_type(state, state.signature, state.expression_value)
    referent := mir_program_reference_element(type_name)
    if referent == "" { return state }
    reference_id := state.expression_value
    return program_emit_reference(state, "reference_get", referent, referent, [reference_id])
}

func program_borrow_argument_pure(expr value) bool {
    switch value {
        expr.name(_): true,
        expr.int(_): true,
        expr.bool(_): true,
        expr.string(_): true,
        expr.member(member): program_borrow_argument_pure(member.target.value),
        expr.index(index): program_borrow_argument_pure(index.target.value) && program_borrow_argument_pure(index.index.value),
        expr.binary(binary): program_borrow_argument_pure(binary.left.value) && program_borrow_argument_pure(binary.right.value),
        _: false,
    }
}

func program_expression_uses_root(expr value, string root) bool {
    switch value {
        expr.name(name): name.name == root,
        expr.member(member): program_expression_uses_root(member.target.value, root),
        expr.index(index): program_expression_uses_root(index.target.value, root) || program_expression_uses_root(index.index.value, root),
        expr.borrow(borrow): program_expression_uses_root(borrow.target.value, root),
        expr.binary(binary): program_expression_uses_root(binary.left.value, root) || program_expression_uses_root(binary.right.value, root),
        expr.call(call): {
            call_idx := 0
            for call_idx < len(call.args) { if program_expression_uses_root(call.args[call_idx], root) { return true }
                call_idx = call_idx + 1
            }
            false
        }
        expr.record(record): {
            record_idx := 0
            for record_idx < len(record.field_values) { if program_expression_uses_root(record.field_values[record_idx], root) { return true }
                record_idx = record_idx + 1
            }
            false
        }
        expr.array(array): {
            array_idx := 0
            for array_idx < len(array.items) { if program_expression_uses_root(array.items[array_idx], root) { return true }
                array_idx = array_idx + 1
            }
            false
        }
        expr.tuple(tuple): {
            tuple_idx := 0
            for tuple_idx < len(tuple.items) { if program_expression_uses_root(tuple.items[tuple_idx], root) { return true }
                tuple_idx = tuple_idx + 1
            }
            false
        }
        _: false,
    }
}

func program_lower_reference_argument(expr argument, string expected, string pkg, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    state := initial
    state.borrow_writeback = false
    switch argument {
        expr.borrow(borrow): {
            if !program_borrow_argument_pure(borrow.target.value) { state.error = "borrow place requires effect-free selectors"; return state }
            if borrow.mutable != mir_program_reference_mutable(expected) { state.error = "borrow mutability mismatch"; return state }
            state.store_root = ""
            state.store_steps = program_store_step[]()
            state = program_prepare_store(borrow.target.value, pkg, signatures, state)
            if state.error != "" { return state }
            binding := program_binding_index(state, state.store_root)
            if binding < 0 { state.error = "global borrow requires an explicit exclusivity proof"; return state }
            current := state.binding_values[binding]
            current_type := program_expression_type(state, state.signature, current)
            if len(state.store_steps) == 0 && mir_program_reference_element(current_type) != "" {
                if current_type == expected { state.expression_value = current; return state }
                if !mir_program_reference_mutable(expected) && mir_program_reference_element(current_type) == mir_program_reference_element(expected) {
                    return program_emit_reference(state, "reference_readonly", mir_program_reference_element(expected), expected, [current])
                }
                state.error = "incompatible reborrow"; return state
            }
            referent := mir_program_reference_element(expected)
            if program_expression_type(state, state.signature, state.expression_value) != referent { state.error = "borrow referent type mismatch"; return state }
            if borrow.mutable && mir_program_reference_element(current_type) != "" && !mir_program_reference_mutable(current_type) { state.error = "cannot mutably borrow a readonly reference"; return state }
            source_id := state.expression_value
            state = program_emit_reference(state, "reference_new", referent, expected, [source_id])
            state.borrow_writeback = borrow.mutable
            return state
        }
        expr.name(_): {
            state = program_lower_expression(argument, pkg, signatures, state)
            actual := program_expression_type(state, state.signature, state.expression_value)
            if actual == expected { return state }
            if mir_program_reference_mutable(actual) && !mir_program_reference_mutable(expected) && mir_program_reference_element(actual) == mir_program_reference_element(expected) {
                source_id := state.expression_value
                return program_emit_reference(state, "reference_readonly", mir_program_reference_element(expected), expected, [source_id])
            }
            state.error = "reference argument requires an explicit borrow"; return state
        }
        _: { state.error = "reference argument requires a named borrow"; return state },
    }
}

func program_copy_values(int[] values) int[] {
    output := int[]()
    i := 0
    for i < len(values) { output = append(output, values[i]); i = i + 1 }
    return output
}

func program_new_block(program_lower_state initial) program_lower_state {
    state := initial
    id := len(state.blocks)
    state.blocks = append(state.blocks, mir_program_block { id: id, instructions: mir_program_instruction[](), terminator: "unreachable", return_values: int[](), successors: int[]() })
    state.created_block = id
    return state
}

func program_open_block(program_lower_state initial, int id) program_lower_state {
    state := initial
    state.block_id = id
    state.instructions = mir_program_instruction[]()
    state.terminated = false
    state.expression_value = -1
    return state
}

func program_finish_block(program_lower_state initial, string terminator, int[] values, int[] successors) program_lower_state {
    state := initial
    state.blocks[state.block_id] = mir_program_block { id: state.block_id, instructions: state.instructions, terminator: terminator, return_values: values, successors: successors }
    state.terminated = true
    return state
}

func program_emit_unit(program_lower_state state) program_lower_state {
    id := state.next_value
    state.next_value = id + 1
    state.instructions = append(state.instructions, mir_program_instruction { op: "const_unit", result_ids: [id], result_types: ["()"], operands: int[](), integer_value: 0, symbol: "" })
    state.expression_value = id
    return state
}

func program_emit_phi(program_lower_state initial, int first, int second, int first_block, int second_block) program_lower_state {
    state := initial
    if first == second { state.expression_value = first; return state }
    type_name := program_expression_type(state, state.signature, first)
    if type_name == "" || type_name != program_expression_type(state, state.signature, second) { state.error = "phi input type mismatch"; return state }
    operands := int[]{first, second}
    if first_block > second_block { operands = [second, first] }
    id := state.next_value
    state.next_value = id + 1
    state.instructions = append(state.instructions, mir_program_instruction { op: "phi", result_ids: [id], result_types: [type_name], operands: operands })
    state.expression_value = id
    return state
}

func program_lower_block(block_expr body, string package_name, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    state := initial
    local_start := len(state.binding_names)
    i := 0
    for i < len(body.statements) {
        if state.terminated { return state }
        switch body.statements[i] {
            stmt.multi(binding): {
                state = program_lower_expression(binding.value, package_name, signatures, state)
                if state.error != "" { return state }
                tuple_value := state.expression_value
                type_name := program_expression_type(state, state.signature, tuple_value)
                types := program_tuple_types(type_name)
                if len(types) != len(binding.targets) { state.error = "parallel assignment arity mismatch"; return state }
                j := 0
                for j < len(binding.targets) {
                    name := ""
                    switch binding.targets[j] { expr.name(identifier): name = identifier.name, _: (), }
                    if name == "" { state.error = "parallel assignment requires local names"; return state }
                    if name != "_" {
                        id := state.next_value
                        state.next_value = id + 1
                        field_type := types[j]
                        state.instructions = append(state.instructions, mir_program_instruction { op: "record_get", result_ids: [id], result_types: [field_type], operands: [tuple_value], symbol: type_name, integer_value: j })
                        index := program_binding_index(state, name)
                        if binding.declaration {
                            if index >= local_start { state.error = "duplicate parallel binding"; return state }
                            state.binding_names = append(state.binding_names, name)
                            state.binding_values = append(state.binding_values, id)
                        } else {
                            if index < 0 { state.error = "parallel assignment to undefined binding"; return state }
                            if program_expression_type(state, state.signature, state.binding_values[index]) != field_type { state.error = "parallel assignment type mismatch"; return state }
                            state.binding_values[index] = id
                        }
                    }
                    j = j + 1
                }
            }
            stmt.let(binding): {
                if program_binding_index(state, binding.name) >= local_start { state.error = "duplicate binding: " + binding.name; return state }
                state = program_lower_expression(binding.value, package_name, signatures, state)
                if state.error != "" { return state }
                if state.expression_value < 0 { state.error = "cannot bind a void expression"; return state }
                if binding.type_name.is_some() { state = program_coerce_float(state, program_record_type(binding.type_name.unwrap(), package_name, state.records, state.enums)) }
                if binding.type_name.is_some() && program_record_type(binding.type_name.unwrap(), package_name, state.records, state.enums) != program_expression_type(state, state.signature, state.expression_value) { state.error = "local type mismatch: " + binding.name; return state }
                state.binding_names = append(state.binding_names, binding.name)
                state.binding_values = append(state.binding_values, state.expression_value)
            }
            stmt.assign(binding): {
                index := program_binding_index(state, binding.name)
                global := program_environment_global(state.environment, package_name, binding.name)
                if index < 0 && global < 0 { state.error = "assignment to undefined binding"; return state }
                previous_type := ""
                if index >= 0 { previous_type = program_expression_type(state, state.signature, state.binding_values[index]) }
                else { previous_type = state.environment.globals[global].type_name }
                state = program_lower_expression(binding.value, package_name, signatures, state)
                if state.error != "" { return state }
                state = program_coerce_float(state, previous_type)
                if previous_type != program_expression_type(state, state.signature, state.expression_value) { state.error = "assignment type mismatch"; return state }
                if index >= 0 { state.binding_values[index] = state.expression_value }
                else { state = program_write_global(global, state.expression_value, state) }
            }
            stmt.continue(_): { state = program_lower_continue(state) }
            stmt.break(_): { state = program_lower_break(state) }
            stmt.store(value): { state = program_lower_store(value, package_name, signatures, state) }
            stmt.expr(value): { state = program_lower_expression(value.expr, package_name, signatures, state) }
            stmt.return(value): {
                returns := int[]()
                if value.value.is_some() {
                    state = program_lower_expression(value.value.unwrap(), package_name, signatures, state)
                    if state.error != "" { return state }
                    if state.expression_value < 0 { state.error = "return expression has no value"; return state }
                    if len(state.signature.result_types) == 1 { state = program_coerce_float(state, state.signature.result_types[0]) }
                    returns = append(returns, state.expression_value)
                } else if len(state.signature.result_types) == 1 && state.signature.result_types[0] == "()" {
                    state = program_emit_unit(state)
                    returns = append(returns, state.expression_value)
                }
                state = program_finish_block(state, "return", returns, int[]())
            }
            _ : { state.error = "statement requires explicit CFG lowering"; return state },
        }
        if state.error != "" { return state }
        i = i + 1
    }
    if body.final_expr.is_some() {
        if state.terminated { return state }
        state = program_lower_expression(body.final_expr.unwrap(), package_name, signatures, state)
    } else { state.expression_value = -1 }
    return state
}

func program_lower_if(if_expr branch, string package_name, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    state := program_lower_expression(branch.condition.value, package_name, signatures, initial)
    if state.error != "" || state.terminated { return state }
    condition := state.expression_value
    names := state.binding_names
    base := program_copy_values(state.binding_values)
    state = program_new_block(state)
    then_block := state.created_block
    state = program_new_block(state)
    else_block := state.created_block
    state = program_new_block(state)
    merge_block := state.created_block
    state = program_finish_block(state, "branch", [condition], [then_block, else_block])
    state = program_open_block(state, then_block)
    state.binding_values = program_copy_values(base)
    state = program_lower_block(branch.then_branch, package_name, signatures, state)
    if state.error != "" { return state }
    then_live := !state.terminated
    if then_live && state.expression_value < 0 { state = program_emit_unit(state) }
    if branch.inferred_type.is_some() { state = program_coerce_float(state, branch.inferred_type.unwrap()) }
    then_result := state.expression_value
    then_values := program_copy_values(state.binding_values)
    then_end := state.block_id
    if then_live { state = program_finish_block(state, "jump", int[](), [merge_block]) }
    state = program_open_block(state, else_block)
    state.binding_names = names
    state.binding_values = program_copy_values(base)
    if branch.else_branch.is_some() { state = program_lower_expression(branch.else_branch.unwrap().value, package_name, signatures, state) }
    if state.error != "" { return state }
    else_live := !state.terminated
    if else_live && state.expression_value < 0 { state = program_emit_unit(state) }
    if branch.inferred_type.is_some() { state = program_coerce_float(state, branch.inferred_type.unwrap()) }
    else_result := state.expression_value
    else_values := program_copy_values(state.binding_values)
    else_end := state.block_id
    if else_live { state = program_finish_block(state, "jump", int[](), [merge_block]) }
    state = program_open_block(state, merge_block)
    state.binding_names = names
    state.binding_values = program_copy_values(base)
    if !then_live && !else_live { state.terminated = true; return state }
    i := 0
    for i < len(base) {
        if then_live && else_live { state = program_emit_phi(state, then_values[i], else_values[i], then_end, else_end) }
        else if then_live { state.expression_value = then_values[i] }
        else { state.expression_value = else_values[i] }
        if state.error != "" { return state }
        state.binding_values[i] = state.expression_value
        i = i + 1
    }
    if branch.inferred_type.is_some() && branch.inferred_type.unwrap() == "()" { return program_emit_unit(state) }
    if then_live && else_live { state = program_emit_phi(state, then_result, else_result, then_end, else_end) }
    else if then_live { state.expression_value = then_result }
    else { state.expression_value = else_result }
    return state
}

func program_lower_loop(option[expr] condition, block_expr body, string package_name, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    return program_lower_loop_with_post(condition, body, option[box[stmt]].none, package_name, signatures, initial)
}

func program_lower_loop_with_post(option[expr] condition, block_expr body, option[box[stmt]] post, string package_name, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    state := initial
    names := state.binding_names
    base := program_copy_values(state.binding_values)
    state = program_new_block(state)
    header := state.created_block
    state = program_new_block(state)
    body_block := state.created_block
    state = program_new_block(state)
    latch := state.created_block
    state = program_new_block(state)
    exit := state.created_block
    state = program_finish_block(state, "jump", int[](), [header])
    state = program_open_block(state, header)
    phi_values := int[]()
    phi_indices := int[]()
    i := 0
    for i < len(base) {
        type_name := program_expression_type(state, state.signature, base[i])
        incoming := base[i]
        if mir_program_reference_element(type_name) != "" {
            phi_indices.push(-1)
            phi_values.push(incoming)
        } else {
            id := state.next_value
            state.next_value = id + 1
            phi_indices.push(len(state.instructions))
            state.instructions.push(mir_program_instruction { op: "phi", result_ids: [id], result_types: [type_name], operands: [incoming] })
            phi_values.push(id)
        }
        i = i + 1
    }
    state.binding_values = program_copy_values(phi_values)
    if condition.is_some() { state = program_lower_expression(condition.unwrap(), package_name, signatures, state) }
    else { state = program_lower_expression(expr.bool(bool_expr { value: true, inferred_type: option.none }), package_name, signatures, state) }
    if state.error != "" || state.terminated { return state }
    condition_value := state.expression_value
    condition_bindings := program_copy_values(state.binding_values)
    condition_end := state.block_id
    state = program_finish_block(state, "branch", [condition_value], [body_block, exit])
    state = program_open_block(state, body_block)
    state.binding_values = program_copy_values(condition_bindings)
    outer_in_loop := state.in_loop
    outer_continue := state.continue_target
    outer_break := state.break_target
    state.in_loop = true
    state.continue_target = latch
    state.break_target = exit
    state = program_lower_block(body, package_name, signatures, state)
    if state.error != "" { return state }
    if !state.terminated { state = program_lower_continue(state) }
    edges := program_continue_edge[]()
    e := 0
    for e < len(state.continue_edges) {
        if state.continue_edges[e].target == latch { edges.push(state.continue_edges[e]) }
        e = e + 1
    }
    // Phi operand order follows the verifier's ascending predecessor block IDs.
    e = 1
    for e < len(edges) {
        j := e
        for j > 0 && edges[j].block < edges[j - 1].block {
            previous := edges[j - 1]; edges[j - 1] = edges[j]; edges[j] = previous
            j = j - 1
        }
        e = e + 1
    }
    if len(edges) > 0 {
        state = program_open_block(state, latch)
        state.binding_names = names
        state.binding_values = int[]()
        i = 0
        for i < len(base) {
            operands := int[]()
            e = 0
            for e < len(edges) { operands.push(edges[e].values[i]); e = e + 1 }
            id := operands[0]
            if phi_indices[i] < 0 {
                e = 0
                for e < len(operands) {
                    if operands[e] != base[i] { state.error = "loop changes borrowed reference identity"; return state }
                    e = e + 1
                }
            } else if len(operands) > 1 {
                type_name := program_expression_type(state, state.signature, id)
                id = state.next_value; state.next_value = id + 1
                state.instructions.push(mir_program_instruction { op: "phi", result_ids: [id], result_types: [type_name], operands: operands })
            }
            state.binding_values.push(id)
            i = i + 1
        }
        if post.is_some() { state = program_lower_stmt(post.unwrap().value, package_name, signatures, state) }
        if state.error != "" { return state }
        back_values := program_copy_values(state.binding_values)
        state = program_finish_block(state, "jump", int[](), [header])
        i = 0
        for i < len(base) {
            incoming := base[i]; back := back_values[i]
            if phi_indices[i] < 0 {
                if incoming != back { state.error = "loop changes borrowed reference identity"; return state }
            } else { state.blocks[header] = program_set_phi_operands(state.blocks[header], phi_indices[i], [incoming, back]) }
            i = i + 1
        }
    }
    state.in_loop = outer_in_loop
    state.continue_target = outer_continue
    state.break_target = outer_break
    // A short-circuit condition can finish in a block allocated after the body.
    // Merge the actual exit predecessors in the verifier's block ID order.
    condition_exit := program_break_edge { target: exit, block: condition_end, values: condition_bindings }
    exits := program_break_edge[]{condition_exit}
    e = 0
    for e < len(state.break_edges) {
        if state.break_edges[e].target == exit { exits.push(state.break_edges[e]) }
        e = e + 1
    }
    e = 1
    for e < len(exits) {
        j := e
        for j > 0 && exits[j].block < exits[j - 1].block {
            previous := exits[j - 1]; exits[j - 1] = exits[j]; exits[j] = previous
            j = j - 1
        }
        e = e + 1
    }
    state = program_open_block(state, exit)
    state.binding_names = names
    state.binding_values = int[]()
    // Body locals, including shadowing declarations, are outside the loop's
    // outgoing scope. Only the binding slots present on entry cross its exit.
    i = 0
    for i < len(base) {
        operands := int[]()
        e = 0
        for e < len(exits) { operands.push(exits[e].values[i]); e = e + 1 }
        id := operands[0]
        same := true
        e = 1
        for e < len(operands) { if operands[e] != id { same = false }
            e = e + 1 }
        if !same {
            type_name := program_expression_type(state, state.signature, id)
            if mir_program_reference_element(type_name) != "" { state.error = "loop changes borrowed reference identity"; return state }
            e = 1
            for e < len(operands) {
                if program_expression_type(state, state.signature, operands[e]) != type_name { state.error = "loop exit phi input type mismatch"; return state }
                e = e + 1
            }
            id = state.next_value; state.next_value = id + 1
            state.instructions.push(mir_program_instruction { op: "phi", result_ids: [id], result_types: [type_name], operands: operands })
        }
        state.binding_values.push(id)
        i = i + 1
    }
    return program_emit_unit(state)
}

func program_lower_short_circuit(compile.internal.ast.binary_expr binary, string package_name, mir_program_function[] signatures, program_lower_state state) program_lower_state {
    then_value := binary.right.value
    otherwise := expr.bool(bool_expr { value: false, inferred_type: option.none })
    if binary.op == "||" { then_value = expr.bool(bool_expr { value: true, inferred_type: option.none }); otherwise = binary.right.value }
    branch := if_expr { condition: binary.left, then_branch: block_expr { statements: stmt[](), final_expr: option.some(then_value), inferred_type: option.none }, else_branch: option.some(std.prelude.box(otherwise)), inferred_type: option.none }
    return program_lower_if(branch, package_name, signatures, state)
}

func program_set_phi_operands(mir_program_block initial, int index, int[] operands) mir_program_block {
    block := initial
    instruction := block.instructions[index]
    instruction.operands = operands
    block.instructions[index] = instruction
    return block
}

func program_prepare_store(expr target, string package_name, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    state := initial
    switch target {
        expr.name(name): {
            index := program_binding_index(state, name.name)
            state.store_root = name.name
            if index < 0 {
                global := program_environment_global(state.environment, package_name, name.name)
                if global < 0 { state.error = "store to undefined binding"; return state }
                return program_read_global(global, state)
            }
            state.expression_value = state.binding_values[index]
            return program_read_reference(state)
        }
        expr.member(member): {
            path := program_callee_path(target)
            if program_binding_index(state, program_root_name(target)) < 0 {
                global := program_environment_global(state.environment, package_name, path)
                if global >= 0 { state.store_root = path; return program_read_global(global, state) }
            }
            state = program_prepare_store(member.target.value, package_name, signatures, state)
            if state.error != "" { return state }
            container := state.expression_value
            type_name := program_expression_type(state, state.signature, container)
            record_index := mir_program_record_index(state.records, type_name)
            if record_index < 0 { state.error = "store member target is not a record"; return state }
            record := state.records[record_index]
            field := mir_program_record_field_index(record, member.member)
            if field < 0 { state.error = "store to unknown record field"; return state }
            field_type := record.field_types[field]
            id := state.next_value
            state.next_value = id + 1
            state.instructions = append(state.instructions, mir_program_instruction { op: "record_get", result_ids: [id], result_types: [field_type], operands: [container], symbol: type_name, integer_value: field })
            state.store_steps = append(state.store_steps, program_store_step { kind: "record", container: container, selector: field, type_name: type_name, value_type: field_type })
            state.expression_value = id
            return state
        }
        expr.index(index): {
            state = program_prepare_store(index.target.value, package_name, signatures, state)
            if state.error != "" { return state }
            container := state.expression_value
            type_name := program_expression_type(state, state.signature, container)
            element := mir_program_array_element(type_name)
            if element == "" { state.error = "store index target is not an array"; return state }
            outer_root := state.store_root
            outer_steps := state.store_steps
            state = program_lower_expression(index.index.value, package_name, signatures, state)
            if state.error != "" { return state }
            state.store_root = outer_root
            state.store_steps = outer_steps
            selector := state.expression_value
            state = program_emit_array(state, "array_get", type_name, element, [container, selector])
            state.store_steps = append(state.store_steps, program_store_step { kind: "array", container: container, selector: selector, type_name: type_name, value_type: element })
            return state
        }
        _ : { state.error = "store requires a named place"; return state },
    }
}

func program_lower_store(store_stmt store, string package_name, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    state := initial
    state.store_root = ""
    state.store_steps = program_store_step[]()
    state = program_prepare_store(store.target, package_name, signatures, state)
    if state.error != "" { return state }
    root := state.store_root
    steps := state.store_steps
    previous := state.expression_value
    previous_type := program_expression_type(state, state.signature, previous)
    state = program_lower_expression(store.value, package_name, signatures, state)
    if state.error != "" { return state }
    state = program_coerce_float(state, previous_type)
    rhs := state.expression_value
    if store.op != "=" {
        op := program_binary_opcode(std.prelude.prelude_slice(store.op, 0, len(store.op) - 1))
        if op == "" { state.error = "unsupported compound store operation"; return state }
        if previous_type == "float" { op = "float_" + op }
        id := state.next_value
        state.next_value = id + 1
        state.instructions = append(state.instructions, mir_program_instruction { op: op, result_ids: [id], result_types: [previous_type], operands: [previous, rhs] })
        rhs = id
    }
    if previous_type != program_expression_type(state, state.signature, rhs) { state.error = "store type mismatch"; return state }
    return program_update_place(root, steps, rhs, package_name, state)
}

// Tuple values use the same typed aggregate representation and native return
// convention as records; field order is part of the structural tuple identity.
func program_tuple_types(string text) string[] {
    types := string[]()
    if len(text) < 5 || std.prelude.char_at(text, 0) != "(" || std.prelude.char_at(text, len(text) - 1) != ")" { return types }
    start := 1
    depth := 0
    i := 1
    for i < len(text) - 1 {
        ch := std.prelude.char_at(text, i)
        if ch == "[" || ch == "(" { depth = depth + 1 }
        else if ch == "]" || ch == ")" { depth = depth - 1 }
        else if ch == "," && depth == 0 { types = append(types, std.prelude.prelude_slice(text, start, i)); start = i + 1 }
        i = i + 1
    }
    if len(types) > 0 { types = append(types, std.prelude.prelude_slice(text, start, len(text) - 1)) }
    return types
}

func program_add_tuple_record(string type_name, mir_program_record[] initial) mir_program_record[] {
    records := initial
    types := program_tuple_types(type_name)
    if len(types) < 2 || mir_program_record_index(records, type_name) >= 0 { return records }
    names := string[]()
    i := 0
    for i < len(types) {
        records = program_add_tuple_record(types[i], records)
        names = append(names, "_" + std.prelude.to_string(i))
        i = i + 1
    }
    // Preserve both explicit payloads. The status is separate from their
    // values, matching the seed's successful explicit-pair representation.
    if len(types) == 2 { names.push("__variant"); types.push("int") }
    return append(records, mir_program_record { symbol: type_name, field_names: names, field_types: types })
}

func program_lower_tuple_result_method(string method, int argument_count, int target, string type_name, program_lower_state initial) program_lower_state {
    state := initial
    if argument_count != 0 { state.error = "tuple result method takes no arguments"; return state }
    if len(program_tuple_types(type_name)) != 2 { state.error = "result methods require a two-element tuple"; return state }
    record_index := mir_program_record_index(state.records, type_name)
    if record_index < 0 { state.error = "missing tuple result layout"; return state }
    record := state.records[record_index]
    tag_index := mir_program_record_field_index(record, "__variant")
    if tag_index < 0 { state.error = "missing tuple result status"; return state }
    if len(record.field_names) != 3 || len(record.field_types) != 3 || tag_index != 2 || record.field_names[0] != "_0" || record.field_names[1] != "_1" { state.error = "invalid tuple result layout"; return state }
    if record.field_types[tag_index] != "int" { state.error = "invalid tuple result status type"; return state }
    tag := state.next_value; state.next_value = tag + 1
    state.instructions.push(mir_program_instruction { op: "record_get", result_ids: [tag], result_types: ["int"], operands: [target], symbol: type_name, integer_value: tag_index })
    zero := state.next_value; state.next_value = zero + 1
    state.instructions.push(mir_program_instruction { op: "const_int", result_ids: [zero], result_types: ["int"], operands: int[](), integer_value: 0 })
    op := "cmp_ne"
    if method == "is_ok" || method == "unwrap_err" { op = "cmp_eq" }
    condition := state.next_value; state.next_value = condition + 1
    state.instructions.push(mir_program_instruction { op: op, result_ids: [condition], result_types: ["bool"], operands: [tag, zero] })
    state.expression_value = condition
    if method == "is_ok" || method == "is_err" { return state }
    state = program_new_block(state); failure := state.created_block
    state = program_new_block(state); success := state.created_block
    state = program_finish_block(state, "branch", [condition], [failure, success])
    state = program_open_block(state, failure)
    message := "called unwrap on an error result"
    if method == "unwrap_err" { message = "called unwrap_err on an ok result" }
    text := state.next_value; state.next_value = text + 1
    state.instructions.push(mir_program_instruction { op: "const_string", result_ids: [text], result_types: ["string"], operands: int[](), symbol: message })
    state.instructions.push(mir_program_instruction { op: "native_intrinsic", result_ids: int[](), result_types: string[](), operands: [text], symbol: "panic" })
    state = program_finish_block(state, "unreachable", int[](), int[]())
    state = program_open_block(state, success)
    field := 0
    if method == "unwrap_err" { field = 1 }
    value := state.next_value; state.next_value = value + 1
    field_type := record.field_types[field]
    state.instructions.push(mir_program_instruction { op: "record_get", result_ids: [value], result_types: [field_type], operands: [target], symbol: type_name, integer_value: field })
    state.expression_value = value
    return state
}

func program_lower_three_part_for(compile.internal.ast.for_expr for_value, string package_name, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    state := initial
    names := state.binding_names
    count := len(names)
    if for_value.init.is_some() {
        state = program_lower_stmt(for_value.init.unwrap().value, package_name, signatures, state)
        if state.error != "" || state.terminated { return state }
    }
    condition := option[expr].none
    if for_value.condition.is_some() { condition = option.some(for_value.condition.unwrap().value) }
    state = program_lower_loop_with_post(condition, for_value.body, for_value.post, package_name, signatures, state)
    if state.error != "" { return state }
    values := int[]()
    i := 0
    for i < count { values.push(state.binding_values[i]); i = i + 1 }
    state.binding_names = names
    state.binding_values = values
    return state
}

func program_lower_stmt(stmt statement, string package_name, mir_program_function[] signatures, program_lower_state initial) program_lower_state {
    state := initial
    switch statement {
        stmt.continue(_): { return program_lower_continue(state) }
        stmt.break(_): { return program_lower_break(state) }
        stmt.let(binding): {
            if program_binding_index(state, binding.name) >= 0 { state.error = "duplicate binding: " + binding.name; return state }
            state = program_lower_expression(binding.value, package_name, signatures, state)
            if state.error != "" { return state }
            if state.expression_value < 0 { state.error = "cannot bind a void expression"; return state }
            state.binding_names = append(state.binding_names, binding.name)
            state.binding_values = append(state.binding_values, state.expression_value)
        }
        stmt.assign(binding): {
            index := program_binding_index(state, binding.name)
            global := program_environment_global(state.environment, package_name, binding.name)
            if index < 0 && global < 0 { state.error = "assignment to undefined binding"; return state }
            state = program_lower_expression(binding.value, package_name, signatures, state)
            if state.error != "" { return state }
            if index >= 0 { state.binding_values[index] = state.expression_value }
            else { state = program_write_global(global, state.expression_value, state) }
        }
        stmt.expr(value): {
            state = program_lower_expression(value.expr, package_name, signatures, state)
        }
        _: {
            state.error = "unsupported statement in for init"
        }
    }
    return state
}

// A recognized extern becomes an ordinary function whose only effect is a
// signature-checked runtime operation. Unknown externs remain external.
func program_native_intrinsic_function(mir_program_function initial_signature, string name) mir_program_function {
    signature := initial_signature
    result := mir_native_intrinsic_result(name)
    params := mir_native_intrinsic_parameters(name)
    if result == "?" || len(params) != len(signature.params) { return signature }
    count := 1
    if result == "void" { count = 0 }
    if len(signature.result_types) != count { return signature }
    if count == 1 && signature.result_types[0] != result { return signature }
    operands := int[]()
    i := 0
    for i < len(params) {
        if signature.params[i].type_name != params[i] { return signature }
        operands = append(operands, signature.params[i].value_id)
        i = i + 1
    }
    ids := int[]()
    if count == 1 { result_id := len(params); ids = [result_id] }
    instruction := mir_program_instruction { op: "native_intrinsic", operands: operands, result_ids: ids, result_types: signature.result_types, symbol: name }
    block := mir_program_block { id: 0, instructions: [instruction], terminator: "return", return_values: ids }
    blocks := mir_program_block[]()
    blocks = append(blocks, block)
    signature.blocks = blocks
    signature.external = false
    signature.external_library = ""
    signature.external_symbol = ""
    signature.calling_convention = ""
    return signature
}

func program_has_call(mir_program_function[] functions, string symbol) bool {
    f := 0
    for f < len(functions) {
        b := 0
        for b < len(functions[f].blocks) {
            i := 0
            for i < len(functions[f].blocks[b].instructions) {
                instruction := functions[f].blocks[b].instructions[i]
                if instruction.op == "call" && instruction.symbol == symbol { return true }
                i = i + 1
            }
            b = b + 1
        }
        f = f + 1
    }
    return false
}

// Generic length intrinsics must be specialized to one concrete supported
// container type before crossing into typed MIR. There is no wildcard runtime ABI.
func program_native_length_function(mir_program_function initial_signature) mir_program_function {
    signature := initial_signature
    if len(signature.params) != 1 || len(signature.result_types) != 1 || signature.result_types[0] != "int" { return signature }
    parameter := signature.params[0]
    op := "array_len"
    symbol := parameter.type_name
    if parameter.type_name == "string" { op = "string_len"; symbol = "" }
    else if mir_program_array_element(parameter.type_name) == "" { return signature }
    result_id := parameter.value_id + 1
    parameter_id := parameter.value_id
    instruction := mir_program_instruction { op: op, result_ids: [result_id], result_types: ["int"], operands: [parameter_id], symbol: symbol }
    block := mir_program_block { id: 0, instructions: [instruction], terminator: "return", return_values: [result_id] }
    blocks := mir_program_block[]()
    blocks = append(blocks, block)
    signature.blocks = blocks
    signature.external = false
    signature.external_library = ""
    signature.external_symbol = ""
    signature.calling_convention = ""
    return signature
}

func program_lower_continue(program_lower_state initial) program_lower_state {
    state := initial
    if !state.in_loop { state.error = "continue outside loop"; return state }
    edge := program_continue_edge { target: state.continue_target, block: state.block_id, values: program_copy_values(state.binding_values) }
    state.continue_edges.push(edge)
    target := state.continue_target
    return program_finish_block(state, "jump", int[](), [target])
}

func program_lower_break(program_lower_state initial) program_lower_state {
    state := initial
    if !state.in_loop { state.error = "break outside loop"; return state }
    edge := program_break_edge { target: state.break_target, block: state.block_id, values: program_copy_values(state.binding_values) }
    state.break_edges.push(edge)
    target := state.break_target
    return program_finish_block(state, "jump", int[](), [target])
}

func mir_work_progress(bool enabled, string phase, int completed, int total, string unit, string current) {
    if !enabled { return }
    eprintln(phase + "  " + std.prelude.to_string(completed) + " / " + std.prelude.to_string(total) + " " + unit + "  current=" + current)
}

// Keep literal spelling until assembly; the bootstrap compiler needs no float arithmetic.
func program_float_literal(string literal) bool {
    i := 0
    for i < len(literal) {
        ch := std.prelude.char_at(literal, i)
        if ch == "." || ch == "e" || ch == "E" { return true }
        i = i + 1
    }
    return false
}

func program_emit_float(program_lower_state state, string literal) program_lower_state {
    id := state.next_value
    state.next_value = id + 1
    state.instructions = append(state.instructions, mir_program_instruction { op: "const_float", result_ids: [id], result_types: ["float"], operands: int[](), symbol: literal })
    state.expression_value = id
    return state
}

func program_promote_float(program_lower_state state, int source) program_lower_state {
    id := state.next_value
    state.next_value = id + 1
    state.instructions = append(state.instructions, mir_program_instruction { op: "int_to_float", result_ids: [id], result_types: ["float"], operands: [source] })
    state.expression_value = id
    return state
}

func program_coerce_float(program_lower_state state, string expected) program_lower_state {
    if expected == "float" && state.expression_value >= 0 && program_expression_type(state, state.signature, state.expression_value) == "int" {
        return program_promote_float(state, state.expression_value)
    }
    return state
}
