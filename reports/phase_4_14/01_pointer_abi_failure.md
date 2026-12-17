# Pointer ABI failure

Status: **FAIL** for the desired capability. With the isolated Phase 4.13 compiler, run:

```
/tmp/neurx-phase413-s-build/bin/s build reports/phase_4_14/pointer_argument.s -o /tmp/neurx-phase414-pointer
/tmp/neurx-phase413-s-build/bin/s build reports/phase_4_14/pointer_return_probe/main.s -o /tmp/neurx-phase414-return
```

The first exits 1: `unproven reference parameter: main.sqlite_close.db (&mutmain.Handle)`; it is never executed because its dummy handle is invalid. The second exits 1: `reference result escapes its call`; it also is never executed. Raw logs and exit codes are alongside this report. Both checks occur at `src/cmd/compile/internal/mir/program.s:221` and `:233`. These S reference probes are not a complete design for opaque foreign pointers. No pointer-call assembly is produced.
