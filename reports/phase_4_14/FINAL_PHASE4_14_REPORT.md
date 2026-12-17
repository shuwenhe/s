# Phase 4.14 — S external pointer ABI

Overall result: **PENDING**. NeurX production acceptance: **PENDING**. Pointer-safe ABI implementation and real SQLite interoperability are not complete. This report records investigation and tests, not an acceptance result.

NeurX HEAD `a4a39c3ea680b089166675b65fcde070a917fea6`; S HEAD `88c2b6c6f298d392c5e5c1566983d2941378b228`. The installed compiler reports `dev-88c2b6c6f` and a modified tree. Tests used the isolated `/tmp/neurx-phase413-s-build/bin/s` compiler containing the Phase 4.13 SQLite integer-link prototype. Original pre-existing S changes and NeurX reports were preserved; no compiler implementation or production gateway source was modified, committed or pushed.

| Scope | Status | Evidence |
| --- | --- | --- |
| External pointer argument | FAIL | `pointer_argument.s` compilation exits 1 with unproven reference parameter. |
| External pointer return | FAIL | `pointer_return_probe/main.s` compilation exits 1 with reference result escapes its call. |
| SQLite no-argument integer APIs | PASS | `integer_build.log`, `integer_run.exit`; this does not open a database. |
| Existing libc integer regression | FAIL | Isolated package builds; run exits 7 on large 64-bit `labs` result. |
| Pointer ABI design and implementation | PENDING | Ownership, typed opaque handles, pointer outputs, pointer-width results and C int64 require implementation and tests. |
| Pointer runtime and ABI register verification | PENDING | Existing argument emission inspected; pointer programs do not reach code generation. |
| Full self-host bootstrap | PENDING | Run interrupted during stage 2; see `05_bootstrap_regression.json` and `bootstrap.log`. |
| Real SQLite open, transactions, WAL and recovery | PENDING | No wrappers or database operations were executed. |
| NeurX integration | PENDING | No integration or inference tests attempted. |

See `01_pointer_abi_failure.md`, `02_pointer_abi_design.md`, `03_pointer_abi_tests.json`, and `04_amd64_abi_verification.md` for exact commands, source locations and disassembly. The integer-only executable's `objdump -d` output is `integer_assembly.log`; pointer-call assembly does not exist because validation rejects the probes. The original direct build of the existing libc test failed due to duplicate `main` declarations when sibling S files were joined; the copied single-file package subsequently compiled and its runtime failure is reported above.

The interrupted bootstrap leaves no basis for a compatibility claim. The required broader pointer tests, SQLite tests and implementation remain unfinished; the SQLite pointer limitation is a confirmed prerequisite, not proof that further engineering is impossible. No unrelated GPU process was terminated.

## Continuation — external width investigation

Status: **PENDING**. The native MIR accepts `int` as its only integer type in `mir_program_type_supported`. Two new S-only probes, `continuation_i64/main.s` and `continuation_int64/main.s`, attempt to declare `labs` with an explicit C-long-sized integer and each fail semantic analysis (`build.log`, exit 1). These failures do not establish behavior for all possible S syntax or type-system paths; they establish that these declarations did not compile with the isolated compiler. Existing `labs(int) int` and `abs(int) int` declarations present the same type metadata to the emitter although their external C ABI return widths differ. Treating every return as 64-bit would break signed 32-bit returns and is not a safe fix.

No Phase 4.14 compiler implementation change has been made. Pointer arguments, pointer returns, fixed-width integer support, the full regression suite and SQLite remain **PENDING**. The native bootstrap continuation was started in the isolated copy with `make native-bootstrap-imports`; see `continuation_bootstrap.log` for raw output. This run tests the pre-existing Phase 4.13 prototype, not an ABI fix.

A further `continuation_i64_postfix` probe uses an alternate parameter spelling and also fails semantic analysis; its raw output is preserved. As of the last check the bootstrap had reached stage 2 but had not completed (`05_bootstrap_continuation.json`); no success is claimed.
