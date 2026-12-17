#!/usr/bin/env python3
"""Pure-python legacy U-Boot uImage wrapper (mkimage -A mips -O linux -T kernel -C none)."""
import sys, struct, zlib, time, argparse
def mkuimage(data, load, entry, name, comp=0, os_=5, arch=5, itype=2):
    hdr = struct.pack('>IIIIIIIBBBB32s',
        0x27051956, 0, int(time.time()), len(data), load, entry,
        zlib.crc32(data) & 0xffffffff, os_, arch, itype, comp,
        name.encode()[:31])
    hcrc = zlib.crc32(hdr) & 0xffffffff
    hdr = hdr[:4] + struct.pack('>I', hcrc) + hdr[8:]
    return hdr + data
if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('-a', '--load', required=True); ap.add_argument('-e', '--entry', required=True)
    ap.add_argument('-n', '--name', default='Linux'); ap.add_argument('-d', '--data', required=True)
    ap.add_argument('out')
    a = ap.parse_args()
    data = open(a.data, 'rb').read()
    img = mkuimage(data, int(a.load, 0), int(a.entry, 0), a.name)
    open(a.out, 'wb').write(img)
    print(f"uImage: {len(img)} bytes (payload {len(data)}), load=0x{int(a.load,0):08x} entry=0x{int(a.entry,0):08x} name='{a.name}'")
