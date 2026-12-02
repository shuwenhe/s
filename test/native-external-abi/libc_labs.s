package main
// The S name intentionally differs from the libc symbol.
extern "libc:labs" func foreign_labs(int value) int
func main() int {
    if foreign_labs(-42) != 42 { return 1 }
    if foreign_labs(19) != 19 { return 2 }
    if foreign_labs(0) != 0 { return 3 }
    return 0
}
