package main
struct Handle { int value }
extern "libc:malloc" func foreign_malloc(int size) Handle*
func main() int {
    handle := foreign_malloc(8)
    return 0
}
