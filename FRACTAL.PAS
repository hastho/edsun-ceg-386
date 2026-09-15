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

PROCEDURE RenderMandelbrot;
VAR
  PX, PY : Integer;
  CX, CY : TFloat;
  Mu     : TFloat;
BEGIN
  for PY := 0 to DRAW_H - 1 do
  begin
    CY := MY + (PY - DRAW_H div 2) / MZoom;
    for PX := 0 to SCR_W - 1 do
    begin
      CX := MX + (PX - SCR_W div 2) / MZoom;
      SmoothMandel(CX, CY, Mu);
      ScrPut(PX, PY, MuToCol(Mu));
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
  Line1 := 'Mandelbrot 320x200 plain  z:' + ZoomStr;

  VRamText(Line1, 0, R1Y, 15, FontSeg, FontOfs);
  VRamText('+/-=zoom 8/4/6/2=pan R=redraw ESC=quit',
           0, R2Y, 7, FontSeg, FontOfs);{$ELSE}
  SetFillStyle(SolidFill, 0);
  Bar(0, SY, SCR_W - 1, SCR_H - 1);
  SetColor(8);
  Line(0, SY, SCR_W - 1, SY);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(LeftText, TopText);
  Str(MZoom:7:1, ZoomStr);
  Str(MaxIter, ItStr);
  Line1 := 'Mandelbrot 320x200 smooth  z:' + ZoomStr + '  it:' + ItStr;
  SetColor(15);
  OutTextXY(0, R1Y, Line1);
  SetColor(7);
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

  On FPC/Linux: SetRGBPalette takes 0..255 values (it shr 2
  internally, matching the 6-bit DAC quantisation).
---------------------------------------------------------------}
PROCEDURE LoadCegPalette;
VAR
  I    : Integer;
  R, G, B : Byte;
  Pos  : Integer;
{$IFDEF HARDWARE}
  Reg : Registers;
{$ENDIF}
BEGIN
  for I := 0 to RAMP_N - 1 do
  begin
    Pos := I * 255 div (RAMP_N - 1);
    RampColor(Pos, R, G, B);
  {$IFDEF HARDWARE}
    Reg.AX := $1010;           { AH=10h AL=10h: set individual DAC entry }
    Reg.BX := FIRST_RAMP + I;  { palette index }
    Reg.CH := G shr 2;         { green (6-bit) }
    Reg.CL := R shr 2;         { red   (6-bit) }
    Reg.DH := B shr 2;         { blue  (6-bit) }
    Intr($10, Reg);
  {$ELSE}
    SetRGBPalette(FIRST_RAMP + I, R, G, B);
  {$ENDIF}
  end;
END;

{ ===============================================================
  Main program
  =============================================================== }
BEGIN
{$IFDEF HARDWARE}
  SetVideoMode($13);   { mode 13h: 320x200 8bpp 256-colour }
{$ELSE}
  WindowTitle := 'FRACTAL v2 stage1 plain  320x200  ADV7146';
  GraphDriver := LowRes;
  GraphMode   := 0;    { 320x200 256-colour }
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    GraphDriver := Detect;
    InitGraph(GraphDriver, GraphMode, '');
  end;
  Str(GetMaxX + 1, ResStrX);
  Str(GetMaxY + 1, ResStrY);
  WindowTitle := 'FRACTAL stage1  ' + ResStrX + 'x' + ResStrY;
{$ENDIF}

  LoadCegPalette;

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

{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
