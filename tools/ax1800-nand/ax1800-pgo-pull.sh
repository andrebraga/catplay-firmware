#!/bin/sh
# Pull PGO .profraw files off the dongle's /persist/pgo-data into a local
# directory, ready to be merged with llvm-profdata.
#
# Usage:
#   ax1800-pgo-pull.sh <telnet-host:port> <out-dir>
#     e.g. ax1800-pgo-pull.sh 192.168.50.2:4444 ./catplay-pgo-raw
#
# Requires: nc (netcat), ssh/scp optional.
set -eu

[ $# -eq 2 ] || { echo "usage: $0 <host:port> <out-dir>" >&2; exit 2; }

TARGET=$1
OUT=$2
mkdir -p "$OUT"

host=${TARGET%%:*}
port=${TARGET##*:}

# Dongle exposes a telnet-style shell on :4444 (livi-style). Use scp over
# dropbear if ssh is up; otherwise fall back to tarring over the telnet
# channel. Prefer scp when available — it keeps checksums intact.
if command -v scp >/dev/null 2>&1 && \
   ssh -o StrictHostKeyChecking=no -o ConnectTimeout=3 -p 22 "root@$host" true 2>/dev/null; then
    scp -P 22 -o StrictHostKeyChecking=no "root@$host:/persist/pgo-data/*.profraw" "$OUT/" || {
        echo "no .profraw files in /persist/pgo-data (did you drive with the instrumented bundle?)" >&2
        exit 1
    }
else
    # Fallback: have the dongle tar+base64 the profile dir over nc.
    echo "ssh unavailable; using nc fallback on $host:$port" >&2
    ( printf 'cd /persist/pgo-data && tar c *.profraw | base64 && echo __DONE__\n'; sleep 10 ) \
        | nc -w 15 "$host" "$port" \
        | sed -n '/^__DONE__$/q;p' \
        | base64 -d \
        | tar x -C "$OUT"
fi

echo "pulled to $OUT:"
ls -la "$OUT"
