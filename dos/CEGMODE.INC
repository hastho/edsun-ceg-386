{===================================================================
  CEGMODE.INC  --  Edsun CEG-DSP-DAC Driver Include
                   ADV7141 / ADV7146 / ADV7148

  Purpose
  -------
  Drop-in RAMDAC replacement for ISA VGA cards.  The chip
  integrates a 256-entry colour lookup table, three 8-bit DACs and
  an on-board DSP that intercepts the VGA pixel stream and performs
  real-time anti-aliasing ("dejagging") by interpreting specially
  encoded pixel values in VRAM as blend commands.

  Historical context
  ------------------
  First shipping products (PC Magazine, February 12, 1991):
    Icon PhotoBoard     $475   Tseng ET4000  1 MB DRAM  55 MHz DAC
    Northgate SlimLine  $3349  ATI 28800    512 KB VRAM  55 MHz DAC
  AutoCAD driver: Panacea Computer Graphics Software (ADI display
  list driver, DLD).  Drawing overhead: ~10-20% per Edsun Labs.
  Validated hardware: ECS 386A / Intel 386DX-25 / IIT 3C87-25 /
  WD90C00-JK SVGA / ADV7146KN50 CEG RAM-DAC.

  Primary sources
  ---------------
  [DS]  ADV7141/ADV7146/ADV7148 Datasheet, Analog Devices, Rev.0
        (scanned, OCR'd September 2026 -- authoritative)
  [KW]  Achim Kalwa, "Alles paletti", c't 11/91 (Heise Verlag)
        Listings Kasten 8-10.  Note: Kalwa's colour naming convention
        for blend codes is INVERTED relative to the datasheet (see
        "Blend formula" section below).

  CEG encoding methods  [DS Table XV]
  ------------------------------------
  The datasheet defines three encoding methods and valid mode bytes:

    Method       Mode  DPL  PixRep  Description
    Basic-8         5   no    no    16 colours + 8 mixes, 8-bit pixel
    Basic-8         6   no   yes    + pixel replication compensation
    Advanced-4      9   no    no    8 colours + 8 mixes, 4-bit pixel
    Advanced-4     10   no   yes    + pixel replication compensation
    Advanced-4     11  yes   yes    + dynamic palette load + pix rep
    Advanced-8     13   no    no    223 colours + 32 mixes, 8-bit pixel
    Advanced-8     14   no   yes    + pixel replication compensation
    Advanced-8     15  yes    no    + dynamic palette load

  NOT IN DATASHEET: mode byte 1 (CEG_A below).  The Kalwa article
  lists CEG_A=1 but Table XV of [DS] contains no entry for mode 1.
  Using mode 1 on the ADV7141/7146/7148 may produce undefined
  behaviour.  CEG_A is retained here only for Kalwa listing
  compatibility; do not use it in new code.

  Blend formula  [DS p.2876, Table X, Table XI]
  ----------------------------------------------
  The chip computes, for each of R, G, B:

    Output = ( Color_B * Mix  +  Color_A * (31 - Mix)  +  16 ) / 31

  NOTE: this /31 form is used ONLY for the Advanced-4 (Mode C)
  emulation, which has not been re-measured.  Advanced-8 (Mode D)
  uses the /32 form below, confirmed on hardware 2026-12-06.

  where Mix is the 5-bit mix field (0..31), +16 is a rounding term
  (equivalent to rounding to nearest integer rather than truncating),
  and division is integer.

  Color A = the OLD colour already present in VRAM on that scanline.
  Color B = the NEW colour just written (the blend target).

  Advanced-4 (Mode C / 4-bit pixel) mix codes  [DS Table X]:
    Code  8:  Mix= 0  ->  31/31 Color A  +  0/31 Color B  (pure old)
    Code  9:  Mix= 4  ->  27/31 Color A  +  4/31 Color B
    Code 10:  Mix= 9  ->  22/31 Color A  +  9/31 Color B
    Code 11:  Mix=13  ->  18/31 Color A  + 13/31 Color B
    Code 12:  Mix=18  ->  13/31 Color A  + 18/31 Color B
    Code 13:  Mix=22  ->   9/31 Color A  + 22/31 Color B
    Code 14:  Mix=27  ->   4/31 Color A  + 27/31 Color B
    Code 15:  Mix=31  ->   0/31 Color A  + 31/31 Color B  (pure new)

  Mix field for code C in Advanced-4: Mix = (C - 8) * 31 / 7
  (rounded to nearest: 0, 4, 9, 13, 18, 22, 27, 31)

  Advanced-4 MEASURED on ADV7146 hardware 2026-12-06 (CEGTESTC,
  800x600 mode $58; supersedes the table above, which the Mode C
  emulation still uses):
    Mode C blends in LINEAR LIGHT (gamma ~2.5), per channel:
      Out = ( A^g * a  +  B^g * (1 - a) ) ^ (1/g),  g ~ 2.5
      a = A share in light = (2(C-8)+1)/16: code 8 = 1/16 A,
      code 15 = 15/16 A, odd sixteenths only; neither colour is
      reachable exactly with a code.  On a W/K pair code 8 is 6 %
      luminance (31 % voltage), code 15 is 94 % luminance.
      Evidence (CEGTESTC 21:15, linear capture calibrated by page 3):
      the mirrored W/K bands sum to 1.00 +- 0.03 only for g ~ 2.5
      (plain voltage mixing would sum to 1.3..1.5).
      Advanced-8 (Mode D) by contrast mixes plain voltages (CEGTEXT
      3C tracks the linear 3R palette ramp within a few units).
    Pair (A, B), per scanline, starting as (0, 0):
      solid S whose left neighbour is a solid T:  A := T, B := S
      solid S whose left neighbour is a code:     B := S  (A kept)
      code: no state change
    Display: a solid whose left neighbour is a code shows the
      previous pixel's output, not itself (a hidden latch).
      A solid after a solid shows itself.
    Consequence: a run of equal solids makes A = B (no blending);
    A only changes where two solids touch, so the row-start latch
    "x0 = W, x1 = K" fixes A for the whole row and hidden solids
    after codes switch B freely.

  Advanced-8 (Mode D / 8-bit pixel) mix codes  [DS Table XI]
  -- CONFIRMED on ADV7146 hardware 2026-12-06 (CEGTEXT_2C.png):
    Output = ( B * (224 - C)  +  A * (C - 192)  +  16 ) / 32
    Code 192:  32/32 Color B                  (pure new/latest)
    Code 208:  16/32 B + 16/32 A
    Code 223:   1/32 B + 31/32 A              (NOT pure A)
  Pure Color A cannot be produced by a blend code: every blend
  pixel carries at least 1/32 of B.  A colour that must be exact
  over large areas belongs in B (e.g. CEGTEXT: B = background).
  Measured: with A = background, every empty pixel on a dark
  background showed the 1/32 foreground tint.  The older /31
  emulation (Mix = 223 - C, code 223 = pure A) was replaced.
  CegModeDCode converts a B fraction to the nearest code.

  Advanced-8 (Mode 15 = D + DPL) MEASURED 2026-12-07 (CEGTESTD,
  320x200 mode 13h):
    Pair (A, B): the SAME rule as Mode C, not "A = first solid of
      the scanline" (which FRACTAL/RAYDEMO's encoder assumed):
        per scanline (A, B) start as (0, 0)
        solid S after a solid T:  A := T, B := S
        solid S after a code:     B := S  (A kept)
        code: no state change
      Evidence: runs R G W then codes blend W/W (all white); a
      single G then W blends G/W; after codes, R G then codes
      blends R/G; R G Bl blends G/Bl; a lone G after codes keeps A.
    Display: a solid whose RIGHT neighbour is a code shows the
      previous pixel's output (hidden latch); a solid followed by
      a solid shows itself, also right after codes (R at x 160 in
      band 7 is visible, the G after it is not).
    So a run needs only two set-up pixels, no DPL: [lo][hi] codes
      -> lo shows lo, hi shows lo too, then codes blend lo/hi.
    DPL data bytes are 8-bit (0..255), not 6-bit: 6-bit data gives
      1/4 voltage (the RAYDEMO sky sawtooth).  The 5 DPL pixels
      show the previous pixel's colour.
    A DAC entry written through $3C8/$3C9 while CEG is on also takes
      8-bit values: with CEG on the palette is 24-bit.

  Kalwa naming discrepancy [KW vs DS]:
    Kalwa calls the LINE colour "new" and the BACKGROUND "old".
    The datasheet calls the same line colour Color A (= old, already
    in VRAM from a prior write) and the background Color B (= new,
    the context pixel just before the line pixel on the scanline).
    Kalwa's formula  "new fraction = (46 - 2*code) / 32"  gives the
    fraction of his "new" (= line / Color A in DS terms).
    The directions agree; the denominators differ (32 vs 31), causing
    a maximum blend error of ~3% -- visually negligible.
    This include uses the datasheet formula (/31, +16 rounding) in
    the emulation path for accuracy.

  CEG Mode C scanline suppression  (confirmed: raytest4.bmp)
  -----------------------------------------------------------
  The ADV7146 processes VRAM left-to-right during each display scan.
  On each scanline the FIRST pixel of a new colour is SUPPRESSED:
  the chip records it as the new Color B and outputs a dim blend
  in its place.  The visible blend transition appears at the NEXT
  pixel position (X+1).  For Y-dominant Bresenham lines (one pixel
  per scanline), the draw path must write an extra Color pixel at
  X+SX on each new scanline to force the chip to emit the blend at
  the intended position.  See DrawCegLine in MYSTIFY/LINETEST/RAYTEST.

  Key sequence  [DS Table XIV, Appendix A]
  -----------------------------------------
  Activation: three groups of three palette data bytes, each
  preceded by writing address 222 ($DE) to port $03C7h:
    Group 1: $43 $45 $47  ('C' 'E' 'G')
    Group 2: $45 $44 $53  ('E' 'D' 'S')
    Group 3: $55 $4E Mode ('U' 'N' <mode>)
  Full sequence spells "CEGEDSUN" + mode byte.

  Deactivation:
    [DS]: write 223 ($DF) to port $03C8h (write addr), then 0 to $03C9h.
    [KW]: write 191 ($BF) to port $03C7h (read  addr), then 0 to $03C9h.
    Both work on validated hardware (ADV7146KN50).  This code uses the
    Kalwa sequence ($BF / $03C7h) since it is hardware-validated here.
    The discrepancy may indicate that multiple reserved palette locations
    trigger the CEG disable on the ADV7146.

  Compiler targets
  ----------------
  FPC defined  ->  EMULATION:  software blend via ptcgraph, 24-bit RGB
  FPC absent   ->  HARDWARE:   direct port I/O to the ADV714x chip
===================================================================}

{$IFDEF FPC}
  {$DEFINE EMULATION}
{$ELSE}
  {$DEFINE HARDWARE}
{$ENDIF}

{ CEG_INTF: only the declarations and the headings (a unit's
  interface, see CEGVID.PAS); CEG_IMPL: only the code (its
  implementation); neither: everything, as a plain include }
{$IFNDEF CEG_IMPL}
CONST
  { ── CEG disable ── }
  NO_CEG  = 0;    { standard VGA DAC, full speed, no blending             }

  { ── Valid mode bytes per ADV7141/7146/7148 datasheet Table XV ── }
  CEG_B   = 5;    { Basic-8,    8-bit pixel, 16 colours + 8 mixes         }
                  { (Kalwa calls this CEG_B; DS: Basic-8, no DPL/rep)     }
  CEG_C   = 9;    { Advanced-4, 4-bit pixel,  8 colours + 8 mixes  [DS]  }
  CEG_D   = 13;   { Advanced-8, 8-bit pixel, 223 colours + 32 mixes [DS] }

  { ── NOT IN DATASHEET -- Kalwa article only ── }
  CEG_A   = 1;    { [KW] only -- mode 1 absent from DS Table XV.          }
                  { May produce undefined behaviour on ADV7141/7146/7148. }
                  { Retained solely for compatibility with Kalwa listings. }

  { ── Attribute add-ons (OR into mode byte) ── }
  EDP_OFF = 0;    { Dynamic Palette Load OFF (default)                     }
  REP_OFF = 0;    { Pixel Replication Compensation OFF (default)           }
  EDP_ON  = 2;    { Dynamic Palette Load ON  [DS: DPL attribute]          }
  REP_ON  = 1;    { Pixel Replication Compensation ON  [DS: PixRep attr]  }

  { ── Aliases matching Kalwa article (c't 11/91 Kasten 10) ──
    CEG_DEMO.PAS and EDP_DEMO.PAS use bare EDP and REP constants.       }
  EDP     = 2;
  REP     = 1;

  { Standard VGA 16-colour palette, 8-bit per channel (0..255).
    Source: BIOS default palette for modes 0Dh, 0Eh, 10h, 12h:
    6-bit levels 00/15/2A/3F = 0/84/168/255 in 8 bits.
      0 black      1 blue          2 green        3 cyan
      4 red        5 magenta       6 brown        7 light gray
      8 dark gray  9 light blue   10 light green 11 light cyan
     12 light red 13 light magenta 14 yellow     15 white
    (Until 2026-12-09 brown and 9..14 were wrong here, e.g. light
    green was 0,0,255; SetVgaPalette also sent these 8-bit values
    unshifted to the 6-bit DAC, so 168 became 40, not 42.)
    Used by SetVgaPalette and by the emulation path. }
  VGA_PAL_R : ARRAY[0..15] OF Byte = (
      0,   0,   0,   0, 168, 168, 168, 168,
     84,  84,  84,  84, 255, 255, 255, 255
  );
  VGA_PAL_G : ARRAY[0..15] OF Byte = (
      0,   0, 168, 168,   0,   0,  84, 168,
     84,  84, 255, 255,  84,  84, 255, 255
  );
  VGA_PAL_B : ARRAY[0..15] OF Byte = (
      0, 168,   0, 168,   0, 168,   0, 168,
     84, 255,  84, 255,  84, 255,  84, 255
  );

VAR
  CegActive   : Byte;   { currently active mode byte (0 = NO_CEG)      }
  CegOldColor : Byte;   { Color A: "old" colour (background, in VRAM)  }
  CegNewColor : Byte;   { Color B: "new" colour (foreground, just set) }

  { ── Emulation-only: virtual 256-entry palette + true-colour flag ──
    The ADV7146 DAC computes blends from its 256-entry CLUT at the
    display output, producing more visible colours than the 256-entry
    palette can hold.  An 8bpp indexed ptcgraph mode cannot emulate
    this (256 colours is a hard ceiling).  Instead the emulation path
    runs in a 32bpp DirectColor ptcgraph mode and mirrors the DAC's
    CLUT in these arrays; CegSetPixel computes the blend formula in
    software and emits packed 0xRRGGBB pixels.

    CegPalInit is set by CegEnsurePalInit (called lazily on first
    CegSetPixel / CegSetPalette).  CegTrueColor reflects the active
    ptcgraph mode: TRUE for 32bpp DirectColor (GetMaxColor > 256),
    FALSE for 8bpp indexed (solids pass through as palette indices,
    blends fall back to a dim low-byte approximation).             }
  CegPalR      : ARRAY[0..255] OF Byte;
  CegPalG      : ARRAY[0..255] OF Byte;
  CegPalB      : ARRAY[0..255] OF Byte;
  CegPalInit   : Boolean;
  CegTrueColor : Boolean;

  { ── 6-bit DAC mirror of CegPalR/G/B ──
     The ADV7146 DAC is 6-bit.  CegSetPalette stores 8-bit values in
     CegPalR/G/B (for the emulation's blend math) and the 6-bit
     right-shifted values here.  CegEdpReload reads these to emit
     the 5-pixel EDP sequence ($BF, R6, G6, B6, idx) that the chip
     consumes to reload a CLUT entry mid-scanline.  On the emulation
     path the EDP state machine (CegEdpState) uses these same 6-bit
     values to update CegPalR/G/B when an EDP sequence is written. }
  CegPalR6     : ARRAY[0..255] OF Byte;
  CegPalG6     : ARRAY[0..255] OF Byte;
  CegPalB6     : ARRAY[0..255] OF Byte;

  { ── EDP (DPL) emulation state ──
     CegEdpState = 0: idle (no EDP sequence in progress)
                 = 4: expecting R6 (after $BF written)
                 = 3: expecting G6
                 = 2: expecting B6
                 = 1: expecting index (trigger reload on store)
     Only active when CegActive includes EDP_ON (Mode 15 = CEG_D+EDP).
     On the hardware path the chip handles EDP internally; these
     variables are used only by the emulation path in CegSetPixel. }
  CegEdpState  : Integer;
  CegEdpR6     : Byte;
  CegEdpG6     : Byte;
  CegEdpB6     : Byte;
  CegEdpIdx    : Byte;

{---------------------------------------------------------------
  SetCegMode  --  Activate or deactivate a CEG operating mode

  Activation key sequence  [DS Table XIV, Appendix A]:
    Three hops; each hop writes address 222 ($DE) to port $03C7h
    (read address register), then three data bytes to $03C9h.
    The 8 data bytes spell "CEGEDSUN" followed by the mode byte.
    The sequence must not be interrupted by any other palette access.

  Deactivation:
    This code uses the Kalwa method: write $BF (191) to port $03C7h
    then $00 to $03C9h.  Hardware-validated on ADV7146KN50.
    The datasheet specifies writing address 223 ($DF) to $03C8h then
    $00 to $03C9h; both sequences disable CEG on the test hardware.
    See header "Deactivation" for full discussion.

  Mode byte: use CEG_B, CEG_C, CEG_D (+ optional EDP_ON / REP_ON).
  CEG_A = 1 is NOT in the datasheet mode table -- avoid in new code.
  Pass NO_CEG (0) to return to standard VGA DAC compatibility mode.
---------------------------------------------------------------}
{$ENDIF}
{$IFDEF CEG_INTF}
PROCEDURE SetCegMode(Mode : Byte);
PROCEDURE SetVgaPalette;
{$IFNDEF BIOSGRAF_INC}
PROCEDURE SetVideoMode(Mode : Byte);
{$ENDIF}
FUNCTION CegPackColor(R, G, B : Byte) : LongInt;
PROCEDURE CegEnsurePalInit;
PROCEDURE RawSetPixel(X, Y : Word; Color : Byte);
PROCEDURE CegSetPixel(X, Y : Integer; ColorIdx : Byte);
FUNCTION CegModeDCode(Ratio : Double) : Integer;
PROCEDURE CegBlendPixel(X, Y : Integer; Ratio : Double);
PROCEDURE CegDefinePair(OldColor, NewColor : Byte);
PROCEDURE CegSetRGB(Index, R, G, B : Byte);
PROCEDURE CegSetPalette(Index, R, G, B : Byte);
PROCEDURE CegEdpReload(X, Y : Integer; TargetIdx, SourceIdx : Byte);
PROCEDURE CegHLine(X1, X2, Y : Word; C1, C2 : Byte);
PROCEDURE CegLine(X1, Y1, X2, Y2 : Integer; C1, C2 : Byte);
PROCEDURE CegFillRect(X1, Y1, X2, Y2 : Word; C1, C2 : Byte);
PROCEDURE CegClearScreen(Color : Byte);
{$ELSE}
PROCEDURE SetCegMode(Mode : Byte);
BEGIN
  {$IFDEF HARDWARE}
  if Mode = NO_CEG then
  begin
    { Both documented deactivations, Kalwa first, then DS.
      HW 2026-12-06 (CEGTESTC): after a Mode C session the Kalwa
      sequence alone left the chip active -- the next program saw
      codes 8..15 still blending, and a palette loaded in that state
      came out at exactly 1/4 brightness (6-bit values apparently
      taken as 8-bit).  Writing $DF/0 leaves the DAC write address
      mid-entry; every palette load sets $03C8 first, so harmless. }
    Port[$03C7] := $BF;
    Port[$03C9] := $00;
    Port[$03C8] := $DF;
    Port[$03C9] := $00;
    CegActive := NO_CEG;
    Exit;
  end;

  { Activation: 3-hop "CEGEDSUN" handshake [DS Table XIV] }
  { Hop 1 -- address 222, data: 'C'=$43  'E'=$45  'G'=$47 }
  Port[$03C7] := $DE;          { $DE = 222 = read address register   }
  Port[$03C9] := $43;          { 'C' = 67                            }
  Port[$03C9] := $45;          { 'E' = 69                            }
  Port[$03C9] := $47;          { 'G' = 71                            }

  { Hop 2 -- address 222, data: 'E'=$45  'D'=$44  'S'=$53 }
  Port[$03C7] := $DE;
  Port[$03C9] := $45;          { 'E' = 69                            }
  Port[$03C9] := $44;          { 'D' = 68                            }
  Port[$03C9] := $53;          { 'S' = 83                            }

  { Hop 3 -- address 222, data: 'U'=$55  'N'=$4E  <mode> }
  Port[$03C7] := $DE;
  Port[$03C9] := $55;          { 'U' = 85                            }
  Port[$03C9] := $4E;          { 'N' = 78                            }
  Port[$03C9] := Mode;         { mode byte from Table XV             }
  {$ENDIF}

  CegActive   := Mode;
  CegOldColor := 0;
  CegNewColor := 0;
END;

{---------------------------------------------------------------
  SetVgaPalette  --  Load the standard 16-colour VGA palette

  Uses BIOS INT 10h AX=$1012 (set block of DAC registers) to
  write palette entries 0..15 with the standard EGA/VGA colours.
  CEG is off here, so the DAC takes 6-bit values: VGA_PAL_* >> 2.
  Must be called BEFORE activating any CEG mode: writing palette
  register 191 ($BF) or 223 ($DF) while CEG is already active
  would accidentally disable it.
---------------------------------------------------------------}
PROCEDURE SetVgaPalette;
{$IFDEF HARDWARE}
VAR
  Reg : Registers;
  Pal : ARRAY[0..47] OF Byte;
  i   : Integer;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  for i := 0 to 15 do
  begin
    Pal[i*3+0] := VGA_PAL_R[i] SHR 2;   { 6-bit DAC values }
    Pal[i*3+1] := VGA_PAL_G[i] SHR 2;
    Pal[i*3+2] := VGA_PAL_B[i] SHR 2;
  end;
  Reg.AX := $1012;
  Reg.BX := 0;
  Reg.CX := 16;
  Reg.ES := Seg(Pal);
  Reg.DX := Ofs(Pal);
  Intr($10, Reg);
  {$ENDIF}
END;

{---------------------------------------------------------------
  SetVideoMode  --  Set VGA video mode via BIOS INT 10h AH=00h

  Common modes compatible with CEG:
    $12 = 640x480  16-colour planar  (CEG Advanced-4, mode 12h)
    $13 = 320x200  256-colour packed (CEG Advanced-8, mode 13h)
    $0D = 320x200  16-colour planar
    $0E = 640x200  16-colour planar
    $10 = 640x350  16-colour planar

  Skipped if BIOSGRAF.INC was included first (that file defines
  SetVideoMode using the Kalwa article's global Reg variable).
---------------------------------------------------------------}
{$IFNDEF BIOSGRAF_INC}
PROCEDURE SetVideoMode(Mode : Byte);
{$IFDEF HARDWARE}
VAR
  Reg : Registers;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  { A previous program may have left CEG on (see SetCegMode NO_CEG).
    Turn it off before the BIOS mode set and before the caller loads
    its palette, or the palette is stored at 1/4 brightness. }
  SetCegMode(NO_CEG);
  Reg.AH := $00;
  Reg.AL := Mode;
  Intr($10, Reg);
  {$ENDIF}
END;
{$ENDIF}

{---------------------------------------------------------------
  CegPackColor  --  pack 8-bit R,G,B into a 32bpp PutPixel colour

  ptcgraph 32bpp (DirectColor) modes take a packed 0xRRGGBB LongInt
  as the PutPixel colour argument.  Used by the emulation path of
  CegSetPixel / CegBlendPixel to emit true-colour pixels that the
  8bpp indexed modes cannot represent.
---------------------------------------------------------------}
FUNCTION CegPackColor(R, G, B : Byte) : LongInt;
BEGIN
  CegPackColor := (LongInt(R) SHL 16) OR (LongInt(G) SHL 8) OR LongInt(B);
END;

{---------------------------------------------------------------
  CegEnsurePalInit  --  lazy one-time setup of the virtual palette

  Seeds entries 0..15 from the standard VGA palette (VGA_PAL_*) and
  zeroes 16..255; the caller fills the rest via CegSetPalette.  Also
  probes the active ptcgraph mode so CegSetPixel knows whether to
  emit packed-RGB PutPixels (32bpp) or palette-index PutPixels (8bpp).
---------------------------------------------------------------}
PROCEDURE CegEnsurePalInit;
VAR
  I : Integer;
BEGIN
  if CegPalInit then Exit;
  for I := 0 to 255 do
  begin
    CegPalR[I] := 0;
    CegPalG[I] := 0;
    CegPalB[I] := 0;
  end;
  for I := 0 to 15 do
  begin
    CegPalR[I] := VGA_PAL_R[I];
    CegPalG[I] := VGA_PAL_G[I];
    CegPalB[I] := VGA_PAL_B[I];
  end;
  {$IFDEF EMULATION}
  CegTrueColor := (GetMaxColor > 256);
  {$ENDIF}
  CegPalInit := True;
END;

{---------------------------------------------------------------
  RawSetPixel  --  Write one pixel via BIOS INT 10h AH=0Ch

  The value written to VRAM is interpreted by the CEG chip during
  the display scan:
    Advanced-4 (Mode C): 0-7 = solid colour, 8-15 = blend code
    Advanced-8 (Mode D): 0-190, 224-255 = solid; 192-223 = blend
  This is the low-level write used by CegSetPixel and CegBlendPixel
  on the hardware path.  ~2000 cycles on 386DX-25 (BIOS overhead).
  MYSTIFY/LINETEST/RAYTEST use VgaPixel (direct VRAM, ~50 cycles).
---------------------------------------------------------------}
PROCEDURE RawSetPixel(X, Y : Word; Color : Byte);
{$IFDEF HARDWARE}
VAR
  Reg : Registers;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  Reg.AH := $0C;
  Reg.AL := Color;
  Reg.BH := 0;
  Reg.CX := X;
  Reg.DX := Y;
  Intr($10, Reg);
  {$ENDIF}
END;

{---------------------------------------------------------------
  CegSetPixel  --  Write a solid or blend pixel

  Hardware path: passes ColorIdx directly to RawSetPixel.
    In CEG mode the chip interprets the value:
      Advanced-4 (Mode C):
        0-7   = solid colour  -> chip records Color A or Color B
        8-15  = blend code    -> chip interpolates A and B
      Advanced-8 (Mode D):
        0-190, 224-255 = solid colour
        192-223        = blend code
        191            = DPL (dynamic palette load) op code  [DS p.2883]

  Emulation path (FPC):
    Solid pixels (0-7 in Mode C; 0-190 / 224-255 in Mode D) are
    written with PutPixel using the palette colour directly.
    Blend codes are evaluated using the datasheet formula  [DS p.2876]:

      Mode C: Output = ( Color_B * Mix  +  Color_A * (31 - Mix)  +  16 ) / 31
      Mode D: Output = ( Color_B * (224-C) + Color_A * (C-192) + 16 ) / 32

    where Color A = CegOldColor (background already on scanline),
          Color B = CegNewColor (foreground line colour),
          Mix     = blend field derived from the code (see header).

    The +16 rounding term implements round-to-nearest rather than
    truncation, matching the chip's integer arithmetic  [DS p.2876].

    Naming note  [KW vs DS]: Kalwa labels the line colour "new" and
    the background "old"; the datasheet labels them Color A (old/bg)
    and Color B (new/fg) respectively.  CegOldColor / CegNewColor
    follow the Kalwa convention (Old=line, New=background) in the
    variable names but the emulation formula uses the datasheet
    fractions correctly -- see CegBlendPixel for the mapping.
---------------------------------------------------------------}
PROCEDURE CegSetPixel(X, Y : Integer; ColorIdx : Byte);
VAR
  Mix          : Integer;   { 5-bit mix field from code (0..31)        }
  R, G, B      : Integer;   { computed output channel values (0..255)  }
BEGIN
  {$IFDEF HARDWARE}
  RawSetPixel(X, Y, ColorIdx);
  {$ELSE}
  { ── Emulation path (true-colour rasterizer) ──
    Mirrors the ADV7146 DAC: a 256-entry CLUT (CegPalRGB) plus the
    datasheet blend formula (B*Mix + A*(31-Mix) + 16) / 31 computed
    per pixel.  In a 32bpp ptcgraph mode (CegTrueColor = TRUE) the
    result is emitted as a packed 0xRRGGBB PutPixel -- the only way to
    show more than 256 distinct colours.  In an 8bpp indexed mode
    solids pass through as palette indices (correct) and blends fall
    back to the low-byte of the packed RGB (a dim approximation).    }
  CegEnsurePalInit;

  if CegActive = NO_CEG then
  begin
    { Compatibility mode: solid colour, no blending }
    if CegTrueColor then
      PutPixel(X, Y, CegPackColor(CegPalR[ColorIdx], CegPalG[ColorIdx], CegPalB[ColorIdx]))
    else
      PutPixel(X, Y, ColorIdx);
    CegOldColor := ColorIdx;
    CegNewColor := ColorIdx;
  end

  else if (CegActive = CEG_C) or (CegActive = CEG_C + REP_ON) or
          (CegActive = CEG_C + EDP_ON + REP_ON) then
  begin
    { Advanced-4 (Mode C): 4-bit pixel, codes 0-7 solid, 8-15 blend }
    if ColorIdx < 8 then
    begin
      { Solid colour }
      if CegTrueColor then
        PutPixel(X, Y, CegPackColor(CegPalR[ColorIdx], CegPalG[ColorIdx], CegPalB[ColorIdx]))
      else
        PutPixel(X, Y, ColorIdx);
      CegOldColor := ColorIdx;
      CegNewColor := ColorIdx;
    end
    else if (ColorIdx >= 8) and (ColorIdx <= 15) then
    begin
    { Blend code: compute Mix field  [DS Table X]
        DS: new_fraction = (46 - 2*code) / 32
        Code 8  -> 94% new -> Mix=31 (100% Color B = foreground)
        Code 15 -> 50% new -> Mix=0  (100% Color A = background)
        Integer table (reversed to match DS): 31,27,22,18,13,9,4,0 }
      case ColorIdx of
         8: Mix := 31;
         9: Mix := 27;
        10: Mix := 22;
        11: Mix := 18;
        12: Mix := 13;
        13: Mix :=  9;
        14: Mix :=  4;
        15: Mix :=  0;
      end;
      { DS formula: Output=(Color_B*Mix + Color_A*(31-Mix) + 16) / 31
        Color A = CegOldColor (background), Color B = CegNewColor (fg).
        Reads from the virtual 256-entry CLUT, NOT VGA_PAL_* (which is
        only 16 entries and would overrun for Mode D indices > 15). }
      R := (CegPalR[CegNewColor] * Mix +
            CegPalR[CegOldColor] * (31 - Mix) + 16) div 31;
      G := (CegPalG[CegNewColor] * Mix +
            CegPalG[CegOldColor] * (31 - Mix) + 16) div 31;
      B := (CegPalB[CegNewColor] * Mix +
            CegPalB[CegOldColor] * (31 - Mix) + 16) div 31;
      if CegTrueColor then
        PutPixel(X, Y, CegPackColor(R, G, B))
      else
        PutPixel(X, Y, (R SHL 16) OR (G SHL 8) OR B);
    end;
    { Codes > 15 in Mode C: undefined -- ignore silently }
  end

  else if (CegActive = CEG_D) or (CegActive = CEG_D + REP_ON) or
          (CegActive = CEG_D + EDP_ON) then
  begin
    { Advanced-8 (Mode D): 8-bit pixel, codes 0-190/224-255 solid,
      192-223 blend, 191 = DPL op code (handled externally).       }

    { ── EDP (DPL) state machine (emulation path only) ──
      When CegActive includes EDP_ON (Mode 15), code 191 starts a
      5-pixel EDP sequence.  The next 4 pixels are 6-bit R, G, B and
      the target palette index.  On the 4th data pixel the virtual
      CLUT entry is reloaded.  EDP data pixels are consumed (not
      drawn).  This mirrors the chip's hardware behaviour. }
    if (CegActive = CEG_D + EDP_ON) and (CegEdpState > 0) then
    begin
      { EDP data pixel in progress -- capture and maybe reload }
      case CegEdpState of
        4: CegEdpR6 := ColorIdx;
        3: CegEdpG6 := ColorIdx;
        2: CegEdpB6 := ColorIdx;
        1: begin
             CegEdpIdx := ColorIdx;
             { Reload the virtual CLUT entry (6-bit -> 8-bit via SHL 2) }
             CegPalR[CegEdpIdx] := CegEdpR6 SHL 2;
             CegPalG[CegEdpIdx] := CegEdpG6 SHL 2;
             CegPalB[CegEdpIdx] := CegEdpB6 SHL 2;
             CegPalR6[CegEdpIdx] := CegEdpR6;
             CegPalG6[CegEdpIdx] := CegEdpG6;
             CegPalB6[CegEdpIdx] := CegEdpB6;
           end;
      end;
      Dec(CegEdpState);
      { Consumed -- do not draw }
    end
    else if (CegActive = CEG_D + EDP_ON) and (ColorIdx = 191) then
    begin
      { EDP escape code -- start the 5-pixel sequence }
      CegEdpState := 4;
      { Consumed -- do not draw }
    end
    else if (ColorIdx <= 190) or (ColorIdx >= 224) then
    begin
      { Solid colour }
      if CegTrueColor then
        PutPixel(X, Y, CegPackColor(CegPalR[ColorIdx], CegPalG[ColorIdx], CegPalB[ColorIdx]))
      else
        PutPixel(X, Y, ColorIdx);
      CegOldColor := ColorIdx;
      CegNewColor := ColorIdx;
    end
    else if (ColorIdx >= 192) and (ColorIdx <= 223) then
    begin
      { Advanced-8 blend [DS, HW-confirmed 2026-12-06]:
          Out = (B*(224-C) + A*(C-192) + 16) / 32
        Code 192 -> 32/32 new (Color B), code 223 -> 1/32 new: pure
        old (Color A) is not reachable.  Direction fixed 2026-09-19
        (sawtooth banding); denominator /32 fixed 2026-12-06 (was /31
        with code 223 = pure A, which hid a 1/32 tint). }
      Mix := 224 - ColorIdx;               { B weight in 1/32: 1..32 }
      R := (CegPalR[CegNewColor] * Mix +
            CegPalR[CegOldColor] * (32 - Mix) + 16) div 32;
      G := (CegPalG[CegNewColor] * Mix +
            CegPalG[CegOldColor] * (32 - Mix) + 16) div 32;
      B := (CegPalB[CegNewColor] * Mix +
            CegPalB[CegOldColor] * (32 - Mix) + 16) div 32;
      if CegTrueColor then
        PutPixel(X, Y, CegPackColor(R, G, B))
      else
        PutPixel(X, Y, (R SHL 16) OR (G SHL 8) OR B);
    end;
    { Code 191 = DPL op code: the next 4 pixels contain a new palette
      entry.  DPL handling is the caller's responsibility; this
      procedure ignores the op code pixel itself (displays nothing),
      which approximates the chip's behaviour of repeating the
      preceding colour in place of the DPL sequence  [DS p.2883].   }
  end;
  { Other active modes (CEG_B, CEG_A): not yet emulated -- fall through
    silently.  Hardware path handles them correctly.                   }
  {$ENDIF}
END;

{---------------------------------------------------------------
  CegBlendPixel  --  Emit a blend pixel between the current pair

  Ratio 0.0 -> pure Color A (old/background) -- off-line edge pixel
  Ratio 1.0 -> pure Color B (new/foreground) -- on-line solid pixel

  NOTE on naming vs. the datasheet  [DS p.2876, Table X]:
    Color A = CegOldColor = the background colour (Kalwa's "old").
    Color B = CegNewColor = the foreground line colour (Kalwa's "new").
    Ratio=0.0 corresponds to DS Mix=0  (code 8,  100% background).
    Ratio=1.0 corresponds to DS Mix=31 (code 15, 100% foreground).
    This means Ratio is the "foreground fraction" regardless of the
    Kalwa/DS naming difference.

  Hardware path:
    Advanced-4 (Mode C): maps Ratio -> blend code 8..15.
      Code = 8 + Round(Ratio * 7)
      Code  8 -> Mix=0  -> 100% background (Ratio=0, pure off-line)
      Code 15 -> Mix=31 -> 100% foreground (Ratio=1, pure on-line)
    Advanced-8 (Mode D): maps Ratio -> blend code 192..223 via
      CegModeDCode: Code = 224 - Round(Ratio * 32), max 223.
      Ratio is the B (new) fraction; Ratio < 1/64 still gives 1/32 B
      because pure A is not reachable with a blend code.

  Emulation path: delegates to CegSetPixel with the derived code,
  which applies the datasheet formula directly.

  Clamps Ratio to [0.0..1.0] before mapping.
---------------------------------------------------------------}
FUNCTION CegModeDCode(Ratio : Double) : Integer;
{ Advanced-8: B (new) fraction 0..1 -> nearest blend code 192..223.
  B fraction of code C is (224 - C)/32 [DS, HW-confirmed]. }
VAR
  Code : Integer;
BEGIN
  if Ratio < 0.0 then Ratio := 0.0;
  if Ratio > 1.0 then Ratio := 1.0;
  Code := 224 - Round(Ratio * 32.0);
  if Code > 223 then Code := 223;
  CegModeDCode := Code;
END;

PROCEDURE CegBlendPixel(X, Y : Integer; Ratio : Double);
{$IFDEF HARDWARE}
VAR
  Code : Integer;
{$ENDIF}
BEGIN
  if Ratio < 0.0 then Ratio := 0.0;
  if Ratio > 1.0 then Ratio := 1.0;

  {$IFDEF HARDWARE}
  if (CegActive = CEG_C) or (CegActive = CEG_C + REP_ON) or
     (CegActive = CEG_C + EDP_ON + REP_ON) then
  begin
    { Advanced-4: codes 8..15, Mix=0..31 in 7 steps.
      DS formula: new_fraction = (46 - 2*code) / 32
        code 8  -> 94% new (Color B/foreground)
        code 15 -> 50% new
      So Ratio=0.0 (want old) -> code 15, Ratio=1.0 (want new) -> code 8.
      Code = 8 + Round((1-Ratio) * 7) = 15 - Round(Ratio * 7) }
    Code := 8 + Round((1.0 - Ratio) * 7.0);
    if Code <  8 then Code :=  8;
    if Code > 15 then Code := 15;
    RawSetPixel(X, Y, Code);
  end
  else if (CegActive = CEG_D) or (CegActive = CEG_D + REP_ON) or
          (CegActive = CEG_D + EDP_ON) then
  begin
    { Advanced-8: B fraction of code C is (224 - C)/32 [DS, HW]. }
    RawSetPixel(X, Y, CegModeDCode(Ratio));
  end
  else
  begin
    { No CEG blend active -- snap to nearest solid colour }
    if Ratio < 0.5 then
      RawSetPixel(X, Y, CegOldColor)
    else
      RawSetPixel(X, Y, CegNewColor);
  end;
  {$ELSE}
  { Emulation: derive the blend code and delegate to CegSetPixel,
    which evaluates the datasheet formula. }
  if (CegActive = CEG_C) or (CegActive = CEG_C + REP_ON) or
     (CegActive = CEG_C + EDP_ON + REP_ON) then
    CegSetPixel(X, Y, 8 + Round((1.0 - Ratio) * 7.0))
  else if (CegActive = CEG_D) or (CegActive = CEG_D + REP_ON) or
          (CegActive = CEG_D + EDP_ON) then
    CegSetPixel(X, Y, CegModeDCode(Ratio))
  else
  begin
    if Ratio < 0.5 then PutPixel(X, Y, CegOldColor)
                   else PutPixel(X, Y, CegNewColor);
  end;
  {$ENDIF}
END;

{---------------------------------------------------------------
  CegDefinePair  --  Establish the Color A / Color B blend pair

  Sets CegOldColor (Color A = background) and CegNewColor
  (Color B = foreground) for subsequent CegBlendPixel calls.

  On the hardware path, also emits both solid pixels to the same
  screen position so the CEG chip registers the pair on the
  current scanline before any blend codes arrive.

  Naming convention: OldColor = Color A (background/Kalwa's "old"),
                     NewColor = Color B (foreground/Kalwa's "new").
---------------------------------------------------------------}
PROCEDURE CegDefinePair(OldColor, NewColor : Byte);
BEGIN
  CegOldColor := OldColor;
  CegNewColor := NewColor;
  {$IFDEF HARDWARE}
  { Emit Color A then Color B at the same position.
    The chip records Color A as the background and suppresses Color B,
    readying the blend context for subsequent mix codes on this row. }
  RawSetPixel(0, 0, OldColor);
  RawSetPixel(0, 0, NewColor);
  {$ENDIF}
END;

{---------------------------------------------------------------
  CegSetRGB  --  Write one 24-bit colour to the VGA palette

  Index: palette entry (0..255)
  R, G, B: 6-bit DAC values (0..63)

  Uses BIOS INT 10h AX=$1010 (set single DAC register).
  Useful for loading custom colours in Mode D (Advanced-8)
  where more than 16 colours are required.
  Must be called before activating CEG mode to avoid accidentally
  writing to the reserved disable locations (191 or 223).
---------------------------------------------------------------}
PROCEDURE CegSetRGB(Index, R, G, B : Byte);
{$IFDEF HARDWARE}
VAR
  Reg : Registers;
  RGB : ARRAY[0..2] OF Byte;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  { Use AX=$1012 (block DAC write, CX=1) instead of AX=$1010
    (single DAC write).  Both take a 3-byte RGB buffer at ES:DX,
    but $1012 is the code path validated on real ADV7146 HW via
    SetVgaPalette (WIRE3D boing ball).  $1010 on the ECS 386A
    BIOS scrambled the R/G channels across entries. }
  RGB[0] := R;  RGB[1] := G;  RGB[2] := B;
  Reg.AX := $1012;
  Reg.BX := Index;
  Reg.CX := 1;
  Reg.ES := Seg(RGB);
  Reg.DX := Ofs(RGB);
  Intr($10, Reg);
  {$ENDIF}
END;

{---------------------------------------------------------------
  CegSetPalette  --  write one 8-bit-per-channel palette entry

  Index   : palette entry 0..255
  R,G,B   : 8-bit-per-channel values (0..255)

  Hardware path: shifts to 6-bit DAC values and calls CegSetRGB
    (BIOS INT 10h AX=$1010).  Call before SetCegMode to avoid
    touching the reserved disable locations (191 / 223).
  Emulation path: stores 8-bit RGB in the virtual palette table so
    CegSetPixel can compute true-colour blend output.  In 32bpp
    ptcgraph modes the display is DirectColor and SetRGBPalette is
    a no-op, so this table is the only place the palette lives.

  Replaces direct SetRGBPalette calls in programs that need the
  CEG emulation preview to render blends correctly.
---------------------------------------------------------------}
PROCEDURE CegSetPalette(Index, R, G, B : Byte);
BEGIN
  CegEnsurePalInit;
  {$IFDEF HARDWARE}
  CegSetRGB(Index, R SHR 2, G SHR 2, B SHR 2);
  {$ELSE}
  CegPalR[Index] := R;
  CegPalG[Index] := G;
  CegPalB[Index] := B;
  {$ENDIF}
  { 6-bit DAC mirror (both paths): used by CegEdpReload to emit the
    5-pixel EDP sequence with the correct 6-bit values. }
  CegPalR6[Index] := R SHR 2;
  CegPalG6[Index] := G SHR 2;
  CegPalB6[Index] := B SHR 2;
END;

{---------------------------------------------------------------
  CegEdpReload  --  Reload a palette entry mid-scanline (EDP/DPL)

  Writes the 5-pixel EDP sequence ($BF, R6, G6, B6, TargetIdx)
  starting at (X, Y).  The chip (Mode 15 = CEG_D + EDP_ON) consumes
  these 5 pixels and reloads CLUT entry TargetIdx with the 6-bit
  RGB values taken from SourceIdx's current palette slot.

  The 6-bit values are read from the CegPalR6/G6/B6 cache, which
  CegSetPalette fills.  On the emulation path, CegSetPixel's EDP
  state machine updates the virtual CLUT (CegPalR/G/B) when it
  processes this sequence.

  Uses 5 pixel positions (X..X+4).  The caller must ensure the
  following pixel (X+5) is the display pixel that should appear in
  the reloaded colour -- typically the anchor solid or B-solid of
  the v2 encoder.

  Requires CegActive = CEG_D + EDP_ON (Mode 15).  No-op in other
  modes (the sequence would be interpreted as solid pixels).
---------------------------------------------------------------}
PROCEDURE CegEdpReload(X, Y : Integer; TargetIdx, SourceIdx : Byte);
BEGIN
  CegSetPixel(X,     Y, 191);
  CegSetPixel(X + 1, Y, CegPalR6[SourceIdx]);
  CegSetPixel(X + 2, Y, CegPalG6[SourceIdx]);
  CegSetPixel(X + 3, Y, CegPalB6[SourceIdx]);
  CegSetPixel(X + 4, Y, TargetIdx);
END;

{===================================================================
  Drawing primitives  --  use CegSetPixel / CegBlendPixel above
===================================================================}

{---------------------------------------------------------------
  CegHLine  --  Horizontal blend line from (X1,Y) to (X2,Y)

  Draws a horizontal line that transitions from colour C1 at the
  left end to colour C2 at the right end using CEG blend codes.

  In datasheet terms:
    C1 = Color A (old/background) -- the left-side colour
    C2 = Color B (new/foreground) -- the right-side colour
  The chip interpolates A->B across the span.

  Hardware pixel sequence (Advanced-4 Mode C)  [DS p.2875-2876]:
    X1:   solid C1  -- establishes Color A on this scanline
    X1+1: solid C2  -- chip SUPPRESSES this pixel (records Color B)
    X1+2..X2: blend codes with Mix increasing from 0 to 31
               (0 = pure C1/background, 31 = pure C2/foreground)

  The pair (C1 at X1, C2 at X1+1) MUST appear before any blend
  codes on the scanline.  Earlier versions placed C2 at X2, which
  left the chip without Color B context at the first blend code,
  producing gradients toward the wrong colour.

  Software emulation path: CegBlendPixel computes the mix directly;
  pixel ordering does not matter for correctness in emulation.
---------------------------------------------------------------}
PROCEDURE CegHLine(X1, X2, Y : Word; C1, C2 : Byte);
VAR
  X    : Word;
  Len  : Integer;
  Step : Double;
  Mix  : Double;
  Tmp  : Word;
BEGIN
  CegOldColor := C1;   { Color A = background / left colour  }
  CegNewColor := C2;   { Color B = foreground / right colour }

  if X1 = X2 then
  begin
    CegSetPixel(X1, Y, C1);
    Exit;
  end;

  if X2 < X1 then
  begin
    Tmp := X1;  X1 := X2;  X2 := Tmp;
  end;

  Len := X2 - X1;

  { Establish Color A (background) at X1 }
  CegSetPixel(X1, Y, C1);

  { Establish Color B (foreground) at X1+1 -- chip suppresses this
    pixel but registers C2 as the new blend target  [DS p.2876] }
  if Len >= 1 then
    CegSetPixel(X1 + 1, Y, C2);

  if Len > 2 then
  begin
    { Restore pair state: CegSetPixel for solid pixels updates both
      CegOldColor and CegNewColor to the written colour, losing C1.
      Re-establish so CegBlendPixel interpolates C1->C2 correctly. }
    CegOldColor := C1;
    CegNewColor := C2;
    Step := 1.0 / (Len - 1);
    Mix  := 0.0;
    for X := X1 + 2 to X2 do
    begin
      CegBlendPixel(X, Y, Mix);   { Ratio 0.0=pure C1, 1.0=pure C2 }
      Mix := Mix + Step;
    end;
  end;
END;

{---------------------------------------------------------------
  CegLine  --  Bresenham line with CEG anti-aliasing

  Draws a line from (X1,Y1) to (X2,Y2).
    C1 = foreground line colour (Color B in DS terms = "new")
    C2 = background colour      (Color A in DS terms = "old")

  The blend ratio at each pixel is derived from the Bresenham
  error term, giving sub-pixel edge positioning accuracy.

  NOTE: This procedure uses RawSetPixel (BIOS INT 10h, ~2000 cycles
  per pixel on 386DX-25).  For performance-critical rendering
  (MYSTIFY, LINETEST, RAYTEST) use the VgaPixel-based DrawCegLine
  defined in those programs (~50 cycles, direct VRAM Set/Reset).

  NOTE on scanline suppression  [confirmed raytest4.bmp]:
    This procedure does NOT implement the Y-dominant fix (extra pixel
    at X+SX for steep lines).  It is suitable for the CEGDEMO info
    screen and similar static content where a few suppressed pixels
    are not a problem.  Use DrawCegLine in MYSTIFY/LINETEST/RAYTEST
    for animated or diagnostic line rendering.

  Known issue in CegLine hardware path:
    The pre-write of C2 at the endpoint (X2,Y2) is on a different
    scanline than the walk pixels.  For diagonal lines this means the
    chip's scanline context is established only at the endpoint, not
    at each intermediate scanline.  The VgaPixel-based DrawCegLine
    with LastY tracking handles this correctly per scanline.
---------------------------------------------------------------}
PROCEDURE CegLine(X1, Y1, X2, Y2 : Integer; C1, C2 : Byte);
VAR
  DX, DY  : Integer;
  SX, SY  : Integer;
  Err, E2 : Integer;
  Blend   : Double;
  DivB    : Integer;
BEGIN
  { C1 = foreground (Color B / "new"), C2 = background (Color A / "old") }
  CegOldColor := C1;
  CegNewColor := C2;

  DX := Abs(X2 - X1);
  DY := Abs(Y2 - Y1);

  { Pre-write endpoints to seed the chip's color registers.
    C1 at start (foreground), C2 at end (background).
    Limitation: for diagonal lines this only sets context on the
    first and last scanlines; intermediate scanlines rely on the
    chip's state carried over from the previous scanline. }
  CegSetPixel(X1, Y1, C1);
  if (X1 <> X2) or (Y1 <> Y2) then
    CegSetPixel(X2, Y2, C2);

  { Restore pair after endpoint writes (CegSetPixel for solid pixels
    sets both CegOldColor and CegNewColor to the written colour). }
  CegOldColor := C1;
  CegNewColor := C2;

  if X1 < X2 then SX :=  1 else SX := -1;
  if Y1 < Y2 then SY :=  1 else SY := -1;
  Err := DX - DY;

  REPEAT
    if DX >= DY then
    begin
      DivB := DY;
      if DivB = 0 then DivB := 1;
      Blend := Abs(Err) / DivB;
    end
    else
    begin
      DivB := DX;
      if DivB = 0 then DivB := 1;
      Blend := Abs(Err) / DivB;
    end;
    if Blend > 1.0 then Blend := 1.0;

    { Blend=0: pixel is on the geometric line -> full foreground (C1) }
    { Blend=1: pixel is off the line -> full background (C2)          }
    if Blend < 0.1 then
      CegSetPixel(X1, Y1, C1)
    else
      CegBlendPixel(X1, Y1, Blend * 0.6);

    if NOT ((X1 = X2) and (Y1 = Y2)) then
    begin
      E2 := 2 * Err;
      if E2 > -DY then begin Err := Err - DY;  X1 := X1 + SX; end;
      if E2 <  DX then begin Err := Err + DX;  Y1 := Y1 + SY; end;
    end;
  UNTIL (X1 = X2) and (Y1 = Y2);
END;

{---------------------------------------------------------------
  CegFillRect  --  Filled rectangle with horizontal colour blend

  Fills (X1,Y1)..(X2,Y2) row by row with CegHLine.
  C1 = left colour, C2 = right colour.
  If C1 = C2, fills with a solid colour.
---------------------------------------------------------------}
PROCEDURE CegFillRect(X1, Y1, X2, Y2 : Word; C1, C2 : Byte);
VAR
  Tmp : Word;
  Y   : Word;
BEGIN
  if Y2 < Y1 then begin Tmp := Y1;  Y1 := Y2;  Y2 := Tmp; end;
  if X2 < X1 then begin Tmp := X1;  X1 := X2;  X2 := Tmp; end;
  for Y := Y1 to Y2 do
    CegHLine(X1, X2, Y, C1, C2);
END;

{---------------------------------------------------------------
  CegClearScreen  --  Clear the 640x480 screen to one colour
---------------------------------------------------------------}
PROCEDURE CegClearScreen(Color : Byte);
BEGIN
  CegFillRect(0, 0, 639, 479, Color, Color);
END;
{$ENDIF}
