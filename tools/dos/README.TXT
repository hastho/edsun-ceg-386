EDSUN CEG ON THE 386 - DOS PACKAGE
==================================
Made on Linux by "make dos"; all sources CRLF.  One folder per
milestone, the same as in the repository and the blog series:

  COMMON     shared include files (CEGMODE.INC: modes, handshake;
             CEGMODEC.INC, CEGRASTR.INC: Mode C/D encoders; CEGF8.INC)
  1-START    first steps: CEGDEMO menu, CEGTEST, LINETEST,
             RAYTEST, DFLTPAL, PALTEST, SVGADIAG
  2-LINES    anti-aliased lines: CEGTESTC, CEGTESTD, MYSTIFY, WIRE3D,
             ACADCEG
  3-COLOUR   Mode D colour: FRACTAL, FRAC640, RAYDEMO, COPPER, WALKER,
             SCROLLT, HELIT, HELICEG
  4-TEXT     anti-aliased text: CEGTEXT, CEGTXTC, CEGTX640, CEGWRITE,
             TSTWRITE.BAT with its test files in TST

BUILD.BAT    builds everything (BUILD 3: only 3-COLOUR), a .LOG per
             program in its folder (tpc /I..\COMMON).
Run every program, and its CAP*.BAT capture script, inside its own
folder.  CEGDEMO starts ACADCEG, MYSTIFY and FRACTAL in theirs.
CEGWRITE needs the OpenSpellGEOS dictionaries copied into 4-TEXT.

The notes below were written while each program was tested on the
386.

FRACTAL / RAYDEMO (first hand-off, Sep 2026)
---------------------------------------------
ON THE ECS PC:
1. BUILD 3
2. FRACTAL.EXE  (Mandelbrot render, status lines 25/26)
3. RAYDEMO.EXE  (ray-traced render, status lines 25/26)
4. Copy FRACTAL.LOG RAYDEMO.LOG back after the run
NOTE (2026-09-19): DOSBox can NOT emulate the CEG blending.
DOSBox shows blend codes 192-223 as plain default-VGA palette
colours -- the blended DAC output is only visible on real
ADV7146 hardware (or the FPC software emulation on Linux).
DOSBox validation is therefore limited to: TPC 6.0 compile,
runtime smoke test (render + status bar + bench), and the
VRAM read-back audit (Mem[$A000:Ofs] = encoder byte stream,
valid regardless of CEG emulation).

CEGTEXT (outline text anti-aliasing, prototype for a FreeGEOS driver)
---------------------------------------------------------------------
Files: CEGTEXT.PAS, CEGFONT.INC (DejaVu Sans outlines), CEGMODE.INC
Build: BUILD 4   (TPC 6.0 compile verified)
Run  : CEGTEXT           keys 1/2/3 page, C/A/R mode, D dump, Esc
       CEGTEXT 1 C D     render page 1 in CEG mode, dump, quit
Modes: C = CEG blend codes, A = 1-bit aliased, R = 17-level palette
       ramp (solids only, what a plain 256-colour card can do)
WHAT TO LOOK FOR ON THE ADV7146:
 - C should look like R (smooth edges) but uses only BG+FG entries
 - page 1 last line: thin stems (illicit, 1l|) with no fully
   covered pixel must still be grey, not missing
 - a 1-px FG pixel at x=0 is expected (A latch)
 - status bar shows render time in ms (BIOS ticks, 55 ms steps)
Please send back photos of pages 1-3 in mode C and R, plus
CEGTEXT.VRM from "CEGTEXT 1 C D".

CAPTURE.BAT runs the seven CEGTEXT captures one after another
(1C 1R 1A 2C 2R 3C 3R).  Before each run it names the file to save,
waits for a key; press Esc in CEGTEXT to continue.

CEGTESTC (Mode C / Advanced-4 measurement at 800x600, mode $58)
---------------------------------------------------------------
Build: BUILD.BAT.  Run: CAPTSTC.BAT, save CEGTESTC_1/2/3.PNG and
bring back CEGTESTC.VRM.  Page 1 = code table, page 2 = latch
tests, page 3 = CEG OFF calibration bars.  The Linux preview is a
guess (Mode D model) -- only the real screen answers the questions.
A phone photo of pages 1 and 2 helps if the capture device does not
handle 800x600.

HELICEG (heli-rescue port, phase 5, Mode 15, Mode X 320x200)
------------------------------------------------------------
Loading screen: a CEG picture animated by palette alone (sky colours,
a glint on the title, the rotor turning); encoded once, then kept in
HELICEG.LDS.  Screens fade in and out.  20 s on the title without a
key start a demo game (any key ends it).
Brightness: the card shows palette values far brighter than a plain
VGA (about 1.22 x 255 x (v/255)^(1/2.2)).  Key G switches the
correction, on the title and in the game: mild (the default), full
(punchy colours), off (for a worn, dim CRT).  The choice is kept in
HELICEG.GAM.
Sound: HELI1.OPL and HELI2.OPL (made on Linux by MKOPL.PY from the
VGZ tunes) play on the Sound Blaster's YM3812; effects through the
Sound Blaster DSP (BLASTER variable).  Arg Q: no sound.
Port of heli-rescue (GPL v2): fly over the 1600 px level, land next
to civilians to pick them up, destroy guns with bullets (fan of
1 + passengers / 2) and bombs, then fly back and land on the
helipad.  3 hit points, 5 bombs, score, New Game+ ranks, top ten in
HELICEG.HI.  35 fps; the game logic runs at 70 steps per second
from a 700 Hz timer.
Title: Space start, Tab high scores, T theme, G brightness, Esc quit.
Game: arrows or W A S D fly, Space fire, M or B bomb, T theme,
F left-edge fix, P pause, G brightness, Esc back to the title.
Args: G scripted session (HELICEG.GCK), V verify (HELICEG.VRM),
B benchmark (HELICEG.BEN), X main loop test (HELICEG.FPS),
R re-render the level and the loading screen.
Build: BUILD 3 (needs CEGF8.INC, HELISND.INC, CEGRASTR.INC).  Run: CAPHC7.BAT.  The first
start computes the level (1 to 2 minutes) and saves it to
HELICEG.LND.

HELIT (helicopter over hardware scrolling, Mode 15, Mode X 320x200)
-------------------------------------------------------------------
SCROLLT's landscape at 1 px per frame with a 24x12 helicopter.  Each
frame one buffer erases the old position, draws the new one and
repairs the blend runs around it.
Keys: arrows or W A S D fly (autopilot after 5 s without input),
1 2 4 speed, F left-edge fix, Space pause, Esc.
Args: V verify (HELIT.VRM), B benchmark (HELIT.BEN), N fix off,
R re-render the landscape.
Build: BUILD.BAT.  Run: CAPHELI.BAT, save HELIT.PNG, bring back
HELIT.VRM and HELIT.BEN.  The first start computes the landscape
(about 45 s) and saves it to HELIT.LND.

SCROLLT (hardware scroll test, Mode 15, Mode X 320x200)
-------------------------------------------------------
Scrolls a pre-encoded landscape with the VGA start address and pel
panning; only the new columns at the right edge are written.  The
status lines are a split screen and stay put.
Keys: F left-edge fix on/off, 1 2 4 speed in pixels per frame,
Space pause, Esc.  Args: V verify (writes SCROLLT.VRM), B benchmark
(writes SCROLLT.BEN), N start with the fix off.
Build: BUILD.BAT.  Run: CAPSCRL.BAT, save SCROLLT_ON.PNG and
SCROLLT_OFF.PNG, bring back SCROLLT.VRM and SCROLLT.BEN.
Look at: whether the picture scrolls smoothly at all (Mode X with CEG),
and with the fix off what the left screen edge shows: the preview
assumes the chip starts each scanline from black.

COPPER and WALKER (CEG showcase, Mode 15, 320x200)
-------------------------------------------------
COPPER: Amiga-style copper sky.  Every row ends with a 5-pixel palette
load that gives the sky its own 24-bit colour; three anti-aliased balls
blend against it.  Per frame only 552 bytes are rewritten.
Keys: B bars, V avoid data values 191..223 (press it if rows glitch),
Space pause, Esc.
WALKER: a figure walking over a CEG-blended landscape; each frame
repairs only the blend runs it touches.  Keys: F repair on/off,
Space pause, Esc.
Build: BUILD.BAT.  Run: CAPSHOW.BAT, save COPPER.PNG, WALKER_ON.PNG,
WALKER_OFF.PNG, bring back COPPER.VRM and WALKER.VRM.  Please note the
fps both demos show.

FRACTAL / RAYDEMO encoder v3 (CEGRASTR.INC, measured Mode D rules)
-----------------------------------------------------------------
Build: BUILD.BAT.  Run: CAPFRAY.BAT, save FRACTAL_V3.PNG and
RAYDEMO_V3.PNG, bring back FRACTAL.VRM and RAYDEMO.VRM.
Look at: the RAYDEMO sky (no sawtooth), the floor right of the balls
(no smears), FRACTAL's blue areas (no horizontal streaks).
Args: FRACTAL [A|I|D] [span], RAYDEMO [span] [D]; span = 2..32.

CEGTESTD (Mode D / Advanced-8 measurement at 320x200, mode 13h)
---------------------------------------------------------------
Build: BUILD.BAT.  Run: CAPTSTD.BAT, save CEGTESTD_3, _1, _2, _3B.PNG
as it prints, and bring back CEGTESTD.VRM.  Page 1 = EDP and palette
value range (6-bit or 8-bit), page 2 = which solids form the blend
pair, page 3 = CEG OFF calibration bars.  The Linux preview shows
the model assumed so far; only the real screen answers.

CEGTXTC (800x600 mono desktop, anti-aliased text, mode $58)
-----------------------------------------------------------
Files: CEGTXTC.PAS, CEGMODEC.INC, CEGOUTL.INC, CEGFONT.INC, CEGMODE.INC
Build: BUILD.BAT.  Run: CAPTXTC.BAT, save CEGTXTC_1C/1G/1A/2C/2G.PNG
Modes: C = CEG Mode C encoder, G = CEG off + 16 greys, A = 1-bit.
Look at: small text blackness in C vs G, title bar dither, icons,
window frame (should be exact black/white in all modes).

ACADCEG (AutoCAD R10 style, 640x480 mode 12h, rewritten)
--------------------------------------------------------
Files: ACADCEG.PAS, CEGMODE.INC, CEGMODEC.INC, CEGF8.INC  (no BGI needed)
Needs about 310 KB free conventional memory (shadow buffer).
Build: BUILD.BAT.  Run: CAPACAD.BAT, save the PNG names it prints.
Args: B = run benchmark, write ACADCEG.BEN, quit.
Keys: A = CEG on/off, L = light-linear/thin, + - zoom, arrows pan, [ ] twist, Home reset,
      B = benchmark (draw / encode / VRAM write, aliased vs CEG vs
      direct BGI-style pixel writes), R = regen, Esc = quit.
Please also note the REGEN time on the command line.

WIRE3D (Boing ball, 640x480 mode 12h) with IIT 3C87 F4X4 path
-------------------------------------------------------------
Files: WIRE3D.PAS, CEGMODE.INC, CEGMODEC.INC.  Needs GRAPH.TPU and
EGAVGA.BGI.  Build: BUILD.BAT.  Run: CAPWIRE.BAT and save the PNG
names it prints; bring back WBENCH2.TXT and WIRE3D.VRM.
New CEG lines (real coverage, one run per scanline, measured chip
rules) and assembler line drawing.
Vertex transform, key F: Q14 (integer, original), 387 (4x4 matrix,
hand-written 387 code), F4X4 (matrix in IIT banks 1+2, one F4X4 per
vertex).  T = benchmark on the status line (ms): transforms, matrix
set-up, drawing, copy to VRAM, 'd' = largest pixel difference
between 387 and F4X4 (should be 0).
Args: A = start without CEG, S = still ball (for captures),
B = benchmark only (WIRE3D.BEN), D = one still frame to WIRE3D.VRM,
N = skip the IIT test (if WIRE3D hangs at start on a non-IIT FPU).
