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

  { CEG Mode D row-encoder segment length.  Each segment is
    encoded as one CegHLine call: 2 setup pixels (old solid +
    new suppressed) + (SEG_LEN-2) blend codes.  Smaller SEG_LEN
    = better ramp accuracy, fewer blend codes per segment.
    SEG_LEN=4 gives 2 solids + 2 blends per 4-pixel segment. }
  SEG_LEN = 4;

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
  RenderMandelbrot - CEG Mode D row encoder (zero-expansion).

  For each scanline:
    1. Compute mu -> palette index for all 320 source pixels
       into a row buffer.
    2. Divide the row into SEG_LEN-pixel segments.  Encode each
       segment as one CegHLine call: solid old at seg_start,
       solid new at seg_start+1 (suppressed by the DAC), then
       (SEG_LEN-2) blend codes interpolating old -> new.

  The blend codes (192-223) are the actual CEG Mode D opcodes
  written to VRAM on hardware.  In the FPC preview the rasterizer
  computes each blend as (B*Mix + A*(31-Mix) + 16)/31 and emits
  a true-colour pixel -- showing more shades than the 256-entry
  palette can hold.

  Zero-expansion: 1 VRAM byte per source pixel (320 per row),
  no doubling.  The 2-pixel CegHLine setup per segment is the
  only overhead; with SEG_LEN=4 that's 50% solids, 50% blends.
---------------------------------------------------------------}
PROCEDURE RenderMandelbrot;
VAR
  PX, PY : Integer;
  CX, CY : TFloat;
  Mu     : TFloat;
  Idx    : ARRAY[0..SCR_W - 1] OF Byte;
  SegStart, SegEnd : Integer;
  PrevEndCol : Byte;
BEGIN
  for PY := 0 to DRAW_H - 1 do
  begin
    CY := MY + (PY - DRAW_H div 2) / MZoom;

    { Compute palette indices for the entire row }
    for PX := 0 to SCR_W - 1 do
    begin
      CX := MX + (PX - SCR_W div 2) / MZoom;
      SmoothMandel(CX, CY, Mu);
      Idx[PX] := MuToCol(Mu);
    end;

    { Encode the row as CegHLine segments }
    SegStart := 0;
    PrevEndCol := Idx[0];
    while SegStart < SCR_W do
    begin
      SegEnd := SegStart + SEG_LEN - 1;
      if SegEnd >= SCR_W then SegEnd := SCR_W - 1;

      { CegHLine interpolates from the previous segment's end
        colour to this segment's end colour, producing a
        continuous gradient across segment boundaries. }
      CegHLine(SegStart, SegEnd, PY, PrevEndCol, Idx[SegEnd]);
      PrevEndCol := Idx[SegEnd];
      SegStart := SegEnd + 1;
    end;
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
