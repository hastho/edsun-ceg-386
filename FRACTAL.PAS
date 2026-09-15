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
  ESC         quit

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
  ptcgraph;
  {$ELSE}
  Crt,
  Dos,
  Graph;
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

  { CEG Mode D 2D-coherent row encoder parameters.
    MAX_SMOOTH_H:  horizontal (left/right) smoothness threshold.
      Adjacent pixels in the same scanline must differ by at most
      this many palette entries to be in the same blend run.
    VERT_AVG:  vertical endpoint averaging window.  Blend run
      endpoints (C1, C2) are averaged over VERT_AVG rows above and
      below the current scanline, stabilizing the blend pair across
      adjacent lines.  This eliminates line-to-line banding without
      requiring strict vertical smoothness at every pixel.
      VERT_AVG = 2: 5-row window (y-2, y-1, y, y+1, y+2).
    MIN_BLEND_RUN:  minimum run length for blending.  Each blend
      run needs 2 setup pixels (old solid + new suppressed) before
      any blend codes, so runs shorter than this are written as
      exact solids (detail preserved). }
  MAX_SMOOTH_H = 4;
  VERT_AVG     = 2;
  MIN_BLEND_RUN = 5;

  { Vertical stability threshold.  If the average absolute deviation
    of the endpoint colors across the VERT_AVG-row window exceeds
    this many palette entries, the mu field is too detailed for
    blending (e.g. the seahorse valley near the main cardioid
    boundary, where mu varies by 10-20 entries per line).  Such
    runs use exact solids -- no banding, fine detail preserved.
    Smooth areas (far from the set boundary, where mu varies by
    < 1 entry per line) keep their blends. }
  MAX_VERT_VAR = 3;

TYPE
  TRow = ARRAY[0..SCR_W - 1] OF Byte;   { one scanline of palette indices }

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
  RAMP_N     = 175;   { dense samples = indices 16-190 }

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
BEGIN
  Seg := 0;
  for I1 := 1 to N_STOPS - 1 do
  begin
    SegEnd := I1 * 255 div (N_STOPS - 1);
    if Pos <= SegEnd then
    begin
      Seg := I1;
      Break;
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
  R := Byte(STOPS_R[I0] + (STOPS_R[Seg] - STOPS_R[I0]) * Frac div 256);
  G := Byte(STOPS_G[I0] + (STOPS_G[Seg] - STOPS_G[I0]) * Frac div 256);
  B := Byte(STOPS_B[I0] + (STOPS_B[Seg] - STOPS_B[I0]) * Frac div 256);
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
  RenderMandelbrot - CEG Mode D 2D-coherent row encoder.

  Two-pass encoder with vertical endpoint averaging:

  Pass 1: compute mu -> palette index for all 320x184 pixels,
  stored in a sliding window of (2*VERT_AVG+1) rows centered on
  the current scanline.  Memory: 5 * 320 = 1600 bytes.

  Pass 2: for each scanline, find horizontally-smooth runs (as in
  the adaptive encoder).  For each smooth run >= MIN_BLEND_RUN:
    - Average the endpoint colors C1 and C2 over VERT_AVG rows
      above and below the current scanline.  This stabilizes the
      blend pair across adjacent lines, eliminating line-to-line
      banding: neighboring scanlines share most of the averaged
      rows, so their C1/C2 values are nearly identical.
    - Write per-pixel CegBlendPixel with the exact ratio
      (Idx[x] - C1) / (C2 - C1), so each pixel shows its actual
      mu-derived color -- not a linear interpolation that ignores
      the field's curvature.

  For detail edges and short runs: exact CegSetPixel solids.

  Zero-expansion: 1 VRAM byte per source pixel (320 per row).
---------------------------------------------------------------}
PROCEDURE RenderMandelbrot;
CONST
  NROWS = 2 * VERT_AVG + 1;   { 5 rows for VERT_AVG=2 }
VAR
  PX, PY   : Integer;
  CX, CY   : TFloat;
  Mu       : TFloat;
  Rows     : ARRAY[0..NROWS - 1] OF TRow;  { sliding window }
  CurRow   : Integer;   { index of current scanline in Rows[] }
  I, DY    : Integer;
  RunStart, RunEnd, RunLen : Integer;
  X        : Integer;
  C1, C2   : Byte;
  C1Sum, C2Sum : Integer;
  Cnt      : Integer;
  Ratio    : TFloat;
  RunMin, RunMax : Integer;  { run's actual color range }
  LoPair, HiPair : Integer;  { averaged pair's low/high }
  Brackets : Boolean;        { pair brackets the actual range }
  C1Dev, C2Dev : Integer;   { endpoint vertical deviation }
  Stable   : Boolean;        { endpoints stable enough for blending }
BEGIN
  { ── Pass 1: pre-compute all rows in the sliding window ── }
  for I := 0 to NROWS - 1 do
  begin
    DY := I - VERT_AVG;   { offset from current line }
    PY := DY;
    if (PY >= 0) and (PY < DRAW_H) then
    begin
      CY := MY + (PY - DRAW_H div 2) / MZoom;
      for PX := 0 to SCR_W - 1 do
      begin
        CX := MX + (PX - SCR_W div 2) / MZoom;
        SmoothMandel(CX, CY, Mu);
        Rows[I][PX] := MuToCol(Mu);
      end;
    end
    else
    begin
      { Out of bounds: fill with a sentinel (0 = black) }
      for PX := 0 to SCR_W - 1 do
        Rows[I][PX] := 0;
    end;
  end;
  CurRow := VERT_AVG;   { center of the window = current scanline }

  { ── Pass 2: encode each scanline ── }
  for PY := 0 to DRAW_H - 1 do
  begin
    PX := 0;
    while PX < SCR_W do
    begin
      RunStart := PX;

      { Extend the run while horizontally smooth }
      while (PX + 1 < SCR_W) and
            (Abs(Rows[CurRow][PX + 1] - Rows[CurRow][PX]) <= MAX_SMOOTH_H) do
        Inc(PX);
      RunEnd := PX;
      RunLen := RunEnd - RunStart + 1;

      if RunLen >= MIN_BLEND_RUN then
      begin
        { Vertically-averaged endpoint colors.
          Average Rows[Y_OFFSET][RunStart] and [RunEnd] over
          VERT_AVG rows above and below, clamped to image bounds. }
        C1Sum := 0;  C2Sum := 0;  Cnt := 0;
        for I := -VERT_AVG to VERT_AVG do
        begin
          DY := PY + I;
          if (DY >= 0) and (DY < DRAW_H) then
          begin
            { Find the right row in the sliding window }
            C1Sum := C1Sum + Rows[CurRow + I][RunStart];
            C2Sum := C2Sum + Rows[CurRow + I][RunEnd];
            Inc(Cnt);
          end;
        end;
        C1 := C1Sum div Cnt;
        C2 := C2Sum div Cnt;

        { ── Vertical stability check ──
          If the endpoint colors vary too much across the averaging
          window (average abs deviation > MAX_VERT_VAR), the mu
          field is too detailed for blending -- e.g. the seahorse
          valley near the main cardioid boundary, where mu varies
          by 10-20 entries per line.  Blending such runs produces
          severe line-to-line banding because the blend pair shifts
          per line.  Fall back to exact solids in these areas. }
        C1Dev := 0;  C2Dev := 0;
        for I := -VERT_AVG to VERT_AVG do
        begin
          DY := PY + I;
          if (DY >= 0) and (DY < DRAW_H) then
          begin
            C1Dev := C1Dev + Abs(Rows[CurRow + I][RunStart] - C1);
            C2Dev := C2Dev + Abs(Rows[CurRow + I][RunEnd] - C2);
          end;
        end;
        Stable := (C1Dev div Cnt <= MAX_VERT_VAR) and
                  (C2Dev div Cnt <= MAX_VERT_VAR);

        { ── Bracket check ──
          The averaged pair (C1, C2) is stable across lines but may
          NOT bracket the run's actual color range on the current
          line -- e.g. where the 5-row averaging window crosses the
          in-set boundary, pulling C1 toward black (0).  If the
          actual colors fall outside [C1, C2], the per-pixel blend
          ratio leaves [0,1] and CegBlendPixel clamps, showing C1
          or C2 instead of the actual color -- the solid-coloured
          banding seen after fine detail (Mandelbrot black hole).

          Fix: blend only if the pair brackets the run's actual
          min/max; otherwise fall back to exact solids.  Falls back
          exactly in the transition zones where fractal detail
          dominates, so those stay pixel-accurate. }
        RunMin := 255;  RunMax := 0;
        for X := RunStart to RunEnd do
        begin
          if Rows[CurRow][X] < RunMin then RunMin := Rows[CurRow][X];
          if Rows[CurRow][X] > RunMax then RunMax := Rows[CurRow][X];
        end;
        LoPair := C1;  if C2 < LoPair then LoPair := C2;
        HiPair := C1;  if C2 > HiPair then HiPair := C2;
        Brackets := (LoPair <= RunMin) and (HiPair >= RunMax);

        if Brackets and Stable and (RunMin <> RunMax) then
        begin
          { Setup blend pair with averaged endpoints }
          CegSetPixel(RunStart, PY, C1);
          if RunLen >= 2 then
            CegSetPixel(RunStart + 1, PY, C2);
          CegOldColor := C1;
          CegNewColor := C2;
          { Per-pixel blends with exact ratio -- guaranteed in [0,1]
            because the pair brackets the run's actual range. }
          for X := RunStart + 2 to RunEnd do
          begin
            Ratio := TFloat(Rows[CurRow][X] - C1) / TFloat(C2 - C1);
            CegBlendPixel(X, PY, Ratio);
          end;
        end
        else
          { Pair does not bracket the actual range, endpoints are
            vertically unstable (high-detail area), or uniform run:
            exact solids -- pixel-accurate, no banding. }
          for X := RunStart to RunEnd do
            CegSetPixel(X, PY, Rows[CurRow][X]);
      end
      else
        { Detail edge or short run: exact solids }
        for X := RunStart to RunEnd do
          CegSetPixel(X, PY, Rows[CurRow][X]);

      Inc(PX);
    end;

    { ── Shift the sliding window down by one row ── }
    { Move oldest row to bottom, recompute it as the newest }
    { Rotate: Rows[0..NROWS-2] = Rows[1..NROWS-1], Rows[NROWS-1] = new }
    Rows[0] := Rows[1];
    Rows[1] := Rows[2];
    Rows[2] := Rows[3];
    Rows[3] := Rows[4];
    DY := PY + 1 + VERT_AVG;   { newest row = PY + 1 + VERT_AVG }
    if DY < DRAW_H then
    begin
      CY := MY + (DY - DRAW_H div 2) / MZoom;
      for PX := 0 to SCR_W - 1 do
      begin
        CX := MX + (PX - SCR_W div 2) / MZoom;
        SmoothMandel(CX, CY, Mu);
        Rows[NROWS - 1][PX] := MuToCol(Mu);
      end;
    end
    else
      for PX := 0 to SCR_W - 1 do
        Rows[NROWS - 1][PX] := 0;
    { CurRow stays at VERT_AVG = center of window }
  end;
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

  Str(MZoom:7:1, ZoomStr);
  Line1 := 'Mandelbrot 320x200 CEG-D  z:' + ZoomStr;

  VRamText(Line1, 0, R1Y, 15, FontSeg, FontOfs);
  VRamText('+/-=zoom 8/4/6/2=pan R=redraw ESC=quit',
           0, R2Y, 7, FontSeg, FontOfs);{$ELSE}
  SetFillStyle(SolidFill, COL_UI_BG);
  Bar(0, SY, SCR_W - 1, SCR_H - 1);
  SetColor(COL_UI_SEP);
  Line(0, SY, SCR_W - 1, SY);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(LeftText, TopText);
  Str(MZoom:7:1, ZoomStr);
  Str(MaxIter, ItStr);
  Line1 := 'Mandelbrot 320x200 CEG-D  z:' + ZoomStr + '  it:' + ItStr;
  SetColor(COL_UI_WHITE);
  OutTextXY(0, R1Y, Line1);
  SetColor(COL_UI_LGRAY);
  OutTextXY(0, R2Y, '+/-=zoom 8/4/6/2=pan R=redraw ESC=quit');
{$ENDIF}
END;

{ ===============================================================
  Scene dispatch
  =============================================================== }

PROCEDURE RenderScene;
{$IFDEF HARDWARE}
VAR
  Ofs : Word;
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

  RenderMandelbrot;
  DrawStatusBar;
END;

{ ===============================================================
  Palette loader
  =============================================================== }

{---------------------------------------------------------------
  LoadCegPalette - write the dense ramp into indices 16-190.

  Palette 0-15 (standard VGA colours) is left untouched for the
  UI.  Any write to palette register 191 ($BF) disables CEG --
  INT 10h AX=1010 writes only the requested index so 191 is
  never touched here.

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
BEGIN
{$IFDEF HARDWARE}
  SetVideoMode($13);   { mode 13h: 320x200 8bpp 256-colour }
{$ELSE}
  { FPC preview: VESA 320x200x32bpp (DirectColor).
    The true-colour rasterizer needs > 256 colours to emulate
    the CEG DAC's per-pixel blending. }
  WindowTitle := 'FRACTAL v2 stage3 CEG-D  320x200  ADV7146';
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
  WindowTitle := 'FRACTAL stage3 CEG-D  ' + ResStrX + 'x' + ResStrY;
{$ENDIF}

  LoadCegPalette;
  SetCegMode(CEG_D + REP_ON);   { activate CEG Mode D + pixel replication }

  MX      := -0.75;
  MY      :=  0.0;
  MZoom   := 120.0;   { 120 px/unit: full set visible at 320x184 }
  MaxIter := 96;      { grows with zoom, floor 96 cap 384 }

  RenderScene;

  Ch := #0;
  repeat
    if KeyPressed then
    begin
      Ch := ReadKey;
      case UpCase(Ch) of
        'R': RenderScene;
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
