#!/bin/sh

### BEGIN INIT INFO
# Provides:          catplay
# Required-Start:    $syslog $local_fs messagebus
# Required-Stop:     
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 6
# Short-Description: CatPlay service
# Description:       CarPlay headunit daemon
### END INIT INFO

. /etc/init.d/functions

catplay_bin_default=/usr/bin/catplay_c2a
catplay_bin_override=/persist/catplay/catplay_c2a.override
pidfile=/var/run/catplay.pid
logfile=/var/log/catplay.log

# An override on UBIFS persist takes precedence over the baked-in binary.
# Lets us iterate catplay_c2a (scp + kill) without reflashing rootfs. The
# override must be executable and ELF (sanity-checked so a stray text file
# can't take out the service). Falls back silently if anything's off.
resolve_catplay_bin() {
    catplay_bin=$catplay_bin_default
    if [ -x "$catplay_bin_override" ] && \
       [ "$(head -c 4 "$catplay_bin_override" 2>/dev/null)" = "$(printf '\x7fELF')" ]; then
        catplay_bin=$catplay_bin_override
        echo "[catplay] using override: $catplay_bin" > /dev/kmsg 2>/dev/null || true
    fi
}

# Pin the CPU to the performance governor before catplay runs. The vendor
# BSP kernel does not drop frequency under light control-plane load; our
# mainline-ish 6.12 kernel defaults to ondemand, whose ramp-up window
# shows up as perceptible lag at session start and during low-fps idle
# periods on the map. Set once, idempotent, silent on error.
set_performance_governor() {
    for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        [ -w "$g" ] && echo performance > "$g" 2>/dev/null
    done
}

# If the catplay binary was built with -Cprofile-generate, the LLVM profile
# runtime is linked in and will dump .profraw at exit. Direct it at
# /persist/pgo-data so files survive reboots and can be pulled off-device.
# No-op for non-instrumented binaries: the env var is ignored.
# Detection: a sentinel file is installed alongside the binary when the
# recipe is built with CATPLAY_PGO=generate.
prepare_pgo_sink() {
    if [ -e /usr/share/catplay/pgo-generate.marker ]; then
        mkdir -p /persist/pgo-data 2>/dev/null
        export LLVM_PROFILE_FILE=/persist/pgo-data/catplay-%p-%m.profraw
    fi
}

case "$1" in
    start)
        resolve_catplay_bin
        set_performance_governor
        prepare_pgo_sink
        echo -n "Starting catplay: "
        start-stop-daemon --start --quiet \
            --background \
            --make-pidfile --pidfile "$pidfile" \
            --startas /bin/sh -- -c "export LLVM_PROFILE_FILE='${LLVM_PROFILE_FILE:-}'; $catplay_bin >>'$logfile' 2>&1"
        echo "."
        ;;
    stop)
        echo -n "Stopping catplay: "
        start-stop-daemon --stop --quiet --pidfile "$pidfile"
        echo "."
        ;;
    restart)
        echo -n "Stopping catplay: "
        start-stop-daemon --stop --quiet --pidfile "$pidfile"
        echo "."
        resolve_catplay_bin
        set_performance_governor
        prepare_pgo_sink
        echo -n "Starting catplay: "
        start-stop-daemon --start --quiet \
            --background \
            --make-pidfile --pidfile "$pidfile" \
            --startas /bin/sh -- -c "export LLVM_PROFILE_FILE='${LLVM_PROFILE_FILE:-}'; $catplay_bin >>'$logfile' 2>&1"
        echo "."
        ;;
    reload)
        echo -n "Reloading catplay: "
        # SIGHUP maybe
        echo "......................."
        ;;
    status)
        resolve_catplay_bin
        status_of_proc -p "$pidfile" "$catplay_bin" catplay && exit 0 || exit $?
        ;;
    *)
        echo "Usage: /etc/init.d/catplay {start|stop|restart|reload|status}" >&2
        exit 1
        ;;
esac

exit 0
