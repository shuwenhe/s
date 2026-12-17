package main
extern "libc:random" func native_random() i64
func main() int {
    result := native_random()
    return 0
}
