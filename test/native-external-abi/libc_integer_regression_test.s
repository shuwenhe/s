package main

extern "libc:abs" func c_abs(int value) int
extern "libc:labs" func c_labs(int value) int
extern "libc:close" func c_close(int descriptor) int
extern "libc:dup2" func c_dup2(int oldfd, int newfd) int

func main() int {
    if c_abs(-42) != 42 { return 1 }
    if c_abs(19) != 19 { return 2 }
    if c_abs(0) != 0 { return 3 }
    if c_labs(-1234567) != 1234567 { return 4 }
    if c_labs(1234567) != 1234567 { return 5 }
    if c_abs(-7) + c_abs(-9) != 16 { return 6 }
    if c_close(-1) != -1 { return 8 }
    if c_dup2(-1, -1) != -1 { return 9 }
    if c_labs(large_negative()) != large_positive() { return 7 }
    return 0
}

// Separate functions preserve large S int values for future ABI-width coverage.
func large_positive() int { return 1099511627776 }
func large_negative() int { return -1099511627776 }
