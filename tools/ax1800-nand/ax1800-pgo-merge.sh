#!/bin/sh
# Merge .profraw files pulled off the dongle into a single .profdata that the
# next `CATPLAY_PGO=use` recipe invocation will consume.
#
# Usage:
#   ax1800-pgo-merge.sh <raw-dir> <out.profdata>
#     e.g. ax1800-pgo-merge.sh ./catplay-pgo-raw \
#            /cache/build/catplay-pgo/catplay.profdata
#
# Finds llvm-profdata from (in order): $LLVM_PROFDATA, PATH, the Rust
# toolchain's llvm-tools-preview component.
set -eu

[ $# -eq 2 ] || { echo "usage: $0 <raw-dir> <out.profdata>" >&2; exit 2; }
RAW=$1
OUT=$2

find_llvm_profdata() {
    if [ -n "${LLVM_PROFDATA:-}" ] && [ -x "$LLVM_PROFDATA" ]; then
        echo "$LLVM_PROFDATA"; return
    fi
    if command -v llvm-profdata >/dev/null 2>&1; then
        command -v llvm-profdata; return
    fi
    if command -v rustc >/dev/null 2>&1; then
        sysroot=$(rustc --print sysroot 2>/dev/null)
        for cand in "$sysroot"/lib/rustlib/*/bin/llvm-profdata; do
            [ -x "$cand" ] && { echo "$cand"; return; }
        done
    fi
    echo "" # not found
}

PROFDATA_BIN=$(find_llvm_profdata)
if [ -z "$PROFDATA_BIN" ]; then
    echo "llvm-profdata not found. Install with:" >&2
    echo "  rustup component add llvm-tools-preview" >&2
    echo "or set LLVM_PROFDATA to the binary." >&2
    exit 1
fi

raws=$(ls "$RAW"/*.profraw 2>/dev/null || true)
if [ -z "$raws" ]; then
    echo "no .profraw files in $RAW" >&2
    exit 1
fi

mkdir -p "$(dirname "$OUT")"
# shellcheck disable=SC2086
"$PROFDATA_BIN" merge -o "$OUT" $raws
echo "merged $(echo $raws | wc -w) .profraw -> $OUT"
"$PROFDATA_BIN" show --topn=10 "$OUT" | head -20
