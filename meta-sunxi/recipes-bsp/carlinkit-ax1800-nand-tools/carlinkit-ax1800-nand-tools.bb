SUMMARY = "Carlinkit AX1800 SPI-NAND install tools"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COREBASE}/meta/files/common-licenses/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

inherit allarch deploy

SRC_URI += " \
    file://mkbundle.sh \
    file://mkuimage.py \
    file://ax1800-trial-install.sh \
    file://ax1800-set-slot.sh \
"

S = "${UNPACKDIR}"

C2A_AX1800_NAND_TOOLS = " \
    mkbundle.sh \
    mkuimage.py \
    ax1800-trial-install.sh \
    ax1800-set-slot.sh \
"

do_install() {
    install -d "${D}${datadir}/${PN}"
    for f in ${C2A_AX1800_NAND_TOOLS}; do
        install -m 0755 "${UNPACKDIR}/${f}" "${D}${datadir}/${PN}/${f}"
    done
}

FILES:${PN} += "${datadir}/${PN}"

do_deploy() {
    install -d "${DEPLOYDIR}/tools"
    for f in ${C2A_AX1800_NAND_TOOLS}; do
        install -m 0755 "${UNPACKDIR}/${f}" "${DEPLOYDIR}/tools/${f}"
    done
}

addtask do_deploy before do_build after do_install
