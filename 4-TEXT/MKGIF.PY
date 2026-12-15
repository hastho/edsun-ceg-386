#!/usr/bin/env python3
"""MKGIF.PY -- the GIF test images for CEGWRITE (TSTWRITE.BAT, GIF.MD)

  python3 MKGIF.PY [DIR]    writes DIR/SPH.GIF, SPHI.GIF and COL.GIF
                            (default dos/4-TEXT/TST)

  SPH.GIF   SPHERES.PGM as a GIF87a with 256 greys: 8-bit codes, the
            table cleared whenever it is full
  SPHI.GIF  the same, interlaced
  COL.GIF   640 x 150, the 16 VGA colours (4-bit codes, the table left
            full: 12-bit codes without a clear), GIF89a with a comment
            and a transparent colour (a disc that shows white)

With -p each GIF also gets a .PGM with the greys CEGGIF makes of it
(for comparing the two in CEGWRITE).  Needs only Python 3.
"""
import os, struct, sys

def lzw(px, mins, clear_at_full):
    clear = 1 << mins
    end = clear + 1
    out = bytearray()
    acc = bits = 0
    size = mins + 1

    def put(c):
        nonlocal acc, bits
        acc |= c << bits
        bits += size
        while bits >= 8:
            out.append(acc & 255)
            acc >>= 8
            bits -= 8

    def fresh():
        return {(i,): i for i in range(clear)}

    table = fresh()
    nxt = end + 1
    put(clear)
    w = (px[0],)
    for p in px[1:]:
        wp = w + (p,)
        if wp in table:
            w = wp
            continue
        put(table[w])
        if nxt < 4096:
            table[wp] = nxt
            nxt += 1
            if nxt > (1 << size) and size < 12:
                size += 1
        elif clear_at_full:
            put(clear)
            table = fresh()
            nxt = end + 1
            size = mins + 1
        w = (p,)
    put(table[w])
    put(end)
    if bits:
        out.append(acc & 255)
    return bytes(out)

def write_gif(fn, w, h, pal, px, mins, interlace=False, clear_at_full=True,
              transp=None, comment=None):
    n = len(pal) // 3
    gbits = max(1, (n - 1).bit_length())
    pal = pal + [0] * (3 * (1 << gbits) - len(pal))
    v89 = transp is not None or comment is not None
    d = (b'GIF89a' if v89 else b'GIF87a') + \
        struct.pack('<HHBBB', w, h, 0x80 | 0x70 | (gbits - 1), 0, 0) + bytes(pal)
    if comment:
        c = comment.encode()
        d += b'\x21\xfe' + bytes([len(c)]) + c + b'\x00'
    if transp is not None:
        d += b'\x21\xf9\x04\x01\x00\x00' + bytes([transp]) + b'\x00'
    rows = list(range(h))
    if interlace:
        rows = (list(range(0, h, 8)) + list(range(4, h, 8)) +
                list(range(2, h, 4)) + list(range(1, h, 2)))
    data = b''.join(bytes(px[r * w:(r + 1) * w]) for r in rows)
    d += b'\x2c' + struct.pack('<HHHHB', 0, 0, w, h,
                               0x40 if interlace else 0) + bytes([mins])
    z = lzw(data, mins, clear_at_full)
    for i in range(0, len(z), 255):
        c = z[i:i + 255]
        d += bytes([len(c)]) + c
    d += b'\x00\x3b'
    open(fn, 'wb').write(d)
    return pal

def write_pgm(fn, w, h, pal, px, transp=None):
    """the greys CEGGIF makes: luminance 77/150/29, transparent = white"""
    lut = [(pal[3 * i] * 77 + pal[3 * i + 1] * 150 + pal[3 * i + 2] * 29) >> 8
           for i in range(len(pal) // 3)]
    if transp is not None:
        lut[transp] = 255
    open(fn, 'wb').write(b'P5\n%d %d\n255\n' % (w, h) + bytes(lut[p] for p in px))

def read_pgm(fn):
    d = open(fn, 'rb').read()
    tok = []
    i = 0
    while len(tok) < 4:
        while d[i:i + 1].isspace() or d[i:i + 1] == b'#':
            if d[i:i + 1] == b'#':
                i = d.index(b'\n', i)
            i += 1
        j = i
        while not d[j:j + 1].isspace():
            j += 1
        tok.append(d[i:j])
        i = j
    assert tok[0] == b'P5' and int(tok[3]) == 255
    w, h = int(tok[1]), int(tok[2])
    return w, h, d[i + 1:i + 1 + w * h]

VGA = [0, 0, 0, 0, 0, 168, 0, 168, 0, 0, 168, 168, 168, 0, 0, 168, 0, 168,
       168, 84, 0, 168, 168, 168, 84, 84, 84, 84, 84, 252, 84, 252, 84,
       84, 252, 252, 252, 84, 84, 252, 84, 252, 252, 252, 84, 252, 252, 252]

def main():
    args = [a for a in sys.argv[1:] if a != '-p']
    pgm = '-p' in sys.argv[1:]
    out = args[0] if args else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'dos', '4-TEXT', 'TST')
    here = os.path.dirname(os.path.abspath(__file__))
    w, h, px = read_pgm(os.path.join(here, 'SPHERES.PGM'))
    grey = [v for g in range(256) for v in (g, g, g)]
    for name, il in (('SPH', False), ('SPHI', True)):
        fn = os.path.join(out, name + '.GIF')
        pal = write_gif(fn, w, h, grey, list(px), 8, interlace=il)
        if pgm:
            write_pgm(fn[:-4] + '.PGM', w, h, pal, list(px))
    # 640 x 150 in the 16 VGA colours: bands, stripes and a disc in the
    # transparent colour (13, light magenta); shown 512 x 120, under the
    # 64,000 pixels of the heap, so with and without EMS alike
    W, H = 640, 150
    cx, cy, r = 470, 75, 60
    c = []
    for y in range(H):
        for x in range(W):
            if (x - cx) ** 2 + (y - cy) ** 2 < r * r:
                c.append(13)
            elif ((x + y) // 24) % 5 == 0:
                c.append(15)
            else:
                k = (x // 40 + y // 50 * 3) % 16
                c.append(5 if k == 13 else k)
    fn = os.path.join(out, 'COL.GIF')
    pal = write_gif(fn, W, H, VGA, c, 4, clear_at_full=False, transp=13,
                    comment='CEGWRITE test image')
    if pgm:
        write_pgm(fn[:-4] + '.PGM', W, H, pal, c, transp=13)

if __name__ == '__main__':
    main()
