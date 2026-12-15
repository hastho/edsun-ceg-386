# Hardware captures

Screens of the real Edsun ADV7146 in the UHER 386DX-25, grabbed with a
capture card (720x400 for 320x200 modes, 800x600 / 640x480 otherwise).
Read them as voltage-linear; the early sessions (CEGTEXT_1/2/3/A/C/R,
cegtest_p*, fractal, raydemo, paltest, dflt_palette) had the capture gain
too high, so light levels clip.  With CEG Mode C on, the picture sits
about 4 px further right (a DAC pipeline delay).

Names follow the command that produced them, e.g. `CEGTEXT_2C.png` is
`CEGTEXT 2 C`, `ACADCEG_CT.png` is `ACADCEG C Z140 T12`.

| Files | Program | Shows |
|---|---|---|
| `CEGTEXT_*` | CEGTEXT (Mode D, 320x200) | AA text: C = CEG, R = palette ramp, A = aliased |
| `CEGTESTC_*` | CEGTESTC (Mode C, 800x600) | blend table, pair rules, calibration (`_3B` after the off-switch fix) |
| `CEGTXTC_*` | CEGTXTC (800x600 mono) | C = CEG, G = 16 greys, A = 1-bit |
| `ACADCEG_*` | ACADCEG (Mode C, 640x480) | A = aliased, C = CEG; T = Z140 T12, 2 = Z200 T33; L = thin codes; B = benchmark rounds 1-3 (`ACADGEG_C.png`: early CEG capture, name as saved) |
| `WIRE3D_v1_CEG.png` | WIRE3D with the old CEG line code | doubled steep lines, dotted shallow lines |
| `WIRE3D_v2_SC/SA.png` | `WIRE3D S` / `WIRE3D A S` (still ball, asm drawing) | SC = new CEG lines (smooth, 2-3 px wide), SA = aliased |
| `WIRE3D_v2_T.png` | `WIRE3D`, key T | in-demo timing line (aliased) |
| `CEGTESTD_*` | CEGTESTD (Mode D, 320x200) | 1 = DPL / palette value range, 2 = pair rules, 3/3B = CEG OFF calibration |
| `FRACTAL_v3.png`, `RAYDEMO_v3.png` | `FRACTAL A`, `RAYDEMO` with encoder v3 | no sky sawtooth, no smears, AUDIT ok |
| `COPPER_v1.png` | COPPER (Mode D, 320x200) | per-row DPL sky, copper bars behind AA balls |
| `WALKER_v1_ON/OFF.png` | WALKER, key F | sprite over CEG background: ON = edge repair, OFF = smears right of the figure |
| `SCROLLT_v2_ON/OFF.png` | SCROLLT (Mode X hardware scroll), `SCROLLT` / `SCROLLT N` | ON = left-edge fix, OFF = rows starting with blend codes blend from black |
| `HELIT_v2.png` | HELIT (helicopter over Mode X scroll, autopilot) | v2: dark patch top left = left-edge fix written too late (fixed in v3) |
| `cegtest_p*`, `dflt_palette`, `paltest`, `fractal`, `raydemo` | earlier demos (Sep 2026) | old encoder: sawtooth, smears, streaks |
| `FRAC640_1.png` | `FRAC640` (Mode D, 640×480×256, mode 5Fh) | the Mandelbrot at full VGA resolution |
| `CEGTX640_P1.png` | CEGTX640, page 1 | hinted AA text, 8 to 32 px, with the measured code curve and pads |
| `CEGWRITE_1.png` | CEGWRITE (640×480) | the word processor's welcome document |
| `kalwa/` | Kalwa's c't 2/91 listings (Kasten 8, 9), typed in | `ceg_demo_ref`: Bresenham line above, CEG Mode C line below; `edp_demo_ref_raw`/`_edp`: EDP opcodes in VRAM, then the red→blue gradient from one palette entry |
| `photos/IMG_5430/5431.JPEG` | CEGTEXT pages 3 and 2 | phone photos of the CRT |
| `preview/cegtext.png` | CEGTEXT | Linux preview, not hardware |
| `preview/CEGTX640_before_after.png` | CEGTX640 | Linux preview: text before and after the measured code curve |

`vram/` holds VRAM read-backs written by the programs' `D` option on the
386, used for byte-for-byte checks against the preview:
`CEGTEXT_1C_HW_v1` (`CEGTEXT 1 C D`), `CEGTESTC_HW` (`CEGTESTC 1 D`),
`ACADCEG_HW_round1` (`ACADCEG C Z140 T12 D`, light-linear) and
`ACADCEG_HW_round3` (same view, thin codes) and `WIRE3D_HW_v2`
(`WIRE3D D`, still ball, new CEG lines; byte-identical to the preview).
`CEGTESTD_HW` (`CEGTESTD 1 D`, page 1 as written), `FRACTAL_HW_v3` and `RAYDEMO_HW_v3` (`FRACTAL D`, `RAYDEMO D`, encoder v3):
FRACTAL byte-identical to DOSBox and Linux; RAYDEMO differs from DOSBox
in 400 bytes (FPU rounding moves a few run boundaries by one pixel).

`bench/` holds benchmark text files written on the 386:
`WIRE3D_v1_BENCH_I.TXT` (IIT detected) and `_N` (387 paths only),
from WIRE3D with the original Pascal pixel code (µs per frame);
`WIRE3D_v2_BENCH.TXT` with the assembler drawing and the VRAM copy.
`COPPER_v4_BENCH.TXT`, `WALKER_v4_BENCH.TXT` (`COPPER B`, `WALKER B`, ms per
frame without retrace wait): COPPER 5.16, WALKER 4.83 compose + 2.75 VRAM,
against 14.29 ms per 70 Hz frame.

`vram/COPPER_HW_v1`, `vram/WALKER_HW_v1` (`COPPER D`, `WALKER D`, first
version): byte-identical to DOSBox.

`bench/SCROLLT_v2_BENCH.TXT` (`SCROLLT B`): 4.61 / 6.15 / 9.23 ms per frame at
1 / 2 / 4 px, full window load 176 ms.  `vram/SCROLLT_HW_v2` (`SCROLLT V`,
visible window after 500 frames at 2 px): byte-identical to the preview.

`bench/HELIT_v3_BENCH.TXT` (`HELIT B`): scroll only 4.94, scroll + helicopter
9.89 ms per frame at 1 px (sprite buffer 2.53, VRAM write 2.31), 11.53 at 2 px.
`vram/HELIT_HW_v2` (`HELIT V`, 500 frames autopilot): byte-identical to DOSBox
and to the preview with the same landscape file.

`HELICEG_p1d_S/A/W/V.png` (summer, autumn, winter, volcanic) and
`HELICEG_p1d_R.png` (return mode, still with the black left-edge streaks
fixed in p1e).  `bench/HELICEG_p1d_BENCH.TXT`, `bench/HELICEG_p1e_BENCH.TXT`
(`HELICEG B`): return mode 14.16 → 11.56 ms per frame.
`vram/HELICEG_HW_p1d` (`HELICEG V`, level computed on the 386): differs from
the preview in 23 bytes at mountain edges (IIT FPU rounding).

`HELICEG_p2b.png`: phase 2 in play at 35 fps (bomb, bullets, explosion, gun,
civilians).  `bench/HELICEG_p2_BENCH.TXT` (`HELICEG B`, full fire): 23.3 ms
forward, 25.2 ms return, 19.2 ms still, of which 13.2 ms composing.
`bench/HELICEG_p2b_FPS.TXT` (`HELICEG X`, 35 fps cap): 1400 pictures in
40.9 s = 34.2 fps under constant full fire, 70.1 logic steps per second.
`vram/HELICEG_HW_p2` (`HELICEG V`): the same 23 bytes as p1d differ from the
preview; all sprites, repairs and left edges match.

`HELICEG_p3_title/play/win/scores.png`: phase 3 on the 386 — title (colour
cycling through one palette entry), play with the HUD hearts (PC font
character 3) at 34.9 fps, mission complete over the dimmed scene, high scores.
`bench/HELICEG_p3_GCK.TXT` (`HELICEG G`, scripted session through every
screen), `bench/HELICEG_p3.HI` (the author's first ten games, best 2100,
rank 2 reached).  `vram/HELICEG_HW_p3`: the same 23 bytes as p1d/p2 differ.

`bench/HELICEG_p4_GCK.TXT` (`HELICEG G`, phase 4 with sound): the IRQ test
found the card on IRQ 5 (BLASTER said 7), 103 of 103 effects ended with their
interrupt; pictures 2 to 120 of a game take 20 timer ticks (35 fps) with a few
of 30.

`HELICEG_p5_load.png`: the phase 5 loading screen (brightness mild) while the
level loads.  `HELICEG_p5_demo.png`: the demo mode (before the brightness
correction).  `HELICEG_p5_game.png`: the evening theme with brightness mild.
`HELICEG_p5_bright_off/mild/full.png`: the title with the three settings of
key `G`; full matches the preview within a few levels.
`bench/HELICEG_p5_GCK_ENC.TXT` and `bench/HELICEG_p5_GCK.TXT` (`HELICEG G`,
integer palette): loading screen encoded in 19.0 s, read from `HELICEG.LDS`
in 0.80 s (0.15 s disk, 32 colour updates 0.23 s); demo started after 702
pictures on the title and ended by a key; 0 wrong pixels.
