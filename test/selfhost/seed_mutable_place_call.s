package main

struct counter {
    int value
}

func bump(counter* c) int {
    c.value = c.value + 1
    c.value
}

func main() int {
    c := counter { value: 0 }
    bump(c*)
    bump(c*)
}
