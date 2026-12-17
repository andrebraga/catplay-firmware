#!/bin/sh
# CatPlay on the Carlinkit AX1800 (SPI-NAND): one-shot TRIAL install.
#
# Run as root ON THE DONGLE, from the vendor firmware in slot B (the slot the
# OTA flag names today). It writes CatPlay into the inactive slot A, checks
# every byte, then asks the vendor SPL for ONE boot of slot A:
#
#   * the OTA flag (mtd5) is NOT touched: it keeps naming slot B;
#   * CPSPR = 0x4343 ("CC"): the SPL prints "ota fail!", boots the other
#     slot (A) once, and leaves CPSPR = 0x0041544f;
#   * any later reset (watchdog, reboot, power cycle) boots slot B again.
#
# CatPlay then checks its own health (CatPlay daemon, Wi-Fi AP, USB gadget
# bound or role-switched to host), 300 healthy seconds. Healthy:
# it keeps running and reports "trial-ok" in /tmp/boot_confirm and dmesg.
# Not healthy: it stops feeding the watchdog and the board resets back into
# slot B by itself. If it hangs before userspace (no watchdog runs during a
# CC boot), unplug and replug it: that also lands in slot B.
#
# Nothing here writes anything but mtd1, mtd2 and (last) CPSPR.
#
# Usage: ax1800-trial-install.sh <bundle dir with uImage, rootfs.erofs, SHA256SUMS>
#        add --no-reset to write and verify only.
set -u

die() { echo "ABORT: $*" >&2; exit 1; }

BUNDLE=${1:-}
NORESET=${2:-}
[ -n "$BUNDLE" ] && [ -d "$BUNDLE" ] || die "usage: $0 <bundle dir> [--no-reset]"
KERNEL=$BUNDLE/uImage
ROOTFS=$BUNDLE/rootfs.erofs
SUMS=$BUNDLE/SHA256SUMS

[ "$(id -u)" = 0 ] || die "must run as root"
for t in flash_erase nandwrite nanddump devmem sha256sum cmd_watchdog; do
    command -v $t >/dev/null 2>&1 || die "missing tool: $t"
done
[ -r /etc/ota_bin/ota_utils.sh ] || die "not the vendor firmware (no /etc/ota_bin/ota_utils.sh)"

# --- 1. We must be running slot B, as the SPL's own choice -----------------
. /etc/ota_bin/ota_utils.sh
FLAG=$(mtd_read_str ota | head -c 256 | tr -d '\000\377' | sed 's/ *$//')
echo "OTA flag: '$FLAG'"
case "$FLAG" in
    *ota:kernel2*) ;;
    *) die "OTA flag does not name slot B (kernel2); refusing to touch slot A" ;;
esac
[ -e /tmp/OTA_PARTITION_REVERSAL ] && die "this boot is a vendor fallback; slot A may be the running one"
grep -qE 'mtdblock(_bbt_ro)?2([^0-9]|$)' /proc/cmdline && die "/proc/cmdline mounts slot A's rootfs"
CPSPR=$(devmem 0x10000034 32)
echo "CPSPR now: $CPSPR"

# --- 2. Partitions must be the vendor's ------------------------------------
part() { grep "\"$1\"" /proc/mtd | cut -d: -f1; }
psize() { grep "\"$1\"" /proc/mtd | awk '{print $2}'; }
[ "$(part kernel)" = mtd1 ] || die "mtd1 is not \"kernel\""
[ "$(part rootfs)" = mtd2 ] || die "mtd2 is not \"rootfs\""
[ "$(psize kernel)" = 00400000 ] || die "unexpected kernel partition size"
[ "$(psize rootfs)" = 01000000 ] || die "unexpected rootfs partition size"
[ "$(part kernel2)" = mtd3 ] && [ "$(psize kernel2)" = 00400000 ] || die "mtd3 is not the 4 MiB \"kernel2\""
[ "$(part rootfs2)" = mtd4 ] && [ "$(psize rootfs2)" = 01000000 ] || die "mtd4 is not the 16 MiB \"rootfs2\""
[ "$(part ota)" = mtd5 ] && [ "$(psize ota)" = 00100000 ] || die "mtd5 is not the 1 MiB \"ota\""
grep -q '^mtd0: 00100000 ' /proc/mtd || die "mtd0 is not the 1 MiB boot partition"

# --- 3. Images must be the ones that were built -----------------------------
[ -r "$KERNEL" ] && [ -r "$ROOTFS" ] && [ -r "$SUMS" ] || die "bundle incomplete"
( cd "$BUNDLE" && sha256sum -c SHA256SUMS ) || die "bundle checksum mismatch"
KSIZE=$(wc -c < "$KERNEL"); RSIZE=$(wc -c < "$ROOTFS")
[ "$KSIZE" -le 4194304 ] || die "uImage larger than slot"
[ "$RSIZE" -le 16777216 ] || die "rootfs larger than slot"
KSUM=$(sha256sum < "$KERNEL" | cut -d' ' -f1)
RSUM=$(sha256sum < "$ROOTFS" | cut -d' ' -f1)
# busybox od lacks -A/-t on the dongle; hexdump -C is in both busybox and util-linux.
magic4() { hexdump -C | head -1 | grep -qi "$1"; }
head -c 4 "$KERNEL" | magic4 '27 05 19 56' || die "uImage magic missing"
head -c 1028 "$ROOTFS" | tail -c 4 | magic4 'e2 e1 f5 e0' || die "erofs magic missing"

# --- 4. Write slot A exactly as the vendor OTA does, then read it back -------
write_verify() { # dev file size sum
    echo "Writing $2 -> $1"
    flash_erase -q "$1" 0 0 || die "erase $1 failed"
    nandwrite -q -m -p --input-size="$3" "$1" "$2" || die "write $1 failed"
    GOT=$(nanddump -q -a --bb=skipbad -l "$3" "$1" | head -c "$3" | sha256sum | cut -d' ' -f1)
    [ "$GOT" = "$4" ] || die "read-back of $1 does not match ($GOT)"
    echo "  verified $1 ($3 bytes)"
}
write_verify /dev/mtd1 "$KERNEL" "$KSIZE" "$KSUM"
write_verify /dev/mtd2 "$ROOTFS" "$RSIZE" "$RSUM"
sync

if [ "$NORESET" = --no-reset ]; then
    echo "Slot A written and verified; not starting the trial (--no-reset)."
    exit 0
fi

# --- 5. Ask the SPL for one boot of slot A ----------------------------------
set_cpspr() {
    devmem 0x10000038 32 0x00005a5a
    devmem 0x10000034 32 "$1"
    devmem 0x10000038 32 0x0000a5a5
}
# Leave no "CC" behind if the reset does not happen: a later watchdog reset
# would otherwise start the trial at a moment nobody chose.
undo() { set_cpspr "$CPSPR"; die "$1 (CPSPR restored to $(devmem 0x10000034 32))"; }
set_cpspr 0x00004343
V=$(devmem 0x10000034 32)
case "$V" in
    0x00004343|0x4343) ;;
    *) undo "CPSPR reads $V after writing 0x4343" ;;
esac
echo "CPSPR = 0x4343. Resetting through the watchdog (not 'reboot', which"
echo "would overwrite CPSPR) -> SPL boots slot A once."
sync
sleep 1
cmd_watchdog reset
sleep 5
undo "watchdog reset did not happen"
