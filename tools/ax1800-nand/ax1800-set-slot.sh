#!/bin/sh
# Point the Carlinkit AX1800 vendor SPL's OTA flag at a slot.
#
#   ax1800-set-slot.sh A <slotA.expect>   commit CatPlay (slot A, "ota:kernel")
#   ax1800-set-slot.sh B                  go back to the vendor firmware (slot B)
#
# Run as root ON THE DONGLE from the vendor firmware (slot B), using the
# vendor's own mtd_write_str. Commit only after a healthy trial
# (ax1800-trial-install.sh, then "trial-ok"). Committing first re-reads all of
# slot A and compares it with the bundle's slotA.expect, so nothing that
# changed slot A since the trial gets committed.
#
# From a running CatPlay, "carlinkit_otalib boot_other" reboots once into
# slot B; run "ax1800-set-slot.sh B" there to stay.
#
# With the flag on A, every boot of A must prove itself again: the SPL arms
# a 20 s watchdog and marks CPSPR pending; CatPlay clears it once healthy. If
# A ever fails to, the SPL falls back to B by itself, and the vendor firmware
# keeps the flag on A, so each power-up then costs one failed A attempt
# before B: run "ax1800-set-slot.sh B" there to stop that.
set -u
die() { echo "ABORT: $*" >&2; exit 1; }

case "${1:-}" in
    A|a) WANT=ota:kernel ;;
    B|b) WANT=ota:kernel2 ;;
    *) die "usage: $0 A <slotA.expect> | B" ;;
esac
[ "$(id -u)" = 0 ] || die "must run as root"
[ -r /etc/ota_bin/ota_utils.sh ] || die "not the vendor firmware"
. /etc/ota_bin/ota_utils.sh
grep -q '"ota"' /proc/mtd || die "no \"ota\" partition"

if [ "$WANT" = ota:kernel ]; then
    # Slot A must hold exactly the image that passed the trial.
    EXPECT=${2:-}
    [ -r "$EXPECT" ] || die "usage: $0 A <slotA.expect> (from the bundle that passed the trial)"
    [ "$(grep -c . "$EXPECT")" = 2 ] || die "$EXPECT must list mtd1 and mtd2"
    grep '"kernel"' /proc/mtd | grep -q '^mtd1:' || die "mtd1 is not \"kernel\""
    grep '"rootfs"' /proc/mtd | grep -q '^mtd2:' || die "mtd2 is not \"rootfs\""
    while read -r DEV SIZE SUM; do
        case "$DEV" in mtd1|mtd2) ;; *) die "unexpected device '$DEV' in $EXPECT" ;; esac
        case "$SIZE" in ''|*[!0-9]*) die "bad size '$SIZE' in $EXPECT" ;; esac
        GOT=$(nanddump -q -a --bb=skipbad -l "$SIZE" "/dev/$DEV" | head -c "$SIZE" \
              | sha256sum | cut -d' ' -f1)
        [ "$GOT" = "$SUM" ] || die "/dev/$DEV does not match the trial image ($GOT)"
        echo "  /dev/$DEV matches ($SIZE bytes)"
    done < "$EXPECT"
fi

mtd_write_str ota "$WANT" || die "flag write failed"
GOT=$(mtd_read_str ota | head -c 256 | tr -d '\000\377' | sed 's/ *$//')
echo "OTA flag now: '$GOT'"
case "$GOT" in
    "$WANT") ;;
    *) die "flag read-back is '$GOT', expected '$WANT'" ;;
esac
echo "Done. Reboot (or power-cycle) to boot slot ${1}."
[ "$WANT" = ota:kernel ] && echo "Way back: 'carlinkit_otalib boot_other' in CatPlay, then '$0 B' here."
exit 0
