package main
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
func function_ssa_append_value(function_ssa_value[] values, int id, string op, int[] operands, int block_id, string type_name, int integer_value, int parameter_index) function_ssa_value[] {
    values.push(function_ssa_value {
        id: id, op: op, operands: operands, block_id: block_id, type_name: type_name,
        integer_value: integer_value, parameter_index: parameter_index,
    })
    return values
}
func main() int {
    values := function_ssa_value[]()
    values = function_ssa_append_value(values, 17, "param", int[]{}, 10, "int", 0, 0)
    values = function_ssa_append_value(values, 0, "const_int", int[]{}, 10, "int", 0, -1)
    if values[0].id != 17 { return 1 }
    if values[1].id != 0 { return 2 }
    return 0
}
