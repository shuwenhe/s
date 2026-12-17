package main
extern "libc:close" func native_close(int fd) int
func main() int {
    if native_close(-1) != -1 { return 1 }
    return 0
}
