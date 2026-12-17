# Semantic root cause

Status: **PASS** for the isolated diagnosis. The original test's e3010 on `result` obscured the failed initializer. A direct call reproducer `14_4_tests/labs_direct/main.s` produced `e1002 no matching overload` before the change (`14_4_direct_red.log`). `try_match_signature` matched unlike integer types exactly except for int-to-float, so `int` literals could not match an `i64` parameter. Native `int` values use 64-bit slots; the implementation adds explicit checked int-to-i64 lowering. This diagnosis does not establish all external integer type or conversion rules.
