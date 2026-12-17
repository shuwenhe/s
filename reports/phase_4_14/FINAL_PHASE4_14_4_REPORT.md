# Phase 4.14.4 — external 64-bit ABI

Overall status: **PENDING**. NeurX production acceptance remains **PENDING**.

The real S `labs(long)` regression passes nine runtime assertions, including ±2^40 and values either side of the signed 32-bit boundary. On Linux AMD64, the isolated compiler now permits an S `int` value in an `i64` parameter, emits a checked typed MIR/SSA `int_to_i64` operation, and preserves the 64-bit result in `%rax`. Matching i64 equality comparisons were added for the assertions. Existing scoped signed-int, u32 and i64 return tests passed, and an invalid boolean argument remained rejected. See `14_32_labs_runtime_results.json`, the S programs in `14_4_tests/`, and `14_4_labs_final_assembly.txt`.

This is not full scalar ABI acceptance: mixed-width and stack-passed arguments, full unsigned return boundaries, full type-preservation dumps, and the complete regression suite remain unverified. Existing external signature and call metadata checks passed. The SSA unit script failed due to an undeclared std dependency; it fails identically on the earlier prototype. Full bootstrap of the modified compiler was not run; a separate earlier bootstrap continued in stage 2, so its result would not validate this implementation. Pointer FFI and SQLite were not attempted.

Original S HEAD: `88c2b6c6f298d392c5e5c1566983d2941378b228`. Implementation: `/tmp/neurx-phase4143-s-build`; exact edited S sources, diffs, test programs and compiler hash are preserved under `14_4_sources/`, `14_4_*.diff`, `14_4_tests/`, and `14_4_compiler_sha256.txt`. Build: `make compiler` in that isolated copy; final log `14_4_compiler_final.log`. The original compiler checkout, previous reports, and NeurX production source were preserved; no commit or push was made.
