package main
extern "libc:syscall" func call7(i64 number, i64 a, i64 b, i64 c, i64 d, i64 e, i64 f) i64
extern "libc:syscall" func call3(i64 number, i64 a, i64 b) i64
func main() int {
    if call7(9, 0, 4096, 3, 34, -1, 1) != -1 { return 1 }
    address := call7(9, 0, 4096, 3, 34, -1, 0)
    if address == -1 { return 2 }
    if call3(11, address, 4096) != 0 { return 3 }
    return 0
}
