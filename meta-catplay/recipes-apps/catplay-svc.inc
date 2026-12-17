inherit update-rc.d

INITSCRIPT_NAME = "catplay"
INITSCRIPT_PARAMS = "disable"

FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

SRC_URI += "file://catplay.sh"

do_install:append() {
	install -Dm 0755 ${S}/catplay.sh ${D}/${sysconfdir}/init.d/catplay
	# Marker read by catplay.sh to point LLVM_PROFILE_FILE at /persist/pgo-data.
	if [ "${CATPLAY_PGO}" = "generate" ]; then
		install -d ${D}${datadir}/catplay
		echo "catplay built with -Cprofile-generate=/persist/pgo-data" \
			> ${D}${datadir}/catplay/pgo-generate.marker
	fi
}

FILES:${PN} += "${datadir}/catplay"