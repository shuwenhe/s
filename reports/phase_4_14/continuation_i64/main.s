package main
extern "libc:labs" func c_labs(i64 value) i64
func main() int {
    value := c_labs(-1099511627776)
    if value != 1099511627776 { return 1 }
    return 0
}
