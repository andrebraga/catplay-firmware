//! Health-gated boot confirmation for the Carlinkit AX1800 vendor SPL.
//!
//! The SPL (mtd0) keeps an A/B boot-confirm state in CPSPR, which the kernel
//! exposes at `SPL_BOOT` (drivers/misc/ax1800-spl-boot.c):
//!
//! * `pending`: the SPL booted the slot the OTA flag names and armed a ~20 s
//!   watchdog. If the board resets while CPSPR still reads pending, the SPL
//!   boots the *other* slot instead.
//! * `fallback`: the SPL booted the slot the flag does NOT name (a one-shot
//!   `0x4343` trial or a fallback), with no watchdog. Any later reset boots
//!   the flagged slot again.
//!
//! The feeder samples health once a second, feeding while it waits (`Gate`):
//! confirm (clear CPSPR when pending) after `HEALTHY_SECS` healthy samples, a
//! gap of `GAP_SECS` or more restarting the count; give up if nothing is
//! healthy by `FIRST_HEALTHY_SECS`, an outage lasts `OUTAGE_FAIL_SECS`, or
//! nothing confirms by `CAP_SECS`. Giving up stops the feed, so the watchdog
//! fires and the SPL falls back to the known-good slot.
//!
//! The confirm window is long because a confirmed slot boots again on reset: a
//! firmware that dies just after confirming must leave time to run `boot_other`
//! each cycle rather than loop instantly.
//!
//! Without the driver, the feeder runs unconditionally.

use core::time::Duration;

use crate::{SystemUtil, dmesg, nostd::SmallFd, watchdog::Watchdog};

pub const SPL_BOOT: &str = "/sys/bus/platform/devices/10000034.spl-boot";
/// Progress line reported by `carlinkit_otalib boot_status`.
pub const STATUS_FILE: &str = "/tmp/boot_confirm";
/// Written by `carlinkit_otalib confirm` to vouch for this boot.
pub const MANUAL_CONFIRM_FILE: &str = "/tmp/boot_confirm.manual";

const HEALTHY_SECS: u32 = 300;
/// Consecutive bad samples that start the healthy count over.
const GAP_SECS: u32 = 5;
const FIRST_HEALTHY_SECS: u64 = 180;
const OUTAGE_FAIL_SECS: u32 = 120;
const CAP_SECS: u64 = 900;
/// Watchdog timeout for boots that start it themselves (trial / fallback).
const WATCHDOG_SECS: libc::c_int = 30;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum SplState {
    /// Flagged slot, SPL watchdog armed, not yet confirmed.
    Pending,
    /// Non-flagged slot (trial or fallback); a reset returns to the flag slot.
    Fallback,
    /// Confirmed (or cleared by someone else).
    Clear,
    /// Anything else, e.g. a boot without the vendor SPL.
    Other,
}

impl SplState {
    fn parse(text: &str) -> Self {
        match text.split_ascii_whitespace().next() {
            Some("pending") => Self::Pending,
            Some("fallback") => Self::Fallback,
            Some("clear") => Self::Clear,
            _ => Self::Other,
        }
    }

    fn read(attr: &str) -> Option<Self> {
        let path = heapless::format!(128; "{SPL_BOOT}/{attr}").ok()?;
        let fd = SmallFd::open_readonly(&path).ok()?;
        let mut buf = [0u8; 64];
        let len = fd.read(&mut buf).ok()?;
        Some(Self::parse(core::str::from_utf8(&buf[..len]).ok()?))
    }

    pub fn current() -> Option<Self> {
        Self::read("state")
    }

    /// What CPSPR held when the kernel came up.
    pub fn at_boot() -> Option<Self> {
        Self::read("boot_state")
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Default, Debug)]
pub struct Health {
    pub catplay: bool,
    pub radio: bool,
    /// Gadget bound to the UDC (device role), or host role after a CarPlay
    /// role switch (which unbinds the gadget).
    pub usb: bool,
    pub manual: bool,
    pub assumed: bool,
}

impl Health {
    pub fn ok(&self) -> bool {
        self.manual || self.assumed || (self.catplay && self.radio && self.usb)
    }

    fn probe(udc: &str, role_switch: &str, assume_ok: bool) -> Self {
        let (catplay, radio) = scan_procs();
        Self {
            catplay,
            radio,
            usb: udc_bound(udc) || role_is_host(role_switch),
            manual: SystemUtil::path_exists(MANUAL_CONFIRM_FILE).unwrap_or(false),
            assumed: assume_ok,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Verdict {
    Wait,
    Confirm,
    Fail(&'static str),
}

/// The confirm/give-up decision, one health sample per second.
#[derive(Default)]
struct Gate {
    good: u32,
    bad_run: u32,
    ever_ok: bool,
}

impl Gate {
    fn step(&mut self, ok: bool, elapsed: u64) -> Verdict {
        if ok {
            self.bad_run = 0;
            self.good += 1;
            self.ever_ok = true;
        } else {
            self.bad_run += 1;
            if self.bad_run >= GAP_SECS {
                self.good = 0;
            }
        }
        if self.good >= HEALTHY_SECS {
            Verdict::Confirm
        } else if !self.ever_ok && elapsed >= FIRST_HEALTHY_SECS {
            Verdict::Fail("never healthy")
        } else if self.ever_ok && self.bad_run >= OUTAGE_FAIL_SECS {
            Verdict::Fail("unhealthy for too long")
        } else if elapsed >= CAP_SECS {
            Verdict::Fail("not steadily healthy")
        } else {
            Verdict::Wait
        }
    }
}

/// Whether a `catplay_c2a`, and a `hostapd` or `wpa_supplicant`, are running,
/// read from `/proc/<pid>/comm` directly so a probe never forks.
fn scan_procs() -> (bool, bool) {
    let (mut catplay, mut radio) = (false, false);
    let dir = unsafe { libc::opendir(c"/proc".as_ptr()) };
    if dir.is_null() {
        return (false, false);
    }
    loop {
        let entry = unsafe { libc::readdir(dir) };
        if entry.is_null() {
            break;
        }
        let name = unsafe { core::ffi::CStr::from_ptr((*entry).d_name.as_ptr()) }.to_bytes();
        if name.is_empty() || !name.iter().all(u8::is_ascii_digit) {
            continue;
        }
        let Ok(pid) = core::str::from_utf8(name) else { continue };
        let Ok(path) = heapless::format!(32; "/proc/{pid}/comm") else { continue };
        let mut buf = [0u8; 32];
        let Some(n) = read_small(&path, &mut buf) else { continue };
        match buf[..n].trim_ascii() {
            b"catplay_c2a" => catplay = true,
            b"hostapd" | b"wpa_supplicant" => radio = true,
            _ => {}
        }
        if catplay && radio {
            break;
        }
    }
    unsafe { libc::closedir(dir) };
    (catplay, radio)
}

fn read_small(path: &str, buf: &mut [u8]) -> Option<usize> {
    let fd = SmallFd::open_readonly(path).ok()?;
    fd.read(buf).ok()
}

/// A gadget driver is bound to the UDC (its sysfs `function` is non-empty).
fn udc_bound(udc: &str) -> bool {
    let Ok(path) = heapless::format!(128; "/sys/class/udc/{udc}/function") else {
        return false;
    };
    let mut buf = [0u8; 64];
    matches!(read_small(&path, &mut buf), Some(n) if buf[..n].iter().any(|b| !b.is_ascii_whitespace()))
}

/// The OTG port is in host role (after a CarPlay role switch).
fn role_is_host(role_switch: &str) -> bool {
    if role_switch.is_empty() {
        return false;
    }
    let Ok(path) = heapless::format!(128; "/sys/class/usb_role/{role_switch}-role-switch/role") else {
        return false;
    };
    let mut buf = [0u8; 16];
    matches!(read_small(&path, &mut buf), Some(n) if buf[..n].trim_ascii() == b"host")
}

/// Rehearsal-only kernel command-line switches, absent from production builds:
/// `c2a_health=assume-ok` skips the health probes; `c2a_rehearse=boot-other`
/// runs `boot_other` after a confirm.
fn cmdline_has(token: &[u8]) -> bool {
    let mut buf = [0u8; 1024];
    let Some(len) = read_small("/proc/cmdline", &mut buf) else {
        return false;
    };
    buf[..len].split(|b| b.is_ascii_whitespace()).any(|arg| arg == token)
}

fn monotonic_secs() -> u64 {
    let mut ts: libc::timespec = unsafe { core::mem::zeroed() };
    if unsafe { libc::clock_gettime(libc::CLOCK_MONOTONIC, &mut ts) } < 0 {
        return 0;
    }
    ts.tv_sec as u64
}

fn status(text: &str) {
    let _ = SystemUtil::unlink_if_exists(STATUS_FILE);
    let _ = SystemUtil::write_file(STATUS_FILE, text);
}

fn write_attr(attr: &str) -> Result<(), &'static str> {
    let path = heapless::format!(128; "{SPL_BOOT}/{attr}").map_err(|_| "path")?;
    let fd = SmallFd::open_writeonly(&path)?;
    fd.write(b"1").map_err(|_| "CPSPR write refused by the driver")?;
    Ok(())
}

fn confirm_spl() -> Result<SplState, &'static str> {
    write_attr("confirm")?;
    SplState::current().ok_or("CPSPR state unreadable after confirm")
}

pub struct BootConfirm;

impl BootConfirm {
    /// Whether this board has the SPL boot-confirm interface.
    pub fn available() -> bool {
        SystemUtil::path_exists(SPL_BOOT).unwrap_or(false)
    }

    /// Open the watchdog and hand it to a health-gated feeder child.
    pub fn start(udc: &str, role_switch: &str) {
        let at_boot = SplState::at_boot().unwrap_or(SplState::Other);
        dmesg!("[boot-confirm] SPL boot state at kernel start: {at_boot:?}");

        let watchdog = match Watchdog::open() {
            Ok(w) => w,
            Err(_) => {
                let errno = unsafe { *libc::__errno_location() };
                dmesg!("<3>[boot-confirm] cannot open /dev/watchdog0 (errno={errno})");
                status("state=no-watchdog\n");
                return;
            }
        };
        if let Err(err) = watchdog.feed() {
            dmesg!("<4>[boot-confirm] {err}");
        }
        if at_boot == SplState::Fallback {
            // A fallback boot inherits no SPL timer, and the driver's 5 s
            // default is too tight while CatPlay is still starting. (A pending
            // boot keeps the SPL's ~20 s.)
            match watchdog.set_timeout(WATCHDOG_SECS) {
                Ok(secs) => dmesg!("[boot-confirm] watchdog timeout {secs}s"),
                Err(err) => dmesg!("<4>[boot-confirm] {err}"),
            }
        }

        if matches!(at_boot, SplState::Clear | SplState::Other) {
            // No SPL decision rides on this boot: feed unconditionally.
            dmesg!("[boot-confirm] no SPL trial in progress; feeding unconditionally");
            status("state=unmanaged\n");
            if let Err(err) = watchdog.run_forked() {
                dmesg!("<4>[boot-confirm] {err}");
            }
            return;
        }

        let mut udc_name: heapless::String<64> = heapless::String::new();
        let _ = udc_name.push_str(udc);
        let mut rs_name: heapless::String<64> = heapless::String::new();
        let _ = rs_name.push_str(role_switch);
        let assume_ok = cmdline_has(b"c2a_health=assume-ok");
        if assume_ok {
            dmesg!("<4>[boot-confirm] c2a_health=assume-ok: health probes skipped");
        }

        let pid = unsafe { libc::fork() };
        if pid < 0 {
            // No feeder: the watchdog fires and the SPL falls back, the safe outcome.
            dmesg!("<3>[boot-confirm] fork failed; leaving the watchdog unfed");
            return;
        }
        if pid > 0 {
            return;
        }

        Self::feeder(watchdog, at_boot, udc_name.as_str(), rs_name.as_str(), assume_ok);
    }

    fn feeder(
        watchdog: Watchdog,
        at_boot: SplState,
        udc: &str,
        role_switch: &str,
        assume_ok: bool,
    ) -> ! {
        let start = monotonic_secs();
        let mut last = Health::default();
        let mut gate = Gate::default();
        let mut next_log = 0u64;
        status("state=checking\n");

        let manual = loop {
            let elapsed = monotonic_secs().saturating_sub(start);
            let health = Health::probe(udc, role_switch, assume_ok);
            let verdict = gate.step(health.ok(), elapsed);
            let good = gate.good;
            if health != last || elapsed >= next_log {
                dmesg!(
                    "[boot-confirm] t={elapsed}s catplay={} radio={} usb={} manual={} good={good}/{HEALTHY_SECS}",
                    health.catplay,
                    health.radio,
                    health.usb,
                    health.manual
                );
                last = health;
                next_log = elapsed + 30;
            }
            if let Ok(text) = heapless::format!(64; "state=checking t={elapsed}s good={good}/{HEALTHY_SECS}\n") {
                status(&text);
            }

            if health.manual {
                break true;
            }
            if verdict == Verdict::Confirm {
                break false;
            }
            if let Verdict::Fail(why) = verdict {
                dmesg!(
                    "<2>[boot-confirm] not healthy after {elapsed}s ({why}); \
                     stopping the watchdog feed so the SPL returns to the other slot"
                );
                status("state=failed\n");
                // NOWAYOUT holds the device open; stop feeding and let it bite,
                // re-logging the reason every 5 s until it does.
                loop {
                    SystemUtil::sleep(Duration::from_secs(5));
                    let now = monotonic_secs().saturating_sub(start);
                    dmesg!(
                        "<2>[boot-confirm] t={now}s not healthy ({why}); watchdog unfed, \
                         the SPL takes the other slot at the reset"
                    );
                }
            }

            if let Err(err) = watchdog.feed() {
                dmesg!("<4>[boot-confirm] {err}");
            }
            SystemUtil::sleep(Duration::from_secs(1));
        };
        if manual {
            dmesg!("[boot-confirm] boot vouched for by hand (carlinkit_otalib confirm)");
        }

        let state = match at_boot {
            SplState::Pending => match confirm_spl() {
                Ok(SplState::Clear) => {
                    dmesg!("[boot-confirm] healthy; boot confirmed, CPSPR cleared");
                    "confirmed"
                }
                Ok(other) => {
                    dmesg!("<3>[boot-confirm] confirm left CPSPR {other:?}");
                    "confirm-failed"
                }
                Err(err) => {
                    dmesg!("<3>[boot-confirm] {err}");
                    "confirm-failed"
                }
            },
            _ => {
                dmesg!(
                    "[boot-confirm] healthy trial boot of the non-flagged slot; \
                     a reset returns to the flagged slot"
                );
                "trial-ok"
            }
        };
        if let Ok(text) = heapless::format!(32; "state={state}\n") {
            status(&text);
        }
        if state == "confirmed" && cmdline_has(b"c2a_rehearse=boot-other") {
            dmesg!("<4>[boot-confirm] c2a_rehearse=boot-other: leaving for the other slot");
            if let Err(err) = Self::boot_other() {
                dmesg!("<3>[boot-confirm] boot_other: {err}");
            }
        }

        // Feed on, logging once a minute.
        let mut next_beat = 0u64;
        loop {
            let elapsed = monotonic_secs().saturating_sub(start);
            if elapsed >= next_beat {
                dmesg!("[boot-confirm] t={elapsed}s state={state} (watchdog fed)");
                next_beat = elapsed - elapsed % 60 + 60;
            }
            if let Err(err) = watchdog.feed() {
                dmesg!("<4>[boot-confirm] {err}");
            }
            SystemUtil::sleep(Duration::from_secs(1));
        }
    }

    /// `carlinkit_otalib confirm`: vouch for this boot by hand.
    pub fn manual_confirm() -> Result<(), &'static str> {
        if !Self::available() {
            return Err("no SPL boot-confirm interface on this board");
        }
        SystemUtil::write_file(MANUAL_CONFIRM_FILE, "1\n")
    }

    /// `carlinkit_otalib boot_other`: reboot once into the other slot. From
    /// the flagged slot that is the SPL's own one-shot "CC" request; from a
    /// trial or fallback boot a plain reboot already lands in the flagged
    /// slot. The flag is never touched, so a later power cycle comes back to
    /// the flagged slot.
    pub fn boot_other() -> Result<(), &'static str> {
        if !Self::available() {
            return Err("no SPL boot-confirm interface on this board");
        }
        if SplState::at_boot() == Some(SplState::Fallback) {
            // This boot already is the slot the flag does not name (a trial or
            // a fallback): CC would come straight back here. A plain reset
            // makes the SPL boot the flagged slot.
            dmesg!("[boot-confirm] boot_other: running the non-flagged slot; a plain reboot returns to the flagged one");
        } else {
            write_attr("boot_other")?;
            dmesg!("[boot-confirm] boot_other: CPSPR = CC; rebooting into the other slot");
        }
        status("state=boot-other\n");
        // Let the log flush before the reset.
        SystemUtil::sleep(Duration::from_secs(1));
        unsafe {
            libc::sync();
            libc::syscall(
                libc::SYS_reboot,
                libc::LINUX_REBOOT_MAGIC1,
                libc::LINUX_REBOOT_MAGIC2,
                libc::LINUX_REBOOT_CMD_RESTART,
                core::ptr::null::<libc::c_char>(),
            );
        }
        Err("reboot failed")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_driver_states() {
        assert_eq!(SplState::parse("pending 0x004f5441\n"), SplState::Pending);
        assert_eq!(SplState::parse("fallback 0x0041544f\n"), SplState::Fallback);
        assert_eq!(SplState::parse("clear 0x00000000\n"), SplState::Clear);
        assert_eq!(SplState::parse("cc 0x00004343\n"), SplState::Other);
        assert_eq!(SplState::parse("other 0x00000001\n"), SplState::Other);
        assert_eq!(SplState::parse(""), SplState::Other);
    }

    #[test]
    fn health_needs_all_three_unless_vouched() {
        let mut h = Health::default();
        assert!(!h.ok());
        h.catplay = true;
        h.radio = true;
        assert!(!h.ok());
        h.usb = true;
        assert!(h.ok());
        assert!(Health { manual: true, ..Default::default() }.ok());
        assert!(Health { assumed: true, ..Default::default() }.ok());
    }

    /// Feed `samples` (true = healthy) one per second from t=0.
    fn run(samples: impl IntoIterator<Item = bool>) -> (Verdict, u64) {
        let mut g = Gate::default();
        for (t, ok) in samples.into_iter().enumerate() {
            let v = g.step(ok, t as u64);
            if v != Verdict::Wait {
                return (v, t as u64);
            }
        }
        (Verdict::Wait, u64::MAX)
    }

    #[test]
    fn steady_health_confirms_after_the_window() {
        let (v, t) = run(core::iter::repeat(true).take(1000));
        assert_eq!(v, Verdict::Confirm);
        assert_eq!(t, u64::from(HEALTHY_SECS) - 1);
    }

    #[test]
    fn short_gaps_pause_the_count() {
        // A role switch every 30 s, gadget unbound for GAP_SECS - 1 samples.
        let pattern = (0..2000).map(|t| t % 30 >= GAP_SECS as usize - 1);
        let (v, _) = run(pattern);
        assert_eq!(v, Verdict::Confirm);
    }

    #[test]
    fn dead_firmware_fails_fast() {
        let (v, t) = run(core::iter::repeat(false).take(1000));
        assert_eq!(v, Verdict::Fail("never healthy"));
        assert_eq!(t, FIRST_HEALTHY_SECS);
    }

    #[test]
    fn late_death_fails_on_the_outage() {
        let pattern = (0..2000).map(|t| t < 100);
        let (v, t) = run(pattern);
        assert_eq!(v, Verdict::Fail("unhealthy for too long"));
        assert_eq!(t, 100 + u64::from(OUTAGE_FAIL_SECS) - 1);
    }

    #[test]
    fn flapping_fails_at_the_cap() {
        // Healthy 20 s, then a 10 s gap: never 300 in a row, never 120 down.
        let pattern = (0..2000).map(|t| t % 30 < 20);
        let (v, t) = run(pattern);
        assert_eq!(v, Verdict::Fail("not steadily healthy"));
        assert_eq!(t, CAP_SECS);
    }
}
