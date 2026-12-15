# What if… 1991? The Edsun CEG chip on a 386

*A vintage exploration: the anti-aliasing graphics chip of 1991, put to work
at last on the kind of PC it was made for.*

<table>
<tr>
<td><img src="captures/HELICEG_p5_load.png" width="280" alt="HELICEG loading screen"><br><sub><b>HELICEG</b>: a side-scrolling game in CEG Mode D, sky by palette animation</sub></td>
<td><img src="captures/FRACTAL_v3.png" width="280" alt="FRACTAL"><br><sub><b>FRACTAL</b>: Mandelbrot with ~5600 colour steps from 175 palette entries</sub></td>
<td><img src="captures/RAYDEMO_v3.png" width="280" alt="RAYDEMO"><br><sub><b>RAYDEMO</b>: ray-traced billiard balls, shading by blend codes</sub></td>
</tr>
<tr>
<td><img src="captures/COPPER_v1.png" width="280" alt="COPPER"><br><sub><b>COPPER</b>: Amiga-style copper bars behind anti-aliased balls</sub></td>
<td><img src="captures/WALKER_v1_ON.png" width="280" alt="WALKER"><br><sub><b>WALKER</b>: a sprite walking over a CEG background</sub></td>
<td><img src="captures/HELICEG_p5_game.png" width="280" alt="HELICEG game"><br><sub><b>HELICEG</b> in flight: Mode X hardware scrolling at 35 fps</sub></td>
</tr>
<tr>
<td><img src="captures/ACADCEG_CT.png" width="280" alt="ACADCEG"><br><sub><b>ACADCEG</b>: an AutoCAD R10 look-alike with CEG Mode C lines</sub></td>
<td><img src="captures/WIRE3D_v2_SC.png" width="280" alt="WIRE3D"><br><sub><b>WIRE3D</b>: the Boing ball as anti-aliased wireframe, 3C87 F4X4</sub></td>
<td><img src="captures/CEGWRITE_1.png" width="280" alt="CEGWRITE"><br><sub><b>CEGWRITE</b>: a 1991-style word processor with anti-aliased text</sub></td>
</tr>
</table>

<sub>All screens are captures of the real ADV7146 (VGA capture card); the
card shows colours brighter than a plain VGA, see
<a href="captures/README.md">captures/README.md</a>.</sub>

## The question

Picture a PC in 1991: a 386 at 25 MHz, a few megabytes of RAM, MS-DOS 5, a
VGA card. VGA shows 256 colours at a time, picked from 262 144; each pixel
on the screen is one byte, an index into that palette. Lines have
staircases, text has jagged edges, and a colour gradient shows bands. There
are no 3D cards and no GPUs yet: the CPU writes every pixel itself.

That year Edsun Laboratories offered a way out: **Continuous Edge Graphics
(CEG)**. The chip replaced the card's RAMDAC, the part that turns pixel
bytes into voltages for the monitor, and it read some byte values as
instructions: "mix the last two colours, 5/32 of the new one". From the
same 8-bit frame buffer it promised more than 700 000 colours and smooth
edges, for 15 to 60 dollars more per card. The German magazine c't
explained it in February 1991 in Achim Kalwa's article *"Alles paletti"*
(c't 2/91, p. 270; "All in the palette"). A few card makers built it in. Software hardly ever
used it, and within a couple of years it was forgotten.

So the question stayed open: **what could PC software have done with CEG in
1991, if somebody had written it?**

## How this project answers it

One of those chips, an Analog Devices ADV7146, still sits on the Paradise
VGA card of a UHER 386DX-25 from 1991. This project writes the software
that never got written, and runs it there:

- **1991 rules.** Turbo Pascal 6.0 (1990), MS-DOS 5.0, a 386DX-25 with an
  IIT 3C87 coprocessor, 512 KB of video memory, EMS for large data. Nothing
  that needs a later PC.
- **The chip as it is, not as the data sheet says.** Every rule the
  programs rely on was measured on the real card, with test pages and a
  capture card. Some of them differ from the documentation.
- **One source, two worlds.** The same Pascal code builds for DOS and, with
  Free Pascal, for Linux, where an emulation of the measured rules shows
  what the chip would display. The two builds are checked against each
  other byte for byte.
- **Modern tools stay off-line.** Python scripts make the fonts and test
  images; on the 386 only the Pascal programs run.

## The answer, in short

- **Pictures: yes, and impressively.** Fractals with about 5600 colour
  steps, ray tracing, landscapes, palette animation and a scrolling game at
  35 frames per second: nobody expected this from a home PC in 1991.
- **Lines: hardly.** The chip blends only horizontally and only between two
  colours, so CEG lines get wider rather than smoother.
- **Text: yes, even in a complete word processor.** CEGWRITE has hinted,
  anti-aliased fonts, images, spelling and laser printing. But black text
  on white looks just as good with a 16-grey palette ramp on any
  256-colour VGA. CEG only wins where many colour pairs meet, such as
  coloured text on highlighter colours.
- **Why it failed:** the software, not the chip. Every program needed its
  own encoder to turn pictures into blend codes, and before anybody wrote
  them, HiColor cards (32 768 colours, c't 2/92) solved the problem with
  more bits.

## What you can learn here

If you have only known GPUs and 32-bit colour, these programs show the
tricks of the time up close:

- indexed colour: palettes, and why 256 colours meant banded gradients;
- what a RAMDAC does, and how a chip can blend colours while the pixels
  stream to the monitor;
- anti-aliasing from first principles: pixel coverage, gamma, and why the
  eye sees steps;
- VGA programming: mode 13h, Mode X with hardware scrolling, bank-switched
  Super VGA, palette changes on every scanline ("copper" effects);
- living with 640 KB: 64 KB segments, overlays, EMS, run-length coding;
- measuring hardware instead of trusting its documentation.

The sections further down and the header of each program explain the
details.

## The exploration in four steps

The folders follow the project's path; each step asked one question:

| Folder | The question | Programs |
|---|---|---|
| [`1-START`](1-START) | Does the chip still work, and what did the 1991 article show? Kalwa's listings typed in, first demos in the emulation | `CEGDEMO` (menu and info screen), `CEGTEST`, `LINETEST`, `RAYTEST`, palette tests, `SVGADIAG` |
| [`2-LINES`](2-LINES) | How does the chip really blend, and can it smooth lines? | `CEGTESTC`/`CEGTESTD` (measurement pages), `MYSTIFY`, `WIRE3D`, `ACADCEG` |
| [`3-COLOUR`](3-COLOUR) | Can CEG turn a 256-colour card into a "high colour" card? | `FRACTAL`/`FRAC640`, `RAYDEMO`, `COPPER`, `WALKER`, `SCROLLT`, `HELIT`, `HELICEG` |
| [`4-TEXT`](4-TEXT) | Could a 1991 word processor have had smooth text? | `CEGTEXT`, `CEGTXTC`, `CEGTX640`, `CEGWRITE` (+ tests in `TST`) |
| [`COMMON`](COMMON) | (the CEG core all of them include) | `CEGMODE.INC` (modes, handshake, emulation), `CEGMODEC.INC`, `CEGRASTR.INC` (Mode C/D encoders), `CEGF8.INC` |

`captures/` holds the hardware screenshots, VRAM read-backs and benchmark
logs; `tools/` the capture and packaging scripts.

## Quick start

```sh
make                 # every program for Linux (Free Pascal + ptcgraph)
cd 3-COLOUR && ./FRACTAL
make dos             # the Turbo Pascal package for the 386, in dos/
```

On the 386: copy `dos/` over, run `BUILD.BAT` (or `BUILD 3` for one
milestone), then start each program in its own folder.

No 386 at hand? The Linux builds show what the chip would display, using
an emulation of its measured rules. DOSBox runs the DOS builds, but it
cannot show CEG colours: there the blend codes appear as plain palette
colours. Details:
[Building on Linux](#building-on-linux--wsl2),
[Building for DOS](#building-for-dos-with-turbo-pascal-60).

## First steps on the real chip (September 2026)

All three CEG operating modes have been confirmed
working on real hardware (ECS 386A / Intel 386DX-25 / IIT 3C87-25 / WD90C00-JK /
ADV7146KN50):

- `CEG_DEMO.EXE` (Kalwa's c't listing, box 8, Mode C; not included here) — both lines render correctly at 640×480:
  upper line shows standard Bresenham staircase aliasing; lower line is visibly
  smooth via CEG Mode C real-time anti-aliasing.
  Note: `BGIPath` must point to the directory containing `EGAVGA.BGI`.

- `EDP_DEMO.EXE` (Kalwa's c't listing, box 9, Mode D+EDP; not included here) — the three-hop `EDSUNCEG` handshake
  activates Mode D+EDP correctly; the EDP escape code `$BF` and mid-scanline RGB
  palette reload sequence produce the red→blue gradient as described in the article.

- `MYSTIFY.EXE` (Mode C, 800×600 SVGA) — Lissajous screensaver running at full
  WD90C00 native SVGA resolution (mode `$58`, 800×600×16). Direct VGA Set/Reset
  pixel writes (~50 cycles/pixel) give smooth animation. It was written before the
  chip was measured, and its CEG part does not do what it was meant to: earlier
  versions of this README said colour-to-colour blending was visible at every
  line intersection, but under the measured Mode C rules touching or crossing
  trails of solid pixels show themselves, and the blend codes MYSTIFY writes
  along shallow lines mix the line with the solids to their left (usually black).
  No capture of it was taken. Its "3C87 register banking" never switched a bank
  either (see below). `WIRE3D` and `ACADCEG` draw CEG lines the measured way.

---

## Reference hardware

The hardware on which this demo suite has been validated:

| Component | Part | Notes |
|---|---|---|
| Computer | ASI / UHER brand PC (Germany) | Baby AT form factor |
| Mainboard | ECS 386A | CS8230 chipset, no cache, 5× ISA 16-bit |
| CPU | Intel 386DX-25 MHz | No internal cache; DRAM ~1–2 wait states |
| FPU | IIT 3C87-25 | 387-compatible + proprietary extensions (see below) |
| VGA controller | Western Digital WD90C00-JK | Paradise SVGA; native 800×600×16 (mode $58) and 640×480×256 (mode $5F) |
| CEG RAM-DAC | Analog Devices ADV7146KN50 | K=PLCC-44, N=commercial temp, 50=50 MHz pixel clock |
| Video RAM | 512 KB DRAM | Enough for 800×600×16 (240 KB) and 640×480×256 (300 KB); 800×600×256 would fit but the chip cannot display it (see below) |
| BGI driver | `EGAVGA.BGI` | Covers modes up to 640×480; 800×600 accessed via direct BIOS |

### WD90C00 SVGA controller

The WD90C00 is an **SVGA chip**, not VGA-only as previously documented. It is Western
Digital's first SVGA design (successor to the Paradise PVGA1B) and natively supports
modes beyond 640×480 via proprietary INT 10h mode numbers:

| Mode | Resolution | Colours | VRAM needed | Notes |
|---|---|---|---|---|
| $58 | 800×600 | 16 (planar) | 240 KB | **Works on this card** |
| $5C | 1024×768 interlaced | 2/4 | — | On this BIOS not 800×600×256 (that is $5C on the WD90C11/3x only) |
| $5F | 640×480 | 256 | 300 KB | Works (25 MHz); bank switched, used by FRAC640 |
| $5D | 1024×768 | 16 | 192 KB | Requires 55+ MHz dot clock — exceeds ADV7146KN50 |

Mode `$58` is set via `INT 10h AH=0, AL=$58` — no VESA TSR required.  
For 800×600×16 (mode `$58`): no bank switching needed — 4 planes × 100 bytes/row ×
600 rows = 240 KB fits within the 64 KB VGA aperture per plane (60 KB/plane < 64 KB).

`MYSTIFY.EXE` uses mode `$58` with direct VGA Set/Reset pixel writes (stride = 100
bytes/row instead of 80). `EGAVGA.BGI` cannot drive mode `$58`; demos using the BGI
(ACADCEG, CEGDEMO) fall back to 640×480.

### ADV7146KN50 CEG RAM-DAC

The `KN50` suffix: K = PLCC-44 package, N = commercial temperature range (0–70°C),
50 = 50 MHz maximum pixel clock. At 800×600×56Hz the dot clock is ~36 MHz — within
the 50 MHz limit with comfortable margin. The chip is the bottleneck for 1024×768
(which requires ~65 MHz), not 800×600.

### IIT 3C87-25 coprocessor — proprietary extensions

Beyond standard Intel 387DX compatibility, the IIT 3C87 adds (encodings
from the IIT 3C87DX data sheet, instruction table p. 25):

**24 registers in 3 banks** (vs Intel's 8):
- `FSBP0` (`DB $DB,$E8`) — select bank 0 (the default after power-up)
- `FSBP1` (`DB $DB,$EB`) — select bank 1
- `FSBP2` (`DB $DB,$EA`) — select bank 2
- 6 clocks each.  (The data sheet's sample listing on p. 26 writes
  `0EBh` for fsb0 as well; that is a typo, the table says E8.)

**F4X4 matrix instruction** (`DB $DB,$F1`, 242 clocks):
- Multiplies a 4×4 matrix held in banks 1 and 2 by the vector in
  ST0–ST3 of bank 0 and leaves the result vector there
- Bank 1 holds A02 A12 A22 A32 A03 A13 A23 A33, bank 2 holds
  A00 A10 A20 A30 A01 A11 A21 A31, each pushed in that order (the
  data sheet's `_F4X4` listing); the matrix stays resident, so a
  stream of vertices costs 4 loads + F4X4 + 4 stores each

`WIRE3D.PAS` uses it: one matrix (spin × tilt × lean) per frame,
loaded once into banks 1/2, then all 96 sphere vertices through
F4X4.  Key `F` switches between the original integer transform, a
hand-written 387 path and F4X4; `T` (or arg `B`) benchmarks them and
cross-checks 387 against F4X4.  The chip is detected with the data
sheet's own test (1.0 in every register, F4X4 must give 4.0).

Measured on the 386DX-25 (µs per frame of 96 vertices): Q14 integer
44,938, 387 7,216, F4X4 3,907, of which 564 is the matrix set-up;
F4X4 matches the 387 path to 0 px.  Per vertex that is about 1,730
clocks for the 387 path against 870 for F4X4: F4X4 itself takes 242,
the rest is the CPU–FPU handover, about 70 clocks per FPU instruction
(24 instructions per vertex on the 387 path, 9 with F4X4).  The
transform is a small share of the frame, though: drawing the ball
took 0.3 s (aliased) to 0.5 s (CEG) with the original Pascal pixel
code, so F4X4 made no visible difference.  The drawing has since
been rewritten in assembler (see WIRE3D below).

**WIRE3D's CEG lines** were written before the chip was measured: they
doubled steep lines and used the blend codes in reverse order, so the
aliased mode looked better.  They now use real coverage, one run per
scanline and the measured "code + hidden solid" set-up.  The result
is smooth but softer and wider than 1-px aliased lines, line
junctions on one scanline fight over the single colour pair, and CEG
writes about three times as many pixels, so it costs frame rate: the
same trade-off as in ACADCEG.

Round 2 on the 386 (assembler drawing, µs per frame): clear + draw
aliased 115,952 (was 315,818), CEG 476,016; copy of the ball
rectangle to VRAM 70,617; transforms Q14 42,984, 387 5,176, F4X4
3,409.  A whole frame takes about 190 ms aliased (about 5 fps)
against about 550 ms with CEG; F4X4 saves 1.8 ms, about 1 % of an
aliased frame.  The VRAM read-back is byte-identical to the preview.
On the CRT the CEG ball is smooth but bold (lines 2-3 px wide); the
aliased ball is crisper, except that dark blue lines break into dots,
which CEG does make more visible.  Captures: `captures/WIRE3D_v2_*`.

**Correction:** earlier versions of this README, `MYSTIFY.PAS` and
`RAYDEMO.PAS` used `DB $DB,$E0/$E1/$E2` as FSBP0/1/2.  Those bytes are
FENI, FDISI and FNCLEX, which a 387 executes as no-ops (FNCLEX clears
exception flags), so the "banking" paths in MYSTIFY and RAYDEMO never
switched banks.  They are harmless but give no benefit.

**Note on software support**: The IIT extensions were rarely used in
commercial software.  Documented users of F4X4 are Schroff
Development's Silver Screen and Evolution Computing's Fast-CAD 3-D,
plus a special build of the TRNSFORM benchmark.  The Panacea AutoCAD
DLD driver (the primary CEG application) would have run in standard
387-compatible mode on this machine.

## Historical background

### The chip

The Edsun CEG-DSP-DAC is a drop-in replacement for the standard RAMDAC fitted to
virtually every ISA VGA card of the era (Brooktree BT471/476/478, INMOS 171/176,
ADV471/476/478).  It is pin-compatible with those parts so the swap requires no board
re-design.  The chip integrates two distinct components:

- **DAC** — the standard digital-to-analog converter that turns palette index bytes
  from VGA memory into the three analog voltages (R, G, B) sent to the monitor.
- **DSP** — a separate on-board digital signal processor that intercepts the pixel
  stream in real time and performs the anti-aliasing arithmetic before the DAC stage.
  The DSP reads blend-ratio cue bytes that software drivers write into the normal VGA
  frame buffer alongside the ordinary pixel data, then interpolates between two palette
  colours at up to 32 discrete steps per pixel — all without any CPU involvement.

First-generation parts (ADV7141 / ADV7146) run at **55 MHz**, supporting resolutions up
to 800×600 and 1024×768 interlaced.  The planned 66 MHz successor was to add
non-interlaced 1024×768.

Adding the Edsun chip to an existing VGA board cost OEMs between **$15 and $60**
versus $600–$4,000 for a dedicated true-colour workstation card with comparable colour
capability (PC Magazine, Feb 1991).

### Shipping products (early 1991)

Two products were the first to reach the market with the Edsun chip, both reviewed in
PC Magazine on February 12, 1991:

**Icon PhotoBoard** ($475)
- 16-bit ISA SVGA adapter
- Tseng Labs ET4000 VGA controller
- 1 MB dynamic video RAM (256 colours at SVGA resolutions)
- Edsun RAMDAC at 55 MHz
- Bundled CEG drivers: Lotus Symphony, Lotus 1-2-3 Release 2.x, and — most relevantly
  for this demo suite — a **CEG display list driver (DLD) for AutoCAD** supplied by
  **Panacea Computer Graphics Software**
- Windows 3.0 CEG driver announced for March 1, 1991

**Northgate SlimLine 386/33** ($3,349 as tested; advertised from $2,099)
- Small-footprint 386/33 MHz PC (15" × 15" × 4.25") with integrated Super VGA
- ATI Technologies 28800 VGA controller, 512 K video memory
- Edsun RAMDAC at 55 MHz
- Same CEG driver bundle as the Icon PhotoBoard
- 14-inch Panasonic multiscanning monitor included
- 40 MB IDE hard disk, dual high-density floppy drives, three 16-bit ISA slots

The PC Magazine reviewer's verdict on AutoCAD performance:

> *"video performance under AutoCAD was stunning, comparable to high-end proprietary
> systems.  At both VGA and 800-by-600 resolutions, arcs were smooth, and lines and
> edges were precise, making this $475 adapter a worthy competitor of dedicated graphics
> workstations."*

Other OEMs announced with Edsun product in the pipeline at the time of the review:
Epson, Ergo, Monolithic, Orchid Technologies, and Trident Systems.

### The AutoCAD driver

The CEG driver for AutoCAD was not written by Edsun but by **Panacea Computer Graphics
Software** and was described as a "display list driver (DLD)".  AutoCAD R10/R11 on DOS
used the ADI (Autodesk Device Interface) driver architecture; the Panacea DLD slotted
into that interface and replaced standard pixel-write calls with CEG-aware ones that
inserted blend-cue bytes into VGA memory alongside the entity pixels.  The 10–20 %
drawing performance overhead cited by Edsun came from this extra per-pixel cue
generation in the driver.

This demo suite (`ACADCEG.PAS`) recreates what that driver would have looked like from
the user's perspective — the same AutoCAD R10 screen chrome, the same mechanical
drawing content, and the same toggle between jagged and anti-aliased rendering —
without any surviving copy of the original Panacea DLD to reference.

---

## Source files

Each program is one `.PAS` file in its milestone folder; the shared
include files are in `COMMON/`.

**`COMMON/`**

| File | Purpose |
|---|---|
| `CEGMODE.INC` | Dual-mode CEG driver: the `EDSUNCEG` handshake and mode bytes, hardware port I/O, and the Linux emulation of the measured blend rules |
| `CEGMODEC.INC` | Mode C (4 bpp) line encoder, the measured pair rules |
| `CEGRASTR.INC` | Mode D row encoder (encoder v3): true-colour rows into solids and blend codes |
| `CEGF8.INC`, `MKF8.PY` | 8-px outline font for status lines and the AutoCAD look (made by `MKF8.PY`) |

**`1-START/`**

| File | Purpose |
|---|---|
| `CEGDEMO.PAS` | Info hub and launcher: 800×600 info screen, live CEG demos, menu (starts ACADCEG, MYSTIFY, FRACTAL in their folders) |
| `CEGTEST.PAS`, `LINETEST.PAS`, `RAYTEST.PAS` | First Mode D, line and ray-tracing tests |
| `DFLTPAL.PAS`, `PALTEST.PAS` | Palette checks on the real card (DOS) |
| `SVGADIAG.PAS`, `SVGA800.INC` | DOS: register dump and test grid for a video mode, register overrides (WD90C00 diagnosis) |
| `TESTCEG.PAS`, `BYTEORDER.PAS`, `GRTEST.PAS` | Linux only: checks of the emulation and of ptcgraph |

**`2-LINES/`**

| File | Purpose |
|---|---|
| `CEGTESTC.PAS`, `CEGTESTD.PAS` | Measurement pages for Mode C (800×600) and Mode D (320×200): blend tables, pair rules, calibration |
| `MYSTIFY.PAS` | Lissajous line screensaver, 800×600×16, Mode C (written before the chip was measured; see above) |
| `WIRE3D.PAS` | Boing ball wireframe, 640×480, CEG lines, IIT 3C87 F4X4 transform |
| `ACADCEG.PAS` | AutoCAD R10-style CAD demo: shaft support bracket, `A` toggles CEG |
| `CAP*.BAT` | DOS capture scripts (name the file to save, then run the program) |

**`3-COLOUR/`**

| File | Purpose |
|---|---|
| `FRACTAL.PAS` | Mandelbrot in Mode D; FRAC640 = the 640×480×256 build (`-dCEG_SVGA`) |
| `RAYDEMO.PAS` | Ray-traced billiard balls with shadows, a ramp per ball |
| `COPPER.PAS` | Amiga-style copper sky: per-row DPL palette reload, moving bars behind AA balls |
| `WALKER.PAS` | Adventure-style scene: walking sprite over a CEG background with local run repair |
| `SCROLLT.PAS` | Mode X hardware scroll test: pre-encoded landscape, left-edge fix, split-screen status |
| `HELIT.PAS` | Helicopter sprite over the hardware-scrolled CEG landscape (heli-rescue groundwork) |
| `HELICEG.PAS`, `HELISND.INC` | The heli-rescue port (GPL v2): game, loading screen, OPL2 music and Sound Blaster effects |
| `MKOPL.PY` | Converts VGM/VGZ tunes into HELICEG's `.OPL` files (the tunes are not included) |

**`4-TEXT/`**

| File | Purpose |
|---|---|
| `CEGTEXT.PAS`, `CEGFONT.INC`, `MKFONT.PY` | Outline text anti-aliasing in Mode D, 320×200 (DejaVu Sans outlines) |
| `CEGTXTC.PAS`, `CEGOUTL.INC` | Mono desktop at 800×600 in Mode C, anti-aliased text |
| `CEGTX640.PAS`, `CEGGLYPH.FNT` | Hinted anti-aliased text at 640×480×256: 16 colours, any pair per word, 32-step Mode D blends |
| `CEGWRITE.PAS` | Word processor at 640×480: hinted anti-aliased text in 4 styles × bold/italic × 16 colours, GIF and PGM images in grey, assembly inner loops |
| `CEGWBASE.PAS`, `CEGWDOC.PAS`, `CEGWDEF.INC` | CEGWRITE's screen, glyph sets and keys; its document, layout, pages and files (units: TP6 gives each unit a 64 KB code segment) |
| `CEGVID.PAS` | CEGWRITE's video unit: the CEG mode, row encoder and VRAM access |
| `CEGGIF.PAS` | CEGWRITE's GIF reader: LZW decoding row by row, colours as greys (unit) |
| `CEGOVR.PAS` | CEGWRITE's overlays: CEGMD, CEGPRN and CEGGIF loaded from `CEGWRITE.OVR` (unit, TP only) |
| `CEGMD.PAS` | CEGWRITE's document format, a Markdown subset (unit) |
| `CEGEMS.PAS` | LIM EMS for CEGWRITE: glyph sets and images in expanded memory (unit) |
| `CEGSTORE.PAS` | Two stacks in EMS 4.0 for the text before and after CEGWRITE's window (unit) |
| `CEGPRN.PAS` | CEGWRITE's printing: PCL 5, PostScript and Epson 9-pin; soft fonts, dithered raster images, LPT1 / NetWare capture (unit) |
| `CEGSPELL.PAS` | Spelling, hyphenation and thesaurus for CEGWRITE from OpenSpellGEOS files (`.DCT`, `.HYP`, `.THS`), read in place, leaves cached in EMS (unit) |
| `CEGWRITE.FNT`, `CEGWRITE.PCF` | CEGWRITE's screen glyphs and 300 dpi printer fonts |
| `MKGLYPH.PY` | Pre-renders hinted grey glyphs with FreeType into `CEGGLYPH.FNT` (and `CEGWRITE.FNT` with `wp`) |
| `MKPCL.PY` | Renders CEGWRITE's printer fonts (PCL soft fonts) into `CEGWRITE.PCF` |
| `MKIMAGE.PY`, `SPHERES.PGM` | Ray traces the greyscale sample image |
| `MKGIF.PY`, `MKBIG.PY` | Test GIFs, and a long Markdown test document (`BIG.MD`, 200 KB) |
| `SPTEST.PAS`, `SPTEST.PY` | Check CEGSPELL against a word list; the Python version reads the dictionary independently |
| `EMSTEST.PAS` | EMS check for the 386 |
| `TSTWRITE.BAT`, `TST/` | CEGWRITE's DOS test suite: key scripts (`.KEY`) and documents |
| `CEGWRITE-IDEAS.md` | Ideas for CEGWRITE as a "what if, 1991" word processor |

**`tools/`**: `mkdos.sh` (the DOS package, `make dos`), `runcapture.sh`
(capture a program's window, `make capture`), `mkvideo.sh`, and
`dos/BUILD.BAT` / `dos/README.TXT`, the top of the package.


---

## Building on Linux / WSL2

Requirements:
- Free Pascal 3.2+ (`fpc` package; `ptcgraph` and `ptccrt` are included)
- An X server visible on `DISPLAY=:0` (WSLg, VcXsrv, Xming, etc.)
- For the generated data only: Python 3 with fontTools and freetype-py

```sh
make            # all programs, each in its milestone folder
make CEGWRITE   # one program
```

`make` runs `fpc -O2 -Sg -Mtp -Fi../COMMON` inside the program's folder:
`-Mtp` selects Turbo Pascal mode (TP itself does not accept `{$MODE TP}`),
`-Fi` finds the shared include files.

### Running

Start each program in its own folder, where its data files are:

```sh
cd 1-START && ./CEGDEMO    # 800x600 info hub + launcher (1/2/3 = demos, Q = quit)
cd 2-LINES && ./ACADCEG    # AutoCAD R10 CAD demo (A = CEG, +/- zoom, [ ] twist, B = bench, Esc)
cd 3-COLOUR && ./FRACTAL   # Mandelbrot in Mode D
cd 4-TEXT && ./CEGWRITE    # the word processor (needs the dictionaries, see below)
```

The window matches the DOS mode of the program (320×200 to 800×600).


### ACADCEG — screen layout

Faithful AutoCAD Release 10 UI proportions (640×480 VGA, all text — no icons):

```
x 0–519   y  0–15   status bar: coordinate readout, LAYER, Ortho, Snap, MODEL
x 0–519   y 16–399  drawing viewport (black background)
x 520–639 y  0–399  right-side screen menu column (120 px = 15 char cells)
x 0–639   y 400–479 command prompt area (5 text rows)
```

The screen menu shows the authentic `AutoCAD` title, `* * * *` return-to-root item,
then all 16 root menu groups from `ACAD.MNU` (`BLOCKS  DIM:  DISPLAY  DRAW  EDIT
INQUIRY  LAYER:  MVIEW  PLOT  SETTINGS  SURFACES  UCS:  UTILITY  ASHADE  SAVE:`), with
`DRAW` highlighted as the active group.  Below a horizontal separator the `DRAW`
submenu is listed (`LINE:  ARC:  CIRCLE:  POINT:  PLINE:` …).  An `EDSUN CEG ON/OFF`
badge occupies the bottom of the column.

### ACADCEG — drawing content and how it works (rewritten 2026-12)

A **shaft support bracket** in section view: chamfered outline, Ø110 bore, 4×M8 holes
on a dashed bolt circle, CENTER-linetype centrelines, ANSI31 hatching clipped
to the material, dimensions with long shallow leaders, title block, dot grid
and crosshair.  Keys: `A` CEG on/off, `+`/`-` zoom, arrows pan, `[`/`]` twist
(DVIEW TWIST), `Home` reset, `B` benchmark, `R` regen.  Arguments
`ACADCEG [C|A] [Znnn] [Tnn] [D]` (e.g. `ACADCEG C Z140 T12`).

The first version wrote blend pixels in line-drawing order, which can't work on
the real chip: a Mode C code mixes the scanline's pair (A,B), and only solid
pixels to its left set that pair (a solid after a code is even hidden).  The
rewrite draws everything into a shadow buffer (colour + coverage per pixel,
Wu lines with floating-point endpoints on the 387), then encodes each scanline
left to right with a state machine that plans where the hidden pair-setting
solids go, and writes the row to the four planes.  The Linux preview runs an
exact model of the measured chip (`CEGMODEC.INC`).

What it shows, honestly:
- at default zoom (axis-aligned, exact 45° hatch) CEG and aliased are nearly the
  same; circles, leaders and any zoom/twist are where CEG smooths;
- each anti-aliased crossing costs about two faint (6 % light) pixels to reset
  the pair, and colour changes (cyan over green hatch) lose a pixel;
- dense hatching (spacing under ~4 px) leaves no room to reset the pair;
- the shadow buffer and encoder are a cost Edsun's "write-only" pitch left
  out: key `B` times draw / encode / VRAM write against plain aliased drawing.

---

### FRACTAL and RAYDEMO — CEG Mode D "high colour"

`FRACTAL.PAS` (smooth Mandelbrot) and `RAYDEMO.PAS` (ray-traced billiard
balls) use the chip's second capability: blending between palette colours
inside an image, in VGA mode 13h (320×200, Mode 15 = Advanced-8 + DPL).
Both share the row encoder in `CEGRASTR.INC`; each pixel is a fractional
position on a 175-entry palette ramp (entries 16–190).

**Encoder v3 (2026-12-07), built on the measured rules** (`CEGTESTD`, see
the `CEGMODE.INC` header):

- the blend pair is set by two touching solids, as in Mode C (not "first
  solid of the scanline", which the earlier encoder assumed);
- a solid followed by a code shows the previous colour;
- dynamic palette load (DPL) data and palette writes with CEG on are 8-bit.

Each run is written as `[P][Q]` + blend codes: two set-up pixels, both
showing P, then 32-step blends between P and Q.  P and Q are entries at most
two apart on one straight segment of the ramp.  The palette is written with
8-bit values after CEG is switched on.

The earlier encoder reloaded one palette entry per run (5 DPL pixels plus 1–2
latch pixels, all showing the previous colour), and sent the reload as 6-bit
values that the chip reads as 8-bit.  That caused the RAYDEMO sky sawtooth,
the 6-px smears to the right of the balls and FRACTAL's streaks.

**What the blends add.** The previews compute the error against the ideal
colour (mean of |R|,|G|,|B| in 8-bit units, default view):

| Demo | CEG v3 | nearest of 175 8-bit entries, no blends |
|---|---|---|
| FRACTAL | 0.64 | 0.76 |
| RAYDEMO | 0.36 | 0.69 |

With a dense 8-bit ramp the blends refine an already smooth picture: the
visible gain over the old version comes mostly from the corrected encoder and
the 8-bit palette, which a plain VGA DAC cannot store (6-bit).

**FRAC640** is FRACTAL at 640×480×256 (mode `$5F`, see below), built from the
same source with `CEG_SVGA` defined: `make FRAC640`, or on DOS
`tpc /DCEG_SVGA FRACTAL.PAS` followed by `ren FRACTAL.EXE FRAC640.EXE`. It
computes 5 times as many pixels as FRACTAL. Option `P` selects CEG mode 14
(pixel replication compensation) instead of 15, in case the card sends each
pixel to the DAC twice in this mode.

**Command line:** `FRACTAL [A|I|D|P] [span]`, `RAYDEMO [span] [D]`.  `D` writes
the encoded rows to `FRACTAL.VRM` / `RAYDEMO.VRM` and quits; `span` sets the
maximum P–Q distance (default 2).  FRACTAL keys: `+`/`-` zoom, `4 6 8 2` pan,
`A` VRAM audit, `I` ramp strip, `M`/`R` redraw, `Esc` quit.

### CEGTX640 — hinted anti-aliased text, 16 colours, 640×480

`CEGTX640.PAS` shows text in the 16 VGA colours (palette 0–15, written with
8-bit values while CEG is on) at 640×480×256, in mode `$5F` with the same bank
switching as FRAC640. Any colour can be text on any colour as background, and
the pair can change from word to word; each glyph edge blends between exactly
its pair in 32 steps.

**Glyphs.** `MKGLYPH.PY` has FreeType render DejaVu Sans and Sans Mono with the
fonts' own TrueType bytecode hinting, run by the classic v35 interpreter (x and
y, as a renderer of the time would), into `CEGGLYPH.FNT`. The font's `gasp`
table decides per size whether glyphs are grid-fitted and grey (DejaVu: grey
without hinting up to 8 px, grid-fitted grey above). The hints put stems on
whole pixels, so blend tones appear only where an outline really crosses a
pixel. Coverage is stored as 0–32, one step per blend code. Variants for
comparison (`H`): hinted per `gasp`, unhinted, and hinted black-and-white.

**Encoding.** Every run of covered pixels on a scanline gets two set-up pixels
in front of it, `[BG][FG]`. Under the measured Mode D rules both show the
background: `[BG]` follows a solid and shows itself, `[FG]` is followed by a code
and shows the previous output. They set A = BG and B = FG, so coverage k/32 is
code 224 − k (k = 32 gives code 192, pure FG; an empty pixel inside a run gives
223, 1/32 FG). Empty pixels outside runs are plain BG solids. The preview
simulates the chip per scanline and compares every pixel with the intended
blend: mean error 0.43 (8-bit units) over all pages and variants, nearly all of
it from the 1/32 tint of the edge pads below.

**What the hardware adds.** A 640×480 capture of the first version (black on
white, pixel-aligned with the preview) showed two effects the chip model lacks:

| White share of the code | 2/32 | 4/32 | 8/32 | 16/32 | 24/32 | 30/32 |
|---|---|---|---|---|---|---|
| A straight mix (0–255) | 16 | 32 | 64 | 128 | 191 | 239 |
| Captured (black 3, white 246) | 79 | 104 | 136 | 183 | 211 | 236 |

Partly covered pixels came out far too light, so text below 18 px looked grey.
CEGTX640 now picks for each coverage the code whose measured grey is nearest the
straight mix (`G` switches back to the nominal codes). The blend output also
responds slowly: within one pixel it follows a code change only about two thirds
of the way, between codes as well as from a solid to a code and back. A run's
first black pixel showed 133 and the pixel after its last one 130. So every run
now starts and ends with a pad, code 223 (31/32 background), which takes most
of that smear on a background pixel (`P` switches the pads off). A run
continues over up to three empty pixels with the same colour pair; a change of
pair needs two empty pixels, so the pair can still change at every word space.
The pads cannot remove the smear inside glyphs: the chip simply has a soft
horizontal response.

A second capture (each page with `G` and `P` toggled, compared pixel by pixel
with the encoded bytes) confirms both: on page 1, partly covered pixels were off
by 84 (0–255) with the nominal codes and by 10 with the curve; the text reached
53 % of its intended darkness, now 102 %. The first black pixel of a run showed
163, with the pads 12. Small sizes were broken before (`1` read as `l`, `the` as
`tre`) and are clean now down to 9 px.

**Pages:** 1 sizes 8–32 px with a paragraph, 2 all 16 colours on four
backgrounds plus a syntax-coloured listing and highlight boxes, 3 an 11 px word
4× and 1:1 in each variant.

**Command line:** `CEGTX640 [1-3] [H0|H1|H2] [G] [P] [X]` (`G`, `P`: nominal codes, no pads). `X` renders every page
and variant and quits: on DOS it prints the render times (`CEGTX640 X > T.TXT`),
in the preview the encoder check. Copy `CEGGLYPH.FNT` next to `CEGTX640.EXE`.

### CEGWRITE — a word processor with CEG text and greyscale images

`CEGWRITE.PAS` turns the CEGTX640 text into an editor. It runs at 640×480 in
256 colours, like CEGTX640. 800×600×256 doesn't work on this card: it doubles
pixels above 25 MHz.

**Text.** DejaVu Sans in four styles: normal 13 px, heading 1 24 px, heading 2
17 px, and Sans Mono 13 px. Each style comes in regular, bold, italic and bold
italic, and in all 16 VGA colours. With `SERIF` on the command line the normal
style uses DejaVu Serif 13 px in the same four cuts instead; headings, mono,
the bar and the dialogs stay Sans, and the printer gets Serif bitmaps too.
`python3 MKGLYPH.PY wp` pre-renders the 24 glyph sets (313 KB) into
`CEGWRITE.FNT`, hinted as in CEGTX640. Each set has
ASCII and 32 Latin-1 letters: ÄÖÜäöüß, éèêëàâçîïôûùñ ÉÀ áíóú Ç, § ° £ « ». The editor
loads a set when its style is first used. Encoding: one `[BG][FG] 223` set-up
before each run, a `223` pad after it, coverage through the measured code
curve. Text colour and background are kept per column, so a row splits into
segments of one colour pair (page, selection, highlights, coloured words);
runs never cross a segment boundary.

**Editing.** Word wrap; selection with Shift and the arrows, or Alt+M; cut,
copy and paste; F5–F8 set the style of a paragraph; Alt+B, Alt+I and Alt+C set
bold, italic and colour for the selection or for the next characters typed.
Alt+P highlights them, yellow, then green, then off.

**Highlights.** A highlight is a background colour per character, light
yellow or light green. Light cyan stays the selection's colour and light
grey is kept for table rows. Highlights take no memory per character: the
two highlight bits sit in the 16 style slots beside colour, underline and
strikethrough, so one document can use 16 combinations of the three. Drawing
costs the same as a selection, one more colour pair segment per highlight.
They show what CEG can do and a palette cannot: any of the 16 text colours
on either highlight, each with 32 blend steps, would need a palette ramp
per pair. A highlight starts 3 px before its first letter where page
background is there. Otherwise the CEG's set-up pixels for that letter
(`[BG][FG] 223`, left of its ink) would show as a stub of highlight on the
page. Printed, a highlight is a shaded box the height of the line, under
the text (PCL, PostScript and 9-pin): 10 % for yellow, 20 % for green.
Reveal Codes shows `[Mark]` … `[mark]`.
The single status bar is laid out like WordPerfect's. On the left are the
file name, F1 for help, then a message or the keys that fit the situation
(selection, mark mode, cursor on an image, plain typing), as many as fit.
On the right are the style being typed, line and column. The numbers have
fixed fields, so nothing moves while typing. F1 shows the keys.

More of WordPerfect 5.1 and Word 5: underline and strikethrough (Alt+U,
Alt+K); bullet and numbered lists in two levels (Alt+L, Tab and Shift+Tab);
quotes (Alt+Q); a rule (Alt+H); headings 3 to 6 (F7 again); tables as
rows of tab columns (Alt+T); real tabs to stops on a ruler; full
justification (Alt+J) with hyphenation (Shift+F8 Y); Reveal Codes (Alt+F3),
the codes of the line under the cursor in a band below the text; undo and
redo (Ctrl+Z, 200 steps); find and replace (Ctrl+F, G, R); a word count
(Ctrl+W); a thesaurus (Alt+F1). The mouse (INT 33h) places the cursor,
selects by dragging or with Shift+click, takes a word with a double click and
scrolls past the edges; its pointer is drawn into each row as solid pixels,
with the blend latches restored after it, so CEG decodes the rest of the row
as before. Accented letters are typed as usual (code page 850 or 437) and
kept as Latin-1.

**Pages.** The page is A4 at 75 dpi: on screen the white sheet is 620 px
wide, so one screen pixel is exactly 4 dots of a 300 dpi laser printer. The
12.5 pt body text is 13 px on screen and 52 dots on paper. Margins are
18.3 mm left and right (the text column stays 512 px) and 20 mm top and
bottom, which leaves 759 px for text on each page. Lines are never split.
Pagination runs after each change, from the page that changed until a page
starts where it did before. In the edit view a page break is a band of
desk between the two sheets (8 px), as WordPerfect's draft view drew a
dashed line, and the status bar shows the page (Pg). Shift+F8, WordPerfect's format key,
sets Letter paper, the margins in mm, a header line, page numbers (top or
bottom) and the tab stops; the whole document is laid out again.

**Print preview.** Shift+F7 (WordPerfect's print key) shows two A4 pages
side by side at half size. Each page is rendered row by row at screen size,
with black text from the same glyphs, and reduced 2:1 in linear light into
the grey ramp, so it needs no CEG encoding at all. Images are decoded from
their encoded rows. PgUp and PgDn turn the pages, P prints to LPT1, F prints
to a file (`DOC.PS`; a name ending `.PS` gives PostScript, `.PCL` PCL,
`.ESC` the 9-pin, any other the command line's choice), Esc returns.

**Printing.** Output is PostScript by default, or PCL 5 with `PCL` on the
command line, both for the HP LaserJet. On the 5MP the PostScript prints
look better: the printer makes its greys for coloured text and highlights
with its own halftone at 600 dpi, where PCL's shading patterns are
coarser. The PCL test page printed correctly on
a LaserJet 5MP behind a NetWare capture, with the left margin at the
expected 18 mm. `MKPCL.PY` renders DejaVu with FreeType at four times the screen
size, black and white and hinted, as PCL bitmap soft fonts (`CEGWRITE.PCF`,
16 sets, 535 KB, 8-bit with symbol set 0N, ISO Latin-1). A job downloads only the sets the document uses. Before
each glyph is sent, its delta X is set to the screen advance (1/64 px =
1/4 quarter dot), so the printer spaces every word exactly as the screen
does, and each word is placed at its screen position. Lines break and end
as on screen. Coloured text prints black, as in WordPerfect, or (Shift+F8 G)
as grey halftones from each colour's luminance: 90, 70, 45 or 30 %. Images are sent as
150 dpi raster graphics: each screen pixel becomes 2×2 dots, error diffused
(Floyd–Steinberg, serpentine) in linear light. The job starts with PJL
`ENTER LANGUAGE=PCL`, sets A4 portrait, no top margin and no perforation
skip, and ends with a reset. On DOS, LPT1 is opened through DOS in raw mode,
so a NetWare `CAPTURE` of LPT1 sees the job. At the end the NetWare shell is
asked to flush the capture (INT 21h AH=DFh), so the job is queued at once
rather than at the capture timeout; without NetWare, DOS ignores that call.
F in the preview writes the same bytes to a file, for `COPY /B DOC.PCL LPT1`
(with `PCL`; else `DOC.PS`).

**PostScript** (the default; `PS` on the command line, or a file name ending `.PS`): the
same job for the 5MP's PostScript side, entered by PJL. The same 300 dpi
glyphs become Type 3 fonts, one `imagemask` per glyph with the screen
advance as its width, so lines break and space as in PCL; images are
`imagemask` rows of the same dither; rules are `rectfill`. Ghostscript
renders the pages identical to the PCL ones.

**Epson 9-pin** (`9`, `9H`, `9D`, or a name ending `.ESC`), for the Seikosha
SP-1900: the page is drawn into a band of 8 × passes rows and sent as
`ESC *` bit images, 120 dpi across (240 with `9H`, the even and odd columns in
separate passes) and 216 down, three interleaved passes moved by `ESC J`
(`9D`: one pass, 72 dpi). Glyphs come from the same 300 dpi fonts, point
sampled; the ones used most stay in the heap. Images and grey text are
ordered-dithered.

**Spelling.** As in 1st Word Plus, a word that is not in the dictionary
beeps the moment it is finished (by a space, punctuation or Enter), and the
status bar names it. Unknown words also get a red wave under them. The word
the cursor is in is left alone while it is being typed. F10 goes
through the unknown words from the cursor on. Each one is selected, and the
bar offers up to eight corrections: 1–8 takes one, A adds the word to the
user's dictionary (`CEGWRITE.DIC`, plain text), I ignores it for the
session, Space skips it, Esc stops. Alt+S turns the marks and the beep off
and on. As in Word, words in capitals (EMS, NASA), words with digits
(386DX), parts of file names and addresses (`CEGWRITE.PAS`) and mono text
are not checked. A capitalised word matches a lower-case entry (The,
THE), but "london" does not match London.

**German and accents.** `S=DE_DE.DCT` checks German (127,540 words), with
its `.HYP` and `.THS`. The dictionaries use the GEOS character set (Mac
Roman, but for a few codes), so CEGSPELL converts at its edges, and its case
tables know the accented capitals (ÄPFEL matches Äpfel). Suggestions also try
ä ö ü ß for ae oe ue ss: Maedchen → Mädchen, Groesse → Größe, strasse →
Straße.

**Hyphenation** (Shift+F8 Y, saved as `hyphenate`) reads the `.HYP` file of
the same name in the same way: a word of 5 to 40 letters that does not fit
breaks at its last dictionary break that still fits with a hyphen. Justified
lines spread their spaces up to the cut. The **thesaurus** (Alt+F1) shows
the meanings of the word at the cursor from the `.THS` file, part of speech
and label first, and its synonyms in three columns; Enter puts the chosen
one in, with the word's capital.

The dictionary is an OpenSpellGEOS `.DCT` file (OLX1 format, from the
PC/GEOS spelling library): `EN_GB.DCT` holds 108,778 words in 790 sorted
1 KB leaves of front-coded keys, behind a sparse index of each leaf's first
key. CEGWRITE reads it in place, as the GEOS library does. The index keys stay
in the heap (about 7 KB), so each word needs one binary search and at most
one leaf. Four leaves are cached in the heap, and with EMS every leaf read
from disk is kept in EMS too (50 pages), so a leaf comes from disk only once.
The last 256 answers are kept, so repeated words cost nothing; scrolling
through the 74-check script asked the dictionary for 2,500 of 15,434 words.
Suggestions try every word one edit away, the usual slips first: two letters
swapped, a doubled letter, a wrong vowel, a neighbouring key (QWERTY and
QWERTZ), a missing letter, a missing space, one letter too many, then any
other letter. After those come the words two edits away among the
neighbouring leaves. The dictionary is not in this repository:
`make EN_GB.DCT` (or `EN_US.DCT`) takes it from an OpenSpellGEOS release
(`OPENSPELL=../OpenSpellGEOS`); its word lists keep their own licences (see
NOTICES.TXT there). `S=EN_US.DCT` picks another dictionary, and `S=` none.
`make EN_GB.HYP EN_GB.THS` (and `DE_DE.*`) fetch the others.

**Documents are Markdown.** F2 saves and F3 opens. A `.MD` name means
Markdown, any other name means plain text, and old `.CGW` files still
open. The subset written:

| CEGWRITE | Markdown |
|---|---|
| Heading 1 / 2 | `# …` / `## …` (headings are bold) |
| Normal paragraph | one line, a blank line between paragraphs; `&nbsp;` alone is an empty paragraph, and leading spaces are written as `&nbsp;` |
| Mono paragraph | lines of a ```` ``` ```` fence; mono with bold, italic or colour is written as a paragraph of `` `code` `` spans |
| Bold, italic, both | `**…**`, `*…*`, `***…***` |
| Colour | `<span style="color:#a80000">…</span>` (the VGA palette value) |
| Image | `![](PICTURE.GIF)`, `![](SPHERES.PGM)` (the file is only read, never written) |
| Underline, strikethrough | `<u>…</u>`, `~~…~~` |
| Highlight | `<mark>…</mark>` (yellow), `<mark style="background:#54ff54">…</mark>` (green); outside the other tags, so it goes on across changes of style. Read: any `background` colour, as the nearer of the two |
| Lists, quotes | `- `, `1. `, level 2 indented under the marker above; `> `, `> > ` |
| Rule, table | `---`; GFM rows `\| a \| b \|` with the `\| --- \|` line |
| Tab | `&#9;` |
| Page settings | `<!-- cegwrite: justify; hyphenate; greys; numbers=bottom; margins=… -->` on the first line |
| `\ ` `` ` `` `* _ [ ] < > &` | escaped with `\`, as are a leading `# - + =` and the `.` in a leading `1.` |

Other Markdown files open as well. Setext headings (`===`, `---`) and
`###` and deeper become heading 1 and 2. List items and quotes become
paragraphs with their markers. Links show their text. `__` and `_`
mean bold and italic. Entities (`&amp;` `&lt;` `&gt;` `&quot;` `&nbsp;`
`&#NN;`) are decoded. Colours may be any hex value or CSS name and are
mapped to the nearest VGA colour. Files are UTF-8: the Latin-1 letters with
glyphs are read and written as such; other dashes, quotes and ellipses
become ASCII. Plain text files are in code page 850, as DOS editors write
them.

The script command `[RT]` saves the document as `RT.MD`, opens it again
and compares every character, its style and the image names.
`4-TEXT/MD.KEY` types every kind of text, paragraph and escape into the
welcome page and checks three round trips (3 of 3 equal). The DOS and
preview copies of the saved file are byte-identical.

**Memory.** With an EMS driver (EMM386 or a memory board), all glyph
sets get one EMS handle (313 KB) and are read into it when first used.
No set crosses more than one page boundary. Physical pages 0–2 show a
48 KB window of the sets, and any set inside the window is used without
a call to the driver. The status bar's two sets and the body text come
first, so typing plain text maps no pages. CEGEMS also remembers what
each physical page holds and skips maps that are already there. With
EMM386 the program runs in V86 mode, so each INT 67h traps to EMM386's
ring 0 monitor, which rewrites page table entries and flushes the TLB. Their advance widths
(190 bytes a set) stay in the heap, so measuring text never maps EMS.
Each image gets its own handle, with rows laid out so that none crosses
a page, and is read row by row through physical page 3. With EMS an
image can be 512×400 and there are 8 image slots. Without EMS (or with
`E` on the command line) everything goes into the heap as before:
images up to 64,000 pixels, shrunk to fit. Handles are freed
at exit, even after a run-time error (`CEGEMS.PAS`). In DOSBox-X the
free heap grows from 226 to 326 KB.

Conventional memory is what limits the 386: with the NetWare shell, KEYB
and DISPLAY loaded it leaves 578,400 bytes for programs, 43 KB less than
DOSBox-X, so the DOS tests run after `Z:\DOS\LOADFIX -44`. CEGMD and CEGPRN
are TP overlays (`CEGOVR.PAS`): they share a 16 KB buffer instead of 28 KB of
code and come from `CEGWRITE.OVR` when called, which gives 8.6 KB of heap.
Neither calls the other, so loading a document or printing reads its unit
once. The GIF reader (`CEGGIF.PAS`) is a third overlay in the same buffer,
so its code costs no heap. The overlays come from disk, not EMS: `OvrInitEMS` would map pages into
the frame that CEGEMS keeps its own mappings in. When the heap is short the
Markdown reader takes smaller buffers.

Running out of heap is never fatal. Without EMS the glyph sets live in the
heap and the ones used longest ago are let go when another set or a work
buffer needs the room; they are read again from `CEGWRITE.FNT` when drawn.
Saving, the word count, the preview and printing check for their buffers
first and otherwise say "Not enough memory to ...", with the document left
as it was (a save that cannot get its buffers does not touch the old file).
An image that does not fit is left out with "Some images are missing", and
the rest of the document still opens. The print preview sizes its two page
bands to the tallest line on the pages shown, not to the tallest possible
line, which saves about 30 KB. At the 386's memory size every test also runs
without EMS (`E`) without a run-time error, and every Markdown round trip
stays equal. Without EMS the screen checks (incremental drawing against a
full redraw) still differ, even with memory to spare and in older builds
too: an open issue of the no-EMS mode, not of memory.

**Long documents.** The heap holds a window of about 24,000 characters and
2,200 lines. With an EMS 4.0 driver the text before and after the window
lies in EMS as segments of whole paragraphs, up to 8 KB each, on two
stacks, one before the window and one after it. This is how WordPerfect 5.1
kept only part of a long document in memory. A segment keeps its text, its
attributes and the heights of its lines. A segment before the window also
keeps the page and row its first line starts on, so lines in the window
know their page without the text before them being laid out again. As you
scroll, type or jump, `WinBalance` keeps 80 lines on both sides of the
view, the cursor and the selection. It moves segments in and out with the
driver's move-memory call (function 57h), which leaves the page mapping
alone (`CEGSTORE.PAS`). Each stack is a list of 64 KB handles, allocated
as it grows and freed as it shrinks, and no copy crosses the end of a
page. The first version grew one handle per stack with function 51h and
let copies cross page ends; under the 386's EMM386 (MS-DOS 5) the long
document came back scrambled, while DOSBox-X was fine. `EMSTEST.PAS`
checks each of these EMS calls on its own. Ctrl+Home and Ctrl+End, F10, the print preview and
printing walk the whole document. The preview and printing count the pages
after the window from the stored heights. Loading spills to EMS as it reads,
and saving writes the parts in order (`MdWritePart`). The `.CGW` format
(CGW3) holds the whole document too, and its images already encoded:
opening one needs no PGM files and skips the encoder, which takes about
11 s for the 320x200 `SPHERES.PGM` on the 386. Older CGW2 files, which
only name their images, still open. Ctrl+A on a long document applies
bold, italic, underline, strikethrough, a colour or a paragraph style
window by window, or deletes it all; cut and copy stay limited to the
window. Without EMS 4.0, with `E`, or with `W`, the two stacks go to two
swap files (`CEGWRITE.SW0`, `.SW1`) instead.

**Images.** F4 inserts a GIF (87a or 89a, interlaced or not; the first image
of the file) or an 8-bit binary PGM. A GIF's colours become their luminance
and its transparent colour white. `CEGGIF.PAS` decodes the LZW data row by
row with 16.6 KB of tables; an interlaced GIF is first unpacked into a
temporary file (`CEGWGIF.TMP` in `TEMP`, or the current directory, width ×
height bytes). The document only names the file, so a Markdown document
with GIFs, for a web page or a blog, comes back out with the same
references and the GIFs untouched. Palette entries 16–190
hold a grey ramp, and `CegEncodeRange` (CEGRASTR) writes each image row once,
at load time, as runs of two neighbouring ramp entries plus blend codes. Lines
then copy the cached rows. Images are at most the text width (512 pixels
at the default margins) and 400 rows, 64,000 pixels without EMS; a larger
file shrinks to fit as it loads, each pixel the mean of the source pixels
it covers, so a 640-pixel-wide GIF shows 512 wide. `MKIMAGE.PY` ray traces the sample
`SPHERES.PGM` (320×200). The card shows mid greys brighter than the preview,
so on DOS the ramp is bent by an exponent: 1.6 by default (it looked best on the 386's CRT), Alt+G cycles
1.0 / 1.3 / 1.6 / 2.0, and `G0`–`G3` on the command line picks one. Black,
white and the 16 text colours stay unchanged.

**Speed.**
- Only changed lines are drawn again, and nothing is drawn while more keys
  are waiting.
- Video memory is the bottleneck on the 386: writing a 640-byte row takes
  0.85 ms (`CEGWRITE B`, 2026-12-10), so a full screen costs about 0.4 s
  in writes alone, and reading back is as slow. Every row therefore goes
  through `PutRow`, which keeps a checksum of each 32-byte chunk of what
  the screen shows (38 KB) and writes only the chunks that changed.
  Moving the cursor rewrites a column; typing a character writes about
  3.6 KB instead of 24 KB. F9 repaints everything.
- Scrolling is done by the CRTC. The document area (rows 0–461) is a
  window into the 512 KB of VRAM: 819 rows of 640 bytes. The one status
  bar at the bottom is a split screen (line compare 461) and comes from
  VRAM rows 0–17, so it never moves. To scroll, the start
  address moves by the height of the lines that left (160 address units
  per row: mode 5Fh addresses doublewords). The rows that come into view
  are drawn beyond the old window first, and the new start takes effect
  at the next vertical retrace, so the lines appear all at once. The
  window can travel 339 rows (about 20 lines) in one direction. Past that
  it starts again with a full redraw (a "rebase"), with 64 rows of room
  behind it. Checksums are kept per VRAM row (modulo 462), so the rows
  that stay in view keep theirs. An earlier version scrolled by reading
  rows back from VRAM and took 786 ms per line on the 386.
- The status bar keeps its 18 encoded rows. When only Ln, Col, sel or
  the draw time change, just those fields are rendered, and they are
  encoded into their slots of the stored rows. Fields are at least 10 px
  apart, and the encoder carries no state across 5 empty pixels, so the
  result is byte for byte what a full encode gives. Only the span
  from the first changed slot to the last is encoded and checksummed,
  only rows that text has reached are touched, and the hints are not
  measured again while the name, style and situation stay the same.
- A line that is drawn only because part of it scrolled into view emits
  only those rows.
- Glyph coverage is added a whole glyph at a time. Overlapping glyphs may
  sum above 32; the code table covers every byte.
- Each band row remembers the span it covers, so empty rows and the empty
  ends of rows cost only the VRAM write.
- The run encoder (`EncodeSeg`), the glyph blit (`BlitGlyph`) and the
  segment scan (`FirstDiff`) are TP 6 BASM. Their Pascal versions are the
  reference (`R` on the command line).

Timings in ms: Pascal and assembly in DOSBox-X at a fixed 10,000 cycles,
and assembly on the 386. 386 run 1 wrote every row whole; run 2 wrote
only the changed chunks:

| Operation | Pascal, DOSBox | Asm, DOSBox | 386 run 1 | 386 run 2 | Asm, DOSBox, HW scroll |
|---|---|---|---|---|---|
| Full redraw | 682 | 209 | 753 | 863 | 280 |
| Typing a character | 74 | 19 | 77 | 58 | 25 |
| Scrolling by one line | — | 104 | 786 | 726 | 49 |

**Checks.** `CEGWRITE K=script` plays keys from a file, `D` dumps every encoded
row, and the script command `[V]` compares the screen with a full redraw
(checksums of the rows read back from VRAM). One script of 74 checks types,
selects, cuts and pastes, scrolls line by line and by page, inserts an image,
saves and reopens a document. A second script (`4-TEXT/SCROLL.KEY`, 73
checks) scrolls line by line through the whole document and back, pages,
types new lines at the bottom of the window and joins them again, and
jumps to both ends. It includes 5 rebases. Each check also compares the
CRTC start address read back from the card, and the status bar. All 74 pass in the preview and in DOSBox-X's
Paradise emulation. The DOS dumps (assembly and Pascal) and the preview's are
byte-identical, and so are the saved files. The script is `4-TEXT/TEST.KEY`; on the
386, `CEGWRITE K=TEST.KEY > VERIFY.TXT` runs the same 74 checks against the real
VRAM (it saves `T2.CGW`).

The page test (`4-TEXT/PAGES.KEY` with `4-TEXT/PAGES.MD`, 10 checks) opens a
3-page document. It turns the pages in the preview, prints to `DOC.PCL`, and
types across a page break so that lines move to the next page and back. The
preview screens and the PCL file are byte-identical between DOS and the
preview build. A small Python renderer of the PCL subset, which was not
committed, showed the pages as they should print.

The spelling test (`4-TEXT/SPELL.KEY` with `4-TEXT/SPELL.MD`, 6 checks) types a
wrong word (one beep), then F10 skips one word, ignores one, replaces one
from the list and adds one to `CEGWRITE.DIC`. It also switches the marks off
and on. The dumps are byte-identical between DOS (leaves in EMS) and the
preview (leaves from disk). `SPTEST EN_GB.DCT W.TXT [E]` prints the
verdict and the suggestions for a word list. Its output on DOS, with EMS and
without, is identical to that of the preview and of `SPTEST.PY`, which
reads the dictionary in Python.

The long-document test (`4-TEXT/BIG.KEY` with `BIG.MD`, written by
`make dos` from `MKBIG.PY`, 29
checks) opens a 200 KB document of 87 pages, about eight windows' worth.
It pages and scrolls through it, types in the middle and at the end,
jumps with Ctrl+Home and Ctrl+End, previews and prints all 87 pages,
runs F10 and makes a Markdown round trip of the whole document. Opening
and saving the unchanged file gives it back byte for byte. The dumps,
the saved file and `DOC.PCL` are byte-identical between DOS (EMS 4.0 in
DOSBox-X) and the preview build. The print file is also the same
whichever part of the document is in the window.

The accent test (`DE.MD`) types Latin-1 letters, saves Markdown and code
page 850 text and prints PCL, PostScript and 9-pin; a German test opens a
justified, hyphenated document with `S=DE_DE.DCT` and replaces a word from
the thesaurus. All runs are byte-identical between the preview and DOS,
the DOS runs under LOADFIX with the 386's memory.

**All tests on the 386: `4-TEXT/TSTWRITE.BAT`.** It runs all 37 test scripts
in one go, from the CEGWRITE directory. The scripts and documents are in
`4-TEXT/TST/`; `make dos` writes them into the package together with the
generated inputs (`MKGIF.PY` writes the three GIFs of `GIF.MD`: 256 greys
plain and interlaced, and 16 colours 640 wide with a transparent colour).
`HL.MD` tests highlights: Alt+P on a selection and while typing, undo and
redo, Reveal Codes, a round trip, PCL and PostScript. The tests run inside `TST` and print to files only. The report
`TST\TSTWRITE.TXT` starts with `MEM`, then has each run's checks, a
`FC /B` of the two RF print jobs (must be equal), and a summary of every
"x of y" line (x must equal y). The files it writes stay in `TST`, for
comparing with the preview's references on Linux. `TSTWRITE P` (PCL; or `PS`,
`9`, `9H`) runs no tests and prints the one-page `DE.MD` to LPT1, so a
real printout costs one sheet. The test runs pass `PCL`, so their print
files are PCL as before. `TSTWRITE F` (or `F PCL`) prints `SERIF.MD`
twice, the body text in Sans and then in Serif, to compare on paper; the
page prints colours as greys, with highlights and a red underline before
blue text, which must keep its own grey. In DOSBox-X under the 386's memory, all
37 runs pass and every written file is identical to the preview's. The
`[V]` checks (about 330 in all) checksum every screen row twice; with a
32-bit rotate per byte, which TP6 compiles to bit-by-bit shift loops,
that took about 24 s per check on the 386, two of the three hours the
first full run took. They now use the drawing's own assembly chunk sums:
in DOSBox-X the 73 checks of `T3` went from 57 s to under 4 s.

**Startup.** From the DOS prompt to the first page takes seconds on the
386. A text-mode splash shows each loading step (fonts, document store,
dictionary, mouse, video mode) with a bar. After the switch to 640x480,
the screen shows the empty page, and the status bar shows what is being
opened with a percentage, both for the document and for each image as it
is encoded. In DOSBox-X at about 386 speed, encoding `SPHERES.PGM` for the
welcome page takes most of the 4 s, and opening the 200 KB `BIG.MD` takes
about 30 s. `T` prints each step's time at exit (`CEGWRITE T > TIME.TXT`).

**Command line:** `CEGWRITE [file] [K=script] [S=dictionary] [SERIF] [PCL] [PS] [9] [9H] [9D] [W] [E] [G0-G3] [T] [B] [R] [D]`.
`SERIF` sets the body text in DejaVu Serif,
`PCL` prints PCL 5 instead of PostScript (`PS`, the default),
`9`/`9H`/`9D` the Epson 9-pin at 120, 240 or draft;
`W` puts a long document in swap files, `E` leaves EMS alone; `T` times the
startup; `B` prints the
timings, the free heap and the EMS use (`CEGWRITE B > BENCH.TXT`). Build with
`tpc /M CEGWRITE.PAS`: it compiles the units and writes `CEGWRITE.OVR` next to
`CEGWRITE.EXE`. Copy both with `CEGWRITE.FNT`, `CEGWRITE.PCF`, `SPHERES.PGM`
and `EN_GB.DCT` (with `.HYP` and `.THS` if wanted). The font files carry the
accented letters (`CGF2`, `CPF2`); older ones are refused.

### COPPER and WALKER — showcase scenes

`COPPER.PAS` ends every scanline with a 5-pixel DPL that gives the next row's
sky its own 8-bit colour; three copper bars sweep through it, and the
anti-aliased ball edges blend against the sky entry, so they stay smooth while
the bars pass behind them without rewriting a ball pixel.  A frame rewrites
only the DPL colour bytes of rows that changed.  Data bytes 191..223 inside a
DPL work on the hardware (key `V` avoids them anyway).

`WALKER.PAS` walks a 12x24 (2x scaled) figure over a pre-encoded landscape.
Because every blend run carries its own two set-up pixels, the figure's damage
stays local: inside its box transparent pixels take the nearest solid colour,
and the set-up pair of the run to its right is rewritten (precomputed per
row and x).  Key `F` switches the repair off to show the smears it prevents.
All sprite rows are composed before the retrace and written after it.

Speed on the 386 (`X B`, ms per frame, 14.29 ms = one 70 Hz frame):

| Version | COPPER | WALKER compose + VRAM |
|---|---|---|
| v1 (float maths per frame, per-pixel calls) | ~116 (8.6 fps) | ~99 (10.1 fps) |
| v2 (tables) | 12.4 | 21.1 + 2.8 |
| v3 (only changed rows, span compose with asm overlay) | 5.2 | 9.7 + 2.8 |
| v4 (incremental status line, precomputed edge repair) | 5.2 | 4.8 + 2.8 |

The 386 runs this code about 3x slower than DOSBox at 10,000 cycles.  v3 still
dropped frames: the full status-line redraw every 2 s and WALKER's
position-dependent edge repair.

**Command line:** `COPPER [B|D]`, `WALKER [B|D|S|T]` (`S`: span test file,
`T`: preview repair check).

### SCROLLT — hardware scrolling with CEG

Groundwork for a side-scrolling game (a port of heli-rescue).  Redrawing
320x200 over ISA takes 100+ ms, so the screen must scroll in hardware:
Mode X (mode 13h unchained, 128 bytes per plane row), the VGA start address
moves the window in 4-px steps and pel panning adds 1..3 px.  Each frame
writes only the new columns at the right edge; the status lines are a split
screen (line compare) and stay put.  The 960-px landscape is encoded once and
cached in `SCROLLT.LND` (rendering it takes ~43 s on the 386).

**Measured on the 386:** CEG decodes Mode X normally (69.8 fps, VRAM
read-back identical to the preview).  A scanline that starts with blend codes
blends from black: the chip clears its colour pair at the start of every
line.  So once a run's [P][Q] pair has scrolled off the left edge, the rest of
the run goes dark.  The fix: a per-row tracker of the chip state writes the
pair into the first two visible columns (368 bytes per frame).

| Speed | ms per frame on the 386 |
|---|---|
| 1 px | 4.6 |
| 2 px | 6.2 |
| 4 px | 9.2 |

**Command line:** `SCROLLT [B|V|N|R]` (benchmark, VRAM verify, fix off,
re-render).  Keys: `F` fix, `1 2 4` speed, `Space`, `Esc`.

### HELIT — a sprite over the scrolling landscape

A 24x12 helicopter (after heli-rescue's) flies over SCROLLT's landscape at
1 px per frame; arrow keys or W A S D through an INT 9 handler, autopilot after
5 s.  The landscape is encoded in 32-px blocks, so no blend run is longer than
32 px.  Each frame one buffer covers the old and the new box: background
(erases the old helicopter), the new helicopter, clear pixels as the nearest
solid of what the background showed, and the right-hand run's [A][B] pair
again where blend codes follow.  The chip state is simulated from the block
start (assembler).  In the preview check nothing outside the box changes
except the two set-up pixels right of it and sometimes the pixel left of it.

On the 386: ~70 fps, 9.9 ms per frame at 1 px (sprite buffer 2.5 ms, VRAM
write 2.3 ms).  Writing the helicopter takes longer than the vertical blank,
so the left-edge pair is written during the display period (harmless: the old
frame shows two solids of the new pair) and the helicopter row by row.
`HELIT [B|V|N|R]`.

---

### HELICEG — porting heli-rescue (phases 1 to 5)

`HELICEG.PAS` (GPL v2) ports the author's game
[heli-rescue](https://github.com/hastho/heli-rescue) to the 386 with CEG.
Phase 1 is the level and the camera:

- a 1600 × 184 px level built from heli-rescue's 27 terrain points, with base,
  helipad, trees, hills and mountains, all as smooth CEG gradients; encoded
  once and cached in `HELICEG.LND` (294,400 bytes);
- hardware scrolling in both directions with heli-rescue's camera rules (1 px
  per frame forward, 2 px in return mode, stop when landed, backtrack zone);
- four themes (summer, autumn, winter, volcanic) as pure palette swaps of the
  same encoded level.

Scrolling left adds a step the scroll tests never needed: the old left-edge
pair is still on screen and must get its original bytes back, and only after
the retrace (restoring it during the display left black streaks at the lower
left).  Each row tracks the colour pair of the run at the left edge
incrementally (assembler).  Preview arg `T` walks the camera over the whole
level and back at 1, 2 and 3 px steps: 0 wrong pixels at x = 2..318.

On the 386 (`HELICEG B`, p1e): 8.65 ms per frame forward, 11.56 ms in return
mode, 4.94 ms with the camera still, against 14.29 ms per 70 Hz frame.  70 fps
forward, 64–70 fps in return mode.  Captures: `captures/HELICEG_p1d_*`.

Phase 2 adds the sprites.  Guns and waiting civilians are drawn into the
level bytes with their repair (the original bytes are saved and put back when
they leave), so they scroll for free.  Everything that moves is a sprite: the
helicopter, bullets (a fan of 1 + passengers / 2), enemy bullets, bombs,
explosions and running civilians.  Per frame one rectangle per changed sprite
(old and new box, one column left, two right) is composed from the level
bytes and every sprite touching it, then repaired: clear sprite pixels get the
nearest solid colour, and after a sprite the run's pair is written again.
Preview arg `C` compares this incremental picture with a full composition
every frame: 0 wrong pixels over 2400 frames.

On the 386 a frame under full fire takes 19–25 ms, so the game shows a new
picture on every second retrace (35 fps) and scrolls 2 px per picture.  A
700 Hz timer runs the game logic at 70 steps per second whatever the frame
rate.  The compositor stays in readable Pascal with a few small assembler
loops; a full assembler rewrite would have reached 70 fps only with fewer
bullets.  Measured: 34.2 fps under constant full fire, 35.0 in normal play.

Phase 3 makes it the game: title, play, mission complete, game over and high
scores (top ten in `HELICEG.HI`), 3 hit points with blinking, 5 bombs, score,
return to base when all civilians are aboard, and heli-rescue's New Game+
ranks.  Screen text is drawn as sprite images through the same compositor.
The result screens dim the scene with a palette change only: every CEG blend
is mixed from palette colours, so all in-between shades dim with it.  Arg `G`
plays a scripted session through every screen; in the preview each of its
~1,900 pictures matches a full composition.

Phase 4 adds the sound (`HELISND.INC`).  `MKOPL.PY` turns a VGM/VGZ tune for
the YM3812 into a compact stream of register writes and waits; the 700 Hz game
timer plays it on the Sound Blaster's own FM chip (ports 388h/389h), at most 6
writes per tick so that one interrupt stays under 0.25 ms.  heli-rescue's
effects (shot, bomb, explosion, hit, pickup, victory jingle) are computed at
start from its formulas and played as 8-bit samples by DMA, one at a time by
priority.  Without a `BLASTER` variable the card is probed at 220h/240h, and a
DSP test interrupt finds the real IRQ line (on the author's card IRQ 5, not
the 7 that was assumed).  Preview arg `M` logs the music writes; they match
`MKOPL.PY --log` exactly.  The tunes and the `.OPL` files made from them are
not part of the repository.

What the sound shows about CEG for games: everything depends on doing the
left-edge work in the short time after the vertical retrace.  Any interrupt
there, here the music, makes it late and leaves streaks at the left edge.
Blocking interrupts for that millisecond removes most of them; a few remain
now and then.  A plain 256-colour game has no such window to hit: CEG's
anti-aliasing is paid for with timing that every other part of the program
(sound, keyboard, disk) has to respect.

Phase 5 is the polish.  A loading screen (title, helicopter, progress bar) is
one CEG picture that moves by palette changes alone: the sky cycles through
its colours, a glint runs down the title, and the rotor disc is encoded by
the angle around the hub on 40 palette entries, so two dark blades with a
trail turn through them while CEG blends between neighbouring entries.  The
picture is encoded once (19 s on the 386) and cached in `HELICEG.LDS`; from
there it is drawn in 0.8 s.  The first version computed its ~130 colours in
floating point: 18 ms per update on the 3C87, 50 times a second, so loading
took 3.8 s.  In 16-bit integers it is 7 ms (TP's LongInt division is a slow
runtime call, so 32-bit integers were slower still).  Screens fade in and
out, and 20 s on the title start a demo flown by the autopilot.

The 386 also showed that the card displays palette values far brighter than
a plain VGA, on the CRT as in the captures: about
1.22 × 255 × (v/255)^(1/2.2).  `CEGRASTR.INC` now passes every hardware
palette write through a table (`CegSetGamma`, unchanged by default, so the
other demos are not affected).  In HELICEG key `G` switches between off,
mild (the default) and full, kept in `HELICEG.GAM`; full matches the preview
colours within a few levels but loses detail in dark gradients.

## Building for DOS with Turbo Pascal 6.0

```sh
make dos
```

writes the package into `dos/`: every source with CRLF line ends in the
same milestone folders (8.3 names), `BUILD.BAT` and `README.TXT` on top,
and the generated test files CEGWRITE's `TSTWRITE.BAT` needs. Files the
386 wrote into `dos/` stay. Copy it to the 386 and run:

```dos
BUILD          rem everything, a .LOG per program in its folder
BUILD 3        rem only 3-COLOUR (1, 2, 3, 4)
```

`BUILD.BAT` calls `tpc /I..\COMMON` in each folder. The BGI programs
(CEGDEMO, LINETEST, RAYTEST, MYSTIFY, WIRE3D) need `GRAPH.TPU` on the unit
path (`TPC.CFG`) and `EGAVGA.BGI` in `C:\TP\BGI`. CEGWRITE needs the
OpenSpellGEOS dictionaries copied into `4-TEXT`.

Turbo Pascal does not define `FPC`, so `{$IFDEF FPC}` / `{$IFDEF FRONTLINUX}` blocks
are skipped and `{$DEFINE HARDWARE}` is active.  `CEGMODE.INC` writes the three-hop
`EDSUNCEG` handshake to ports `$03C7` / `$03C9` to activate the ADV714x chip, then
writes pixels and blend codes straight into VRAM.


### Hardware validation

Both original Kalwa listings have been confirmed on a real PC with an ADV714x.
Achim Kalwa's listings from c't 2/91 (boxes 8–10) are not included
(copyright Heise); type them in from the magazine to build them.
The reference captures are in `captures/kalwa/`.

**`CEG_DEMO.EXE`** (box 8, Mode C anti-aliasing)
- The upper line (standard `Line()`) shows the Bresenham staircase
- The lower line (`WriteHMix`) is visibly smooth — the ADV714x is interpolating
  between palette colours 7 (gray) and 0 (black) in real time per pixel
- `BGIPath` must point to the directory containing `EGAVGA.BGI`

**`EDP_DEMO.EXE`** (box 9, Mode D + EDP dynamic palette reload)
- Mode D+EDP activates correctly via the `EDSUNCEG` handshake
- EDP escape code `$BF` followed by R/G/B/address bytes in VRAM causes the
  ADV714x DSP to reload the palette entry mid-scanline at DAC output speed
- Produces a smooth red→blue gradient across the screen using a single
  palette entry — exactly as Kalwa described

### Required hardware

Any ISA VGA card whose RAMDAC has been replaced (or was shipped from the factory
replaced) with an Edsun CEG chip:

| Original RAMDAC | CEG replacement |
|---|---|
| BT471, INMOS 171, ADV471 | ADV7141 (55 MHz) |
| BT476, INMOS 176, ADV476, AV3775-50A | ADV7146 (55 MHz) |
| BT478, ADV478 | ADV7148 (55 MHz) |

Known shipping VGA cards / systems with CEG fitted from factory:

| Product | VGA controller | Notes |
|---|---|---|
| **Icon PhotoBoard** | Tseng Labs ET4000 | $475, 1 MB DRAM, ISA 16-bit |
| **Northgate SlimLine 386/33** | ATI 28800, 512 K | Integrated on 386/33 MHz motherboard |
| Schneider AG VGA-AT | (various) | Mentioned in c't 2/91 as shipping with CEG |

Modes used by these demos on the WD90C00 hardware:

| Mode | Hex | Resolution | Colours | CEG modes | How accessed |
|---|---|---|---|---|---|
| VGA hi | 12h | 640×480 | 16 | C | BGI `VGAHi` |
| VGA 256 | 13h | 320×200 | 256 | A, B, D, EDP | BIOS direct |
| WD90C00 SVGA | 58h | 800×600 | 16 | C | BIOS `INT 10h AL=$58` |
| WD90C00 SVGA | 5Fh | 640×480 | 256 | D | BIOS `INT 10h AL=$5F`, bank switched |

**800×600×256 does not work on this card.** The BIOS has no such mode: its mode
`$5C` sets 1024×768 interlaced with 2 or 4 colours (`$5C` = 800×600×256 is a
WD90C11/3x mode). A hand-built mode (`SVGA800.INC`: BIOS mode `$5F`, then mode
`$58`'s 36 MHz clock and 800×600 timing and an 800-byte line) gives a picture
with the right geometry, but on every line the pixels around one fixed horizontal
position are doubled and the rest of the line is shifted right. This is visible on
the CRT, not only in the capture. Mode `$5F`'s own register set with only the
clock raised shows the same fault at 36 MHz and at 28.3 MHz. Only 25 MHz is clean:
in 256 colours the WD90C00 cannot read one byte per pixel from video memory any
faster. `SVGADIAG` (register dump, test grid, register overrides such as
`SVGADIAG 800 C2E=02`) records the experiments.

The 300 KB frame of mode `$5F` is larger than the 64 KB window at A000h.
`CegVramOfs` in `CEGRASTR.INC` sets the WD90C00 bank register PR0A (GC index
`$09`, 4 KB steps, unlocked by writing `$05` to PR5 at GC index `$0F`) once per
row: the row then starts within the first 4 KB of the window and never reaches
its end. FRAC640 uses it.

---

## CEG operating modes (quick reference)

| Mode | Byte | Colours | Blend steps | Notes |
|---|---|---|---|---|
| None | 0 | 256 | — | standard VGA DAC, full speed |
| A | 1 | 16 | 16 | 8-bit pixel; old colour from preceding pixel |
| A+REP | 2 | 16 | 16 | REP: chip doubles each pixel (320×200 / low-res) |
| A+EDP | 3 | 15 | 16 | EDP: palette reloaded from VRAM stream |
| B | 5 | 16 | 8 | bit 4 of byte selects old/new colour explicitly |
| C | 9 | 8 | 8 | 4-bit pixel; works in all 16-colour VGA modes |
| D | 13 | 223 | 32 | 8-bit pixel; 792 096 simultaneous colours |
| D+EDP | 15 | 223 | 32 | full pseudo-truecolour via dynamic palette reload |

### Activation handshake (validated on real hardware)

The CEG chip is activated by writing the string `EDSUNCEG` followed by the mode byte
in three groups of three bytes to port `$03C9` (DAC data), with the DAC **read**
address register (`$03C7`) set to `$DE` before each group:

```pascal
Port[$03C7] := $DE;  Port[$03C9] := $43; { C }  Port[$03C9] := $45; { E }  Port[$03C9] := $47; { G }
Port[$03C7] := $DE;  Port[$03C9] := $45; { E }  Port[$03C9] := $44; { D }  Port[$03C9] := $53; { S }
Port[$03C7] := $DE;  Port[$03C9] := $55; { U }  Port[$03C9] := $4E; { N }  Port[$03C9] := mode_byte;
```

Using the **read** port (`$03C7`) rather than the normal write port (`$03C8`) is
intentional — it prevents accidental activation during normal palette programming.

Any write to palette register 191 (`$BF`) immediately disables CEG.

**Note on incorrect activation sequences circulating online:** Some sources describe
a different sequence using `$03C8`/`$03C6` and mode bytes like `$A5`/`$5A`.
This is **incorrect** — it does not match the Edsun ADV714x datasheet, the original
Kalwa c't 2/91 source code (box 10), or the validated hardware behaviour.
The three-hop `EDSUNCEG` handshake above is the only correct activation method.

### Mode D colour index layout (important — commonly mis-documented)

| Range | Meaning |
|---|---|
| 0–190 | Solid palette colours |
| 191 (`$BF`) | EDP escape code — triggers dynamic palette reload |
| 192–223 | Blend codes: `new_fraction = (224 – code) / 32` |
| 224–255 | Solid palette colours (continued) |

Some sources incorrectly state "0–223 = solid, 224–255 = blend codes". This is wrong.
The actual layout above comes directly from the c't 2/91 article (box 5) and has
been validated on real ADV7146KN50 hardware.

### Software blend formulas (from Kalwa c't 2/91)

- **Mode C** codes 8–15: `new_fraction = (46 – 2 × code) / 32`
  (code 8 ≈ 94 % new colour, code 15 = 50 %, 8 discrete steps)
- **Mode D** codes 192–223: `new_fraction = (224 – code) / 32`
  (code 192 = 100 % new, code 223 ≈ 3 % new, 32 discrete steps)

Performance note: the Panacea AutoCAD driver, and CEG drivers generally, added
approximately **10–20 % overhead** to graphics drawing throughput versus native VGA,
per Edsun Laboratories (PC Magazine, Feb 1991).  Compatibility mode (CEG disabled)
restores full speed.

---

## References

- Achim Kalwa, *"Alles paletti — Mehr als 700 000 Farben auf VGA-Karte mit CEG-Chip"*,
  ("All in the palette: more than 700 000 colours on a VGA card with the CEG chip"),
  c't 2/91, p. 270 — the primary technical reference (not included here: copyright Heise)
- Matthew J. Ross, *"Northgate, Icon Feature Edsun Continuous Edge Graphics"*,
  PC Magazine, February 12, 1991, pp. 189–190 — the only known period product review
  (not included here: copyright Ziff Davis)
- Analog Devices ADV7141 / ADV7146 / ADV7148 datasheets (not included here)
- Edsun Laboratories CEG-DSP-DAC application notes

## License

This repository is licensed under the GNU General Public License, version 2
(see `LICENSE`).  The articles and datasheets listed under References are not
part of it.
