package main
func main() int {
    a := 9223372036854775808
    b := 9223372036854775809
    c := 18446744073709551614
    d := 18446744073709551615
    if a != 9223372036854775808 { return 1 }
    if b != 9223372036854775809 { return 2 }
    if c != 18446744073709551614 { return 3 }
    if d != 18446744073709551615 { return 4 }
    if a == b { return 5 }
    if c == d { return 6 }
    return 0
}
