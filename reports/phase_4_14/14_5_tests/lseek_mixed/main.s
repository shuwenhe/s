package main
extern "intrinsic" func __sys_open_read(string path) int
extern "intrinsic" func __sys_close(int fd) int
extern "libc:lseek" func native_lseek(int fd, i64 offset, int whence) i64
func main() int {
    fd := __sys_open_read("/etc/hosts")
    if fd < 0 { return 1 }
    if native_lseek(fd, 1099511627776, 0) != 1099511627776 { __sys_close(fd); return 2 }
    if native_lseek(fd, -1, 0) != -1 { __sys_close(fd); return 3 }
    if native_lseek(fd, 7, 0) != 7 { __sys_close(fd); return 4 }
    if __sys_close(fd) != 0 { return 5 }
    return 0
}
