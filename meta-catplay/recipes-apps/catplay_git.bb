SUMMARY = "CatPlay - implementation of CarPlay protocol"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/GPL-2.0-only;md5=801f80980d171dd6425610833a22dbe6"

inherit catplay-src-bundle-local

RDEPENDS:${PN} += "catplay-g-iphone"

FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

S = "${UNPACKDIR}"

# Persistent cargo target dir, outside WORKDIR, so cargo's incremental
# cache survives source re-unpacks and the eventual rm_work. Symlinked
# from ${B}/target so cargo (CARGO_TARGET_DIR env) and the bitbake install
# step (looks at ${B}/target) both land on the same bytes.
CARGO_TARGET_DIR_PERSIST = "${TOPDIR}/cargo-target-cache/${PN}"
export CARGO_TARGET_DIR = "${CARGO_TARGET_DIR_PERSIST}"
do_compile:prepend() {
    mkdir -p ${CARGO_TARGET_DIR_PERSIST} ${B}
    if [ ! -L ${B}/target ]; then
        rm -rf ${B}/target
        ln -sfn ${CARGO_TARGET_DIR_PERSIST} ${B}/target
    fi
}

CARGO_SRC_DIR = "c2a/catplay_c2a"
#EXCLUDE_FROM_SHLIBS = "1"

# pixman
DEPENDS += "upx-native ffmpeg-mini libsdl2 alsa-lib libusb1 x264 libopus libopusenc libfdk-aac pixman libyuv dbus openssl-slim libjpeg-turbo"

PACKAGE_ARCH:ingenic-x1600 = "ingenic-x1600"

CATPLAY_DEBUG_BUILD ?= "1"
CATPLAY_DEBUG_SYMBOLS ?= "0"

DEBUG_BUILD = "${CATPLAY_DEBUG_BUILD}"

RUSTFLAGS = " -C link-arg=-Wl,--gc-sections "
RUSTFLAGS:append:armv7e = " -C relocation-model=static -C link-arg=-no-pie"
RUSTFLAGS:append:mipsel = " -C relocation-model=static -C link-arg=-no-pie"
RUSTFLAGS:append:riscv32 = " -C relocation-model=static -C link-arg=-no-pie"
# ARMv5 musl cannot directly apply unaligned R_ARM_RELATIVE relocations.
RUSTFLAGS:append:armv5 = " -C relocation-model=static -C link-arg=-no-pie"
#RUSTFLAGS:append:mipsarch = " -C target-feature=+strict-align"

# LLD leaves some MIPS non-PIE GOT call slots unresolved (for example the
# pixman getenv call), causing an immediate jump to address zero at startup.
# Use the GNU linker for this MIPS executable, as for other affected recipes.
LDFLAGS:append:mipsel = " -fuse-ld=bfd"
LDFLAGS:remove:mipsel = "-fuse-ld=lld"

# Link atomic helpers statically without making the whole binary static.
RUSTFLAGS:append:mipsel = " -C link-arg=-Wl,-Bstatic,-latomic,-Bdynamic"
RUSTFLAGS:append:riscv32 = " -C link-arg=-Wl,-Bstatic,-latomic,-Bdynamic"

INHIBIT_PACKAGE_STRIP = "${CATPLAY_DEBUG_SYMBOLS}"

# PGO (profile-guided optimization) opt-in switch.
#   CATPLAY_PGO="generate" -> instrumented build, writes .profraw at runtime to
#                             LLVM_PROFILE_FILE (catplay.sh points it at
#                             /persist/pgo-data/catplay-%p.profraw).
#   CATPLAY_PGO="use"      -> consumes ${CATPLAY_PGO_PROFDATA} if that file is
#                             present on the build host, else no-op with a
#                             warning (so the recipe still builds).
#   CATPLAY_PGO="0" / unset -> normal build.
# Flow: build with "generate", flash, drive, pull /persist/pgo-data,
# `llvm-profdata merge` on the host, set CATPLAY_PGO_PROFDATA to the merged
# file, rebuild with "use".
CATPLAY_PGO ?= "0"
CATPLAY_PGO_PROFDATA ?= "${TOPDIR}/catplay-pgo/catplay.profdata"
RUSTFLAGS:append = "${@ ' -Cprofile-generate=/persist/pgo-data' if d.getVar('CATPLAY_PGO') == 'generate' else ''}"
RUSTFLAGS:append = "${@ (' -Cprofile-use=' + d.getVar('CATPLAY_PGO_PROFDATA') + ' -Cllvm-args=-pgo-warn-missing-function') if (d.getVar('CATPLAY_PGO') == 'use' and __import__('os').path.exists(d.getVar('CATPLAY_PGO_PROFDATA'))) else ''}"
# When instrumenting, cc-rs mirrors -Cprofile-generate -> -fprofile-generate
# for C deps (so Rust+C PGO can be combined); the MIPS cross-gcc has no
# libgcov, so jemalloc's autoconf test refuses to build. Drop it and use
# the system allocator (musl) during profile collection. Non-instrument
# builds keep jemalloc.
CARGO_BUILD_FLAGS:append = "${@ ' --no-default-features --features ui' if d.getVar('CATPLAY_PGO') == 'generate' else ''}"

inherit c2a-rust-app

require catplay-svc.inc
require ffmpeg-hack.inc

# ---- MXU for the vendored fdk-aac-sys crate (DISABLED — X1600 has no MXU) ----
# Ingenic's own BSP (soc-x1600/cpu-feature-overrides.h) sets cpu_has_mxu=0:
# the X1600 silicon lacks the MXU unit, and every MXU opcode SIGILLs as a
# Reserved Instruction on both our 7.3.6 kernel and the vendor 4.4.94. The
# overlay files at files/mxu-overlay stay in-tree as a reference for sibling
# SoCs (x1630/x1800/x2000/...) that do have MXU — enable by setting
# CATPLAY_ENABLE_MXU=1 in local.conf or the recipe.
# Repro: /Andre/Projects/NEMESIS/fdk-mxu-work/mxu-probe2.c — run on target,
# exit code non-zero per MXU opcode trapped.
CATPLAY_ENABLE_MXU ?= "0"

python do_mxu_patch_fdk_aac_sys () {
    enabled = d.getVar("CATPLAY_ENABLE_MXU") or "0"
    if enabled != "1":
        bb.note("MXU overlay disabled (CATPLAY_ENABLE_MXU=0) — X1600 lacks MXU hardware")
        return
    import glob, os, shutil
    shim = d.getVar("MXU_OVERLAY")
    if not shim or not os.path.isdir(shim):
        bb.warn("MXU overlay missing at %s; skipping fdk-aac-sys patch" % shim)
        return
    s = d.getVar("S")
    pattern = os.path.join(s, "sources/cargo_home/registry/src/*/fdk-aac-sys-*")
    crates = glob.glob(pattern)
    if not crates:
        workdir = d.getVar("WORKDIR")
        pattern = os.path.join(workdir, "**/fdk-aac-sys-*")
        crates = [p for p in glob.glob(pattern, recursive=True)
                  if os.path.isdir(p) and os.path.exists(os.path.join(p, "build.rs"))]
    if not crates:
        bb.fatal("No fdk-aac-sys-* crate found under S=%s" % s)
    for crate in crates:
        bb.note("Applying MXU overlay onto %s" % crate)
        for root, dirs, files in os.walk(shim):
            rel = os.path.relpath(root, shim)
            dst = os.path.join(crate, rel) if rel != "." else crate
            os.makedirs(dst, exist_ok=True)
            for f in files:
                if f == "README.md":
                    continue
                shutil.copy2(os.path.join(root, f), os.path.join(dst, f))
}
addtask mxu_patch_fdk_aac_sys after do_unpack before do_compile

MXU_OVERLAY   = "${THISDIR}/files/mxu-overlay"
MXU_TOOLCHAIN = "/cache/toolchain/ingenic-gcc720"
MXU_SUPPORT   = "/cache/mxu-support"
# Only export the FDK_AAC_SYS_MXU_* env vars when actually enabling MXU.
# Leaving them exported-as-empty confuses the overlay's build.rs (treats
# Some("") as "MXU mode on") and cc-rs then fails on an empty compiler path.
python __anonymous_mxu_exports () {
    if d.getVar('CATPLAY_ENABLE_MXU') == '1':
        d.setVar('FDK_AAC_SYS_MXU_GCC', '${MXU_TOOLCHAIN}/bin/mips-linux-gnu-gcc')
        d.setVar('FDK_AAC_SYS_MXU_GXX', '${MXU_TOOLCHAIN}/bin/mips-linux-gnu-g++')
        d.setVar('FDK_AAC_SYS_MXU_SYSROOT', '${RECIPE_SYSROOT}')
        d.setVar('FDK_AAC_SYS_MXU_ISYSTEM', '${MXU_SUPPORT}/include')
        d.setVar('FDK_AAC_SYS_MXU_FLAGS', '-EL -march=xburst -mmxu -mabi=32 -fPIC -O3 -DNDEBUG -funroll-loops -include ${MXU_SUPPORT}/compat_glibc.h')
        for v in ('FDK_AAC_SYS_MXU_GCC', 'FDK_AAC_SYS_MXU_GXX',
                  'FDK_AAC_SYS_MXU_SYSROOT', 'FDK_AAC_SYS_MXU_ISYSTEM',
                  'FDK_AAC_SYS_MXU_FLAGS'):
            d.setVarFlag(v, 'export', '1')
}
