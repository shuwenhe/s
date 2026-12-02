package main

struct reg_amounts {
    int int_regs
    int float_regs
}

struct assign_state {
    reg_amounts r_used
}

func repro() int {
    state := assign_state {
        r_used: reg_amounts { int_regs: 0, float_regs 0 },
    }
    state.r_used = reg_amounts { int_regs: 0, float_regs 0 }
    return state.r_used.int_regs
}

func main() int {
    return repro()
}
