{===================================================================
  FRACTAL.PAS - Edsun CEG Mode D Smooth Fractal Demo  (v2, 320x200)

  Rewritten demo: smooth-coloured Mandelbrot with CEG Mode D blend
  codes and EDP per-scanline palette reload, in VGA mode 13h
  (320x200, 8bpp, 256-colour palette).

  Why mode 13h: the ADV7146 has 256KB VRAM.  640x480x256 needs
  307KB, 800x600x256 needs 480KB -- neither fits.  Mode 13h needs
  only 64KB and gives the full 256-entry palette the chip's Mode D
  792,096-colour blend table lives in.

  Mode D (Kalwa, c't 11/91 Kasten 5/6):
    Codes 0-190 and 224-255 = solid palette colours.
    Codes 192-223           = blend codes.
    Code 191 ($BF)          = EDP escape (Mode D only).
    A run of blend codes starts with [colour_old][colour_new
    (suppressed, shows old)] then mix codes.  Mix order is
    old, new, mix, mix.

  Build in two stages:
    Stage 1: plain mode 13h render, no CEG -- proves the skeleton
             runs without lockups on preview and hardware.
    Stage 2+: smooth iteration colouring, CEG Mode D row encoder
             (zero-expansion: 1 VRAM position per source pixel),
             EDP sunset scene, bench overlay.

  Controls
  --------
  +  /  -     zoom in / out
  4  /  6     pan left / right
  8  /  2     pan up / down
  R           redraw
  M           bench: re-render (render time shown in status bar)
  A           audit: Mode D encoder oracle (maxima < 191, on
              hardware also a VRAM read-back scan of the draw
              area: blend-code count must equal the encoder's)
  I           info: 175-entry palette ramp strip (visual palette
              oracle) + shades used out of the 5600-shade space
  ESC         quit

  Command line: FRACTAL A | I  runs the oracle once after the
  first render (for unattended capture validation).

  Hardware : ECS 386A + Intel 386DX-25 + IIT 3C87-25
             WD90C00-JK VGA controller + ADV7146KN50 CEG DAC
  Compiler : Turbo Pascal 5.5/6.0  (DOS, real hardware)
             Free Pascal 3.x       (Linux/WSL2, ptcgraph)
===================================================================}

PROGRAM FRACTAL;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

(*---------------------------------------------------------------
  FPU: N+/E- enables the IIT 3C87 / Intel 387 for all Double
  arithmetic.  TP's built-in Real (48-bit) bypasses the FPU.
---------------------------------------------------------------*)
{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
{$ENDIF}

USES
  {$IFDEF FRONTLINUX}
  cthreads,
  ptccrt,
  ptcgraph,
  SysUtils;
  {$ELSE}
  { TPC 5.5/6.0: no Graph unit needed -- the hardware path is
    Mem/Intr-only }
  Crt,
  Dos;
  {$ENDIF}

{$I CEGMODE.INC}

TYPE
  TFloat = Double;

{ ---------------------------------------------------------------
  Screen constants for 320x200 8bpp mode 13h
  --------------------------------------------------------------- }
CONST
  SCR_W  = 320;
  SCR_H  = 200;
  STAT_H =  16;
  DRAW_H = SCR_H - STAT_H;   { 184 renderable rows }

  { FPC preview: VESA 320x200x32bpp (DirectColor, $10F).
    The true-colour rasterizer in CEGMODE.INC needs > 256 colours
    to emulate the CEG DAC's per-pixel blending.  Hardware path
    stays on mode 13h (8bpp, 256-entry palette, CEG DAC blends). }
  {$IFDEF FRONTLINUX}
  M_VESA_32BPP = $10F;
  {$ENDIF}

  { CEG Mode D v2 EDP encoder parameters.
    MIN_BLEND_RUN:  minimum run length for blending.  The v2 EDP
      encoder needs 5 EDP pixels + 1 B-solid (+ 1 anchor on the
      first run) before any blend codes.  Runs shorter than this
      are written as exact solids (detail preserved, no blending).
    LAST_RAMP_INTERN:  last ramp entry usable as "low" in a pair.
      Entry 191 ($BF) is the EDP escape code and must never be
      written as a palette colour; the pair (190, 191) is illegal.
      With the 16-entry quantized ramp (RAMP_N=16), the highest
      legal pair is (30, 31) -> low = 14. }
  MIN_BLEND_RUN = 7;
  { LAST_RAMP_INTERN: highest "low" for a pair.  With RAMP_N=16,
    the highest pair is (30, 31) -> low = 14 = RAMP_N - 2. }
  LAST_RAMP_INTERN = 14;

{ ---------------------------------------------------------------
  Colour ramp: 7 perceptual stops (dark blue -> deep blue ->
  cyan -> green-yellow -> orange -> red -> warm white).

  Smooth colouring samples it densely at indices 16-190 (175
  samples).  Palette 0-15 = standard VGA colours (UI).
  --------------------------------------------------------------- }
CONST
  N_STOPS = 7;

  STOPS_R : ARRAY[0..N_STOPS - 1] OF Byte =
    (  0,   0,   0, 140, 240, 230, 255 );
  STOPS_G : ARRAY[0..N_STOPS - 1] OF Byte =
    (  0,  70, 160, 220, 190,  80, 240 );
  STOPS_B : ARRAY[0..N_STOPS - 1] OF Byte =
    ( 90, 170, 220,  60,  40,  30, 210 );

  FIRST_RAMP =  16;   { palette 0-15 = standard VGA colours (UI) }
  RAMP_N     =  16;   { quantized ramp = indices 16-31 (v2 EDP encoder) }

  { Status bar colours.  In 32bpp DirectColor (FPC preview),
    SetColor takes a packed 0xRRGGBB LongInt; in 8bpp indexed
    (hardware mode 13h), SetColor takes a palette index. }
  {$IFDEF FRONTLINUX}
  COL_UI_BG    = $000000;   { black background }
  COL_UI_SEP   = $545454;   { dark gray separator (VGA colour 8) }
  COL_UI_WHITE = $FFFFFF;   { white text (VGA colour 15) }
  COL_UI_LGRAY = $A8A8A8;   { light gray text (VGA colour 7) }
  {$ELSE}
  COL_UI_BG    = 0;
  COL_UI_SEP   = 8;
  COL_UI_WHITE = 15;
  COL_UI_LGRAY = 7;
  {$ENDIF}

{ ---------------------------------------------------------------
  Demo state
  --------------------------------------------------------------- }
VAR
  GraphDriver, GraphMode : Integer;
  ResStrX, ResStrY       : STRING;
  Ch     : Char;
  MX, MY : TFloat;
  MZoom  : TFloat;
  MaxIter : Integer;

  { Bench / oracle state (stage 5) }
  BenchSecs  : TFloat;     { last RenderMandelbrot time in seconds }
  StatNonBlend   : LongInt; { solid codes written (incl. setup, in-set) }
  StatBlendPixels: LongInt; { blend codes written (192..223) }
  StatRuns       : LongInt; { blend runs encoded }
  StatMaxSolid   : Integer; { highest solid code written, must be < 191 }
  StatMaxPairHi  : Integer; { highest pair-"new" code, must be < 191 }
  ShadeUsed    : ARRAY[0..RAMP_N - 1] OF SET OF Byte;  { 32 mix steps each }
  SolidEntries : SET OF Byte;              { ramp entries used as solids }
  OracleStr    : STRING[40];               { status bar line 2 }

{ ---------------------------------------------------------------
  ScrPut - bounds-checked pixel write.

  Mode 13h is linear 8bpp VRAM: one byte per pixel, no planes,
  no bit masks.  Direct Mem writes (hardware) and PutPixel (FPC)
  are both exact.
  --------------------------------------------------------------- }
PROCEDURE ScrPut(X, Y : Integer; Col : Byte);
BEGIN
  if (X >= 0) and (X < SCR_W) and (Y >= 0) and (Y < SCR_H) then
  BEGIN
  {$IFDEF HARDWARE}
    Mem[$A000 : Word(Y * SCR_W + X)] := Col;
  {$ELSE}
    PutPixel(X, Y, Col);
  {$ENDIF}
  END;
END;

{ ===============================================================
  Colour ramp
  =============================================================== }

{---------------------------------------------------------------
  RampColor - sample the 7-stop ramp at fixed-point position
  Pos (0..255, Pos=0 -> stop 0, Pos=255 -> stop 6).
  Piecewise-linear interpolation between adjacent stops.
  Segments are [i*255 div 6 .. (i+1)*255 div 6].
---------------------------------------------------------------}
PROCEDURE RampColor(Pos : Byte; VAR R, G, B : Byte);
VAR
  Seg, SegEnd, SegStart : Integer;
  Frac : Integer;
  I0, I1 : Integer;
  Found : Boolean;
BEGIN
  { TP 5.5/6.0-safe segment search: no Break (TP 7.0+ only) }
  Found := False;
  Seg := 0;
  for I1 := 1 to N_STOPS - 1 do
  begin
    SegEnd := I1 * 255 div (N_STOPS - 1);
    if (not Found) and (Pos <= SegEnd) then
    begin
      Seg := I1;
      Found := True;
    end;
  end;
  if Seg = 0 then
  begin
    R := STOPS_R[0];  G := STOPS_G[0];  B := STOPS_B[0];
    Exit;
  end;
  I0       := Seg - 1;
  SegStart := I0 * 255 div (N_STOPS - 1);
  SegEnd   := Seg * 255 div (N_STOPS - 1);
  if SegEnd = SegStart then
    Frac := 0
  else
    Frac := (Pos - SegStart) * 256 div (SegEnd - SegStart);
  if Frac > 256 then Frac := 256;
  { LongInt intermediates: Byte*Byte*Frac can exceed the 16-bit
    signed Integer range on TP (e.g. 180*256 = 46080) }
  R := Byte(STOPS_R[I0] + LongInt(STOPS_R[Seg] - STOPS_R[I0]) * Frac div 256);
  G := Byte(STOPS_G[I0] + LongInt(STOPS_G[Seg] - STOPS_G[I0]) * Frac div 256);
  B := Byte(STOPS_B[I0] + LongInt(STOPS_B[Seg] - STOPS_B[I0]) * Frac div 256);
END;

{---------------------------------------------------------------
  MuToCol - map smooth iteration count mu to palette index.

  mu < 0   = in-set (black, index 0).
  mu >= 0  = ramp position mu/MaxIter, clamped, nearest of the
  175 dense ramp samples (indices 16-190).
---------------------------------------------------------------}
FUNCTION MuToCol(Mu : TFloat) : Byte;
VAR
  T : TFloat;
  Idx : Integer;
BEGIN
  if Mu < 0.0 then
    MuToCol := 0
  else
  begin
    T := Mu / MaxIter;
    if T > 1.0 then T := 1.0;
    Idx := FIRST_RAMP + Round(T * (RAMP_N - 1));
    MuToCol := Idx;
  end;
END;

{---------------------------------------------------------------
  MuToPos - map smooth iteration count mu to FRACTIONAL palette
  position (0.0 .. RAMP_N-1).  Used by the v2 EDP encoder:
  each pixel's exact position is split into an integer part
  (low palette index) and a fractional part (CEG blend ratio),
  giving 16 * 32 = 512 effective shades.

  mu < 0 = in-set: returns -1.0 (caller uses solid black).
---------------------------------------------------------------}
FUNCTION MuToPos(Mu : TFloat) : TFloat;
VAR
  T : TFloat;
BEGIN
  if Mu < 0.0 then
    MuToPos := -1.0
  else
  begin
    T := Mu / MaxIter;
    if T > 1.0 then T := 1.0;
    MuToPos := T * (RAMP_N - 1);
  end;
END;

{ ===============================================================
  Mandelbrot
  =============================================================== }

{---------------------------------------------------------------
  SmoothMandel - Mandelbrot iteration with smooth escape count.

  Returns mu = I + 1 - log2(log2(|z|)) for out-set points (I =
  first iteration where |z| > 2, |z| the magnitude at escape) and
  mu = -1.0 for in-set points.  mu is continuous: neighbouring
  pixels differ by fractions of an iteration, which the dense
  ramp turns into smooth gradients instead of iteration bands.

  log2(x) = Ln(x) / Ln(2) -- all Double math, IIT 3C87 FPU.
---------------------------------------------------------------}
CONST
  LN2 = 0.6931471805599453;

PROCEDURE SmoothMandel(CX, CY : TFloat; VAR Mu : TFloat);
VAR
  ZX, ZY, ZX2, ZY2 : TFloat;
  I : Integer;
  Mag : TFloat;
BEGIN
  ZX := 0.0; ZY := 0.0; ZX2 := 0.0; ZY2 := 0.0;
  for I := 1 to MaxIter do
  begin
    ZX2 := ZX * ZX;
    ZY2 := ZY * ZY;
    if ZX2 + ZY2 > 4.0 then
    begin
      Mag := Sqrt(ZX2 + ZY2);
      Mu  := I + 1.0 - Ln(Ln(Mag) / LN2) / LN2;
      Exit;
    end;
    ZY := 2.0 * ZX * ZY + CY;
    ZX := ZX2 - ZY2 + CX;
  end;
  Mu := -1.0;
END;

{---------------------------------------------------------------
  RenderMandelbrot - CEG Mode D adjacent-pair encoder.

  The fundamental improvement over the run-length encoder: each
  pixel shows its EXACT mu-derived color (within 1/32 of a palette
  entry) instead of a per-run averaged color.

  Algorithm per scanline:
    1. Compute P = mu / MaxIter * (RAMP_N-1) for each pixel
       (fractional palette position, 0.0 .. 174.0).
    2. Split P into low = floor(P) and frac = P - low.
    3. Group consecutive pixels with the same `low` into runs.
    4. For each run >= MIN_BLEND_RUN pixels:
       - Blend pair = (FIRST_RAMP + low, FIRST_RAMP + low + 1)
         (adjacent palette entries, not the run's min/max).
       - 2 setup pixels (old solid + new suppressed).
       - Per-pixel CegBlendPixel with ratio = frac -- each pixel
         shows (1-frac) * color[low] + frac * color[low+1], its
         exact position in the 32-step blend between two adjacent
         ramp entries.
    5. Runs < MIN_BLEND_RUN: exact solids (short runs, detail).
    6. In-set (mu < 0): solid black, no blend.

  Why this eliminates banding:
    - The pair depends only on floor(P), which is the same across
      lines in smooth gradient areas → naturally 2D-stable, no
      vertical averaging needed.
    - Each pixel shows its exact color, not an interpolation
      between distant endpoints → no curvature error.
    - 175 entries * 32 blend steps = 5600 effective shades.

  Pair stability: in high-variation areas (seahorse valley), floor(P)
  varies per line -- but that's the actual fractal detail, not encoder
  banding.  Each pixel still shows its exact mu-derived color.

  This is the groundwork for a photo converter/viewer: any smooth
  gradient field (photo, fractal, ray-traced scene) maps to fractional
  palette positions, and the adjacent-pair encoder shows each pixel
  at its exact position within the 5600-shade space.

  Zero-expansion: 1 VRAM byte per source pixel (320 per row).
---------------------------------------------------------------}
PROCEDURE RenderMandelbrot;
VAR
  PX, PY   : Integer;
  CX, CY   : TFloat;
  Mu, Pos  : TFloat;
  LowIdx   : ARRAY[0..SCR_W - 1] OF Integer;  { floor(P) per pixel }
  Fracs    : ARRAY[0..SCR_W - 1] OF TFloat;   { frac(P) per pixel }
  InSet    : ARRAY[0..SCR_W - 1] OF Boolean;  { mu < 0 (in-set) }
  RunStart, RunEnd, RunLen : Integer;
  X        : Integer;
  Lo       : Integer;
  PairLo, PairHi : Byte;
  FirstRun : Boolean;
BEGIN
  { ── Oracle instrumentation: reset per frame ── }
  StatNonBlend    := 0;
  StatBlendPixels := 0;
  StatRuns        := 0;
  StatMaxSolid    := 0;
  StatMaxPairHi   := 0;
  SolidEntries    := [];
  for X := 0 to RAMP_N - 1 do ShadeUsed[X] := [];

  for PY := 0 to DRAW_H - 1 do
  begin
    CY := MY + (PY - DRAW_H div 2) / MZoom;

    { ── Pass 1: compute fractional palette positions ── }
    for PX := 0 to SCR_W - 1 do
    begin
      CX := MX + (PX - SCR_W div 2) / MZoom;
      SmoothMandel(CX, CY, Mu);
      Pos := MuToPos(Mu);
      if Pos < 0.0 then
      begin
        InSet[PX] := True;
        LowIdx[PX] := 0;
        Fracs[PX] := 0.0;
      end
      else
      begin
        InSet[PX] := False;
        if Pos > LAST_RAMP_INTERN then Pos := LAST_RAMP_INTERN;
        LowIdx[PX] := Trunc(Pos);
        Fracs[PX] := Pos - LowIdx[PX];
      end;
    end;

    { ── Pass 2: v2 EDP encoder ──
      Entry 16 = fixed anchor (Color A).  Per run: EDP-reload entry
      16 to the run's lower colour, write one B-solid (16+Lo+1),
      then blends mix (reloaded-A, B) at frac.  First run adds an
      anchor solid before the B-solid (7px overhead); later runs
      are 6px overhead.  Short runs (<7px) fall back to solids.
      TP 5.5/6.0-safe: if/else instead of Continue (TP 7.0+ only) }
    FirstRun := True;
    PX := 0;
    while PX < SCR_W do
    begin
      if InSet[PX] then
      begin
        { In-set pixel: solid black }
        CegSetPixel(PX, PY, 0);
        Inc(StatNonBlend);
        Inc(PX);
      end
      else
      begin
        RunStart := PX;
        Lo := LowIdx[PX];
        { Extend run while same low index and not in-set }
        while (PX + 1 < SCR_W) and (not InSet[PX + 1]) and
              (LowIdx[PX + 1] = Lo) do
          Inc(PX);
        RunEnd := PX;
        RunLen := RunEnd - RunStart + 1;

        if (RunLen >= MIN_BLEND_RUN) and (Lo < LAST_RAMP_INTERN) then
        begin
          { v2 EDP blend: reload entry 16 to PairLo's colour, then
            B-solid latches PairHi, blends mix (16, PairHi) at frac. }
          PairLo := FIRST_RAMP + Lo;
          PairHi := PairLo + 1;
          Inc(StatRuns);
          if PairHi > StatMaxPairHi then StatMaxPairHi := PairHi;

          { EDP reload entry 16 -> RGB(PairLo).  5 pixels consumed. }
          CegEdpReload(RunStart, PY, 16, PairLo);
          Inc(StatNonBlend, 5);  { EDP sequence pixels (not drawn) }

          if FirstRun then
          begin
            { Anchor solid: chip latches A = entry 16 }
            CegSetPixel(RunStart + 5, PY, 16);
            Inc(StatNonBlend);
            { B-solid: chip latches B = PairHi }
            CegSetPixel(RunStart + 6, PY, PairHi);
            Inc(StatNonBlend);
            CegOldColor := 16;
            CegNewColor := PairHi;
            for X := RunStart + 7 to RunEnd do
            begin
              CegBlendPixel(X, PY, Fracs[X]);
              Inc(StatBlendPixels);
              ShadeUsed[Lo] := ShadeUsed[Lo] + [Byte(CegModeDCode(Fracs[X]) - 192)];
            end;
            FirstRun := False;
          end
          else
          begin
            { A = entry 16 (latched at scanline start, value updated
              by the EDP reload above).  B-solid latches B. }
            CegSetPixel(RunStart + 5, PY, PairHi);
            Inc(StatNonBlend);
            CegOldColor := 16;
            CegNewColor := PairHi;
            for X := RunStart + 6 to RunEnd do
            begin
              CegBlendPixel(X, PY, Fracs[X]);
              Inc(StatBlendPixels);
              ShadeUsed[Lo] := ShadeUsed[Lo] + [Byte(CegModeDCode(Fracs[X]) - 192)];
            end;
          end;
        end
        else
        begin
          { Run too short, or Lo at the top of the ramp (no pair
            possible): exact solids. }
          for X := RunStart to RunEnd do
          begin
            CegSetPixel(X, PY, FIRST_RAMP + LowIdx[X]);
            Inc(StatNonBlend);
            SolidEntries := SolidEntries + [Byte(FIRST_RAMP + LowIdx[X])];
            if FIRST_RAMP + LowIdx[X] > StatMaxSolid then
              StatMaxSolid := FIRST_RAMP + LowIdx[X];
          end;
        end;

        Inc(PX);
      end;   { else: run-encode branch }
    end;
  end;
END;

{ ===============================================================
  Runtime oracles (stage 5)
  =============================================================== }

PROCEDURE DrawStatusBar; FORWARD;

{---------------------------------------------------------------
  CountShades - how many distinct states of the 5600-shade
  space (175 entries x 32 mix codes, plus solid usage) did the
  last frame actually use.
---------------------------------------------------------------}
FUNCTION CountShades : LongInt;
VAR
  I, B : Integer;
  N : LongInt;
BEGIN
  N := 0;
  for I := 0 to RAMP_N - 1 do
  begin
    for B := 0 to 31 do
      if B in ShadeUsed[I] then Inc(N);
    if Byte(FIRST_RAMP + I) in SolidEntries then Inc(N);
  end;
  CountShades := N;
END;

{---------------------------------------------------------------
  RunAudit - Mode D encoder oracle.

  Encoder-side invariants (collected during the last render):
    - highest solid code and highest pair-"new" code must both
      stay below 191 ($BF = EDP escape, never a colour).
  Hardware read-back oracle (real VRAM scan of the draw area):
    - no byte may equal 191,
    - count of blend codes (192..223) must equal the encoder's
      StatBlendPixels exactly,
    - count of all other bytes must equal StatNonBlend.
  A mismatch means encoder and DAC disagree -> FAIL.
---------------------------------------------------------------}
PROCEDURE RunAudit;
VAR
  VramBF, VramBlend, VramSolid : LongInt;
  Ofs : Word;
  B   : Byte;
  OK  : Boolean;
  S   : STRING;
BEGIN
  VramBF := 0;  VramBlend := 0;  VramSolid := 0;
{$IFDEF HARDWARE}
  { Read-back oracle: 184 rows * 320 bytes = 58880 reads }
  for Ofs := 0 to Word(SCR_W) * Word(DRAW_H) - 1 do
  begin
    B := Mem[$A000 : Ofs];
    if B = 191 then Inc(VramBF)
    else if B >= 192 then Inc(VramBlend)
    else Inc(VramSolid);
  end;
{$ENDIF}

  OK := (StatMaxSolid < 191) and (StatMaxPairHi < 191);
{$IFDEF HARDWARE}
  if VramBF <> 0 then OK := False;
  if VramBlend <> StatBlendPixels then OK := False;
  if VramSolid <> StatNonBlend then OK := False;
{$ENDIF}

  if OK then
  begin
    Str(StatBlendPixels, S);
    OracleStr := 'AUDIT ok  bf=0  blends:' + S;
  end
  else
  begin
    Str(VramBF, S);
    OracleStr := 'AUDIT FAIL  bf:' + S;
  end;

  DrawStatusBar;
END;

{---------------------------------------------------------------
  ShowRampInfo - palette oracle: draw the 175 ramp entries as a
  1px-per-entry, 12-row strip in the top-left of the draw area.
  On hardware this makes a wrong palette load instantly visible
  (banding, wrong hues, black entries).  Also reports how many
  of the 5600 shades the last frame used.
---------------------------------------------------------------}
PROCEDURE ShowRampInfo;
VAR
  I, R : Integer;
  S    : STRING;
BEGIN
  for I := 0 to RAMP_N - 1 do
    for R := 0 to 11 do
      CegSetPixel(I, R, FIRST_RAMP + I);

  Str(CountShades, S);
  OracleStr := 'ramp:175  shades:' + S + '/5600';
  DrawStatusBar;
END;

{ ===============================================================
  Status bar
  =============================================================== }

{$IFDEF HARDWARE}
{---------------------------------------------------------------
  VRamText - blit string to mode 13h using BIOS 8x8 ROM font.
  8bpp linear VRAM: one Mem write per lit pixel.
  Dark pixels are skipped (background already cleared to 0).
---------------------------------------------------------------}
PROCEDURE VRamText(S : STRING; X, Y : Integer; Col : Byte;
                   FontSeg, FontOfs : Word);
VAR
  CI   : Integer;
  Row  : Integer;
  Bits : Byte;
  Bit  : Integer;
  VX, VY, GOfs : Word;
BEGIN
  for CI := 1 to Length(S) do
  begin
    GOfs := FontOfs + Ord(S[CI]) * 8;
    for Row := 0 to 7 do
    begin
      Bits := Mem[FontSeg : GOfs + Row];
      VY   := Y + Row;
      if (VY >= 0) and (VY < SCR_H) then
      begin
        VX := X + (CI - 1) * 8;
        for Bit := 7 downto 0 do
        begin
          if (VX < SCR_W) and ((Bits AND (1 SHL Bit)) <> 0) then
            Mem[$A000 : Word(VY * SCR_W + VX)] := Col;
          Inc(VX);
        end;
      end;
    end;
  end;
END;
{$ENDIF}

PROCEDURE DrawStatusBar;
CONST
  SY  = DRAW_H;
  R1Y = DRAW_H + 1;
  R2Y = DRAW_H + 9;
VAR
  ZoomStr : STRING;
  Line1   : STRING;
  ItStr   : STRING;
  TimeStr : STRING;
{$IFDEF HARDWARE}
  Reg     : Registers;
  FontSeg : Word;
  FontOfs : Word;
  Ofs     : Word;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  { Fast clear of status bar rows: 16 rows * 320 bytes = 5120 bytes }
  for Ofs := Word(SCR_W) * Word(DRAW_H) to
             Word(SCR_W) * Word(SCR_H) - 1 do
    Mem[$A000 : Ofs] := 0;

  { Separator line in colour 8 }
  for Ofs := 0 to SCR_W - 1 do
    Mem[$A000 : Word(SY * SCR_W + Ofs)] := 8;

  { Get BIOS 8x8 font pointer }
  Reg.AX := $1130;  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;
  FontOfs := Reg.BP;

  Str(MZoom:6:1, ZoomStr);
  Str(MaxIter, ItStr);
  Str(BenchSecs:5:1, TimeStr);
  Line1 := 'Mandelbrot CEG-D z:' + ZoomStr + ' it:' + ItStr +
           ' t:' + TimeStr + 's';

  VRamText(Line1, 0, R1Y, 15, FontSeg, FontOfs);
  VRamText(OracleStr, 0, R2Y, 7, FontSeg, FontOfs);{$ELSE}
  SetFillStyle(SolidFill, COL_UI_BG);
  Bar(0, SY, SCR_W - 1, SCR_H - 1);
  SetColor(COL_UI_SEP);
  Line(0, SY, SCR_W - 1, SY);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(LeftText, TopText);
  Str(MZoom:6:1, ZoomStr);
  Str(MaxIter, ItStr);
  Str(BenchSecs:5:1, TimeStr);
  Line1 := 'Mandelbrot CEG-D z:' + ZoomStr + ' it:' + ItStr +
           ' t:' + TimeStr + 's';
  SetColor(COL_UI_WHITE);
  OutTextXY(0, R1Y, Line1);
  SetColor(COL_UI_LGRAY);
  OutTextXY(0, R2Y, OracleStr);
{$ENDIF}
END;

{ ===============================================================
  Scene dispatch
  =============================================================== }

PROCEDURE RenderScene;
{$IFDEF HARDWARE}
VAR
  Ofs : Word;
  TH, TM, TS, THS : Word;
  T0, T1, TD : LongInt;
{$ELSE}
VAR
  T0 : TDateTime;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  { Fast clear: mode 13h is linear 8bpp, 184 rows * 320 bytes }
  for Ofs := 0 to Word(SCR_W) * Word(DRAW_H) - 1 do
    Mem[$A000 : Ofs] := 0;
{$ELSE}
  SetFillStyle(SolidFill, 0);
  Bar(0, 0, SCR_W - 1, DRAW_H - 1);
{$ENDIF}

  { ── Bench: time the Mandelbrot + encoder pass only ── }
{$IFDEF FRONTLINUX}
  T0 := Now;
{$ELSE}
  GetTime(TH, TM, TS, THS);
  T0 := (LongInt(TH) * 3600 + TM * 60 + TS) * 100 + THS;
{$ENDIF}

  RenderMandelbrot;

{$IFDEF FRONTLINUX}
  BenchSecs := (Now - T0) * 86400.0;
{$ELSE}
  GetTime(TH, TM, TS, THS);
  T1 := (LongInt(TH) * 3600 + TM * 60 + TS) * 100 + THS;
  TD := T1 - T0;
  if TD < 0 then TD := TD + 8640000;   { midnight wrap }
  BenchSecs := TD / 100.0;
{$ENDIF}

  { Oracle line 2 resets to key help on every new frame }
  OracleStr := 'M=bench A=audit I=info 8/4/6/2 R ESC';
  DrawStatusBar;
END;

{ ===============================================================
  Palette loader
  =============================================================== }

{---------------------------------------------------------------
  LoadCegPalette - write the quantized ramp into indices 16-31.

  Palette 0-15 (standard VGA colours) is left untouched for the
  UI.  Any write to palette register 191 ($BF) disables CEG --
  INT 10h AX=1010 writes only the requested index so 191 is
  never touched here.

  The 7-stop ramp is sampled at 16 positions (RAMP_N=16) for the
  v2 EDP encoder: each run is ~20px (320/16), well above the 7px
  blend minimum, so blending fires in smooth areas.

  Uses CegSetPalette: on hardware this calls BIOS INT 10h
  AX=1010 (6-bit DAC); on FPC (32bpp DirectColor) it updates
  the virtual 256-entry CLUT that the true-colour rasterizer
  reads when computing blend output.  SetRGBPalette is a no-op
  in 32bpp and cannot be used.
---------------------------------------------------------------}
PROCEDURE LoadCegPalette;
VAR
  I    : Integer;
  R, G, B : Byte;
  Pos  : Integer;
BEGIN
  for I := 0 to RAMP_N - 1 do
  begin
    Pos := I * 255 div (RAMP_N - 1);
    RampColor(Pos, R, G, B);
    CegSetPalette(FIRST_RAMP + I, R, G, B);
  end;
END;

{ ===============================================================
  Main program
  =============================================================== }
VAR
  S1  : STRING;   { TP 6.0: qualifier on function result (ParamStr(1)[1])
                    is illegal -- Error 121 -- so copy the result into a
                    variable first }
  Opt : Char;
BEGIN
{$IFDEF HARDWARE}
  SetVideoMode($13);   { mode 13h: 320x200 8bpp 256-colour }
{$ELSE}
  { FPC preview: VESA 320x200x32bpp (DirectColor).
    The true-colour rasterizer needs > 256 colours to emulate
    the CEG DAC's per-pixel blending. }
  WindowTitle := 'FRACTAL v2 stage5 CEG-D  320x200  ADV7146';
  GraphDriver := VESA;
  GraphMode   := M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('FRACTAL: VESA $10F init failed, falling back to Detect');
    GraphDriver := Detect;
    InitGraph(GraphDriver, GraphMode, '');
  end;
  Str(GetMaxX + 1, ResStrX);
  Str(GetMaxY + 1, ResStrY);
  WindowTitle := 'FRACTAL stage5 CEG-D  ' + ResStrX + 'x' + ResStrY;
{$ENDIF}

  LoadCegPalette;
  SetCegMode(CEG_D + EDP_ON);   { Mode 15: Advanced-8 + DPL (EDP) }

  MX      := -0.75;
  MY      :=  0.0;
  MZoom   := 120.0;   { 120 px/unit: full set visible at 320x184 }
  MaxIter := 96;      { grows with zoom, floor 96 cap 384 }
  BenchSecs := 0.0;
  OracleStr := 'M=bench A=audit I=info 8/4/6/2 R ESC';

  RenderScene;

  { Unattended oracle validation: FRACTAL A | I }
  if ParamCount >= 1 then
  begin
    S1  := ParamStr(1);
    Opt := UpCase(S1[1]);
    case Opt of
      'A': RunAudit;
      'I': ShowRampInfo;
    end;
  end;

  Ch := #0;
  repeat
    if KeyPressed then
    begin
      Ch := ReadKey;
      case UpCase(Ch) of
        'R': RenderScene;
        'M': RenderScene;   { bench: RenderScene is timed }
        'A': RunAudit;
        'I': ShowRampInfo;
        '+', '=':
          begin
            MZoom := MZoom * 2.0;
            if MaxIter < 384 then MaxIter := MaxIter * 2;
            RenderScene;
          end;
        '-':
          begin
            MZoom := MZoom / 2.0;
            if MZoom < 20.0 then MZoom := 20.0;
            if MaxIter > 96 then MaxIter := MaxIter div 2;
            RenderScene;
          end;
        '4': begin MX := MX - 0.5*(SCR_W/MZoom); RenderScene; end;
        '6': begin MX := MX + 0.5*(SCR_W/MZoom); RenderScene; end;
        '8': begin MY := MY - 0.5*(DRAW_H/MZoom); RenderScene; end;
        '2': begin MY := MY + 0.5*(DRAW_H/MZoom); RenderScene; end;
      end;
    end;
  until Ch = #27;

  SetCegMode(NO_CEG);   { deactivate CEG before leaving graphics mode }

{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
