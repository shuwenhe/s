package main
extern "libc:phase4147_u64" func get(int which) u64
func main() int {
    if get(1) != 9223372036854775808 { return 1 }
    if get(2) != 9223372036854775809 { return 2 }
    if get(3) != 18446744073709551614 { return 3 }
    if get(4) != 18446744073709551615 { return 4 }
    return 0
}
