# CatPlay on the Carlinkit AX1800 (SPI-NAND): install, trial, commit

The NAND AX1800 (Ingenic X1600, GD5F1GM7-class 0xD8:0x91 SPI-NAND) keeps the
vendor's mtd0 SPL/U-Boot and its A/B scheme. CatPlay goes into slot A
(mtd1 kernel, mtd2 rootfs); the vendor firmware stays in slot B
(mtd3/mtd4) as the fallback.

The flash sits inside the dongle's sandwiched PCB and the UART is not
reachable: there is no clip, no serial console and no USB-boot recovery.
Everything below is built so that every failure ends in slot B, the vendor
firmware, with at most an unplug and replug. The rules that make that true:

- **mtd0 (SPL) is never written.** The install scripts only name mtd1, mtd2
  and mtd5. CatPlay's kernel marks mtd0 read-only, and otalib refuses its
  whole-flash, softbrick and USB-boot paths on this board.
- **Slot B and the vendor's userdata are never written by CatPlay.** Its
  kernel marks mtd3, mtd4 and mtd6 read-only. From CatPlay only slot A and the
  OTA flag are writable.
- **The flag only changes from the vendor firmware**, with the vendor's own
  `mtd_write_str`. Committing re-reads all of slot A first.

## How the vendor SPL picks a slot

The OTA flag (mtd5, first 256 bytes) names a slot: `ota:kernel2` is B,
anything else A (so a torn or erased flag means A). The SPL also reads CPSPR
(0x10000034), a scratch pad that survives a watchdog reset but not a power
cycle:

| CPSPR at reset | SPL does |
|---|---|
| `0x004f5441` ("pending") or `0x4343` ("CC") | prints `ota fail!`, sets `0x0041544f` ("fallback"), boots the **other** slot, no watchdog |
| anything else | sets "pending", arms a ~20 s watchdog, boots the **flagged** slot |

A boot is confirmed by clearing CPSPR. The vendor does that in
`S99run_ota_clear_flag.sh`. CatPlay does it in `carlinkit_otalib`
(`boot_confirm.rs`, through `/sys/bus/platform/devices/10000034.spl-boot`),
but only once the boot has proved healthy. A healthy sample needs all three:
- the CatPlay daemon is running;
- hostapd or wpa_supplicant is running;
- USB is in a working role: a gadget bound to the UDC, or host role after the
  car's CarPlay role switch (which unbinds the gadget on purpose).

It samples once a second (reading `/proc/<pid>/comm` and sysfs directly, so a
sample never holds up the watchdog feed) and confirms after 300 healthy
samples. A gap
shorter than 5 s (a role switch, a daemon respawning) only pauses the count;
5 bad seconds in a row start it over. It gives up if no sample was healthy by
180 s, if one outage lasts 120 s, or if it hasn't confirmed by 900 s. Giving
up means it stops feeding the watchdog and the SPL takes the board back to
the other slot.

The 300 s are deliberate. Once confirmed, a reset comes back to this slot,
so a firmware that dies soon after confirming would loop. With this window,
such a loop either ends in B or leaves at least five minutes per cycle to
run `boot_other`. Waiting costs nothing: an unconfirmed boot that just loses
power changes nothing, because CPSPR doesn't survive power loss. One that
resets early visits the vendor firmware once.

From a shell on CatPlay (telnet :4444 or ssh):
- `carlinkit_otalib boot_status` shows the state (also in `/tmp/boot_confirm`
  and `dmesg | grep boot-confirm`);
- `carlinkit_otalib confirm` vouches for this boot by hand (confirms at once);
- `carlinkit_otalib boot_other` reboots **once** into the other slot (it
  stores the SPL's own "CC" request, then reboots; the flag is untouched).

The dongle has no reachable UART. Watch from the USB host instead: plug the
dongle into a Linux machine and run `journalctl -kf` (or
`udevadm monitor -k -s usb`). Each slot change shows up as a USB disconnect
followed by a re-enumeration with that firmware's gadget identity. CatPlay's
Wi-Fi AP showing up (or the vendor's coming back) is the second signal.

## Getting a shell on the vendor firmware (slot B)

The vendor firmware runs a Wi-Fi AP named `VehiConn_DDA2` (password
`12345678`, dongle at `192.168.50.100`). Connect the workstation to it,
then start `adbd` on the dongle through the web UI's filename handling:

```sh
curl --max-time 6 'http://192.168.50.100/cgi-bin/submition.cgi?filename=a;adbd&'
adb kill-server
adb connect 192.168.50.100:5555
```

The HTTP request is dropped by the server after it forks `adbd`, so an
empty reply is expected; `adb connect` must follow within a few seconds.
`adbd` does not survive a reset, so re-run the injection after every boot
into slot B. Push the bundle and start the trial from the adb shell:

```sh
adb shell 'rm -rf /tmp/cpb; mkdir -p /tmp/cpb'
for f in uImage rootfs.erofs SHA256SUMS slotA.expect \
         ax1800-trial-install.sh ax1800-set-slot.sh; do
    adb push "$BUNDLE/$f" /tmp/cpb/$f
done
adb shell 'chmod +x /tmp/cpb/*.sh; sh /tmp/cpb/ax1800-trial-install.sh /tmp/cpb'
```

## Procedure

1. Build: `virtual/kernel` and `c2a-initrd-image` for `x1600-aic8800d80-nand`.
   Then run `./mkbundle.sh <deploy>/vmlinuz.bin <deploy>/c2a-initrd-image-x1600-aic8800d80-nand.erofs-lz4hc <outdir>`.
   The bundle holds the images, `SHA256SUMS`, `slotA.expect` and both scripts.
2. Copy the bundle directory to the dongle while it runs the vendor firmware
   (slot B), e.g. into /tmp. It needs about 15 MB of RAM.
3. **Trial:** `sh ax1800-trial-install.sh /tmp/<bundle>`. It checks that B is
   the running, flagged slot and that mtd0–mtd5 are the vendor's map. It checks
   the bundle's SHA-256s, then writes mtd1/mtd2 with the vendor's own
   `flash_erase` and `nandwrite -m -p`. It reads both back and compares them.
   Only then does it set CPSPR = 0x4343 and reset through the watchdog
   (`cmd_watchdog reset`; `reboot` would overwrite CPSPR). If that reset
   doesn't happen, it puts CPSPR back.
   - The SPL prints `ota fail!` and boots CatPlay **once**. The flag still
     names B.
   - If healthy: the host sees CatPlay's gadget enumerate and stay up;
     after ~5.5 minutes `carlinkit_otalib boot_status` shows `trial-ok`.
     Use it.
   - If never healthy: CatPlay's gadget (if it appeared at all) drops within
     ~3.5 minutes, then the vendor's re-enumerates. That is the watchdog
     taking it back to B. If nothing enumerates within about a minute of the
     reset, it hung before userspace (no watchdog runs during a CC boot).
     Unplug and replug it: that boots B.
   - Any reset or power cycle after the trial boots B again.
4. **Commit:** back in B (replug), copy over `slotA.expect` and
   `ax1800-set-slot.sh` again (the trial's reboot cleared /tmp). Run
   `sh ax1800-set-slot.sh A slotA.expect`, then reboot. It refuses unless all
   of slot A still reads back as the trial image. From then on every boot of
   A must prove itself again. Before userspace, the SPL's 20 s watchdog runs,
   kept alive by the kernel for at most 30 s. After that comes the health
   window described above. Otherwise the SPL boots B.
5. **Go back to the vendor firmware:** from CatPlay, `carlinkit_otalib
   boot_other`; then, in B, `sh ax1800-set-slot.sh B`. B is also where a
   failed committed A lands. The vendor firmware leaves the flag on A, so run
   this there to stop retrying A at every power-up.

## What happens when something goes wrong

| Failure | Ends in |
|---|---|
| Write or read-back of slot A fails during the trial install | Script aborts before touching CPSPR; flag still B; B keeps running |
| Power lost during the trial install | Flag still B, CPSPR lost: B |
| Trial kernel/userspace hangs (no watchdog in a CC boot) | Unplug/replug: CPSPR is "fallback" or lost, flag B: B |
| Trial boots but isn't healthy (see the rules above) | CatPlay stops feeding the watchdog it started itself (30 s timeout; a trial has no SPL watchdog): B |
| Committed A: kernel image corrupt or hangs | SPL's 20 s watchdog, still armed: "ota fail!", B |
| Committed A: kernel up, no userspace | Kernel stops keeping the watchdog alive after 30 s: B |
| Committed A: userspace up, not healthy | Feeding stops: B |
| Committed A: crashes or resets within its first 300 healthy s | CPSPR still pending: B (once; the next power-up tries A again) |
| Committed A: dies after confirming, every boot | Back into A each time, with 5+ minutes of shell (telnet :4444 over CatPlay's AP) per cycle: `boot_other` |
| Flag write torn or erased | Means A, which is the watchdog-protected path above |
| Committed A healthy, but you want the vendor back | `carlinkit_otalib boot_other`, then `set-slot B` in B |

The watchdog hand-off is in the kernel's
`letux/drivers/watchdog/0040-watchdog-ingenic-inherit-active-X1600-boot-timer.patch`.
The TCU clock driver doesn't reset or gate an armed watchdog. The driver
adopts the SPL's timer without reprogramming it. Every error path leaves it
armed, so a failure ends in a reset to slot B.

## Rehearsal under QEMU

`rehearse_qemu.py` runs all of the above against the dongle's real SPL on
qemu-bench's `-M x1600` (`wdt-scale=1`, `-icount shift=0`, `cpspr=`). Each
scenario checks the boot sequence and the log lines that explain it; see its
docstring. The healthy scenarios need a kernel built with
`c2a_health=assume-ok` in its command line, because the emulator has no
Wi-Fi or USB host. `commit-boot-other` needs
`c2a_health=assume-ok c2a_rehearse=boot-other`. Neither switch is in the
production command line.
