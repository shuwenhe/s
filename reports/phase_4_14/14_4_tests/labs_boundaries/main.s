package main
extern "libc:labs" func native_labs(i64 x) i64
func main() int {
    if native_labs(0) != 0 { return 1 }
    if native_labs(7) != 7 { return 2 }
    if native_labs(-7) != 7 { return 3 }
    if native_labs(2147483647) != 2147483647 { return 4 }
    if native_labs(2147483648) != 2147483648 { return 5 }
    if native_labs(-2147483648) != 2147483648 { return 6 }
    if native_labs(-2147483649) != 2147483649 { return 7 }
    if native_labs(1099511627776) != 1099511627776 { return 8 }
    if native_labs(-1099511627776) != 1099511627776 { return 9 }
    return 0
}
