#!/usr/bin/env python3
"""Rehearse the AX1800 SPL A/B protocol with CatPlay in slot A, under QEMU.

Runs the dongle's own SPL (mtd0 of a vendor dump) on qemu-bench's `-M x1600`
with real watchdog timing (wdt-scale=1, -icount shift=0) and CPSPR kept
across watchdog resets, and reads the boot sequence off the serial console:

  "U-Boot SPL"     a boot began         "ota fail!"   SPL took the other slot
  "zimage at:"     CatPlay (slot A)     "Ok, booting the kernel."  vendor kernel

Scenarios:
  trial-unhealthy   flag B, CPSPR 0x4343: A once, health fails, back to B
  trial-healthy     same, health passes ("trial-ok"); then a reset -> B
  commit-healthy    flag A: A, confirmed (CPSPR cleared); a reset -> A again
  commit-unhealthy  flag A: A, health fails, watchdog -> SPL falls back to B
  commit-no-rootfs  flag A, slot A rootfs erased: kernel can't mount root,
                    the kernel's open-timeout lets the SPL's dog bite -> B
  commit-boot-other flag A: A, confirmed, then `boot_other` (CPSPR = CC and a
                    reboot through our kernel) -> the SPL takes B once

Each scenario must also show the log line that explains why it ended where it
did, so "fell back because unhealthy" cannot pass for "left on request".

The healthy scenarios need a kernel built with `c2a_health=assume-ok` in its
command line (the emulator has no Wi-Fi or USB host), and commit-boot-other
one with `c2a_health=assume-ok c2a_rehearse=boot-other`; everything else in
the protocol runs unchanged.
"""
import argparse
import os
import re
import socket
import subprocess
import sys
import time

FLAG_OFF, FLAG_LEN = 0x2900000, 0x100000
KERNEL_OFF, KERNEL_LEN = 0x100000, 0x400000
ROOTFS_OFF, ROOTFS_LEN = 0x500000, 0x1000000


def flag_bytes(token):
    # vendor mtd_write_str: printf "%-256s" | nandwrite -p (rest of page 0xFF)
    return token.encode().ljust(256, b" ")


def build_image(base, uimage, rootfs, flag, erase_rootfs, out):
    img = bytearray(open(base, "rb").read())
    k = open(uimage, "rb").read()
    r = open(rootfs, "rb").read()
    assert len(k) <= KERNEL_LEN and len(r) <= ROOTFS_LEN
    img[KERNEL_OFF:KERNEL_OFF + KERNEL_LEN] = k + b"\xff" * (KERNEL_LEN - len(k))
    if erase_rootfs:
        img[ROOTFS_OFF:ROOTFS_OFF + ROOTFS_LEN] = b"\xff" * ROOTFS_LEN
    else:
        img[ROOTFS_OFF:ROOTFS_OFF + ROOTFS_LEN] = r + b"\xff" * (ROOTFS_LEN - len(r))
    img[FLAG_OFF:FLAG_OFF + FLAG_LEN] = b"\xff" * FLAG_LEN
    img[FLAG_OFF:FLAG_OFF + 256] = flag_bytes(flag)
    open(out, "wb").write(img)


def boots(log):
    """Split the console into boots: (ota_fail, which kernel, text)."""
    parts = log.split("U-Boot SPL")[1:]
    out = []
    for p in parts:
        kern = "catplay" if "zimage at:" in p else (
            "vendor" if "Ok, booting the kernel." in p else "none")
        out.append(("ota fail!" in p, kern, p))
    return out


NOT_HEALTHY = "not healthy after"
# Any of the lines that only appear after a successful confirm (the driver's,
# otalib's, and the rehearsal hook's, which runs only on "confirmed").
CONFIRMED = ("boot confirmed, CPSPR cleared", "boot confirmed (CPSPR now 0x00000000)",
             "c2a_rehearse=boot-other: leaving for the other slot")
# Any of the lines the feeder prints once it has given up (it repeats the
# last one every 5 s until the watchdog bites).
NEVER_HEALTHY = ("(never healthy)", "stopping the watchdog feed so the SPL returns",
                 "watchdog unfed, the SPL takes the other slot")
SCEN = {
    # name: (flag, cpspr, erase_rootfs, reset once confirmed/trial-ok,
    #        expected boots, log lines that must appear, must not appear)
    # The lines are literals, matched with dropped characters tolerated
    # (see find_line): QEMU's 3 Mbaud console loses bytes. A tuple is "any
    # of", for bursts (a panic) where whole stretches can go missing.
    "trial-unhealthy": ("ota:kernel2", 0x4343, False, None,
                        [(True, "catplay"), (False, "vendor")],
                        ["SPL boot state fallback", NEVER_HEALTHY], ["trial-ok"]),
    "trial-healthy": ("ota:kernel2", 0x4343, False, True,
                      [(True, "catplay"), (False, "vendor")],
                      ["SPL boot state fallback", "state=trial-ok (watchdog fed)"],
                      [NOT_HEALTHY, "boot confirmed"]),
    "commit-healthy": ("ota:kernel", 0, False, True,
                       [(False, "catplay"), (False, "catplay")],
                       ["SPL boot state pending", CONFIRMED],
                       [NOT_HEALTHY]),
    "commit-unhealthy": ("ota:kernel", 0, False, None,
                         [(False, "catplay"), (True, "vendor")],
                         ["SPL boot state pending", NEVER_HEALTHY], ["boot confirmed"]),
    "commit-no-rootfs": ("ota:kernel", 0, True, None,
                         [(False, "catplay"), (True, "vendor")],
                         ["SPL boot state pending",
                          ("Unable to mount root fs", "No filesystem could mount root",
                           "Rebooting in 2 seconds")],
                         ["[boot-confirm] t="]),
    "commit-boot-other": ("ota:kernel", 0, False, None,
                          [(False, "catplay"), (True, "vendor")],
                          # otalib reaches boot_other here only through the
                          # rehearsal hook, which runs only once confirmed
                          # (commit-healthy tests the confirm itself); the
                          # confirm lines arrive in a burst the console can drop.
                          ["boot_other: CPSPR = CC",
                           "next warm reset boots the other slot (CPSPR now 0x00004343)"],
                          [NOT_HEALTHY]),
}


def find_line(lit, text):
    """Whether some line holds `lit` with up to len(lit)//12 (at least one)
    of its characters missing: the emulated UART drops bytes, it does not
    change them."""
    if lit in text:
        return True
    k = max(1, len(lit) // 12)
    grams = {lit[i:i + 4] for i in range(len(lit) - 3)}
    for line in re.split(r"[\r\n]+", text):
        if not any(g in line for g in grams):
            continue
        for start in range(len(line)):
            # j: position in lit, p: position in line, d: deletions so far
            todo = [(0, start, 0)]
            seen = set()
            while todo:
                j, p, d = todo.pop()
                if j == len(lit):
                    return True
                if (j, p, d) in seen:
                    continue
                seen.add((j, p, d))
                if p < len(line) and line[p] == lit[j]:
                    todo.append((j + 1, p + 1, d))
                if d < k:
                    todo.append((j + 1, p, d + 1))
    return False


def judge(scenario, log, expect, must, must_not):
    text = open(log, errors="replace").read() if os.path.exists(log) else ""
    got = [(f, k) for f, k, _ in boots(text)]
    print(f"[rehearse] {scenario}: boots = {got}")
    for line in text.splitlines():
        if re.search(r"boot-confirm|spl-boot|SPL boot state|Kernel panic|VFS", line):
            print("   ", line.strip()[:160])
    ok = got[:len(expect)] == expect
    print(f"[rehearse] expected {expect} -> {'ok' if ok else 'MISMATCH'}")
    # Only the boots the scenario is about: text before the last expected boot.
    parts = boots(text)
    scoped = "".join(p for _, _, p in parts[:len(expect)])
    for pat in must:
        alts = pat if isinstance(pat, tuple) else (pat,)
        hit = any(find_line(p, scoped) for p in alts)
        ok &= hit
        print(f"[rehearse] must    '{pat}' -> {'ok' if hit else 'MISSING'}")
    for pat in must_not:
        hit = find_line(pat, scoped)
        ok &= not hit
        print(f"[rehearse] mustnot '{pat}' -> {'PRESENT' if hit else 'ok'}")
    print(f"[rehearse] {scenario}: {'PASS' if ok else 'FAIL'}")
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("scenario", choices=SCEN)
    ap.add_argument("--qemu", required=True)
    ap.add_argument("--base", required=True, help="128 MiB vendor dump (mtd0..mtd6)")
    ap.add_argument("--uimage", required=True)
    ap.add_argument("--rootfs", required=True)
    ap.add_argument("--workdir", required=True)
    ap.add_argument("--seconds", type=int, default=900, help="host seconds to run")
    ap.add_argument("--evaluate", action="store_true",
                    help="judge the scenario's existing log in --workdir; run nothing")
    a = ap.parse_args()

    flag, cpspr, erase, reset_after, expect, must, must_not = SCEN[a.scenario]
    os.makedirs(a.workdir, exist_ok=True)
    img = os.path.join(a.workdir, f"{a.scenario}.bin")
    log = os.path.join(a.workdir, f"{a.scenario}.log")
    mon = os.path.join(a.workdir, f"{a.scenario}.mon")
    mon_rel = f"{a.scenario}.mon"     # sun_path is 108 bytes: run QEMU in workdir
    if a.evaluate:
        sys.exit(judge(a.scenario, log, expect, must, must_not))
    build_image(a.base, a.uimage, a.rootfs, flag, erase, img)
    if os.path.exists(mon):
        os.unlink(mon)

    cmd = [a.qemu, "-M",
           f"x1600,flash-file={img},flash-type=gd5f1gq4ub-d8,wdt-scale=1,cpspr={cpspr:#x}",
           "-icount", "shift=0", "-m", "64M", "-display", "none",
           "-serial", "null", "-serial", "null", "-serial", f"file:{log}",
           "-monitor", f"unix:{mon_rel},server,nowait",
           "-d", "guest_errors", "-D", log + ".qemu"]
    q = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, cwd=a.workdir)
    t0 = time.time()
    did_reset = False
    try:
        while time.time() - t0 < a.seconds and q.poll() is None:
            time.sleep(2)
            text = open(log, errors="replace").read() if os.path.exists(log) else ""
            got = [(f, k) for f, k, _ in boots(text)]
            beats = [int(t) for t in re.findall(
                r"t=(\d+)s state=(?:trial-ok|confirmed) \(watchdog fed\)", text)]
            if reset_after and not did_reset and len(got) == 1 and beats and max(beats) >= 240:
                # Confirmed (or trial-ok) and still fed: warm-reset it so CPSPR
                # survives, as on the hardware.
                print(f"[rehearse] healthy heartbeat at t={max(beats)}s, no extra boot")
                s = socket.socket(socket.AF_UNIX)
                os.chdir(a.workdir)
                s.connect(mon_rel)
                s.sendall(b"system_reset\n")
                s.close()
                did_reset = True
                print(f"[rehearse] system_reset at {time.time() - t0:.0f}s host")
            if len(got) >= len(expect) and all(
                    "zimage at:" in p or "Ok, booting" in p for _, _, p in boots(text)[-1:]):
                time.sleep(20)
                break
    finally:
        q.terminate()
        q.wait()

    sys.exit(judge(a.scenario, log, expect, must, must_not))


if __name__ == "__main__":
    main()
