# Smooth Lines Before GPUs — The Edsun CEG Chip, 1991

## A forgotten piece of PC graphics history, running live on original hardware

---

### What you are looking at

On the screen in front of you is a 386 PC from 1991 running AutoCAD-style drawings,
a bouncing-line screensaver, and a Mandelbrot set — all rendered with hardware
anti-aliasing. Not a modern GPU. Not a software trick. A single chip soldered onto a
VGA card, doing it all in real time at DAC output speed.

The chip is the **Analog Devices ADV7146** — the hardware implementation of Edsun
Laboratories' *Continuous Edge Graphics* (CEG) technology.

---

### The problem it solved

Standard VGA in 1991 was 640×480 pixels at 16 colours, or 320×200 at 256 colours.
Every diagonal line on screen was a staircase. Every font edge was a jagged step.
Workstations costing $20,000–$60,000 offered anti-aliasing as a selling point.

Edsun's answer was elegantly simple: **replace the RAMDAC**.

Every VGA card of the era contained a RAM Digital-to-Analog Converter — the chip
that turns pixel values from video memory into the three analogue voltages (red,
green, blue) sent to the monitor. The ADV7146 was pin-compatible with the standard
RAMDAC but added an on-board DSP that intercepted the pixel stream between the
video memory and the DAC output stage.

The DSP read special blend-ratio codes that software drivers had written into normal
VGA memory alongside the ordinary pixel data. From these codes it computed a
weighted average between two palette colours — in hardware, at pixel clock speed,
with no CPU involvement — and fed the blended result to the DAC. The result appeared
on the monitor as a smoothed edge.

Cost to a board manufacturer: **$15 to $60**. Cost of a comparable proprietary
workstation graphics card: **$600 to $4,000** (PC Magazine, February 12, 1991).

---

### This machine

| | |
|---|---|
| Computer | ASI / UHER brand PC, Germany, ~1991 |
| Mainboard | ECS 386A (CS8230 chipset) |
| Processor | Intel 386DX at 25 MHz — no internal cache |
| Maths coprocessor | IIT 3C87-25 — 387-compatible + proprietary extensions |
| VGA controller | Western Digital WD90C00-JK — Paradise SVGA |
| **CEG RAM-DAC** | **Analog Devices ADV7146KN50** |
| Video RAM | 512 KB |
| Display | Analogue VGA — 640×480 or 800×600 |

The WD90C00 is Western Digital's first SVGA chip. It supports 800×600 in 16 colours
via a proprietary BIOS call — no VESA driver needed, and the 240 KB framebuffer fits
within the card's 512 KB. The Mystify screensaver runs at this resolution.

The IIT 3C87 coprocessor adds 24 floating-point registers in three independently
addressable banks (the Intel 387 has eight). The Mystify demo uses a proprietary
bank-switching instruction — `FSBP1` / `FSBP2` — to keep Lissajous curve
intermediate values on-chip across trig calls, avoiding memory spills. This
instruction is a NOP on Intel hardware; it provides measurable speedup only on the
IIT chip.

---

### How CEG anti-aliasing works

The chip operates in several modes. The one used for line and geometry anti-aliasing
is **Advanced-4** (Mode C in the Edsun documentation):

- VGA video memory is used in 4-bit-per-pixel mode (16 colours, mode 12h).
- Pixel values **0–7** are solid palette colours as normal.
- Pixel values **8–15** are **blend codes** that the chip intercepts before the DAC.

When the chip's DSP encounters a blend code on a scanline, it computes:

```
Output = ( Color_B × Mix  +  Color_A × (31 − Mix)  +  16 ) / 31
```

where Color A is the background colour already present on that scanline, Color B is
the foreground line colour, and Mix is a 5-bit fraction derived from the blend code
(0 = 100% background, 31 = 100% foreground). The result drives the DAC directly.
The CPU never sees these intermediate values — they appear and vanish at analogue
output speed.

For a line drawn across a black background in cyan (palette colour 3), the driver
writes a sequence of blend codes whose Mix values correspond to the sub-pixel
distance of the geometric line centre from each pixel's grid square. The eye
perceives the result as a smooth, continuous line with no staircase edges.

The `LINETEST` demo on this machine shows this directly: on the left, a plain
Bresenham line with visible staircase steps; on the right, the same line with CEG
blend codes — smooth edges at every angle.

---

### The software it would have run in 1991

The primary commercial application for CEG was **AutoCAD**. The driver was written
not by Edsun but by **Panacea Computer Graphics Software** as an ADI display list
driver (DLD) for AutoCAD Release 10 and 11. Every diagonal line, arc, circle and
entity edge in the drawing was written with accompanying blend-ratio bytes. Drawing
performance dropped by approximately 10–20% versus native VGA; the improvement in
apparent resolution was dramatic.

The PC Magazine reviewer's verdict from February 12, 1991:

> *"Video performance under AutoCAD was stunning, comparable to high-end proprietary
> systems. At both VGA and 800-by-600 resolutions, arcs were smooth, and lines and
> edges were precise, making this $475 adapter a worthy competitor of dedicated
> graphics workstations."*

The **ACADCEG demo** on this machine recreates what that looked like: the authentic
AutoCAD Release 10 screen layout with status bar, drawing viewport, screen menu, and
command prompt. A mechanical shaft support bracket — chamfered corners, 32-segment
bore, bolt holes, section hatching, dimension annotations — is drawn in standard
Bresenham mode or with CEG anti-aliasing. Press `A` to toggle between them.

---

### The extended colour mode

CEG's second major capability is not anti-aliasing at all — it is **extended colour**.

In **Advanced-8** (Mode D), the chip uses 8-bit pixels. Values 0–190 and 224–255 are
solid palette colours; values 192–223 are blend codes with 32 interpolation steps.
This means the chip can interpolate between any two horizontally adjacent palette
entries in real time, producing up to **792,096 simultaneous colours** from a
standard 256-colour VGA frame buffer — with no increase in video memory and no
changes to VGA hardware beyond the RAMDAC swap.

A Targa image converter utility shipped with the Icon PhotoBoard that pre-processed
24-bit images, dithering them into CEG-compatible frame buffers. The result, shown on
a CEG-equipped monitor, closely approximated true-colour appearance.

The **FRACTAL demo** illustrates this with a Mandelbrot set (left half: hard palette
steps; right half: CEG colour interpolation smoothing every band boundary) and a
Phong-shaded raytraced scene with continuous specular highlights.

---

### A short-lived technology

Edsun Laboratories announced the 66 MHz second-generation chip for April 1991,
which would have added non-interlaced 1024×768 support. Multiple manufacturers had
announced or shipped CEG-equipped products: Icon, Northgate, Schneider, Epson, Ergo,
Monolithic Systems, Orchid Technologies, Trident Systems.

Then Windows took over.

Windows 3.1 (1992) and accelerated VGA cards — S3 911, Tseng ET4000, Cirrus Logic —
shifted the market toward 2D BitBlt acceleration rather than analogue anti-aliasing.
Anti-aliasing moved into software (font rendering, eventually GDI+), then into GPU
shader pipelines. The elegant hardware approach of intercepting the analogue DAC
output became irrelevant as displays went digital and resolutions climbed high enough
that staircase edges became invisible to the naked eye.

The ADV7146 and its siblings quietly disappeared from production. The Panacea AutoCAD
DLD driver is lost. The Edsun Laboratories software toolkit is lost. The only primary
sources remaining are a c't magazine article from June 1991 by Achim Kalwa
(*"Alles paletti"*), the PC Magazine preview by Matthew J. Ross (February 12, 1991),
and the Analog Devices ADV7141/7146/7148 datasheet.

---

### This demo suite

The software running on this machine was written from scratch in **Pascal** in 2026,
working from those three documents and from pixel-level analysis of hardware captures.

**Compiler:** Turbo Pascal 6.0 on DOS (this machine); Free Pascal 3.x on Linux for
development and verification.

**What had to be reverse-engineered from hardware captures:**

The CEG chip's pixel suppression behaviour was not documented anywhere. When the chip
encounters the first pixel of a new colour on a scanline, it suppresses that pixel
(outputting a dim blend instead) and records it as the new blend target. For diagonal
lines with a single pixel per scanline, this meant every pixel was suppressed and the
visible output drifted one pixel sideways. This was discovered by capturing the
hardware output of a test program (`RAYTEST`) that drew lines at every 10° angle and
analysing the result pixel by pixel in Python — 307,200 pixels, every channel, every
position. The fix (writing an additional pixel one step ahead on steep-angle
scanlines) was then validated against a further hardware capture.

The blend formula in the Kalwa article — which used a denominator of 32 and labelled
colours with the opposite naming convention from the datasheet — was cross-referenced
against the ADV7141 datasheet once it was obtained and OCR'd. The correct
formula (`B×Mix + A×(31−Mix) + 16) / 31`) has a rounding term absent from Kalwa's
version and uses a denominator of 31, not 32. Maximum error: approximately 3 colour
counts per channel — visually negligible but now implemented correctly in the
software emulator.

---

### Try it

| Demo | Key | What it shows |
|---|---|---|
| **ACADCEG** | `A` | Toggle CEG on/off — watch diagonal lines snap from jagged to smooth |
| **MYSTIFY** | — | Lissajous screensaver; CEG produces colour-to-colour blending where lines cross |
| **FRACTAL** | `S` | Switch between Mandelbrot and raytraced spheres; right half uses CEG colour blending |
| **LINETEST** | — | Diagnostic: aliased vs. CEG line at 9 angles side by side |
| **CEG_DEMO** | — | Original 1991 Kalwa listing (not included): one aliased line, one CEG anti-aliased line |

---

*Hardware: ECS 386A / Intel 386DX-25 / IIT 3C87-25 / WD90C00-JK / ADV7146KN50*
*Software: Turbo Pascal 6.0 — source available at github.com/[repository]*
