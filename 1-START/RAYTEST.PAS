{===================================================================
  RAYTEST.PAS  --  Radial Line Continuity Diagnostic  (v4)

  Purpose
  -------
  Expose Bresenham line discontinuities that appear at specific
  angles on the ADV7146 CEG hardware.  18 rays are drawn from a
  central origin in both aliased and CEG-AA form for direct
  comparison.

  Screen layout  640 x 480, VGA mode 12h (16-colour, planar)
  -------------------------------------------------------------

  TOP HALF  (y = 0..235)  -- plain aliased BGI Line()  colour 4
    Origin centred at (320, 118).
    Four corner crosshairs at inset corners of this zone in
    colour 7 (gray).  They serve as pixel-accurate coordinate
    references in analogue captures.

  DIVIDER   (y = 236..243)  -- 8-pixel black gap + labels

  BOTTOM HALF (y = 244..479)  -- CEG anti-aliased rays  colour 3
    Origin centred at (320, 362).
    Plain black background -- NO crosshairs, NO non-black content
    to the left of any ray pixel.

  Why the bottom half must stay clean:
    The ADV7146 reads VRAM left-to-right during each display scan.
    Any non-black pixel to the LEFT of a CEG ray pixel on the same
    scanline corrupts the chip's old/new colour state, causing the
    blend output to use the wrong background colour.
    Confirmed from raytest3.bmp: grid lines caused magenta blends.

  Ray geometry
  ------------
  18 angles: 0..170 deg in 10-deg steps.
  0 deg = rightward horizontal; counter-clockwise positive.
  Ray length 110 px -- fits within both half-heights with margin.
  Origins at (320, 118) and (320, 362):
    Horizontal margin: 320 - 110 = 210 px  (well clear of edges)
    Vertical margin top:    118 - 110 = 8 px   (minimum, clipped)
    Vertical margin bottom: 362 + 110 = 472 px (within 479)

  Angle labels (colour 6, brown) at each ray tip.
  Origin crosshair in ALIAS half only (colour 7, gray, 5px arms).

  CEG scanline discipline
  -----------------------
  VgaSetup brackets all CEG rays.  Each DrawCegLine resets
  LastY := -1 so the Mode C pair is fresh for every ray.
  Y-dominant lines (DY > DX) write an extra Color pixel at
  X+SX on each new scanline so the chip emits the blend at
  the correct position rather than suppressing the sole pixel.
  The erase path mirrors this to clear the extra pixel too.

  Colour allocation (0..7, all CEG Mode C safe):
    0 = black        background
    1 = dark blue    (unused)
    2 = dark green   (unused)
    3 = dark cyan    CEG anti-aliased rays
    4 = dark red     aliased reference rays
    5 = dark magenta corner crosshairs in alias half ONLY
    6 = brown        angle labels
    7 = gray         origin crosshair, zone labels

  Controls:  any key = redraw     ESC = quit

  Hardware : ECS 386A / Intel 386DX-25 / WD90C00-JK / ADV7146KN50
  Compiler : Turbo Pascal 6.0 (DOS)  /  Free Pascal 3.x (Linux)
===================================================================}

PROGRAM RAYTEST;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}
{$IFNDEF FRONTLINUX}
  {$N+}{$E-}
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

CONST
  BGIPath = 'C:\TP\BGI';

  { Screen geometry }
  SCR_W = 640;
  SCR_H = 480;

  { Zone boundaries }
  ALIAS_Y0 =   0;    { top of alias zone                            }
  ALIAS_Y1 = 235;    { bottom of alias zone                         }
  DIV_Y0   = 236;    { top of divider gap                           }
  DIV_Y1   = 243;    { bottom of divider gap                        }
  CEG_Y0   = 244;    { top of CEG zone                              }
  CEG_Y1   = 479;    { bottom of CEG zone                           }

  { Origins -- centred in each zone }
  OX    = 320;    { shared horizontal centre                        }
  OY_A  = 118;    { alias zone origin  Y  (= (235-0) div 2)        }
  OY_C  = 362;    { CEG   zone origin  Y  (= 244 + (479-244) div 2)}

  { Ray geometry }
  RAY_LEN = 110;  { pixels -- fits both zones with margin           }

  { Corner crosshair inset from zone edges (alias half only) }
  CH_INSET = 12;  { inset from screen edge                         }
  CH_ARM   =  8;  { half-arm length in pixels                      }

  { Colour indices (CEG Mode C: solid 0..7 only) }
  C_BG    = 0;   { black background                                }
  C_CEG   = 3;   { dark cyan  -- CEG rays                          }
  C_ALIAS = 4;   { dark red   -- aliased reference rays            }
  C_CORN  = 5;   { dark magenta -- corner crosshairs (alias only)  }
  C_LABEL = 6;   { brown      -- angle labels                      }
  C_CROSS = 7;   { gray       -- origin crosshair, zone labels     }

  { 18 test angles 0..170 in 10-degree steps }
  N_ANGLES = 18;
  ANGLES : ARRAY[0..N_ANGLES-1] OF Integer =
    (0, 10, 20, 30, 40, 50, 60, 70, 80, 90,
     100, 110, 120, 130, 140, 150, 160, 170);

VAR
  GraphDriver, GraphMode : Integer;
  Ch : Char;
{$IFDEF HARDWARE}
  GrErr  : Integer;
  VgaCol : Byte;
{$ENDIF}

{ ===============================================================
  VGA direct pixel writer  (hardware path only, mode 12h)
  =============================================================== }
{$IFDEF HARDWARE}

PROCEDURE VgaSetup;
BEGIN
  Port[$03CE] := 5;   Port[$03CF] := 0;
  Port[$03CE] := 3;   Port[$03CF] := 0;
  Port[$03CE] := 1;   Port[$03CF] := $0F;
  VgaCol := $FF;
END;

PROCEDURE VgaRestore;
BEGIN
  Port[$03CE] := 1;   Port[$03CF] := 0;
  Port[$03CE] := 8;   Port[$03CF] := $FF;
END;

PROCEDURE VgaSetColour(C : Byte);
BEGIN
  if C <> VgaCol then
  begin
    Port[$03CE] := 0;   Port[$03CF] := C;
    VgaCol := C;
  end;
END;

PROCEDURE VgaPixel(X, Y : Integer; C : Byte);
VAR Ofs : Word; Bit, Dummy : Byte;
BEGIN
  VgaSetColour(C);
  Ofs   := Word(Y) * 80 + Word(X) SHR 3;
  Bit   := $80 SHR (X AND 7);
  Port[$03CE] := 8;   Port[$03CF] := Bit;
  Dummy := Mem[$A000 : Ofs];
  Mem[$A000 : Ofs] := $FF;
END;

{$ENDIF}

{ ===============================================================
  DrawCegLine  --  Bresenham + CEG Mode C

  Y-dominant fix (raytest4.bmp confirmed):
    On each new scanline for a steep line (DY > DX), an extra
    Color pixel is written at X+SX so the chip emits the blend
    at the intended position rather than suppressing the only pixel.
    The erase path (Color=0) mirrors this to clear the extra pixel.
  =============================================================== }
PROCEDURE DrawCegLine(X1, Y1, X2, Y2 : Integer; Color, BlendTo : Byte);
VAR
  DX, DY  : Integer;
  SX, SY  : Integer;
  Err, E2 : Integer;
  DivB    : Integer;
  Blend   : Double;
{$IFDEF HARDWARE}
  LastY     : Integer;
  BlendCode : Integer;
{$ENDIF}
BEGIN
  DX := Abs(X2 - X1);   DY := Abs(Y2 - Y1);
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
    begin DivB := DY; if DivB = 0 then DivB := 1; end
    else
    begin DivB := DX; if DivB = 0 then DivB := 1; end;
    Blend := Abs(Err) / DivB;
    if Blend > 1.0 then Blend := 1.0;

{$IFDEF HARDWARE}
    if (Color = 0) or (BlendTo = 0) or (BlendTo = Color) then
    begin
      VgaPixel(X1, Y1, Color);
      if (Color = 0) and (DY > DX) and (Y1 <> LastY) then
      begin
        VgaPixel(X1 + SX, Y1, 0);
        LastY := Y1;
      end;
    end
    else if Y1 <> LastY then
    begin
      VgaPixel(X1, Y1, BlendTo);
      VgaPixel(X1, Y1, Color);
      if DY > DX then
        VgaPixel(X1 + SX, Y1, Color);
      LastY := Y1;
    end
    else if Blend < 0.12 then
      VgaPixel(X1, Y1, Color)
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
      if E2 > -DY then begin Err := Err - DY;  X1 := X1 + SX; end;
      if E2 <  DX then begin Err := Err + DX;  Y1 := Y1 + SY; end;
    end;
  UNTIL (X1 = X2) and (Y1 = Y2);
END;

{ ---------------------------------------------------------------
  DrawCornerCross  --  crosshair at (CX,CY) with arm length ARM
  Used for the 4 alias-zone corner references in colour C_CORN.
  --------------------------------------------------------------- }
PROCEDURE DrawCornerCross(CX, CY, Arm : Integer);
BEGIN
  SetColor(C_CORN);
  Line(CX - Arm, CY, CX + Arm, CY);
  Line(CX, CY - Arm, CX, CY + Arm);
END;

{ ---------------------------------------------------------------
  DrawOriginCross  --  small crosshair at ray origin, colour C_CROSS
  --------------------------------------------------------------- }
PROCEDURE DrawOriginCross(CX, CY : Integer);
BEGIN
  SetColor(C_CROSS);
  Line(CX - 5, CY, CX + 5, CY);
  Line(CX, CY - 5, CX, CY + 5);
END;

{ ---------------------------------------------------------------
  DrawAll  --  full repaint
  --------------------------------------------------------------- }
PROCEDURE DrawAll;
VAR
  I       : Integer;
  Ang     : Double;
  EX, EY  : Integer;
  S       : STRING[4];
BEGIN
  { === Phase 1: clear screen, zone labels, corner crosshairs (CEG OFF) === }
  SetCegMode(NO_CEG);
  SetFillStyle(SolidFill, C_BG);
  Bar(0, 0, SCR_W - 1, SCR_H - 1);

  { Zone labels -- drawn inside the alias zone near the bottom,
    above the divider gap so text pixels never enter the CEG zone. }
  SetColor(C_CROSS);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(CenterText, TopText);
  OutTextXY(OX div 2,       ALIAS_Y1 - 16, 'ALIAS');
  OutTextXY(OX + OX div 2,  ALIAS_Y1 - 16, 'CEG');

  { Four corner crosshairs -- alias zone only.
    Placed at inset positions near each corner of the ALIAS zone.
    These give pixel-accurate coordinate references in captures.
    NEVER placed in the CEG zone: any non-black pixel to the left
    of a CEG ray pixel on the same scanline corrupts chip context. }
  DrawCornerCross(CH_INSET,          ALIAS_Y0 + CH_INSET, CH_ARM);
  DrawCornerCross(SCR_W - CH_INSET,  ALIAS_Y0 + CH_INSET, CH_ARM);
  DrawCornerCross(CH_INSET,          ALIAS_Y1 - CH_INSET, CH_ARM);
  DrawCornerCross(SCR_W - CH_INSET,  ALIAS_Y1 - CH_INSET, CH_ARM);

  { === Phase 2: aliased rays, top half (CEG OFF, BGI Line) === }
  DrawOriginCross(OX, OY_A);
  SetColor(C_ALIAS);

  for I := 0 to N_ANGLES - 1 do
  begin
    Ang := ANGLES[I] * Pi / 180.0;
    EX  := OX   + Round(RAY_LEN * Cos(Ang));
    EY  := OY_A - Round(RAY_LEN * Sin(Ang));

    { Clamp alias rays well within the alias zone.
      Bottom clamp at ALIAS_Y1-20 leaves room for the label text
      and ensures no alias pixel or label enters the divider or CEG zone. }
    if EX > SCR_W - 2    then EX := SCR_W - 2;
    if EX <           1  then EX :=           1;
    if EY > ALIAS_Y1 - 20 then EY := ALIAS_Y1 - 20;
    if EY < ALIAS_Y0 + 1  then EY := ALIAS_Y0 + 1;

    Line(OX, OY_A, EX, EY);

    { Tip label }
    Str(ANGLES[I], S);
    SetColor(C_LABEL);
    SetTextStyle(DefaultFont, HorizDir, 1);
    if EX < OX then SetTextJustify(RightText, CenterText)
               else SetTextJustify(LeftText,  CenterText);
    OutTextXY(EX, EY, S);
    SetColor(C_ALIAS);
  end;

  { === Phase 3: CEG rays, bottom half ===
    Bottom half is plain black -- no reference marks of any kind.
    VgaSetup brackets all rays so GC state is consistent.
    Each DrawCegLine resets LastY=-1 internally. }
  SetCegMode(CEG_C);

{$IFDEF HARDWARE}
  VgaSetup;
{$ENDIF}

  for I := 0 to N_ANGLES - 1 do
  begin
    Ang := ANGLES[I] * Pi / 180.0;
    EX  := OX   + Round(RAY_LEN * Cos(Ang));
    EY  := OY_C - Round(RAY_LEN * Sin(Ang));

    { Clamp to CEG zone with a small margin }
    if EX > SCR_W - 2 then EX := SCR_W - 2;
    if EX <          1 then EX :=          1;
    if EY > CEG_Y1     then EY := CEG_Y1;
    if EY < CEG_Y0 + 1 then EY := CEG_Y0 + 1;

    DrawCegLine(OX, OY_C, EX, EY, C_CEG, C_BG);
    { No tip labels in the CEG zone: any non-black pixel to the LEFT
      of a ray pixel on the same scanline corrupts the chip's blend
      context.  Angles are identified by mirroring the alias zone above. }
  end;

{$IFDEF HARDWARE}
  VgaRestore;
{$ENDIF}

  SetCegMode(NO_CEG);

  { === Phase 4: origin crosshair for CEG zone, drawn last (CEG OFF)
    Drawn after VgaRestore so BGI writes to clean GC state.
    Placed after all CEG ray writes so it is never overdrawn by them. === }
  DrawOriginCross(OX, OY_C);
END;

{ ---------------------------------------------------------------
  Main
  --------------------------------------------------------------- }
BEGIN
  GraphDriver := VGA;
  GraphMode   := VGAHi;

{$IFDEF HARDWARE}
  InitGraph(GraphDriver, GraphMode, BGIPath);
  GrErr := GraphResult;
  if GrErr <> grOk then
  begin
    InitGraph(GraphDriver, GraphMode, '');
    GrErr := GraphResult;
  end;
  if GrErr <> grOk then
  begin
    WriteLn('BGI init failed, err=', GrErr);
    Halt(1);
  end;
  SetVgaPalette;
{$ELSE}
  WindowTitle := 'RAYTEST  Radial Line Continuity  ADV7146 CEG Mode C';
  InitGraph(GraphDriver, GraphMode, '');
{$ENDIF}

  DrawAll;

  REPEAT
    Ch := ReadKey;
    if Ch <> #27 then DrawAll;
  UNTIL Ch = #27;

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
