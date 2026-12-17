package main
extern "libc:getuid" func native_getuid() u32
func main() int {
    uid := native_getuid()
    return 0
}
