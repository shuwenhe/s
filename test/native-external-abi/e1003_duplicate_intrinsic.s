package first
extern "intrinsic" func runtime_env_get(string key, string fallback) string
package second
extern "intrinsic" func runtime_env_get(string key, string fallback) string
package main
func main() int {
    if runtime_env_get("KEY", "default") == "default" { return 0 }
    return 1
}
