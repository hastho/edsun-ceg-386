#!/usr/bin/env python3
"""MKGLYPH.PY -- pre-render hinted grey glyphs into CEGGLYPH.FNT for CEGTX640.

Usage:  python3 MKGLYPH.PY            -> CEGGLYPH.FNT  (CEGTX640)
        python3 MKGLYPH.PY wp         -> CEGWRITE.FNT  (CEGWRITE)

CEGWRITE.FNT holds only variant 0 (the font's own choice), for eight
faces: 0 Sans, 1 Sans Mono, 2 Sans Bold, 3 Sans Oblique, 4 Sans Bold
Oblique, 5 Mono Bold, 6 Mono Oblique, 7 Mono Bold Oblique; the Sans
faces at 11, 13, 17 and 24 px, the Mono faces at 13 px.  Then the
Serif body text (CEGWRITE SERIF): 8 Serif, 9 Serif Bold, 10 Serif
Italic, 11 Serif Bold Italic, at 13 px.

The glyphs come from FreeType with the font's own TrueType bytecode
hinting, run by the classic (v35) interpreter: the full hinting of the
period, x and y, not FreeType's later y-only v40 mode.  The font's
'gasp' table decides per pixel size whether the glyphs are grid-fitted
and whether they are grey (DejaVu: <= 8 ppem grey, unhinted; above that
grid-fitted and grey).  So the hints decide where the stems land and
where the blend tones go; the demo only maps coverage to CEG codes.

Three variants per face and size, for comparison:
  0  gasp    the font's choice (hinted grey above 8 ppem)
  1  plain   unhinted grey (pure outline coverage)
  2  mono    hinted black/white, no anti-aliasing

Coverage is stored as 0..32 per pixel: 32 = full, which is exactly the
number of CEG Mode D blend steps.

File layout, little endian:
  'CGF1' ('CGF2' in wp mode, with the 32 extra glyphs), nsets (u16)
  nsets x 20-byte set headers:
    face (u8), ppem (u8), variant (u8), 0 (u8),
    ascender, descender, height (i16, pixels), 0 (u16),
    offset (u32, from file start), size (u32)
  set data (each < 65520 bytes, one TP heap block):
    95 glyph records (ASCII 32..126), 8 bytes each (wp: then 32 more,
      for the Latin-1 letters in EXTRA, in that order):
      bitmap offset in set (u16), width (u8), height (u8),
      left (i8), top (i8), advance in 1/64 pixel (u16)
    bitmaps, row by row, one byte (0..32) per pixel

Fonts: DejaVu Sans, Sans Mono and Serif (Bitstream Vera licence: free
redistribution, also of derived renderings).
"""
import os
import struct
import sys

# classic full bytecode hinting; must be set before FreeType loads
os.environ["FREETYPE_PROPERTIES"] = "truetype:interpreter-version=35"
import freetype  # noqa: E402
from fontTools.ttLib import TTFont  # noqa: E402

DJ = "/usr/share/fonts/truetype/dejavu/"
WP = len(sys.argv) > 1 and sys.argv[1] == "wp"
# the Latin-1 letters after ASCII (CEGPRN.PAS has the same list)
EXTRA = "ÄÖÜäöüßéèêëàâçîïôûùñÉÀáíóúÇ§°£«»"
if WP:
    DST = "CEGWRITE.FNT"
    FONTS = [DJ + f for f in (
        "DejaVuSans.ttf", "DejaVuSansMono.ttf", "DejaVuSans-Bold.ttf",
        "DejaVuSans-Oblique.ttf", "DejaVuSans-BoldOblique.ttf",
        "DejaVuSansMono-Bold.ttf", "DejaVuSansMono-Oblique.ttf",
        "DejaVuSansMono-BoldOblique.ttf",
        "DejaVuSerif.ttf", "DejaVuSerif-Bold.ttf", "DejaVuSerif-Italic.ttf",
        "DejaVuSerif-BoldItalic.ttf")]
    SANS = [11, 13, 17, 24]
    SIZES = [SANS, [13], SANS, SANS, SANS, [13], [13], [13],
             [13], [13], [13], [13]]
    VARIANTS = (0,)
else:
    DST = "CEGGLYPH.FNT"
    FONTS = [DJ + "DejaVuSans.ttf", DJ + "DejaVuSansMono.ttf"]
    SIZES = [
        [8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 24, 32],   # face 0
        [12, 14],                                          # face 1
    ]
    VARIANTS = (0, 1, 2)
GASP_GRIDFIT, GASP_DOGRAY = 1, 2
V_GASP, V_PLAIN, V_MONO = 0, 1, 2


def gasp_flags(path, ppem):
    t = TTFont(path, lazy=True)
    if "gasp" not in t:
        return GASP_GRIDFIT | GASP_DOGRAY
    for top, flags in sorted(t["gasp"].gaspRange.items()):
        if ppem <= top:
            return flags
    return GASP_GRIDFIT | GASP_DOGRAY


def render_set(path, ppem, variant):
    face = freetype.Face(path)
    face.set_pixel_sizes(0, ppem)
    if variant == V_GASP:
        g = gasp_flags(path, ppem)
        hint = bool(g & GASP_GRIDFIT)
        grey = bool(g & GASP_DOGRAY)
    elif variant == V_PLAIN:
        hint, grey = False, True
    else:
        hint, grey = True, False
    flags = freetype.FT_LOAD_RENDER | freetype.FT_LOAD_NO_AUTOHINT
    if not hint:
        flags |= freetype.FT_LOAD_NO_HINTING
    flags |= freetype.FT_LOAD_TARGET_NORMAL if grey else freetype.FT_LOAD_TARGET_MONO

    recs, bitmaps = [], bytearray()
    codes = list(range(32, 127)) + ([ord(c) for c in EXTRA] if WP else [])
    for code in codes:
        face.load_char(chr(code), flags)
        gs = face.glyph
        bm = gs.bitmap
        w, h = bm.width, bm.rows
        cov = bytearray()
        for y in range(h):
            row = bm.buffer[y * bm.pitch:(y + 1) * bm.pitch]
            for x in range(w):
                if bm.pixel_mode == freetype.FT_PIXEL_MODE_MONO:
                    v = 32 if row[x >> 3] & (0x80 >> (x & 7)) else 0
                else:
                    v = (row[x] * 32 + 127) // 255
                cov.append(v)
        if hint:
            adv64 = gs.advance.x                       # grid-fitted, whole px
        else:
            adv64 = (gs.linearHoriAdvance + 512) >> 10  # 16.16 -> 26.6
        recs.append((len(bitmaps), w, h, gs.bitmap_left, gs.bitmap_top, adv64))
        bitmaps += cov
    m = face.size
    base = len(codes) * 8
    data = bytearray()
    for ofs, w, h, left, top, adv in recs:
        data += struct.pack("<HBBbbH", base + ofs, w, h, left, top, adv)
    data += bitmaps
    assert len(data) < 65520, (path, ppem, variant, len(data))
    asc = (m.ascender + 63) >> 6
    desc = -((-m.descender + 63) >> 6)
    hgt = (m.height + 63) >> 6
    return asc, desc, hgt, bytes(data)


def main():
    sets = []
    for fi, path in enumerate(FONTS):
        for ppem in SIZES[fi]:
            for v in VARIANTS:
                asc, desc, hgt, data = render_set(path, ppem, v)
                sets.append((fi, ppem, v, asc, desc, hgt, data))
    out = bytearray((b"CGF2" if WP else b"CGF1") + struct.pack("<H", len(sets)))
    ofs = len(out) + 20 * len(sets)
    for fi, ppem, v, asc, desc, hgt, data in sets:
        out += struct.pack("<BBBBhhhHII", fi, ppem, v, 0, asc, desc, hgt, 0,
                           ofs, len(data))
        ofs += len(data)
    for s in sets:
        out += s[6]
    with open(DST, "wb") as f:
        f.write(out)
    big = max(len(s[6]) for s in sets)
    print(f"{DST}: {len(sets)} sets, {len(out)} bytes, largest set {big}")


main()
