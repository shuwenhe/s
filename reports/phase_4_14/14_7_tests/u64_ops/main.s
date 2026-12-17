package main
func main() int {
    a := 9223372036854775808
    b := 9223372036854775809
    maximum := 18446744073709551615
    zero := a - a
    one := b - a
    if zero + a != a { return 1 }
    if one + a != b { return 2 }
    if !(zero < a) { return 3 }
    if !(maximum > a) { return 4 }
    if a < zero { return 5 }
    if a > maximum { return 6 }
    if -1 > 0 { return 7 }
    if !(-1 < 0) { return 8 }
    return 0
}
