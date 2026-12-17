#!/bin/sh
# Pack a CatPlay AX1800 (SPI-NAND) install bundle for ax1800-trial-install.sh.
#
#   mkbundle.sh <vmlinuz.bin> <rootfs.erofs> <outdir>
#
# vmlinuz.bin: the kernel's ZBOOT image (deploy/images/x1600-aic8800d80-nand/
# vmlinuz.bin, linked at 0x80F00000 with its builtin DTB). It is wrapped as the
# legacy uImage the vendor U-Boot SPL loads from mtd1 (load = entry =
# 0x80F00000, as the vendor kernels use).
set -eu
[ $# -eq 3 ] || { echo "usage: $0 <vmlinuz.bin> <rootfs.erofs> <outdir>" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$3"
python3 "$HERE/mkuimage.py" -a 0x80F00000 -e 0x80F00000 -n Linux-7.3.6 -d "$1" "$3/uImage"
cp "$2" "$3/rootfs.erofs"
cp "$HERE/ax1800-trial-install.sh" "$HERE/ax1800-set-slot.sh" "$3/"
( cd "$3" && sha256sum uImage rootfs.erofs > SHA256SUMS && cat SHA256SUMS )
# What slot A must read back as before ax1800-set-slot.sh A will commit it:
# "<mtd> <bytes> <sha256>", small enough to copy over on its own.
( cd "$3"
  for f in uImage:mtd1 rootfs.erofs:mtd2; do
      printf '%s %s %s\n' "${f#*:}" "$(wc -c < "${f%%:*}" | tr -d ' ')" \
          "$(sha256sum < "${f%%:*}" | cut -d' ' -f1)"
  done > slotA.expect
  cat slotA.expect )
