## Opus' configure probe force-adds -mfpu=neon and therefore concludes that
## Clang can build NEON intrinsics even when the selected CPU is ARM926EJ-S.
## This target cannot execute NEON, and Opus 1.6.1's unit objects also fail to
## compile with that false-positive configuration. Keep ARM/EDSP assembly but
## disable the inapplicable intrinsics path for ARMv5.
EXTRA_OECONF:append:armv5 = " --disable-intrinsics"

# The recipe's anonymous Python adds fixed-point after base.bbclass has
# calculated PACKAGECONFIG_CONFARGS. Select it before that calculation so
# soft-float targets actually pass --enable-fixed-point to configure.
PACKAGECONFIG:append = "${@' fixed-point' if d.getVar('TARGET_FPU') == 'soft' else ''}"

# Keep Opus at -O3 even when the distro selects -Oz. On X1600 (MIPS32r2 + FPU,
# no DSP-ASE, no MXU) libopus runs its float C path — there is no SIMD asm to
# unlock, so compiler flags are the only lever. Mirrors the libfdk-aac recipe.
# FLOAT_APPROX: libopus's arch.h hard-errors on -ffast-math without it. With
# it, celt's internal math switches to NaN-safe fast approximations of
# log2/sqrt/exp — the upstream sanctioned combination for -ffast-math builds.
LIBOPUS_AGGRESSIVE_FLAGS ?= "-O3 -DNDEBUG -DFLOAT_APPROX -U_FORTIFY_SOURCE -fno-stack-protector -funroll-loops -ffast-math -ffunction-sections -fdata-sections -fvisibility=hidden"
BUILD_OPTIMIZATION:forcevariable = "${LIBOPUS_AGGRESSIVE_FLAGS}"
SELECTED_OPTIMIZATION:forcevariable = "${LIBOPUS_AGGRESSIVE_FLAGS}"

# Strip the hardening flags Yocto injects by default; they fight -ffast-math
# and the section-gc link, and this binary is not an attack surface.
SECURITY_CFLAGS = ""
SECURITY_LDFLAGS = ""
SECURITY_STRINGFORMAT = ""

TARGET_LDFLAGS:append = " -Wl,--gc-sections"

# LTO and -fuse-ld=lld are already applied globally by meta-clang's
# clang-legacy.bbclass when TOOLCHAIN=clang, so we do not add them again here.

# PGO switch: set CATPLAY_PGO=generate to produce an instrumented build.
# CATPLAY_PGO=use consumes LIBOPUS_PGO_PROFDATA *only when the profdata file
# actually exists on disk* — the local.conf sets CATPLAY_PGO=use globally so
# catplay_c2a can pick up its profile, and we do not want unrelated libopus
# builds to fail just because the libopus profile has not been gathered yet.
# Once a real profile exists, drop it at LIBOPUS_PGO_PROFDATA and rebuild.
CATPLAY_PGO ?= ""
LIBOPUS_PGO_PROFDATA ?= "/cache/build/libopus-pgo/libopus.profdata"
LIBOPUS_PGO_FLAGS = "${@(' -fprofile-generate') if d.getVar('CATPLAY_PGO') == 'generate' else ((' -fprofile-use=' + d.getVar('LIBOPUS_PGO_PROFDATA')) if (d.getVar('CATPLAY_PGO') == 'use' and os.path.exists(d.getVar('LIBOPUS_PGO_PROFDATA') or '')) else '')}"
LIBOPUS_PGO_CFLAGS = "${@(d.getVar('LIBOPUS_PGO_FLAGS') + ' -Wno-profile-instr-unprofiled -Wno-profile-instr-out-of-date') if '-fprofile-use=' in (d.getVar('LIBOPUS_PGO_FLAGS') or '') else d.getVar('LIBOPUS_PGO_FLAGS')}"
TARGET_CFLAGS:append:toolchain-clang = " ${LIBOPUS_PGO_CFLAGS}"
TARGET_LDFLAGS:append:toolchain-clang = " ${LIBOPUS_PGO_FLAGS}"

EXTRA_OECONF:append:armv7a = " --disable-shared --enable-static --disable-examples"
EXTRA_OECONF:remove:armv7a = "--enable-shared"
DEPENDS:armv7a += " ne10"

do_install:append:armv7a() {
    sed -i 's/^Libs:.*/& -lNE10/' ${D}${libdir}/pkgconfig/libopusenc.pc
}
