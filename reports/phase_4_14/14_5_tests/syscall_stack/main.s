package main
extern "libc:syscall" func call0(i64 a) i64
extern "libc:syscall" func call7(i64 a, i64 b, i64 c, i64 d, i64 e, i64 f, i64 g) i64
extern "libc:syscall" func call8(i64 a, i64 b, i64 c, i64 d, i64 e, i64 f, i64 g, i64 h) i64
extern "libc:syscall" func call10(i64 a, i64 b, i64 c, i64 d, i64 e, i64 f, i64 g, i64 h, i64 i, i64 j) i64
func main() int {
    if call7(39, -1, 2147483648, -2147483649, 4294967296, 42, 77) != call0(39) { return 1 }
    if call8(39, -1, 2147483648, -2147483649, 4294967296, 42, 77, 88) != call0(39) { return 2 }
    if call10(39, -1, 2147483648, -2147483649, 4294967296, 42, 77, 88, 99, 100) != call0(39) { return 3 }
    if call0(39) != call0(39) { return 4 }
    return 0
}
