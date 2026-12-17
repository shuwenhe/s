# AMD64 return handling

Status: **PENDING** for complete ABI correctness. `objdump -d` outputs are `14_3_int_assembly.txt`, `14_3_u32_assembly.txt`, and `14_3_i64_assembly.txt`. Tested S programs under `14_3_tests/` all built and returned zero: signed C int `close(-1)` emits `movslq %eax,%rax`; unsigned `getuid()` emits `mov %eax,%eax`; 64-bit `random()` saves `%rax` directly. The `random()` return is within 32-bit range and does not verify runtime high bits. No signed/unsigned 64-bit boundary or pointer return test passed.
