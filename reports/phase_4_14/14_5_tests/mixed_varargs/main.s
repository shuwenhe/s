package main
extern "libc:syscall" func call7(i64 number, int addr, i64 length, int prot, int flags, int fd, i64 offset) i64
extern "libc:syscall" func call3(i64 number, i64 address, i64 length) i64
func main() int {
    if call7(9, 0, 4096, 3, 34, -1, 1) != -1 { return 1 }
    address := call7(9, 0, 4096, 3, 34, -1, 0)
    if address == -1 { return 2 }
    if call3(11, address, 4096) != 0 { return 3 }
    return 0
}
