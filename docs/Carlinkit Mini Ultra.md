# Carlinkit Mini Ultra (X1600)

### Introduction

This page covers the AX1800M revision of the Wooboobox M11, also sold as Carlinkit Mini Ultra. It pairs an Ingenic X1600EN with an AIC8800 radio and has 16 MiB of NOR flash.

The older AX1800 revision uses SPI-NAND flash and a separate install path described in [AX1800 (SPI-NAND)](#ax1800-spi-nand) below; the flashing wizard only supports the NOR revision. Carlinkit has also sold devices under the Mini Ultra name with different hardware. Check the hardware and original firmware before flashing; the product name alone is not enough.

For the original firmware path below, the device should broadcast a `VehiConn_*` hotspot. Some newer units use different firmware and are not supported by that path.

## Flashing wizard

> [!NOTE]
> Keep the dongle connected to the computer's USB port throughout flashing. The wizard saves a backup of the current flash contents in the current directory before writing the new image.

### Install dependencies

The scripts declare their own Python dependencies ([PEP 723](https://peps.python.org/pep-0723/)), so there is no virtual environment to set up. Install [pipx](https://pipx.pypa.io/stable/installation/) (`sudo apt install pipx` on Debian and Ubuntu) and run them with `pipx run`, which fetches the dependencies on first use:

```console
$ pipx run wizard.py --help
```

On Linux and macOS the scripts are executable and can also be started as `./wizard.py`.

On Debian or Ubuntu, install the USB library as well:

```console
$ sudo apt install libusb-1.0-0
```

On Windows, install the Ingenic USB boot driver before uploading recovery:

1. Download and extract Creality's [Ingenic driver package](https://github.com/CrealityOfficial/K1_Series_Annex/releases/download/V1.0.0/cloner-2.5.18-windows_alpha.zip). The driver is in the `cloner-win32-driver` directory; you do not need to run the included flashing tool.
2. Connect the dongle with a USB cable that carries data and put it in X1600 USB boot mode. If the first wizard run brought it into that mode but stopped because the driver was missing, leave it connected.
3. In Windows Device Manager, find `Ingenic USB BOOT DEVICE` (it may have a warning icon). Right-click it, choose **Update driver** → **Browse my computer for drivers**, select the extracted `cloner-win32-driver` directory, and complete the installation.
4. If the dongle is still in USB boot mode, resume with `pipx run wizard.py --already-fel` from the bundle's `tools` directory.

If the device does not appear in Device Manager, check that the USB cable supports data transfer.

### Ensure the right directory

Unpack the `x1600-aic8800d80` firmware bundle and run the wizard from its `tools` directory. The default firmware and recovery paths are relative to that directory.

```console
$ cd tools/
```

#### Flash a device already running CatPlay (refresh)

```console
$ pipx run wizard.py --refresh
```

This enters USB boot mode through a USB vendor request; no preset or connection to the original firmware hotspot is needed.

#### Flash a device already in USB boot mode

```console
$ pipx run wizard.py --already-fel
```

Use this when the device is already visible to the host in X1600 USB boot mode. The option is named `--already-fel` to match the V821 wizard.

#### Flash a device already running CatPlay recovery

```console
$ pipx run wizard.py --already-recov
```

This skips entry into USB boot mode and recovery startup, then flashes the image over the recovery USB network.

#### Flash over original firmware

Connect the computer to the device's `VehiConn_*` hotspot (password `88888888` or `12345678`) while leaving the dongle connected over USB. Then choose the preset matching the original device:

| Preset | Original firmware IP |
| --- | --- |
| `wooboobox` | `192.168.1.101` |
| `carlinkit` | `192.168.50.100` |

```console
$ pipx run wizard.py --preset wooboobox
```

The wizard enters USB boot mode, starts CatPlay recovery and flashes `../x1600-aic8800d80.c2aflash`. Recovery is reached at `192.168.51.2` over USB. On Unix, the wizard uses `sudo` for the USB stages when needed; on Windows it runs those stages without `sudo`.

You can select a different image with `--fw PATH`. Use `--no-flash` to stop after starting recovery.

### After flashing

The device reboots into CatPlay. Its Wi-Fi networks are `C2A_AP` and `C2A_P2P`; the password is `lovec@ts`. SSH is available at `root@192.168.50.2` over the device Wi-Fi. You will need to pair your phone again.

## AX1800 (SPI-NAND)

The older AX1800 revision ships with SPI-NAND (Ingenic X1600, GigaDevice-class `0xD8:0x91` part) and a seven-partition A/B layout: the vendor SPL and U-Boot in mtd0, two kernel+rootfs slots (A in mtd1/mtd2, B in mtd3/mtd4), an OTA slot flag in mtd5 and the writable UBIFS userdata in mtd6. Its SPL is the only boot path; there is no USB boot or recovery mode, so the flashing wizard does not apply and the vendor firmware in slot B must be kept as the rollback.

CatPlay for this revision is built as machine `x1600-aic8800d80-nand`. Its kernel carries a builtin DTB and is wrapped as a legacy uImage; the bundle keeps the vendor SPL untouched, writes CatPlay into the inactive slot A and changes the OTA flag only after a healthy trial.

Unpack the `x1600-aic8800d80-nand` firmware bundle and pack an install bundle from its directory:

```console
$ mkdir install
$ ./tools/mkbundle.sh vmlinuz.bin x1600-aic8800d80-nand.initrd.bin install
```

While the dongle runs the vendor firmware (slot B), connect the computer to its `VehiConn_*` hotspot (the vendor password is `12345678`) and start `adbd` on the dongle:

```console
$ curl -X POST --data 'x' 'http://192.168.50.100/cgi-bin/submition.cgi?filename=a;adbd&' >/dev/null 2>&1 &
$ sleep 2
$ adb connect 192.168.50.100:5555
```

The `curl` connection is dropped by the server after starting `adbd`, so an HTTP error is expected. Push the bundle and run the one-shot trial install:

```console
$ adb shell 'rm -rf /tmp/cpb; mkdir -p /tmp/cpb'
$ adb push install/. /tmp/cpb/
$ adb shell 'chmod +x /tmp/cpb/*.sh; sh /tmp/cpb/ax1800-trial-install.sh /tmp/cpb'
```

The script checks the vendor partition table, writes and reads back mtd1 and mtd2 with the vendor's own `flash_erase`/`nandwrite`, then sets CPSPR to `0x4343` and resets through the watchdog. The SPL prints `ota fail!` and boots slot A once without touching the OTA flag.

After the trial, `C2A_AP` appears (password `lovec@ts`) and CatPlay reports `trial-ok` from `carlinkit_otalib boot_status` after about five and a half minutes of healthy operation (CatPlay daemon, Wi-Fi radio and USB role in order). If it never becomes healthy, CatPlay stops feeding its watchdog and the SPL returns to the vendor firmware in slot B. If it hangs before userspace, unplug and replug the dongle to boot slot B again. Every reset or power cycle after the trial boots slot B until the flag is committed.

To make CatPlay the default slot, return to the vendor firmware (replug or power-cycle), reconnect `adbd` as above, push `slotA.expect` and `ax1800-set-slot.sh`, and commit after the script re-verifies all of slot A:

```console
$ adb push install/slotA.expect install/ax1800-set-slot.sh /tmp/cpb/
$ adb shell 'cd /tmp/cpb && sh ax1800-set-slot.sh A slotA.expect && reboot'
```

Once committed, every boot of slot A must prove itself healthy again; a failed boot is returned to slot B by the SPL. The vendor firmware leaves the OTA flag pointing at slot A, so run `sh ax1800-set-slot.sh B` in slot B if you want to stay on the vendor firmware. From a running CatPlay, `carlinkit_otalib boot_other` reboots once into slot B.

Do not write mtd0, slot B or the vendor userdata manually. The install and commit scripts refuse to proceed unless the board runs the vendor firmware in slot B with the expected partition table, and CatPlay's kernel marks mtd0, mtd3, mtd4 and the vendor files as read-only.

## Capturing logs

If CatPlay does not work with your car, reproduce the issue and collect `/var/log/catplay.log` and `dmesg` from the device. You can save the latter with:

```console
$ dmesg > /var/log/kernel.log
```

Include both logs and the car model when reporting the problem.
