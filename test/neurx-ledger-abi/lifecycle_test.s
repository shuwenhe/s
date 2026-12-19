package main
func main() int {
    if ledger_transition(0, 0, 1, 1, 0) != 1 { return 1 }
    if ledger_transition(1, 1, 1, 1, 0) != 2 { return 2 }
    if ledger_transition(2, 2, 1, 1, 1) != -1 { return 3 }
    if ledger_transition(2, 2, 1, 1, 0) != 3 { return 4 }
    if ledger_transition(3, 3, 1, 1, 0) != 4 { return 5 }
    if ledger_transition(4, 3, 1, 1, 0) != -1 { return 6 }
    if ledger_transition(1, 4, 1, 1, 1) != 5 { return 7 }
    if ledger_transition(5, 5, 1, 1, 1) != 6 { return 8 }
    if ledger_transition(6, 6, 1, 1, 1) != -1 { return 9 }
    if ledger_transition(6, 6, 1, 1, 0) != 4 { return 10 }
    if ledger_transition(1, 1, 0, 1, 0) != -1 { return 11 }
    if ledger_transition(1, 1, 1, 0, 0) != -1 { return 12 }
    if ledger_transition(0, 3, 1, 1, 0) != -1 { return 13 }
    return 0
}
