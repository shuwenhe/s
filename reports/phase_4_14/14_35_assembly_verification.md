# Assembly verification

Status: **PENDING** for complete AMD64 ABI. `14_4_labs_final_assembly.txt` is `objdump -d /tmp/phase4144-labs-final`. The first argument is loaded to `%rdi` and the result is copied from `%rax` without 32-bit sign extension. Nine real `labs` assertions pass, including ±2^40. This does not verify multiple arguments or stack alignment cases. Prior scoped int/u32/i64 assembly is in `14_3_{int,u32,i64}_assembly.txt`.
