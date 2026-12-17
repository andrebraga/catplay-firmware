# fdk-aac-sys MXU overlay

Files copied onto the vendored `fdk-aac-sys-0.5.0` crate by
`catplay_git.bb:do_mxu_patch_fdk_aac_sys` after `do_unpack`.

- `build.rs` — patched to honor `FDK_AAC_SYS_MXU_*` env vars (compiler path,
  sysroot, extra flags) and scrub Yocto-specific CFLAGS that Ingenic GCC 7.2
  rejects.
- `aac/libFDK/src/mips/scale_mips.cpp` — adds `__mips_mxu` 2-way SIMD paths
  for `scaleValues{,Saturate}` DBL variants.
- `aac/libFDK/include/{jzmedia,mxu*}.h` — Ingenic MXU intrinsic headers
  the overlay source needs.

The Ingenic xburst1 GCC 7.2 toolchain itself lives at
`/cache/toolchain/ingenic-gcc720/` inside the catplay bitbake docker volume.
Seed it with:

    docker cp .../ingenic-sdk-extracted/.../prebuilts/toolchains/mips-gcc720-glibc229/. \
      catplay-bitbake-nandbuild-run:/cache/toolchain/ingenic-gcc720/

Also stage the compat/MXU support at `/cache/mxu-support/` (the recipe
reads it via `MXU_SUPPORT`):

    docker exec catplay-bitbake-nandbuild-run bash -lc 'mkdir -p /cache/mxu-support/include'
    docker cp mxu-overlay/aac/libFDK/include/. \
      catplay-bitbake-nandbuild-run:/cache/mxu-support/include/
    docker exec catplay-bitbake-nandbuild-run bash -lc '
      cat > /cache/mxu-support/compat_glibc.h <<GE
      #ifndef __GLIBC_PREREQ
      #define __GLIBC_PREREQ(a,b) 0
      #endif
      GE
    '
    docker cp mxu-overlay/. catplay-bitbake-nandbuild-run:/cache/mxu-support/fdk-aac-sys-overlay/
