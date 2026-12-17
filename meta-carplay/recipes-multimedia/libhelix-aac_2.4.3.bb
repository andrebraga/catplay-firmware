SUMMARY = "Helix AAC decoder (LC-AAC, RealNetworks DNA)"
DESCRIPTION = "Compact fixed-point LC-AAC decoder extracted from the RealNetworks \
Helix DNA project. Approximately 25x smaller than fdk-aac and hand-tuned for \
in-order embedded cores. Used as the LC-AAC fast path on X1600 (MIPS32r2el) \
alongside fdk-aac which stays as the ELD-AAC decoder for voice."
HOMEPAGE = "https://github.com/earlephilhower/ESP8266Audio"

# The library's upstream license is RPSL-1.0 (Real Public Source License).
# FSF considers RPSL 1.0 GPL-incompatible; that is fine for our proprietary
# CarPlay stack, but mark it commercial so Yocto's LICENSE_FLAGS gate stays
# explicit.
LICENSE = "RPSL-1.0"
LICENSE_FLAGS = "commercial"
LIC_FILES_CHKSUM = "\
    file://src/libhelix-mp3/LICENSE.txt;md5=8ff8a3caa02cfd352106454b3679eea5 \
    file://src/libhelix-mp3/RPSL.txt;md5=c017390dbe970a85705c976163879e1f \
"

# earlephilhower/ESP8266Audio v2.4.3 (2026-11-16). Only the src/libhelix-aac
# subtree is built; the rest of the Arduino-targeted repo is ignored.
SRC_URI = "git://github.com/earlephilhower/ESP8266Audio.git;protocol=https;branch=master \
           file://0001-not-arduino.patch \
           file://0002-remove-mangling.patch \
           file://0003-CMakeLists.patch \
           file://0004-assembly-h-build-on-arm.patch \
           file://0005-aacdec-reject-elements-beyond-configured-channels.patch \
"
SRCREV = "0c7c67a904c870e2dffc14504f9ad0d0b3641ea6"

# bitbake.conf now sets S = ${UNPACKDIR}/git for git fetchers; do not override.
OECMAKE_SOURCEPATH = "${S}/src/libhelix-aac"

inherit cmake

# Static library — matches how fdk-aac is consumed via cc-rs in the catplay
# Rust tree. A later -sys crate will link against this.
EXTRA_OECMAKE = "-DBUILD_SHARED_LIBS=OFF -DUSE_DEFAULT_STDLIB=ON"

# Aggressive flags, same template as libopus / libfdk-aac. The Helix decoder
# is integer-only, so -ffast-math has no effect on its hot path; -DNDEBUG,
# -funroll-loops and section gc carry the win here.
LIBHELIX_AAC_AGGRESSIVE_FLAGS ?= "-O3 -DNDEBUG -U_FORTIFY_SOURCE -fno-stack-protector -funroll-loops -ffunction-sections -fdata-sections -fvisibility=hidden"
BUILD_OPTIMIZATION:forcevariable = "${LIBHELIX_AAC_AGGRESSIVE_FLAGS}"
SELECTED_OPTIMIZATION:forcevariable = "${LIBHELIX_AAC_AGGRESSIVE_FLAGS}"
SECURITY_CFLAGS = ""
SECURITY_LDFLAGS = ""
SECURITY_STRINGFORMAT = ""
TARGET_LDFLAGS:append = " -Wl,--gc-sections"

# Static archives retain TMPDIR references in their debug sections by nature;
# -staticdev is a developer package (sysroot-only, never shipped on target).
INSANE_SKIP:${PN}-staticdev = "buildpaths"
