package main
struct Handle { int value }
extern "sqlite3:sqlite3_close" func sqlite_close(Handle* db) int
func main() int {
    dummy := Handle { value: 0 }
    return sqlite_close(dummy*)
}
