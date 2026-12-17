# Ship the profiler_builtins rlib alongside libstd so recipes can opt in to
# -Cprofile-generate / -Cprofile-use (PGO). Build cost is negligible and the
# profiler runtime is only linked into a binary that asks for it via
# RUSTFLAGS — non-PGO binaries are unaffected.
CARGO_FEATURES:append = " profiler"
