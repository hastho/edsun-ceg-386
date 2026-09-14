{===================================================================
  FRACTAL.PAS - Edsun CEG Anti-Aliasing Demo  (Mode C, 640x480)

  Demonstrates CEG Mode C on a VGA card with Edsun ADV7146KN50:
  diagonal colour-band edges in the Mandelbrot set and sphere
  boundary edges in the raytracer are anti-aliased by the chip.

  Mode C operates in VGA mode 12h (640x480, 16 colours, 4-bit
  planar).  Only 8 solid colours are available (indices 0-7);
  blend codes 8-15 interpolate between adjacent pairs.

  CEG Mode C blend table (Kalwa, c't 11/91 Kasten 4):
    Code  8 = 30/32 new + 2/32 old   (nearly pure new)
    Code  9 = 28/32 new + 4/32 old
    ...
    Code 15 = 16/32 new + 16/32 old  (50/50)

  Screen layout (640x480)
  -----------------------
    y   0..231   Top half:    plain VGA  (8 colours, hard edges)
    y 232        Divider line (colour 8 = dark gray)
    y 233..463   Bottom half: CEG Mode C (anti-aliased edges)
    y 464..479   Status bar  (16px, BIOS 8x8 ROM font)

  The Mandelbrot is rendered at half horizontal resolution (320
  source pixels each encoded as 2 VRAM positions) so the CEG
  2-pixel setup sequence fits exactly into 640 positions per row.
  This is the same technique the Edsun Targa converter used to
  embed CEG blend codes within a fixed image width.

  Scenes (N or SPACE to cycle)
  ----------------------------
  1. Mandelbrot set    -- 8 colours, CEG blends band boundaries
  2. Raytraced spheres -- 8 colours, CEG blends sphere edges

  Controls
  --------
  N / SPACE   next scene
  +  /  -     zoom in / out (Mandelbrot)
  4  /  6     pan left / right
  8  /  2     pan up / down
  R           redraw
  ESC         quit

  Hardware : ECS 386A + Intel 386DX-25 + IIT 3C87-25
             WD90C00-JK VGA controller + ADV7146KN50 CEG DAC
             (Paradise VGA 16 / UHER-ASI system, Germany)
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
  Uncomment IIT_3C87 define for the IIT 3C87 FSBP path.
---------------------------------------------------------------*)
{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
{$ENDIF}

(* {$DEFINE IIT_3C87} *)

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
  Screen constants for 640x480 16-colour mode 12h
  --------------------------------------------------------------- }
CONST
  SCR_W  = 640;
  SCR_H  = 480;
  STAT_H =  16;
  DRAW_H = SCR_H - STAT_H;   { 464 renderable rows }
  HALF_H = DRAW_H div 2;     { 232 rows per half   }
  SRC_W  = SCR_W div 2;      { 320 source pixels -> 640 VRAM via CEG 2:1 }

  MAX_ITER =  14;   { maps to colours 1-7; low = fast on 386DX-25 }

  SCENE_MANDEL   = 0;
  SCENE_RAYTRACE = 1;
  SCENE_COUNT    = 2;

{ ---------------------------------------------------------------
  CEG Mode C palette: indices 0-7 only (8-15 are blend codes).

  We reprogram palette entries 0-7 with bright, visually distinct
  colours so the Mandelbrot iteration bands are clearly visible.
  The standard EGA dark colours (index 0-7) are near-black and
  would make most of the image invisible.

  Palette (6-bit DAC values, 0..63):
    0 = black         (Mandelbrot in-set)
    1 = deep blue     (iteration 1)
    2 = cyan          (iteration 2)
    3 = green         (iteration 3)
    4 = yellow        (iteration 4)
    5 = orange-red    (iteration 5)
    6 = magenta       (iteration 6)
    7 = white         (iteration 7 = outermost band)

  These map to adjacent colours in perceptual order so CEG blend
  codes produce smooth transitions between neighbouring bands.

  Values also stored in 0..255 range for the FPC emulation path.
  --- ------------------------------------------------------------ }
CONST
  C_PAL_R : ARRAY[0..7] OF Byte = (  0,   0,   0,   0, 255, 255, 200, 255 );
  C_PAL_G : ARRAY[0..7] OF Byte = (  0,   0, 220, 180, 220,  80,   0, 255 );
  C_PAL_B : ARRAY[0..7] OF Byte = (  0, 220, 220,   0,   0,   0, 220, 255 );

{$IFNDEF FRONTLINUX}
  { 6-bit DAC values for hardware palette write (0..63 range) }
  C_DAC_R : ARRAY[0..7] OF Byte = (  0,   0,   0,   0,  63,  63,  50,  63 );
  C_DAC_G : ARRAY[0..7] OF Byte = (  0,   0,  55,  45,  55,  20,   0,  63 );
  C_DAC_B : ARRAY[0..7] OF Byte = (  0,  55,  55,   0,   0,   0,  55,  63 );
{$ENDIF}

{ ---------------------------------------------------------------
  Demo state
  --------------------------------------------------------------- }
VAR
  GraphDriver, GraphMode : Integer;
  ResStrX, ResStrY       : STRING;
  Scene  : Integer;
  Ch     : Char;
  MX, MY : TFloat;
  MZoom  : TFloat;

{ ---------------------------------------------------------------
  BIOS pixel write  (works in mode 12h planar VRAM)

  INT 10h  AH=0Ch  AL=colour  BH=page  CX=x  DX=y
  Handles all 4-plane VGA addressing automatically.
  Used for both plain pixels and CEG blend codes.
  --------------------------------------------------------------- }
{$IFDEF HARDWARE}
PROCEDURE BiosPixel(X, Y : Word; Col : Byte);
VAR Reg : Registers;
BEGIN
  Reg.AH := $0C;
  Reg.AL := Col;
  Reg.BH := 0;
  Reg.CX := X;
  Reg.DX := Y;
  Intr($10, Reg);
END;
{$ENDIF}

{ ---------------------------------------------------------------
  PlotPlain - write one pixel without CEG encoding (top half)
  --------------------------------------------------------------- }
PROCEDURE PlotPlain(X, Y : Integer; Col : Byte);
BEGIN
{$IFDEF HARDWARE}
  BiosPixel(X, Y, Col);
{$ELSE}
  PutPixel(X, Y, Col);
{$ENDIF}
END;

{ ---------------------------------------------------------------
  PlotCEG - software-emulation path for the FPC/Linux build.

  Emulates CEG Mode C: blend codes 8-15 interpolate between
  CegOldColor and CegNewColor using the Kasten-4 formula:
    new_fraction = (46 - 2*code) / 32
  --------------------------------------------------------------- }
VAR
  CegScanPrev : Byte;
  CegScanY    : Integer;

PROCEDURE PlotCEG(X, Y : Integer; Col : Byte);
VAR
  Ratio   : TFloat;
  Rm, Gm, Bm : Integer;
BEGIN
  { Scanline state reset }
  if Y <> CegScanY then
  begin
    CegScanPrev := Col;
    CegScanY    := Y;
    PutPixel(X, Y, Col);
    Exit;
  end;

  if Col = CegScanPrev then
  begin
    PutPixel(X, Y, Col);
    Exit;
  end;

  { Colour transition: blend 50/50 to simulate code 15 (16/32 each) }
  Ratio := 0.5;
  Rm := Round(C_PAL_R[CegScanPrev] * (1.0 - Ratio) + C_PAL_R[Col] * Ratio);
  Gm := Round(C_PAL_G[CegScanPrev] * (1.0 - Ratio) + C_PAL_G[Col] * Ratio);
  Bm := Round(C_PAL_B[CegScanPrev] * (1.0 - Ratio) + C_PAL_B[Col] * Ratio);
  PutPixel(X, Y, (Rm SHL 16) OR (Gm SHL 8) OR Bm);
  CegScanPrev := Col;
END;

{ ---------------------------------------------------------------
  HwScanLine - 320 source pixels for one CEG-encoded scanline.
  FlushCegLine encodes them into 640 VRAM positions using the
  Mode C 2-position-per-source-pixel rule.
  --------------------------------------------------------------- }
{$IFDEF HARDWARE}
VAR
  HwScanLine : ARRAY[0..SRC_W - 1] OF Byte;

{---------------------------------------------------------------
  FlushCegLine - encode 320 source pixels into 640 VRAM positions
  using CEG Mode C.

  For each source pixel (colour 0..7):
    Same as previous:   [solid] [solid]            -- 2 positions
    Different:          [new_colour suppressed] [blend code 15]
                                                   -- 2 positions
  Blend code 15 = $0F = 16/32 new + 16/32 old (50/50 midpoint).

  The suppressed new-colour pixel shows old colour on screen but
  registers the new colour for the chip's blend calculation.
  Blend code 15 then produces one smooth interpolated pixel.

  Total: 320 source * 2 = 640 VRAM positions per scanline exactly.
---------------------------------------------------------------}
PROCEDURE FlushCegLine(Y : Integer);
VAR
  SrcX : Integer;
  DstX : Integer;
  Prev : Byte;
  Cur  : Byte;
BEGIN
  DstX := 0;
  Prev := HwScanLine[0];

  for SrcX := 0 to SRC_W - 1 do
  begin
    Cur := HwScanLine[SrcX];

    if Cur = Prev then
    begin
      { Same colour: two solid pixels }
      BiosPixel(DstX,     Y, Cur);
      BiosPixel(DstX + 1, Y, Cur);
    end
    else
    begin
      { Transition: [new_colour suppressed] + [blend code 15] }
      BiosPixel(DstX,     Y, Cur);  { new colour, shows Prev  }
      BiosPixel(DstX + 1, Y, 15);   { blend: 50/50 Prev/Cur   }
      Prev := Cur;
    end;

    Inc(DstX, 2);
  end;
END;
{$ENDIF}

{ ===============================================================
  Colour mapping
  =============================================================== }

{---------------------------------------------------------------
  IterToCol - map Mandelbrot iteration count to a Mode C colour.

  MAX_ITER maps to 7 (brightest), 0 = in-set (black).
  Scale: colour = 1 + (iter-1)*6 div (MAX_ITER-1)  gives 1..7.
  With MAX_ITER=14: each colour band = 2 iterations wide.
---------------------------------------------------------------}
FUNCTION IterToCol(Iter : Integer) : Byte;
BEGIN
  if Iter = 0 then
    IterToCol := 0   { black = in-set }
  else
    IterToCol := 1 + (Iter - 1) * 6 div (MAX_ITER - 1);
END;

{---------------------------------------------------------------
  RGBToCol8 - map a floating-point RGB colour to Mode C index 0-7.

  Used by the raytracer.  Projects the colour onto the 8 VGA
  palette entries and returns the nearest index.
---------------------------------------------------------------}
FUNCTION RGBToCol8(R, G, B : TFloat) : Byte;
VAR
  I    : Integer;
  Best : Integer;
  BestD, D : TFloat;
  DR, DG, DB : TFloat;
BEGIN
  Best  := 0;
  BestD := 1e30;
  for I := 0 to 7 do
  begin
    DR := R * 255.0 - C_PAL_R[I];
    DG := G * 255.0 - C_PAL_G[I];
    DB := B * 255.0 - C_PAL_B[I];
    D  := DR*DR + DG*DG + DB*DB;
    if D < BestD then begin BestD := D; Best := I; end;
  end;
  RGBToCol8 := Best;
END;

{ ===============================================================
  Scene 1: Mandelbrot set
  =============================================================== }

FUNCTION IterMandel(CX, CY : TFloat) : Integer;
VAR
  ZX, ZY, ZX2, ZY2 : TFloat;
  I : Integer;
BEGIN
  ZX := 0.0; ZY := 0.0; ZX2 := 0.0; ZY2 := 0.0;
  for I := 1 to MAX_ITER do
  begin
    ZX2 := ZX * ZX;
    ZY2 := ZY * ZY;
    if ZX2 + ZY2 > 4.0 then begin IterMandel := I; Exit; end;
    ZY := 2.0 * ZX * ZY + CY;
    ZX := ZX2 - ZY2 + CX;
  end;
  IterMandel := 0;
END;

PROCEDURE RenderMandelbrot;
VAR
  PX, PY : Integer;
  CX, CY : TFloat;
BEGIN
  CegScanY    := -1;
  CegScanPrev := 0;

  { Top half: plain VGA, full 640px wide }
  for PY := 0 to HALF_H - 1 do
  begin
    CY := MY + (PY - HALF_H div 2) / MZoom;
    for PX := 0 to SCR_W - 1 do
    begin
      CX := MX + (PX - SCR_W div 2) / MZoom;
      PlotPlain(PX, PY, IterToCol(IterMandel(CX, CY)));
    end;
  end;

  { Bottom half: CEG Mode C, 320 source -> 640 VRAM }
  for PY := HALF_H to DRAW_H - 1 do
  begin
    CY := MY + (PY - HALF_H - HALF_H div 2) / MZoom;
{$IFDEF HARDWARE}
    for PX := 0 to SRC_W - 1 do
    begin
      CX := MX + (PX * 2 - SCR_W div 2) / MZoom;
      HwScanLine[PX] := IterToCol(IterMandel(CX, CY));
    end;
    FlushCegLine(PY);
{$ELSE}
    CegScanY := -1;
    for PX := 0 to SCR_W - 1 do
    begin
      CX := MX + (PX - SCR_W div 2) / MZoom;
      PlotCEG(PX, PY, IterToCol(IterMandel(CX, CY)));
    end;
{$ENDIF}
  end;
END;

{ ===============================================================
  Scene 2: Raytraced spheres
  =============================================================== }

CONST
  SPH_COUNT = 3;

TYPE
  TSphere = RECORD
    CX, CY, CZ : TFloat;
    R           : TFloat;
    CR, CG, CB  : TFloat;
    Specular    : TFloat;
    Shininess   : TFloat;
  END;

CONST
  Spheres : ARRAY[0..2] OF TSphere = (
    (CX:  0.0; CY:  0.0; CZ: 4.0; R: 1.0;
     CR: 0.75; CG: 0.75; CB: 0.80; Specular: 0.9; Shininess: 60.0),
    (CX: -2.2; CY: -0.4; CZ: 5.5; R: 0.9;
     CR: 0.85; CG: 0.40; CB: 0.10; Specular: 0.6; Shininess: 30.0),
    (CX:  2.2; CY: -0.3; CZ: 5.0; R: 0.9;
     CR: 0.10; CG: 0.40; CB: 0.90; Specular: 0.7; Shininess: 45.0)
  );

  LightX = -3.0;  LightY = 4.0;  LightZ = -1.0;

FUNCTION VDot(AX,AY,AZ, BX,BY,BZ : TFloat) : TFloat;
BEGIN VDot := AX*BX + AY*BY + AZ*BZ; END;

FUNCTION VLen(AX,AY,AZ : TFloat) : TFloat;
BEGIN VLen := Sqrt(AX*AX + AY*AY + AZ*AZ); END;

PROCEDURE VNorm(VAR X,Y,Z : TFloat);
VAR L : TFloat;
BEGIN
  L := VLen(X,Y,Z);
  if L > 1e-9 then begin X:=X/L; Y:=Y/L; Z:=Z/L; end;
END;

{$IFDEF IIT_3C87}
PROCEDURE IITPhongDots(NX,NY,NZ, LX,LY,LZ, DX,DY,DZ : TFloat;
                       VAR Diff, NDotD : TFloat);
BEGIN
  ASM DB $DB,$E1 END;   { FSBP1: switch to register bank 1 }
  Diff  := NX*LX + NY*LY + NZ*LZ;
  NDotD := NX*DX + NY*DY + NZ*DZ;
  ASM DB $DB,$E0 END;   { FSBP0: restore bank 0 }
  if Diff < 0.0 then Diff := 0.0;
END;
{$ENDIF}

PROCEDURE TraceRay(OX,OY,OZ, DX,DY,DZ : TFloat;
                   VAR OutR,OutG,OutB : TFloat);
VAR
  I, Hit      : Integer;
  A, Bc, Cc   : TFloat;
  Disc, T, TMin : TFloat;
  HX,HY,HZ   : TFloat;
  NX,NY,NZ    : TFloat;
  LX,LY,LZ   : TFloat;
  VX,VY,VZ   : TFloat;
  RX,RY,RZ   : TFloat;
  Diff, Spec  : TFloat;
  NDotD       : TFloat;
  Shadow      : Boolean;
  TA, TX, SLen : TFloat;
BEGIN
  VNorm(DX,DY,DZ);
  TMin := 1e30;  Hit := -1;

  for I := 0 to SPH_COUNT-1 do
  begin
    A  := OX - Spheres[I].CX;
    Bc := OY - Spheres[I].CY;
    Cc := OZ - Spheres[I].CZ;
    Disc := VDot(DX,DY,DZ, A,Bc,Cc);
    Disc := Disc*Disc - (A*A + Bc*Bc + Cc*Cc - Spheres[I].R*Spheres[I].R);
    if Disc >= 0.0 then
    begin
      T := -VDot(DX,DY,DZ, A,Bc,Cc) - Sqrt(Disc);
      if (T > 0.001) and (T < TMin) then begin TMin := T; Hit := I; end;
    end;
  end;

  if Hit < 0 then
  begin
    TA := (DY + 1.0) * 0.5;
    if TA < 0.0 then TA := 0.0;
    if TA > 1.0 then TA := 1.0;
    OutR := TA * 0.02;  OutG := TA * 0.02;  OutB := 0.02 + TA * 0.10;
    Exit;
  end;

  HX := OX + TMin*DX;  HY := OY + TMin*DY;  HZ := OZ + TMin*DZ;
  NX := (HX-Spheres[Hit].CX)/Spheres[Hit].R;
  NY := (HY-Spheres[Hit].CY)/Spheres[Hit].R;
  NZ := (HZ-Spheres[Hit].CZ)/Spheres[Hit].R;

  LX := LightX-HX;  LY := LightY-HY;  LZ := LightZ-HZ;
  SLen := VLen(LX,LY,LZ);
  VNorm(LX,LY,LZ);

  Shadow := False;
  I := 0;
  while (I < SPH_COUNT) and NOT Shadow do
  begin
    if I <> Hit then
    begin
      A  := HX - Spheres[I].CX;
      Bc := HY - Spheres[I].CY;
      Cc := HZ - Spheres[I].CZ;
      Disc := VDot(LX,LY,LZ, A,Bc,Cc);
      Disc := Disc*Disc - (A*A + Bc*Bc + Cc*Cc - Spheres[I].R*Spheres[I].R);
      if Disc >= 0.0 then
      begin
        TX := -VDot(LX,LY,LZ, A,Bc,Cc) - Sqrt(Disc);
        if (TX > 0.001) and (TX < SLen) then Shadow := True;
      end;
    end;
    Inc(I);
  end;

  Diff := 0.0;  Spec := 0.0;  NDotD := 0.0;

  if NOT Shadow then
  begin
{$IFDEF IIT_3C87}
    IITPhongDots(NX,NY,NZ, LX,LY,LZ, DX,DY,DZ, Diff, NDotD);
{$ELSE}
    Diff  := VDot(NX,NY,NZ, LX,LY,LZ);
    NDotD := VDot(NX,NY,NZ, DX,DY,DZ);
    if Diff < 0.0 then Diff := 0.0;
{$ENDIF}
    RX := DX - 2.0*NDotD*NX;
    RY := DY - 2.0*NDotD*NY;
    RZ := DZ - 2.0*NDotD*NZ;
    VNorm(RX,RY,RZ);
    VX := -DX;  VY := -DY;  VZ := -DZ;
    Spec := VDot(RX,RY,RZ, VX,VY,VZ);
    if Spec < 0.0 then Spec := 0.0;
    TX := Spheres[Hit].Shininess;
    if (TX > 0.0) and (Spec > 1e-6) then
      Spec := Exp(TX * Ln(Spec))
    else
      Spec := 0.0;
    Spec := Spec * Spheres[Hit].Specular;
  end;

  OutR := Spheres[Hit].CR * (0.15 + Diff) + Spec;
  OutG := Spheres[Hit].CG * (0.15 + Diff) + Spec;
  OutB := Spheres[Hit].CB * (0.15 + Diff) + Spec;
  if OutR > 1.0 then OutR := 1.0;
  if OutG > 1.0 then OutG := 1.0;
  if OutB > 1.0 then OutB := 1.0;
END;

PROCEDURE RenderRaytrace;
VAR
  PX, PY     : Integer;
  DX, DY     : TFloat;
  FR, FG, FB : TFloat;
  AspectY    : TFloat;
BEGIN
  AspectY := HALF_H / SCR_W;
  CegScanY    := -1;
  CegScanPrev := 0;

  { Top half: plain VGA }
  for PY := 0 to HALF_H - 1 do
  begin
    DY := (0.5 - (PY + 0.5) / HALF_H) * AspectY * 2.0;
    for PX := 0 to SCR_W - 1 do
    begin
      DX := ((PX + 0.5) / SCR_W - 0.5) * 2.0;
      TraceRay(0.0, 0.0, -1.0, DX, DY, 1.0, FR, FG, FB);
      PlotPlain(PX, PY, RGBToCol8(FR, FG, FB));
    end;
  end;

  { Bottom half: CEG Mode C, 320 source -> 640 VRAM }
  for PY := HALF_H to DRAW_H - 1 do
  begin
    DY := (0.5 - ((PY - HALF_H) + 0.5) / HALF_H) * AspectY * 2.0;
{$IFDEF HARDWARE}
    for PX := 0 to SRC_W - 1 do
    begin
      DX := ((PX * 2 + 0.5) / SCR_W - 0.5) * 2.0;
      TraceRay(0.0, 0.0, -1.0, DX, DY, 1.0, FR, FG, FB);
      HwScanLine[PX] := RGBToCol8(FR, FG, FB);
    end;
    FlushCegLine(PY);
{$ELSE}
    CegScanY := -1;
    for PX := 0 to SCR_W - 1 do
    begin
      DX := ((PX + 0.5) / SCR_W - 0.5) * 2.0;
      TraceRay(0.0, 0.0, -1.0, DX, DY, 1.0, FR, FG, FB);
      PlotCEG(PX, PY, RGBToCol8(FR, FG, FB));
    end;
{$ENDIF}
  end;
END;

{ ===============================================================
  Status bar and divider
  =============================================================== }

{$IFDEF HARDWARE}
{---------------------------------------------------------------
  VRamText - blit string to mode 12h using BIOS 8x8 ROM font.

  Mode 12h is planar -- cannot use Mem[$A000:offset] for pixels.
  Uses BiosPixel (INT 10h AH=0Ch) per lit pixel.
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
            BiosPixel(VX, VY, Col);
          Inc(VX);
        end;
      end;
    end;
  end;
END;
{$ENDIF}

PROCEDURE DrawSplitLine;
{$IFDEF HARDWARE}
VAR X : Integer;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  for X := 0 to SCR_W - 1 do
    BiosPixel(X, HALF_H, 8);   { colour 8 = dark gray in 16-colour mode }
{$ELSE}
  SetColor(8);
  Line(0, HALF_H, SCR_W - 1, HALF_H);
{$ENDIF}
END;

PROCEDURE DrawStatusBar;
CONST
  SY  = DRAW_H;
  R1Y = DRAW_H + 1;
  R2Y = DRAW_H + 9;
VAR
  ZoomStr : STRING;
  Line1   : STRING;
{$IFDEF HARDWARE}
  Reg     : Registers;
  FontSeg : Word;
  FontOfs : Word;
  Ofs     : Word;
  X       : Integer;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  { Fast clear of status bar rows using VGA write mode 0.
    Status bar = rows DRAW_H..SCR_H-1 = 16 rows * 80 bytes = 1280 bytes. }
  Port[$03C4] := 2;   Port[$03C5] := $0F;
  Port[$03CE] := 5;   Port[$03CF] := 0;
  Port[$03CE] := 8;   Port[$03CF] := $FF;
  Port[$03CE] := 1;   Port[$03CF] := $0F;  { enable set/reset all planes }
  Port[$03CE] := 0;   Port[$03CF] := 0;    { set/reset = black }
  for Ofs := Word(SCR_W div 8) * Word(DRAW_H) to
             Word(SCR_W div 8) * Word(SCR_H) - 1 do
    Mem[$A000 : Ofs] := 0;
  Port[$03CE] := 1;   Port[$03CF] := 0;    { restore set/reset enable }

  { Separator line in colour 8 }
  for X := 0 to SCR_W - 1 do
    BiosPixel(X, SY, 8);

  { Get BIOS 8x8 font pointer }
  Reg.AX := $1130;  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;
  FontOfs := Reg.BP;

  Str(MZoom:7:1, ZoomStr);
  if Scene = SCENE_MANDEL then
    Line1 := 'Mandelbrot 640x480 top=VGA bot=CEG z:' + ZoomStr
  else
    Line1 := 'Raytrace   640x480 top=VGA bot=CEG';

  VRamText(Line1, 0, R1Y, 15, FontSeg, FontOfs);
  VRamText('N/SPC=scene +/-=zoom 8/4/6/2=pan R=redraw ESC=quit',
           0, R2Y, 7, FontSeg, FontOfs);
{$ELSE}
  SetFillStyle(SolidFill, 0);
  Bar(0, SY, SCR_W - 1, SCR_H - 1);
  SetColor(8);
  Line(0, SY, SCR_W - 1, SY);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(LeftText, TopText);
  Str(MZoom:7:1, ZoomStr);
  if Scene = SCENE_MANDEL then
    Line1 := 'Mandelbrot 640x480 top=VGA bot=CEG z:' + ZoomStr
  else
    Line1 := 'Raytrace   640x480 top=VGA bot=CEG';
  SetColor(15);
  OutTextXY(0, R1Y, Line1);
  SetColor(7);
  OutTextXY(0, R2Y, 'N/SPC=scene +/-=zoom 8/4/6/2=pan R=redraw ESC=quit');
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
  { Fast clear: VGA write mode 0, all planes, colour 0.
    Each byte write at A000:Ofs clears 8 pixels (one bit per pixel).
    640px wide / 8 bits = 80 bytes per row. 464 rows = 37120 bytes.
    This never touches the DAC ports, so CEG state is preserved. }
  Port[$03C4] := 2;     { sequencer: map mask register }
  Port[$03C5] := $0F;   { write to all 4 planes }
  Port[$03CE] := 5;     { graphics controller: mode register }
  Port[$03CF] := 0;     { write mode 0 }
  Port[$03CE] := 8;     { bit mask register }
  Port[$03CF] := $FF;   { all 8 bits enabled }
  Port[$03CE] := 3;     { data rotate / function select }
  Port[$03CF] := 0;     { no rotate, no logical operation }
  Port[$03CE] := 0;     { set/reset register }
  Port[$03CF] := 0;     { colour = 0 (black) for all planes }
  Port[$03CE] := 1;     { enable set/reset }
  Port[$03CF] := $0F;   { use set/reset for all 4 planes }
  for Ofs := 0 to Word(SCR_W div 8) * Word(DRAW_H) - 1 do
    Mem[$A000 : Ofs] := 0;
  { Restore enable set/reset to 0 so normal writes work }
  Port[$03CE] := 1;
  Port[$03CF] := 0;

  { Re-activate CEG Mode C after the clear loop.
    The BIOS or VGA register writes above do not touch the DAC
    ports, but we re-enable CEG here as a safety measure. }
  SetCegMode(CEG_C);
{$ELSE}
  SetFillStyle(SolidFill, 0);
  Bar(0, 0, SCR_W - 1, DRAW_H - 1);
{$ENDIF}

  if Scene = SCENE_MANDEL then
    RenderMandelbrot
  else
    RenderRaytrace;

  DrawSplitLine;
  DrawStatusBar;
END;

{ ===============================================================
  Palette loader
  =============================================================== }

{---------------------------------------------------------------
  LoadCegPalette - write bright colours into palette indices 0-7.

  Must be called BEFORE SetCegMode.  Any write to palette register
  191 ($BF) disables CEG; INT 10h AX=1010 (single entry) writes
  only the requested index so index 191 is never touched here.

  On FPC/Linux: SetRGBPalette sets the ptcgraph palette entry.
---------------------------------------------------------------}
PROCEDURE LoadCegPalette;
VAR
  I : Integer;
{$IFDEF HARDWARE}
  Reg : Registers;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  for I := 0 to 7 do
  begin
    Reg.AX := $1010;           { AH=10h AL=10h: set individual DAC entry }
    Reg.BX := I;               { palette index }
    Reg.CH := C_DAC_G[I];     { green (6-bit) }
    Reg.CL := C_DAC_R[I];     { red   (6-bit) }
    Reg.DH := C_DAC_B[I];     { blue  (6-bit) }
    Intr($10, Reg);
  end;
{$ELSE}
  for I := 0 to 7 do
    SetRGBPalette(I, C_PAL_R[I], C_PAL_G[I], C_PAL_B[I]);
{$ENDIF}
END;

{ ===============================================================
  Main program
  =============================================================== }
BEGIN
{$IFDEF HARDWARE}
  SetVideoMode($12);   { mode 12h: 640x480 16-colour VGA }
  SetCegMode(CEG_C);   { Mode C: 8 solid + 8 blend codes, 4-bit pixel }
{$ELSE}
  WindowTitle := 'Edsun CEG Fractal Mode C  640x480  ADV7146';
  GraphDriver := VGA;
  GraphMode   := VGAHi;   { 640x480 16-colour in ptcgraph }
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    GraphDriver := Detect;
    InitGraph(GraphDriver, GraphMode, '');
  end;
  Str(GetMaxX + 1, ResStrX);
  Str(GetMaxY + 1, ResStrY);
  WindowTitle := 'CEG Mode C  ' + ResStrX + 'x' + ResStrY + '  VGA';
  SetCegMode(CEG_C);
{$ENDIF}

  { Load bright colours into palette indices 0-7.
    Must happen BEFORE SetCegMode (palette write disables CEG). }
  LoadCegPalette;

  Scene := SCENE_MANDEL;
  MX    := -0.75;
  MY    :=  0.0;
  MZoom := 160.0;   { 160 px/unit = full Mandelbrot set visible at 640px }

  CegScanY    := -1;
  CegScanPrev := 0;

  RenderScene;

  Ch := #0;
  repeat
    if KeyPressed then
    begin
      Ch := ReadKey;
      case UpCase(Ch) of
        'N', ' ':
          begin
            Scene := (Scene + 1) MOD SCENE_COUNT;
            RenderScene;
          end;
        'R': RenderScene;
        '+', '=':
          begin MZoom := MZoom * 2.0; RenderScene; end;
        '-':
          begin
            MZoom := MZoom / 2.0;
            if MZoom < 20.0 then MZoom := 20.0;
            RenderScene;
          end;
        '4': begin MX := MX - 0.5*(SCR_W/MZoom); RenderScene; end;
        '6': begin MX := MX + 0.5*(SCR_W/MZoom); RenderScene; end;
        '8': begin MY := MY - 0.5*(HALF_H/MZoom); RenderScene; end;
        '2': begin MY := MY + 0.5*(HALF_H/MZoom); RenderScene; end;
      end;
    end;
  until Ch = #27;

{$IFDEF HARDWARE}
  SetCegMode(NO_CEG);
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
