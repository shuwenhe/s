package main
extern "libc:labs" func native_labs(i64 x) i64
func main() int {
    result := native_labs(-1099511627776)
    if result != 1099511627776 { return 1 }
    return 0
}
