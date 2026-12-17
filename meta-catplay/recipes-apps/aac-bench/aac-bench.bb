SUMMARY = "AAC-LC decode benchmark (helix vs fdk)"
DESCRIPTION = "Two single-binary benches that each decode the same ADTS file \
end-to-end and print wall-clock timing, so helix-aac and libfdk-aac can be \
compared head-to-head on target hardware."
LICENSE = "CLOSED"

SRC_URI = "file://bench_helix.c file://bench_fdk.c"
S = "${UNPACKDIR}"

DEPENDS = "libhelix-aac libfdk-aac"
RDEPENDS:${PN} = ""

CFLAGS:append = " -O3 -DNDEBUG"

do_compile() {
    ${CC} ${CFLAGS} ${LDFLAGS} \
        ${UNPACKDIR}/bench_helix.c \
        -lhelix-aac \
        -o ${B}/bench_helix
    ${CC} ${CFLAGS} ${LDFLAGS} \
        ${UNPACKDIR}/bench_fdk.c \
        -lfdk-aac -lstdc++ -lm \
        -o ${B}/bench_fdk
}

do_install() {
    install -d ${D}${bindir}
    install -m 0755 ${B}/bench_helix ${D}${bindir}/bench_helix
    install -m 0755 ${B}/bench_fdk   ${D}${bindir}/bench_fdk
}

FILES:${PN} = "${bindir}/bench_helix ${bindir}/bench_fdk"
