# SQLite FFI design

Status: **PENDING**. Database and statement pointers must be opaque typed handles with explicit close/finalize ownership; SQLite pointer outputs, borrowed text/error buffers, int64, text lifetime and destructor semantics need actual ABI support and executable verification. No SQLite wrappers are implemented in this phase.
