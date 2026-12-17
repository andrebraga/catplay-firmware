SUMMARY = "Fraunhofer FDK AAC Codec Library"
HOMEPAGE = "https://github.com/mstorsjo/fdk-aac"
DESCRIPTION = "High-quality open-source AAC encoder library developed by Fraunhofer IIS"

LICENSE = "Fraunhofer_FDK_AAC_Codec_Library_for_Android"
LICENSE_FLAGS = "commercial"
LIC_FILES_CHKSUM = "file://NOTICE;md5=5985e1e12f4afa710d64ed7bfd291875"

SRC_URI = "git://github.com/mstorsjo/fdk-aac.git;protocol=https;branch=master"
SRCREV = "716f4394641d53f0d79c9ddac3fa93b03a49f278"

# MXU overrides disabled — the X1600 silicon has no MXU unit (Ingenic BSP
# soc-x1600/cpu-feature-overrides.h sets cpu_has_mxu=0; every MXU opcode
# SIGILLs on this hardware). The 0001-libFDK-scale-MXU1-*.patch and the
# prebuilt /cache/prebuilt-fdk-aac-mxu drop-in are kept out of SRC_URI
# until we target a sibling SoC (x1630/x1800/x2000) that does have MXU.

PV = "2.0.3"
PR = "r3"

inherit autotools pkgconfig

# Keep FDK AAC at -O3 even when the distro selects -Oz, and strip out the
# debug/safety wrappers that light up in the inner decode loops:
#   -DNDEBUG         — remove FDK's internal assert() firings (CBlock_*,
#                      scaleValue, etc. — hot in profiles).
#   -U_FORTIFY_SOURCE / -fno-stack-protector
#                    — the AAC bitstream is already authenticated by the
#                      CarPlay session; the per-call fortify/canary overhead
#                      is pure cost here.
#   -funroll-loops   — small inner loops in the spectral path benefit.
#   -ffast-math      — relax IEEE 754 for FFT/MDCT; safe on LC playback.
#   -DFDK_ASSERT_LEVEL=0 — strip FDK's internal FDK_ASSERT macros.
BUILD_OPTIMIZATION:forcevariable = "-O3 -DNDEBUG -DFDK_ASSERT_LEVEL=0 -U_FORTIFY_SOURCE -fno-stack-protector -funroll-loops -ffast-math"
SELECTED_OPTIMIZATION:forcevariable = "-O3 -DNDEBUG -DFDK_ASSERT_LEVEL=0 -U_FORTIFY_SOURCE -fno-stack-protector -funroll-loops -ffast-math"

EXTRA_OECONF = "--enable-static --disable-shared"

TARGET_CC_ARCH:toolchain-clang += "-flto -fno-fat-lto-objects -fvisibility=hidden -ffunction-sections -fdata-sections"
TARGET_CC_ARCH:toolchain-clang:armv7ve += "-mfloat-abi=hard"
TARGET_LDFLAGS:toolchain-clang += "-flto -fuse-ld=lld -Wl,--gc-sections"
# Keep security-flags class from re-adding the wrappers we just stripped.
SECURITY_CFLAGS = ""
SECURITY_LDFLAGS = ""
SECURITY_STRINGFORMAT = ""

# Yocto autotools build (scalar). MXU prebuilt drop-in path reverted.
