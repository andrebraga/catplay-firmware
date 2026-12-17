# PGO workflow for CatPlay on AX1800

## One-time setup (done)

- `libstd-rs` bbappend ships `profiler_builtins` so `-Cprofile-generate`
  can link on mipsel.
- `catplay_git.bb` has a `CATPLAY_PGO` knob (`0` | `generate` | `use`).
- `catplay.sh` points `LLVM_PROFILE_FILE` at `/persist/pgo-data/catplay-%p-%m.profraw`
  when it sees `/usr/share/catplay/pgo-generate.marker` (installed by the
  recipe only for `CATPLAY_PGO=generate` builds).

## Flow

### 1. Build the instrumented bundle

```sh
docker exec catplay-bitbake-nandbuild-run bash -lc '
  cd /workdir && source openembedded-core/oe-init-build-env /cache/build >/dev/null
  export MACHINE=x1600-aic8800d80-nand
  export CATPLAY_PGO=generate
  bitbake -c cleansstate catplay
  bitbake c2a-initrd-image'
```

Then pack + flash as usual (`mkbundle.sh`, `ax1800-trial-install.sh`). The
instrumented binary runs ~20-50% slower and is ~2x larger — the rootfs
still fits in the 128 MB NAND slot, but be aware.

### 2. Drive

Do a representative session. Exit cleanly (power-off the car — catplay
flushes `.profraw` on normal exit via the LLVM runtime's atexit handler).
If the dongle crashes mid-session the profile is lost for that run.

### 3. Pull profiles

```sh
tools/ax1800-nand/ax1800-pgo-pull.sh 192.168.50.2:4444 ./catplay-pgo-raw
```

(Swap the host for whatever the dongle exposes. Prefers scp over
dropbear; falls back to a nc tar-over-:4444 path if ssh is down.)

### 4. Merge

```sh
tools/ax1800-nand/ax1800-pgo-merge.sh \
    ./catplay-pgo-raw \
    /path/to/catplay.profdata
```

Uses `llvm-profdata` from `$PATH`, from `LLVM_PROFDATA`, or from the Rust
toolchain's `llvm-tools-preview` component.

### 5. Build the optimized bundle

```sh
docker exec catplay-bitbake-nandbuild-run bash -lc '
  cd /workdir && source openembedded-core/oe-init-build-env /cache/build >/dev/null
  export MACHINE=x1600-aic8800d80-nand
  export CATPLAY_PGO=use
  export CATPLAY_PGO_PROFDATA=/path/to/catplay.profdata  # must exist
  bitbake -c cleansstate catplay
  bitbake c2a-initrd-image'
```

Pack + flash. This is the one the car gets.

## Caveats

- If `CATPLAY_PGO=use` is set but `CATPLAY_PGO_PROFDATA` does not exist
  on disk, the recipe silently builds *without* PGO (no error). Check
  the `.config` of the final RUSTFLAGS to confirm the use flag made it.
- Profile data is architecture-specific. A profdata collected on the
  mipsel dongle cannot be used for any other target.
- The marker file at `/usr/share/catplay/pgo-generate.marker` is the
  single source of truth for "this binary is instrumented." Don't rely
  on nm/objdump probing instead; it's slower and non-obvious.
