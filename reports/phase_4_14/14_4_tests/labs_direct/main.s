package main
extern "libc:labs" func native_labs(i64 x) i64
func main() int {
    native_labs(-1099511627776)
    return 0
}
