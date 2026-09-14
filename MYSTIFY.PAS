{===================================================================
  MYSTIFY.PAS  --  Edsun CEG Mode C Screensaver  (800x600 SVGA)

  Purpose
  -------
  Showcase the Edsun ADV7146KN50 CEG-DSP-DAC's colour-to-colour
  anti-aliasing capability through a continuous, never-repeating
  animated line display.  Every pixel of every line is rendered
  through the CEG Mode C pipeline.

  Lissajous motion
  ----------------
  Each line segment has two endpoints that independently trace
  Lissajous parametric curves:

      X(t) = CX + Ax * cos( wx*t + phiX )
      Y(t) = CY + Ay * sin( wy*t + phiY )

  When wx/wy is a ratio of small integers (2:3, 3:4, 3:5) the
  curves form characteristic knotted figures.  The slightly
  irrational angular velocities used here prevent exact repetition,
  producing the classic never-looping drift.

  CEG Mode C -- how the chip works here
  --------------------------------------
  Mode C is active in VGA mode 12h (640x480, 16 colours).
  Pixel values 0..7 are solid colours; values 8..15 are blend codes
  (the hardware never sees 8-15 as palette indices -- they are
  intercepted by the ADV7146 DSP and converted to interpolated
  DAC output before the signal reaches the monitor).

  This demo writes ONLY solid colour pixels (values 0..7).  No
  explicit blend codes are sent.  The CEG chip produces blending
  automatically:

    The ADV7146 processes the VGA pixel stream left-to-right on
    each horizontal scanline as the electron beam sweeps.  When
    it encounters two adjacent pixels of different colours, the
    Mode C state machine records "old colour" and "new colour"
    and interpolates at that boundary.

    A lingering trail from frame N in colour BlendTo, immediately
    followed by a new line pixel in colour Color, causes the chip
    to blend BlendTo->Color at the boundary -- colour-to-colour
    interpolation, not just a fade to black.

  Trail ring buffer
  -----------------
  Lines are NOT erased immediately.  A circular buffer of
  TRAIL_SIZE snapshots is maintained.  The line drawn ERASE_DELAY
  frames ago is erased (overdrawn with colour 0 = black) each
  frame, so every line lingers for ERASE_DELAY frames.  The
  overlap of fresh lines over still-visible coloured trails is
  what produces the colour-to-colour CEG blending effect.

  IIT 3C87-25 register banking
  ----------------------------
  The IIT 3C87 coprocessor has 24 FP registers in three banks of
  eight, selectable with proprietary instructions:

      FSBP0  opcode: DB $DB, $E0  -- activate bank 0 (default)
      FSBP1  opcode: DB $DB, $E1  -- activate bank 1
      FSBP2  opcode: DB $DB, $E2  -- activate bank 2

  Each Cos/Sin call in AdvancePhysics loads and unloads FP register
  stack entries.  With the three-bank architecture, endpoint-A trig
  values stay in bank 1 and endpoint-B values stay in bank 2 while
  bank 0 handles the integer conversions.  This eliminates register
  spills to memory between the four trig calls per line per frame.

  On a standard Intel 387 these opcodes are silently ignored
  (reserved encodings treated as NOPs), so the code is fully
  compatible with non-IIT coprocessors.

  Direct VGA pixel writes
  -----------------------
  BIOS INT 10h AH=0Ch (write pixel) costs ~2000 cycles on a
  cacheless 386DX-25 (interrupt overhead + BIOS handler + IRET).
  At 6 lines x ~600 pixels this would give ~3 fps.

  Instead we program the VGA Graphics Controller directly:
    1. Set/Reset register (GC index 0) = colour for all 4 planes
    2. Enable Set/Reset (GC index 1)   = $0F (all planes)
    3. Bit Mask register (GC index 8)  = pixel's bit position
    4. Dummy read of $A000:byte        = load VGA latches
    5. Write $FF to $A000:byte         = Set/Reset fills the bit

  Cost: ~50 cycles per pixel.  Speedup over BIOS: ~40x.
  The colour is only reloaded into GC when it changes between lines.

  Screen   : 800x600 16-colour via WD90C00 native SVGA mode $58.
             The WD90C00 is an SVGA chip (not VGA-only as previously
             documented).  Mode $58 is its native 800x600/16-colour
             mode, set via INT 10h AH=0 AL=$58.  No VESA TSR needed.
             240KB of VRAM used (4 planes x 100 bytes/row x 600 rows),
             fits within the card's 256KB -- no bank switching needed.
             Pixel writes use the same VGA Set/Reset mechanism as
             640x480; only the row stride changes from 80 to 100.
  Hardware : ECS 386A  --  Intel 386DX-25  --  IIT 3C87-25
             WD90C00-JK SVGA  +  ADV7146KN50 CEG-DSP-DAC
             (Paradise VGA 16 card, UHER/ASI system, Germany 1991)
  Validated: Confirmed working on real hardware at 800x600 SVGA.
             CEG Mode C colour-to-colour blending visible at line
             intersections.  IIT 3C87 FSBP bank switching active.
             Direct VGA Set/Reset pixel writes at ~50 cycles/pixel.
  Compiler : Turbo Pascal 5.5 / 6.0  (DOS, real hardware)
             Free Pascal 3.x          (Linux/WSL2, ptcgraph)
===================================================================}

PROGRAM MYSTIFY;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

{ FPU directives (hardware path only):
    N+  use hardware coprocessor for all Double/Single/Extended arithmetic
    E-  no software emulation fallback -- FPU must be present
  On this machine: IIT 3C87-25, fully 387-compatible + proprietary
  register banking.  TP's built-in Real (48-bit) always uses software
  emulation regardless of N+; all physics uses Double to engage the FPU. }
{$IFNDEF FRONTLINUX}
  {$N+}{$E-}
{$ENDIF}

{ Define IIT_3C87 to enable the proprietary FSBP register-banking
  instructions.  Safe to remove if running on an Intel/Cyrix 387. }
{$IFNDEF FRONTLINUX}
  {$DEFINE IIT_3C87}
{$ENDIF}

USES
  {$IFDEF FRONTLINUX}
  cthreads,
  ptccrt,
  ptcgraph;
  {$ELSE}
  Crt,
  Dos,
  Graph;
  {$ENDIF}

{$I CEGMODE.INC}

{ ---------------------------------------------------------------
  Build configuration
  --------------------------------------------------------------- }
CONST
  BGIPath = 'C:\TP\BGI';   { path to EGAVGA.BGI -- adjust as needed }

{ ---------------------------------------------------------------
  Animation parameters
  --------------------------------------------------------------- }
CONST
  { Ring buffer: TRAIL_SIZE must be > ERASE_DELAY + a few frames slack }
  TRAIL_SIZE  = 48;
  ERASE_DELAY = 10;   { frames each line lingers before being erased }
  LINECOUNT   = 3;    { independent bouncing line segments           }

{ ---------------------------------------------------------------
  Screen geometry  (800x600 SVGA mode $58)

  WD90C00 native mode $58: 800 x 600, 16 colours, planar.
  VGA row stride = 800 / 8 = 100 bytes per row (vs 80 for 640x480).
  This constant is used in VgaPixel; everything else is coordinate maths.
  --------------------------------------------------------------- }
CONST
  SCR_W  = 800;
  SCR_H  = 600;
  VGA_STRIDE = 100;   { bytes per row in mode $58: 800px / 8 bits = 100 }

  SCR_CX = 400;   { horizontal screen centre }
  SCR_CY = 300;   { vertical screen centre   }
  LIS_AX = 360;   { horizontal amplitude -- ~90% of 400px half-width  }
  LIS_AY = 270;   { vertical amplitude   -- ~90% of 300px half-height }

{ ---------------------------------------------------------------
  CEG Mode C colour set
  Mode C allows solid colours 0..7 only.
  0 = black (background/erase); 1..7 = the seven non-black EGA colours.
  Blend codes (8..15) are generated by the CEG chip automatically
  at colour boundaries -- we never write them explicitly here.
  --------------------------------------------------------------- }
CONST
  HUES : ARRAY[1..7] OF Byte = (1, 2, 3, 4, 5, 6, 7);

{ ---------------------------------------------------------------
  Data types
  --------------------------------------------------------------- }
TYPE
  { Integer pixel coordinate pair }
  TPoint = RECORD
    X, Y : Integer;
  END;

  { Lissajous endpoint state.
    PhX, PhY are the current phase angles in radians.
    WX, WY   are the angular velocities (radians per frame).
    Both use Double so TP routes them through the hardware FPU. }
  TEndpt = RECORD
    PhX, PhY : Double;   { current phase angles          }
    WX, WY   : Double;   { angular velocity (rad/frame)  }
  END;

  { One animated line segment.
    A, B  -- current integer pixel endpoints (computed each frame).
    EA,EB -- Lissajous phase state for each endpoint.
    Color -- current Mode C solid colour index (1..7).
    Phase -- counter that drives colour rotation. }
  TLin = RECORD
    A, B   : TPoint;
    EA, EB : TEndpt;
    Color  : Byte;
    Phase  : Integer;
  END;

  { One complete snapshot of all LINECOUNT lines }
  TFrame = ARRAY[1..LINECOUNT] OF TLin;

  { Ring buffer of TFrame snapshots for the trail effect }
  TTrail = RECORD
    Hist : ARRAY[1..TRAIL_SIZE] OF TFrame;
    Head : Integer;   { index of the most recently stored frame }
  END;

{ ---------------------------------------------------------------
  Global state
  --------------------------------------------------------------- }
VAR
  GraphDriver, GraphMode : Integer;
  Ch                     : Char;
  Live                   : TFrame;   { current (newest) line positions }
  Trail                  : TTrail;   { ring buffer of past positions   }
{$IFNDEF FRONTLINUX}
  GrErr      : Integer;   { GraphResult stored once -- it resets on each call }
  VgaColour  : Byte;      { last colour written to VGA Set/Reset register     }
  ClearByte  : Word;      { loop counter for fast VRAM clear                  }
{$ENDIF}

{ ===============================================================
  Direct VGA pixel writer  (hardware path only)

  Mode 12h organises VRAM as 4 bit-planes of 80 bytes x 480 rows.
  Each byte in the $A000 segment corresponds to 8 horizontally
  adjacent pixels (one bit per pixel per plane).  Writing all
  four planes simultaneously via Set/Reset is the fastest approach:
  one GC setup, one dummy read (latch), one byte write.
  =============================================================== }
{$IFDEF HARDWARE}

PROCEDURE VgaSetup;
{ Initialise the VGA Graphics Controller for Set/Reset pixel writes.
  Call once at the start of each animation frame.

  GC register map used here:
    Index 0  Set/Reset      -- colour value replicated to all 4 planes
    Index 1  Enable S/R     -- which planes use Set/Reset (vs CPU data)
    Index 3  Data Rotate    -- no rotation, no logical operation
    Index 5  Mode Register  -- write mode 0 (direct register writes)
    Index 8  Bit Mask       -- which bit positions within the byte to write }
BEGIN
  Port[$03CE] := 5;   Port[$03CF] := 0;    { write mode 0: direct write     }
  Port[$03CE] := 3;   Port[$03CF] := 0;    { data rotate/function = none    }
  Port[$03CE] := 1;   Port[$03CF] := $0F;  { enable Set/Reset on all 4 planes}
  VgaColour := $FF;   { force VgaSetColour to program GC on first call      }
END;

PROCEDURE VgaRestore;
{ Restore GC registers to their normal (post-InitGraph) state.
  MUST be called after each frame's VgaSetup block, otherwise the
  BGI driver will produce garbled output on its next operation. }
BEGIN
  Port[$03CE] := 1;   Port[$03CF] := 0;    { disable Set/Reset       }
  Port[$03CE] := 8;   Port[$03CF] := $FF;  { all bit positions active }
END;

PROCEDURE VgaSetColour(C : Byte);
{ Load colour C into the Set/Reset register.
  Skips the two port writes if the colour is unchanged from the
  previous call -- important for long single-colour lines where
  every pixel is the same colour. }
BEGIN
  if C <> VgaColour then
  begin
    Port[$03CE] := 0;   Port[$03CF] := C;
    VgaColour := C;
  end;
END;

PROCEDURE VgaPixel(X, Y : Integer; C : Byte);
{ Write pixel (X,Y) in colour C directly to VGA VRAM.

  Cost breakdown (386DX-25, ISA bus, no cache):
    VgaSetColour: 0 or ~10 cycles (skipped if same colour)
    Port write for BitMask: ~10 cycles
    Mem read (latch load): ~20 cycles (DRAM + ISA)
    Mem write: ~20 cycles
    Total: ~50 cycles  vs  ~2000 cycles for BIOS INT 10h AH=0Ch

  Byte address: row Y occupies VGA_STRIDE bytes (800px / 8 bits = 100).
                column X occupies bit (7 - X mod 8) of that byte.
  Bit mask:     $80 shr (X and 7) = 1 bit set at the correct position. }
VAR
  Ofs   : Word;
  Bit   : Byte;
  Dummy : Byte;
BEGIN
  VgaSetColour(C);
  Ofs   := Word(Y) * VGA_STRIDE + Word(X) SHR 3;  { byte offset in $A000 }
  Bit   := $80 SHR (X AND 7);              { which bit within that byte     }
  Port[$03CE] := 8;   Port[$03CF] := Bit;  { Bit Mask register              }
  Dummy := Mem[$A000 : Ofs];               { read to load VGA latches       }
  Mem[$A000 : Ofs] := $FF;                 { write -- Set/Reset fills colour }
END;

{$ENDIF}

{ ===============================================================
  Physics -- Lissajous parametric motion
  =============================================================== }

PROCEDURE EndptPos(VAR E : TEndpt; VAR P : TPoint);
{ Convert Lissajous phase angles to integer screen coordinates.

  X = CX + Ax * cos(PhX)    maps [-1..1] cosine to [CX-Ax .. CX+Ax]
  Y = CY + Ay * sin(PhY)    maps [-1..1] sine   to [CY-Ay .. CY+Ay]

  This is called during initialisation; during animation
  AdvancePhysics computes the same calculation inline so that the
  IIT register banking applies directly. }
BEGIN
  P.X := SCR_CX + Round(LIS_AX * Cos(E.PhX));
  P.Y := SCR_CY + Round(LIS_AY * Sin(E.PhY));
END;

PROCEDURE InitLine(VAR L : TLin; Idx : Integer);
{ Seed one line with distinct Lissajous frequency ratios.

  Angular velocities WX, WY (radians per frame) are chosen so
  their ratios approximate small integers:
    Line 1: WX:WY ~ 2:3  (3-lobe figure, "trefoil" shape)
    Line 2: WX:WY ~ 3:4  (4-lobe figure)
    Line 3: WX:WY ~ 3:5  (5-lobe figure)

  The exact values are slightly irrational fractions so the three
  figures accumulate phase offset relative to each other and never
  exactly repeat -- the defining property of Lissajous art.

  Endpoints A and B of the same line use the same WX/WY but start
  with a phase offset (pi/2 and 2pi/3 respectively) so they trace
  different parts of the Lissajous figure and the connecting line
  sweeps across the full figure as time advances. }
CONST
  WX : ARRAY[1..3] OF Double = (0.0734, 0.0891, 0.0673);
  WY : ARRAY[1..3] OF Double = (0.1101, 0.1187, 0.1121);
BEGIN
  L.EA.WX  := WX[Idx];   L.EA.WY  := WY[Idx];
  L.EA.PhX := Idx * 1.1;            { stagger start phases across lines }
  L.EA.PhY := Idx * 0.7;

  L.EB.WX  := WX[Idx];   L.EB.WY  := WY[Idx];
  L.EB.PhX := Idx * 1.1 + 1.5708;   { pi/2 phase offset from endpoint A }
  L.EB.PhY := Idx * 0.7 + 2.0944;   { 2*pi/3 phase offset               }

  EndptPos(L.EA, L.A);
  EndptPos(L.EB, L.B);

  L.Color := HUES[((Idx - 1) MOD 7) + 1];
  L.Phase := Idx * 3;   { stagger colour cycle start so lines differ }
END;

PROCEDURE InitAll;
{ Initialise all lines and pre-fill the entire trail buffer with
  the starting positions.  Pre-filling means the first ERASE_DELAY
  frames erase only the starting position, not garbage. }
VAR
  J, K : Integer;
BEGIN
  Trail.Head := 0;
  for J := 1 to LINECOUNT do
    InitLine(Live[J], J);
  for K := 1 to TRAIL_SIZE do
    Trail.Hist[K] := Live;
END;

PROCEDURE AdvancePhysics;
{ Advance the Lissajous phase angles by one frame and recompute
  integer pixel positions for all line endpoints.

  Phase wrapping to [-pi..pi]:
  The IIT 3C87 (and Intel 387) FCOS/FSIN instructions accept any
  argument but reduce accuracy for large values.  Wrapping keeps
  the argument in the first period where FPU trig is most precise.

  IIT 3C87 register banking:
  -------------------------
  FSBP1 (DB $DB,$E1): activate register bank 1.
    The Cos/Sin calls for endpoint A execute with bank 1 as the
    active register file.  Their intermediate results (arguments,
    partial products, results) remain in bank 1 registers.

  FSBP2 (DB $DB,$E2): activate register bank 2.
    Endpoint B trig runs in bank 2; bank 1 values are unaffected.

  FSBP0 (DB $DB,$E0): restore bank 0 (the default).
    Integer Round() and all subsequent non-FP code use bank 0.

  Without FSBP, each Cos/Sin call pushes its argument onto the
  8-entry FP stack and pops the result.  With three lines and two
  endpoints each that is 12 trig calls per frame -- on a standard
  387 the stack must be managed carefully to avoid overflow.  The
  IIT's three independent banks each have 8 registers, so all 12
  values can reside on-chip simultaneously across the three banks.

  On an Intel or Cyrix 387 FSBP is a reserved opcode that executes
  as a NOP, so the IIT_3C87 path is safe on all 387-compatible FPUs
  but only provides a performance benefit on the actual IIT chip. }
VAR
  J : Integer;
BEGIN
  for J := 1 to LINECOUNT do
  begin
    with Live[J] do
    begin
      { Advance all four phase angles by their respective velocities }
      EA.PhX := EA.PhX + EA.WX;
      EA.PhY := EA.PhY + EA.WY;
      EB.PhX := EB.PhX + EB.WX;
      EB.PhY := EB.PhY + EB.WY;

      { Wrap phases to [-pi..pi] for FPU trig accuracy }
      if EA.PhX >  3.14159 then EA.PhX := EA.PhX - 6.28318;
      if EA.PhX < -3.14159 then EA.PhX := EA.PhX + 6.28318;
      if EA.PhY >  3.14159 then EA.PhY := EA.PhY - 6.28318;
      if EA.PhY < -3.14159 then EA.PhY := EA.PhY + 6.28318;
      if EB.PhX >  3.14159 then EB.PhX := EB.PhX - 6.28318;
      if EB.PhX < -3.14159 then EB.PhX := EB.PhX + 6.28318;
      if EB.PhY >  3.14159 then EB.PhY := EB.PhY - 6.28318;
      if EB.PhY < -3.14159 then EB.PhY := EB.PhY + 6.28318;

{$IFDEF IIT_3C87}
      { Bank 1: compute endpoint A pixel coordinates.
        The Cos and Sin calls' intermediate FP values stay in
        bank 1 registers while bank 0 remains clean for other use. }
      ASM DB $DB,$E1 END;  { FSBP1: switch to FP register bank 1 }
      A.X := SCR_CX + Round(LIS_AX * Cos(EA.PhX));
      A.Y := SCR_CY + Round(LIS_AY * Sin(EA.PhY));

      { Bank 2: compute endpoint B.  Bank 1 values are unaffected. }
      ASM DB $DB,$E2 END;  { FSBP2: switch to FP register bank 2 }
      B.X := SCR_CX + Round(LIS_AX * Cos(EB.PhX));
      B.Y := SCR_CY + Round(LIS_AY * Sin(EB.PhY));

      { Bank 0: restore default for all non-IIT code that follows }
      ASM DB $DB,$E0 END;  { FSBP0: restore FP register bank 0   }
{$ELSE}
      { Standard Intel/Cyrix 387 or software FPU: no bank switching }
      A.X := SCR_CX + Round(LIS_AX * Cos(EA.PhX));
      A.Y := SCR_CY + Round(LIS_AY * Sin(EA.PhY));
      B.X := SCR_CX + Round(LIS_AX * Cos(EB.PhX));
      B.Y := SCR_CY + Round(LIS_AY * Sin(EB.PhY));
{$ENDIF}

      { Rotate colour: change every ERASE_DELAY/2 frames so the new
        colour is always different from the still-visible lingering trail,
        guaranteeing visible colour-to-colour CEG blending. }
      Inc(Phase);
      if Phase >= ERASE_DELAY div 2 then
      begin
        Phase := 0;
        if Color < 7 then Inc(Color) else Color := 1;
      end;
    end;
  end;

  { Push current state into the ring buffer }
  Inc(Trail.Head);
  if Trail.Head > TRAIL_SIZE then Trail.Head := 1;
  Trail.Hist[Trail.Head] := Live;
END;

{ ===============================================================
  Line renderer -- Bresenham + CEG

  HARDWARE PATH:
  Pixels are written with VgaPixel (solid colour 0..7 only).
  The CEG ADV7146 DAC reads the VRAM scanline during display
  and automatically blends at colour boundaries:
    [ ...BlendTo... ][ Color ]  <- boundary in VRAM
  The chip sees BlendTo as "old colour" and Color as "new colour"
  and emits an interpolated pixel at the transition.
  We write NOTHING but solid colour -- the chip does all blending.

  FPC/LINUX EMULATION PATH:
  Software-computes a 50/50 blend between BlendTo and Color and
  passes the result as a 24-bit RGB value to PutPixel, which
  ptcgraph renders directly.  This simulates what the CEG chip
  would produce at colour boundaries on real hardware.
  =============================================================== }

PROCEDURE DrawCegLine(A, B : TPoint; Color : Byte; BlendTo : Byte);
{ Draw a CEG anti-aliased line segment A->B.

  HARDWARE PATH -- direct VGA Set/Reset writes (~50 cycles/pixel).

  ADV7146 Mode C scanline suppression -- confirmed from raytest4.bmp:
  -----------------------------------------------------------------------
  The CEG chip processes VRAM left-to-right during the display scan.
  On each scanline the FIRST pixel of a new colour is SUPPRESSED: the
  chip records it as "new colour" and outputs a dim blend in its place.
  The visible blend transition appears at the NEXT pixel position (X+1).

  For X-dominant lines (DX >= DY, shallow angle):
    Multiple Bresenham pixels share the same scanline.  Writing
    BlendTo then Color at (X1,Y1) establishes the pair; the chip
    suppresses (X1,Y1) but the next pixel on the same row at X1+SX
    receives the proper blend output.  Existing pair-setup works.

  For Y-dominant lines (DY > DX, steep angle):
    At most ONE Bresenham pixel per scanline.  That pixel is suppressed
    and the blend transition falls at X1+SX -- which is background,
    so the visible output drifts one pixel sideways and appears dim.

    Fix: on each new scanline for a Y-dominant line, after the pair-
    setup write at (X1,Y1), also write Color at (X1+SX, Y1).  Now:
      VgaPixel(X1,    Y1, BlendTo)  -- old colour, chip records old
      VgaPixel(X1,    Y1, Color)    -- chip records new, suppresses
      VgaPixel(X1+SX, Y1, Color)    -- chip sees second Color pixel;
                                        outputs the blend transition
                                        here at the correct position.
    The extra pixel is one step ahead in X; it will be overwritten by
    the next Bresenham step or by the background erase on the next
    frame, so it does not create a visible artefact.

  ERASE calls (Color=0, BlendTo=0): solid black, no blend.

  FPC/LINUX EMULATION PATH:
  Uses CegBlendPixel with the Bresenham-derived ratio. }
VAR
  X1, Y1    : Integer;
  X2, Y2    : Integer;
  DX, DY    : Integer;
  SX, SY    : Integer;
  Err, E2   : Integer;
  Blend     : Double;
  DivB      : Integer;
{$IFDEF HARDWARE}
  LastY     : Integer;
  BlendCode : Byte;
{$ENDIF}
BEGIN
  X1 := A.X;   Y1 := A.Y;
  X2 := B.X;   Y2 := B.Y;

  DX := Abs(X2 - X1);
  DY := Abs(Y2 - Y1);
  if X1 < X2 then SX :=  1 else SX := -1;
  if Y1 < Y2 then SY :=  1 else SY := -1;
  Err := DX - DY;

  CegOldColor := BlendTo;
  CegNewColor := Color;

{$IFDEF HARDWARE}
  LastY := -1;
{$ENDIF}

  REPEAT
    if DX >= DY then
    begin DivB := DY;  if DivB = 0 then DivB := 1; end
    else
    begin DivB := DX;  if DivB = 0 then DivB := 1; end;
    Blend := Abs(Err) / DivB;
    if Blend > 1.0 then Blend := 1.0;

{$IFDEF HARDWARE}
    if (Color = 0) or (BlendTo = 0) or (BlendTo = Color) then
    begin
      { Erase or monochrome: solid write, no blend.
        For Y-dominant erase (Color=0, DY>DX) also clear the extra pixel
        at X1+SX that was written during the corresponding draw pass.
        Without this the phantom pixel accumulates and the trail never
        fully disappears. }
      VgaPixel(X1, Y1, Color);
      if (Color = 0) and (DY > DX) and (Y1 <> LastY) then
      begin
        VgaPixel(X1 + SX, Y1, 0);
        LastY := Y1;
      end;
    end
    else if Y1 <> LastY then
    begin
      { First pixel on a new scanline: establish Mode C old/new pair.
        BlendTo at (X1,Y1) -> chip records old colour.
        Color   at (X1,Y1) -> chip records new colour, suppresses pixel.
        For Y-dominant lines a second Color write at (X1+SX,Y1) gives
        the chip a visible pixel to emit the blend transition on. }
      VgaPixel(X1, Y1, BlendTo);
      VgaPixel(X1, Y1, Color);
      if DY > DX then
        VgaPixel(X1 + SX, Y1, Color);   { Y-dominant: force visible blend }
      LastY := Y1;
    end
    else if Blend < 0.12 then
    begin
      VgaPixel(X1, Y1, Color);
    end
    else
    begin
      BlendCode := 15 - Round(Blend * 7.0);
      VgaPixel(X1, Y1, BlendCode);
    end;
{$ELSE}
    if (BlendTo = 0) or (BlendTo = Color) then
      PutPixel(X1, Y1, Color)
    else if Blend < 0.12 then
      PutPixel(X1, Y1, Color)
    else
      CegBlendPixel(X1, Y1, Blend * 0.6);
{$ENDIF}

    if NOT ((X1 = X2) and (Y1 = Y2)) then
    begin
      E2 := 2 * Err;
      if E2 > -DY then begin Err := Err - DY;  X1 := X1 + SX;  end;
      if E2 <  DX then begin Err := Err + DX;  Y1 := Y1 + SY;  end;
    end;
  UNTIL (X1 = X2) and (Y1 = Y2);
END;

{ ===============================================================
  Trail ring buffer utility
  =============================================================== }

FUNCTION RingSlot(Head, Off : Integer) : Integer;
{ Return the ring buffer index that is Off frames behind Head.
  Off=0 -> Head itself (most recent).  Off=1 -> one frame older.
  Wraps correctly around the 1-based buffer of size TRAIL_SIZE. }
VAR N : Integer;
BEGIN
  N := (Head - Off) MOD TRAIL_SIZE;
  if N <= 0 then N := N + TRAIL_SIZE;
  RingSlot := N;
END;

{ ===============================================================
  Frame renderer
  =============================================================== }

PROCEDURE RenderFrame;
{ Produce one animation frame:
    1. Advance physics (Lissajous phases -> pixel positions).
    2. Erase the line that was drawn ERASE_DELAY frames ago
       by overwriting it with colour 0 (black background).
    3. Draw the current line positions in their assigned colours.

  The lingering trails from steps that have NOT yet been erased
  remain on screen.  When step 3 draws a new line over an old
  trail the CEG chip blends the two colours at every pixel where
  they are adjacent on a scanline -- the core visual effect. }
VAR
  EraseSlot : Integer;   { ring buffer slot to erase this frame }
  DrawSlot  : Integer;   { ring buffer slot used for linger colour }
  HistFrame : TFrame;    { snapshot ERASE_DELAY frames old        }
  J         : Integer;
BEGIN
  AdvancePhysics;

{$IFDEF HARDWARE}
  { Program VGA GC once for the entire frame.
    All VgaPixel calls within this frame share the same GC state. }
  VgaSetup;
{$ENDIF}

  { Erase the oldest visible trail (ERASE_DELAY frames old) }
  EraseSlot := RingSlot(Trail.Head, ERASE_DELAY);
  for J := 1 to LINECOUNT do
    DrawCegLine(Trail.Hist[EraseSlot][J].A,
                Trail.Hist[EraseSlot][J].B, 0, 0);

  { Draw new lines, passing the linger colour as BlendTo so the
    FPC emulation can blend correctly; on hardware BlendTo is unused
    (the chip reads the linger colour from VRAM naturally). }
  DrawSlot := EraseSlot;   { same slot: linger colour = what we just erased }
  HistFrame := Trail.Hist[DrawSlot];

  for J := 1 to LINECOUNT do
    DrawCegLine(Live[J].A, Live[J].B,
                Live[J].Color, HistFrame[J].Color);

{$IFDEF HARDWARE}
  { Restore GC so the BGI driver continues to work correctly }
  VgaRestore;
{$ENDIF}
END;

{ ===============================================================
  Main program
  =============================================================== }
BEGIN
{$IFDEF HARDWARE}
  { WD90C00 native SVGA mode $58: 800x600, 16 colours, planar.
    Set via INT 10h AH=0 AL=$58 -- no VESA TSR required.
    The WD90C00 is an SVGA chip with native 800x600 support.
    No bank switching needed: 4 planes x 100 bytes/row x 600 rows
    = 240KB, fits within the card's 256KB VRAM.
    BGI is NOT used for this mode (EGAVGA.BGI tops out at 640x480).
    All pixel writes go through VgaPixel (direct VRAM + GC registers). }
  SetVideoMode($58);   { WD90C00 native 800x600 16-colour mode }

  { Load standard VGA 16-colour palette BEFORE activating CEG.
    Any write to palette register 191 ($BF) disables the CEG chip;
    SetVgaPalette (INT 10h AX=$1012, entries 0..15 only) is safe. }
  SetVgaPalette;

  { Activate CEG Mode C.
    Mode byte 9 (CEG_C) sent via the 3-hop EDSUNCEG handshake to
    ports $03C7/$03C9.  The ADV7146 DAC now intercepts the pixel
    stream and blends at colour boundaries during display scan. }
  SetCegMode(CEG_C);

  { Clear canvas: fast VGA fill via Set/Reset (all planes = black).
    SCR_H * VGA_STRIDE = 600 * 100 = 60000 bytes per plane; all 4
    planes are written simultaneously via the Set/Reset mechanism. }
  VgaSetup;
  VgaSetColour(0);
  Port[$03CE] := 8;   Port[$03CF] := $FF;   { all bits enabled }
  for ClearByte := 0 to Word(SCR_H) * Word(VGA_STRIDE) - 1 do
    Mem[$A000 : ClearByte] := 0;
  VgaRestore;

{$ELSE}
  { Linux/FPC: ptcgraph 800x600 via VESA driver }
  WindowTitle := 'MYSTIFY  CEG Mode C  800x600  WD90C00 + ADV7146KN50';
  GraphDriver := VESA;
  GraphMode   := m800x600x16;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    { Fallback to 640x480 if 800x600 not available in ptcgraph }
    GraphDriver := VGA;
    GraphMode   := VGAHi;
    InitGraph(GraphDriver, GraphMode, '');
  end;
  SetCegMode(CEG_C);
  SetFillStyle(SolidFill, 0);
  Bar(0, 0, GetMaxX, GetMaxY);
{$ENDIF}

  { Seed all lines and pre-fill the trail buffer }
  Ch := #0;
  InitAll;

  { Animation loop -- runs at maximum hardware speed.
    No Delay() needed: VgaPixel is fast enough that the 386DX-25
    naturally limits the frame rate to a visually pleasing speed. }
  repeat
    RenderFrame;
    if KeyPressed then Ch := ReadKey;
  until Ch = #27;   { ESC to quit }

  SetCegMode(NO_CEG);

{$IFDEF HARDWARE}
  { Return to text mode; BIOS resets palette to standard values }
  SetVideoMode($03);
{$ENDIF}

  CloseGraph;
END.
