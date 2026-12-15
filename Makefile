# =============================================================================
# Makefile - Edsun CEG Demo suite
#
# Targets:
#   all        - build all three demos for Linux (default)
#   MYSTIFY    - Mystify bouncing-line CEG screensaver
#   ACADCEG    - AutoCAD-style CAD drawing CEG demo
#   CEGDEMO    - Full CEG showcase (lines, gradients, arc, cone)
#   clean      - remove compiled outputs
#
# Linux (WSL2) build uses Free Pascal + ptcgraph (X11 window).
# Run the resulting binary directly; a 640x480 X11 window opens.
#   DISPLAY must be set (e.g. export DISPLAY=:0).
#
# DOS / Turbo Pascal build:
#   Copy the *.PAS and CEGMODE.INC files to the DOS machine and run:
#     TPC MYSTIFY.PAS
#     TPC ACADCEG.PAS
#     TPC CEGDEMO.PAS
#     TPC FRACTAL.PAS
#   {$MODE TP} has been deliberately removed from all source files because
#   Turbo Pascal does not recognise it and raises a compile error.
#   FPC compatibility mode is selected via -Mtp on the command line instead.
#   Turbo Pascal skips the {$IFDEF FPC} blocks, activates {$IFDEF HARDWARE},
#   and writes directly to the ADV714x CEG-DSP-DAC hardware registers.
#
# Free Pascal cross-compile to DOS i386 (requires ppc386 cross-compiler):
#   fpc -Ti86 -Tgos -Pi386 MYSTIFY.PAS   (not available in this installation)
# =============================================================================

FPC     := fpc
# -Mtp  Turbo Pascal compatibility mode (replaces {$MODE TP} which TP itself
#        does not understand, so the directive is kept out of the source files)
# -O2   optimise
# -Sg   allow LABEL/GOTO (used nowhere currently, but period-authentic)
FPCFLAGS := -O2 -Sg -Mtp

SOURCES := MYSTIFY.PAS ACADCEG.PAS CEGDEMO.PAS FRACTAL.PAS LINETEST.PAS RAYTEST.PAS WIRE3D.PAS TESTCEG.PAS BYTEORDER.PAS RAYDEMO.PAS CEGTEXT.PAS CEGTESTC.PAS CEGTESTD.PAS CEGTXTC.PAS COPPER.PAS WALKER.PAS SCROLLT.PAS HELIT.PAS HELICEG.PAS
BINS    := MYSTIFY ACADCEG CEGDEMO FRACTAL LINETEST RAYTEST WIRE3D TESTCEG BYTEORDER RAYDEMO CEGTEXT CEGTESTC CEGTESTD CEGTXTC COPPER WALKER SCROLLT HELIT HELICEG FRAC640 CEGTX640 CEGWRITE

.PHONY: all clean

all: $(BINS)

MYSTIFY: MYSTIFY.PAS CEGMODE.INC
	$(FPC) $(FPCFLAGS) MYSTIFY.PAS

ACADCEG: ACADCEG.PAS CEGMODE.INC CEGMODEC.INC CEGF8.INC
	$(FPC) $(FPCFLAGS) ACADCEG.PAS

CEGDEMO: CEGDEMO.PAS CEGMODE.INC
	$(FPC) $(FPCFLAGS) CEGDEMO.PAS

FRACTAL: FRACTAL.PAS CEGMODE.INC CEGRASTR.INC
	$(FPC) $(FPCFLAGS) FRACTAL.PAS

# Hinted AA text, 16 colours, 640x480x256 (needs CEGGLYPH.FNT)
CEGTX640: CEGTX640.PAS CEGMODE.INC CEGRASTR.INC CEGGLYPH.FNT
	$(FPC) $(FPCFLAGS) CEGTX640.PAS

CEGWRITE: CEGWRITE.PAS CEGWBASE.PAS CEGWDOC.PAS CEGVID.PAS CEGWDEF.INC CEGMD.PAS CEGEMS.PAS CEGPRN.PAS CEGSPELL.PAS CEGSTORE.PAS CEGGIF.PAS CEGMODE.INC CEGRASTR.INC CEGWRITE.FNT CEGWRITE.PCF SPHERES.PGM
	$(FPC) $(FPCFLAGS) CEGWRITE.PAS

CEGWRITE.FNT: MKGLYPH.PY
	python3 MKGLYPH.PY wp

# The spelling dictionary is not in this repository: it comes from an
# OpenSpellGEOS release (OLX1 format; word lists under their own
# licences, see NOTICES.TXT there).  make EN_GB.DCT, EN_US.DCT or DE_DE.DCT;
# make EN_GB.HYP for hyphenation.
OPENSPELL ?= ../OpenSpellGEOS
EN_GB.DCT EN_US.DCT EN_GB.HYP EN_US.HYP EN_GB.THS EN_US.THS DE_DE.DCT DE_DE.HYP DE_DE.THS:
	python3 -m zipfile -e $(OPENSPELL)/Dictionaries/$(basename $@).zip dct.tmp
	mv dct.tmp/$@ . && rm -rf dct.tmp

SPTEST: SPTEST.PAS CEGSPELL.PAS CEGEMS.PAS
	$(FPC) $(FPCFLAGS) SPTEST.PAS

CEGWRITE.PCF: MKPCL.PY
	python3 MKPCL.PY

SPHERES.PGM: MKIMAGE.PY
	python3 MKIMAGE.PY

# Glyph file: DejaVu, hinted by FreeType's v35 interpreter
CEGGLYPH.FNT: MKGLYPH.PY
	python3 MKGLYPH.PY

# FRACTAL at 640x480x256 (WD90C00 mode $5F, bank switched)
FRAC640: FRACTAL.PAS CEGMODE.INC CEGRASTR.INC
	$(FPC) $(FPCFLAGS) -dCEG_SVGA -oFRAC640 FRACTAL.PAS

LINETEST: LINETEST.PAS CEGMODE.INC
	$(FPC) $(FPCFLAGS) LINETEST.PAS

RAYTEST: RAYTEST.PAS CEGMODE.INC
	$(FPC) $(FPCFLAGS) RAYTEST.PAS

WIRE3D: WIRE3D.PAS CEGMODE.INC
	$(FPC) $(FPCFLAGS) WIRE3D.PAS

TESTCEG: TESTCEG.PAS CEGMODE.INC
	$(FPC) $(FPCFLAGS) TESTCEG.PAS

BYTEORDER: BYTEORDER.PAS CEGMODE.INC
	$(FPC) $(FPCFLAGS) BYTEORDER.PAS

RAYDEMO: RAYDEMO.PAS CEGMODE.INC CEGRASTR.INC
	$(FPC) $(FPCFLAGS) RAYDEMO.PAS

CEGTEXT: CEGTEXT.PAS CEGMODE.INC CEGFONT.INC
	$(FPC) $(FPCFLAGS) CEGTEXT.PAS

CEGTESTC: CEGTESTC.PAS CEGMODE.INC CEGMODEC.INC
	$(FPC) $(FPCFLAGS) CEGTESTC.PAS

CEGTESTD: CEGTESTD.PAS CEGMODE.INC
	$(FPC) $(FPCFLAGS) CEGTESTD.PAS

CEGTXTC: CEGTXTC.PAS CEGMODE.INC CEGMODEC.INC CEGOUTL.INC CEGFONT.INC
	$(FPC) $(FPCFLAGS) CEGTXTC.PAS

# Regenerate the outline font include (needs python3 + fontTools)
CEGF8.INC: MKF8.PY
	python3 MKF8.PY

CEGFONT.INC: MKFONT.PY
	python3 MKFONT.PY

clean:
	rm -f $(BINS) *.o *.ppu

# ---------------------------------------------------------------------------
# Quick run targets (require DISPLAY to be set in WSL2)
# ---------------------------------------------------------------------------
run: CEGDEMO
	./CEGDEMO

run-cegdemo: CEGDEMO
	./CEGDEMO

run-acadceg: ACADCEG
	./ACADCEG

run-mystify: MYSTIFY
	./MYSTIFY

run-fractal: FRACTAL
	./FRACTAL

run-raytest: RAYTEST
	./RAYTEST

run-wire3d: WIRE3D
	./WIRE3D

run-testceg: TESTCEG
	./TESTCEG

run-cegtext: CEGTEXT
	./CEGTEXT

# Capture a demo's window to a PNG (uses runcapture.sh).
# Usage: make capture BIN=./FRACTAL PNG=/tmp/opencode/f.png
capture: $(BIN)
	./runcapture.sh $(BIN) $(PNG)

COPPER: COPPER.PAS CEGMODE.INC CEGRASTR.INC
	$(FPC) $(FPCFLAGS) COPPER.PAS

WALKER: WALKER.PAS CEGMODE.INC CEGRASTR.INC
	$(FPC) $(FPCFLAGS) WALKER.PAS

SCROLLT: SCROLLT.PAS CEGMODE.INC CEGRASTR.INC
	$(FPC) $(FPCFLAGS) SCROLLT.PAS

HELIT: HELIT.PAS CEGMODE.INC CEGRASTR.INC
	$(FPC) $(FPCFLAGS) HELIT.PAS

HELICEG: HELICEG.PAS CEGMODE.INC CEGRASTR.INC
	$(FPC) $(FPCFLAGS) HELICEG.PAS

dos/BIG.MD: MKBIG.PY
	python3 MKBIG.PY > dos/BIG.MD

# TSTWRITE.BAT's too-large image (1024x800)
dos/TST/BIG.PGM: MKIMAGE.PY
	python3 MKIMAGE.PY BIG
	mv BIG.PGM dos/TST/BIG.PGM

# TSTWRITE.BAT's GIF test images (SPH.GIF, SPHI.GIF, COL.GIF)
dos/TST/SPH.GIF: MKGIF.PY SPHERES.PGM
	python3 MKGIF.PY dos/TST
