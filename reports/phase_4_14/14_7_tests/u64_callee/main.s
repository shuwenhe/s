package main
func main(int which) u64 {
    if which == 1 { return 9223372036854775808 }
    if which == 2 { return 9223372036854775809 }
    if which == 3 { return 18446744073709551614 }
    return 18446744073709551615
}
