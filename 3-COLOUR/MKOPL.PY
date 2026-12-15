#!/usr/bin/env python3
"""MKOPL.PY - convert VGM/VGZ tunes for the YM3812 (OPL2) into the
compact register stream that HELICEG plays from its 700 Hz timer.

    python3 MKOPL.PY tunes/Crystal2.vgz HELI1.OPL
    python3 MKOPL.PY --log HELI1.OPL 7000      (expected writes, for checks)

Why a converter: the DOS side then needs no gzip and no VGM parser; the
timer interrupt only reads byte pairs.

.OPL file (all little-endian):
    0  'OPL2'
    4  Word  length of the stream in bytes
    6  Word  loop offset into the stream
    8  Word  ticks per second (700)
   10  6 bytes reserved
   16  stream: pairs of bytes
         reg, value   (reg 1..255)  write value to the YM3812 register
         0,   n       (n 1..255)    wait n timer ticks
         0,   0                     end: go on at the loop offset

VGM waits count samples at 44100 Hz; the timer runs at 1193182 / 1704 =
700.23 Hz.  Every write is put on the tick nearest to its sample time,
counted from the start, so the rounding never adds up over the tune.
Register 0 is not a YM3812 register, which frees it as the wait marker.
"""
import gzip
import struct
import sys

PIT_HZ = 1193182 / 1704
VGM_HZ = 44100


def read_vgm(path):
    raw = open(path, 'rb').read()
    if raw[:2] == b'\x1f\x8b':
        raw = gzip.decompress(raw)
    if raw[:4] != b'Vgm ':
        sys.exit(f'{path}: not a VGM file')
    version = struct.unpack_from('<I', raw, 0x08)[0]
    if version < 0x151 or struct.unpack_from('<I', raw, 0x50)[0] == 0:
        sys.exit(f'{path}: no YM3812 stream (VGM {version:x})')
    rel = struct.unpack_from('<I', raw, 0x34)[0]
    data = 0x34 + rel if rel else 0x40
    loop = struct.unpack_from('<I', raw, 0x1C)[0]
    loop = 0x1C + loop if loop else None
    return raw, data, loop


def events(raw, data, loop):
    """(sample, reg, value) for every write, the sample at the loop
    point and the total length in samples"""
    out = []
    pos, smp, loop_smp = data, 0, None
    while True:
        if pos == loop:
            loop_smp = (smp, len(out))
        c = raw[pos]
        if c == 0x5A:
            out.append((smp, raw[pos + 1], raw[pos + 2]))
            pos += 3
        elif c == 0x61:
            smp += struct.unpack_from('<H', raw, pos + 1)[0]
            pos += 3
        elif c == 0x62:
            smp += 735
            pos += 1
        elif c == 0x63:
            smp += 882
            pos += 1
        elif 0x70 <= c <= 0x7F:
            smp += c - 0x6F
            pos += 1
        elif c == 0x66:
            break
        elif c in (0x5E, 0x5F, 0x5B):
            sys.exit(f'command {c:02x}: not a single YM3812 tune')
        else:
            sys.exit(f'unknown VGM command {c:02x} at {pos:x}')
    return out, loop_smp, smp


def tick(smp):
    return round(smp * PIT_HZ / VGM_HZ)


def convert(src, dst):
    raw, data, loop = read_vgm(src)
    ev, loop_at, total = events(raw, data, loop)
    s = bytearray()
    t = 0                     # tick of the stream position
    loop_ofs = 0

    def wait_to(target):
        nonlocal t
        while t < target:
            n = min(255, target - t)
            s.extend((0, n))
            t += n

    for i, (smp, reg, val) in enumerate(ev):
        if loop_at and i == loop_at[1]:
            wait_to(tick(loop_at[0]))
            loop_ofs = len(s)
        wait_to(tick(smp))
        s.extend((reg, val))
    wait_to(max(tick(total), t + 1))      # at least one wait before the end
    s.extend((0, 0))
    if len(s) > 65000:
        sys.exit('tune too long for one 64 KB buffer')
    hdr = b'OPL2' + struct.pack('<HHH', len(s), loop_ofs, 700) + bytes(6)
    open(dst, 'wb').write(hdr + s)
    print(f'{src}: {len(ev)} writes, {total / VGM_HZ:.1f} s, loop at '
          f'{(loop_at[0] / VGM_HZ if loop_at else 0):.1f} s -> {dst} '
          f'{len(s) + 16} bytes')


BURST = 6      # HELICEG's MUS_BURST: writes per tick at most


def log(path, ticks):
    """the writes HELICEG's player makes in the first ticks, as
    'tick reg value' lines (the same format as HELICEG's arg M).  At
    most BURST writes per tick; the rest moves to the next ticks and
    the following wait is shortened by as much."""
    d = open(path, 'rb').read()
    n, loop_ofs = struct.unpack_from('<HH', d, 4)
    s = d[16:16 + n]
    p, t, late = 0, 0, 0
    while t < ticks:
        w = 0
        while True:
            r, v = s[p], s[p + 1]
            if r:
                if w == BURST:
                    late += 1
                    t += 1
                    break
                print(t, r, v)
                w += 1
                p += 2
            else:
                p += 2
                if v == 0:
                    p = loop_ofs
                elif v > late:
                    t += v - late
                    late = 0
                    break
                else:
                    late -= v


if __name__ == '__main__':
    if len(sys.argv) == 4 and sys.argv[1] == '--log':
        log(sys.argv[2], int(sys.argv[3]))
    elif len(sys.argv) == 3:
        convert(sys.argv[1], sys.argv[2])
    else:
        sys.exit(__doc__)
