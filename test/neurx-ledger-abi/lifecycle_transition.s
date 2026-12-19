// Pure transition prototype. Callers must establish identity and completion;
// this function does not store allocations or query CUDA.
func ledger_transition(int state, int operation, int owner_matches, int session_matches, int outstanding) int {
    if owner_matches != 1 || session_matches != 1 || outstanding < 0 { return -1 }
    if operation == 0 && state == 0 { return 1 }
    if operation == 1 && state == 1 { return 2 }
    if operation == 2 && state == 2 && outstanding == 0 { return 3 }
    if operation == 3 && state == 3 && outstanding == 0 { return 4 }
    if operation == 4 && (state == 1 || state == 2) { return 5 }
    if operation == 5 && state == 5 { return 6 }
    if operation == 6 && state == 6 && outstanding == 0 { return 4 }
    return -1
}
