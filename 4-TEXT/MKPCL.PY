#!/usr/bin/env python3
"""MKPCL.PY -- 300 dpi printer fonts for CEGWRITE: CEGWRITE.PCF.

Usage:  python3 MKPCL.PY

For every glyph set in CEGWRITE.FNT but the 11 px status bar (DejaVu
Sans, Sans Mono and the Serif body text, the same faces and sizes) a black and white set at four times the pixel
size: the screen is 75 dpi, the LaserJet 300 dpi, so a 13 px screen
glyph becomes a 52 dot printer glyph, both 12.5 points.  Hinted by the
fonts' own TrueType bytecode (classic v35 interpreter), rendered 1-bit.

Each set is stored as PCL 5 commands are made of it, so CEGWRITE only
copies it to the printer: a 64-byte bitmap font header (format 0, 8 bit, Latin-1) and,
for ASCII 32..126 and then the Latin-1 letters in EXTRA, a 16-byte character descriptor (format 4, class 1)
with its raster rows.  CEGWRITE writes the screen advance into each
descriptor's delta X before sending it: the printed lines then break
and space exactly as on screen.

File layout (little endian unless said):
  'CPF2', nsets (u16)
  nsets x 12-byte headers: face (u8), screen ppem (u8), 0, 0,
                           offset (u32, from file start), size (u32)
  set data:
    PCL font header, 64 bytes (big endian, as PCL wants it)
    127 x: length (u16), then that many bytes: descriptor + raster
          (ASCII 32..126, then the codes in EXTRA)
          (descriptor big endian; delta X at bytes 14..15)

Fonts: DejaVu Sans, Sans Mono and Serif (Bitstream Vera licence: free
redistribution, also of derived renderings).
"""
import os
import struct

os.environ["FREETYPE_PROPERTIES"] = "truetype:interpreter-version=35"
import freetype  # noqa: E402

DJ = "/usr/share/fonts/truetype/dejavu/"
# the Latin-1 letters after ASCII (CEGPRN.PAS has the same list)
EXTRA = "ÄÖÜäöüßéèêëàâçîïôûùñÉÀáíóúÇ§°£«»"
FONTS = [DJ + f for f in (
    "DejaVuSans.ttf", "DejaVuSansMono.ttf", "DejaVuSans-Bold.ttf",
    "DejaVuSans-Oblique.ttf", "DejaVuSans-BoldOblique.ttf",
    "DejaVuSansMono-Bold.ttf", "DejaVuSansMono-Oblique.ttf",
    "DejaVuSansMono-BoldOblique.ttf",
    "DejaVuSerif.ttf", "DejaVuSerif-Bold.ttf", "DejaVuSerif-Italic.ttf",
    "DejaVuSerif-BoldItalic.ttf")]
SANS = [13, 17, 24]                    # 11 px is the status bar only
SIZES = [SANS, [13], SANS, SANS, SANS, [13], [13], [13],
         [13], [13], [13], [13]]
BOLD = {2, 4, 5, 7, 9, 11}
ITALIC = {3, 4, 6, 7, 10, 11}
MONO = {1, 5, 6, 7}
SERIF = {8, 9, 10, 11}
SCALE = 4                              # 300 dpi / 75 dpi


def be16(v):
    return struct.pack(">H", v & 0xFFFF)


def font_header(fi, ppem, asc, desc, cellw, space_adv, xh):
    """PCL 5 bitmap font header, format 0, 64 bytes."""
    h = bytearray()
    h += be16(64)                      # descriptor size
    h += bytes([0, 1, 0, 0])           # format 0, type 1 (8 bit: 32..127, 160..255), style MSB, reserved
    h += be16(asc)                     # baseline position (dots from the cell top)
    h += be16(cellw)                   # cell width
    h += be16(asc + desc)              # cell height
    h += bytes([0, 0 if fi in MONO else 1])   # orientation, spacing
    h += be16(14)                      # symbol set 0N (ISO 8859-1 Latin 1)
    h += be16(space_adv * 4)           # pitch (quarter dots)
    h += be16(ppem * SCALE * 4)        # height (quarter dots)
    h += be16(xh * 4)                  # x-height (quarter dots)
    h += bytes([0,                     # width type
                1 if fi in ITALIC else 0,          # style LSB
                3 if fi in BOLD else 0,            # stroke weight
                3 if fi in MONO else 5 if fi in SERIF else 4,  # typeface LSB
                0,                     # typeface MSB
                128 if fi in SERIF else 0,         # serif style (serif)
                2, 0])                 # quality, placement
    h += struct.pack(">bB", -max(3, ppem * SCALE // 12), max(1, ppem * SCALE // 16))
    h += be16(asc + desc)              # text height
    h += be16(space_adv)               # text width
    h += be16(32) + be16(255)          # first, last code
    h += bytes([0, 0])                 # pitch, height extended
    h += be16(0)                       # cap height
    h += struct.pack(">I", 0)          # font number
    name = ("DejaVu Sans Mono" if fi in MONO else
            "DejaVu Serif" if fi in SERIF else "DejaVu Sans")[:16]
    h += name.encode().ljust(16, b" ")
    assert len(h) == 64
    return bytes(h)


def render_set(path, fi, ppem):
    face = freetype.Face(path)
    dots = ppem * SCALE
    face.set_pixel_sizes(0, dots)
    flags = (freetype.FT_LOAD_RENDER | freetype.FT_LOAD_NO_AUTOHINT |
             freetype.FT_LOAD_TARGET_MONO)
    chars = []
    maxw = 1
    for code in list(range(32, 127)) + [ord(c) for c in EXTRA]:
        face.load_char(chr(code), flags)
        gs = face.glyph
        bm = gs.bitmap
        w, h = bm.width, bm.rows
        left, top = gs.bitmap_left, gs.bitmap_top
        adv = gs.advance.x >> 6
        if w == 0 or h == 0:           # the space: one blank dot
            w, h, left, top = 1, 1, 0, 0
            rows = [b"\0"]
        else:
            bpr = (w + 7) // 8
            rows = [bytes(bm.buffer[y * bm.pitch:y * bm.pitch + bpr])
                    for y in range(h)]
        maxw = max(maxw, left + w, adv)
        desc = bytes([4, 0, 14, 1, 0, 0]) + struct.pack(
            ">hhHHh", left, top, w, h, adv * 4)
        data = desc + b"".join(rows)
        assert len(data) < 32767
        chars.append(data)
    m = face.size
    asc = (m.ascender + 63) >> 6
    desc = (-m.descender + 63) >> 6
    face.load_char(" ", flags)
    space_adv = face.glyph.advance.x >> 6
    face.load_char("x", flags)
    xh = face.glyph.bitmap_top
    out = bytearray(font_header(fi, ppem, asc, desc, maxw, space_adv, xh))
    for c in chars:
        out += struct.pack("<H", len(c)) + c
    return bytes(out)


def main():
    sets = []
    for fi, path in enumerate(FONTS):
        for ppem in SIZES[fi]:
            sets.append((fi, ppem, render_set(path, fi, ppem)))
    out = bytearray(b"CPF2" + struct.pack("<H", len(sets)))
    ofs = len(out) + 12 * len(sets)
    for fi, ppem, data in sets:
        out += struct.pack("<BBBBII", fi, ppem, 0, 0, ofs, len(data))
        ofs += len(data)
    for s in sets:
        out += s[2]
    with open("CEGWRITE.PCF", "wb") as f:
        f.write(out)
    print(f"CEGWRITE.PCF: {len(sets)} sets, {len(out)} bytes")


main()
