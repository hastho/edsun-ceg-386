{===================================================================
  LINETEST.PAS  --  CEG Mode C Line Anti-Aliasing Diagnostic

  Purpose
  -------
  Tests DrawCegLine across 9 angles (0..150 deg, 15 deg steps).
  Each angle occupies its own rectangular zone with a labelled
  aliased line above and a CEG anti-aliased line below.

  The CEG line for each zone is drawn in a DEDICATED SCANLINE BAND
  so the chip's old/new colour state never leaks from one test line
  into another's scanlines.

  Reference grid
  --------------
  A 16x16 pixel checkerboard covers the entire screen and is drawn
  BEFORE any line drawing and BEFORE CEG is activated.  The cell
  borders are drawn in colour 5 (dark magenta) -- distinct from all
  line colours.  Alternating fills use colour 2 (dark green) on
  black.

  The grid gives exact pixel coordinates in analogue captures:
    - Find any cell border intersection (known at multiples of 16px)
    - Measure capture offset from that known position
    - Apply offset correction to all line analysis

  Corner coordinates (labelled):  (0,0)  (639,0)  (0,479)  (639,479)
  Horizontal ticks every 32px at y=470 row.
  Vertical   ticks every 32px at x=630 column.

  Colour allocation (all 0..7 for CEG Mode C):
    0 = black          checkerboard dark cells, background
    1 = dark blue      zone box borders
    2 = dark green     checkerboard light cells
    3 = dark cyan      CEG anti-aliased test lines
    4 = dark red       aliased (plain BGI) test lines
    5 = dark magenta   checkerboard cell borders
    6 = brown          text labels
    7 = gray           corner marks, tick marks

  Controls
  --------
  Any key:  redraw
  ESC:      quit

  Hardware : WD90C00-JK + ADV7146KN50 CEG-DSP-DAC
             (ECS 386A / Intel 386DX-25 / IIT 3C87-25)
===================================================================}

PROGRAM LINETEST;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}
{$IFNDEF FRONTLINUX}
  {$N+}{$E-}
  {$DEFINE IIT_3C87}
{$ENDIF}

USES
  {$IFDEF FRONTLINUX}
  cthreads, ptccrt, ptcgraph;
  {$ELSE}
  Crt, Dos, Graph;
  {$ENDIF}

{$I CEGMODE.INC}

CONST
  BGIPath = 'C:\TP\BGI';

  { Checkerboard }
  CELL    = 16;   { checkerboard cell size in pixels }
  C_GRID  =  5;   { dark magenta -- cell borders     }
  C_FILL  =  2;   { dark green   -- light cells      }

  { Zone geometry: 9 zones in 3 columns x 3 rows within the grid }
  ZONE_W  = 200;   { zone width  }
  ZONE_H  =  48;   { zone height: 12px label+alias + 4px gap + 24px CEG band + 8px margin }
  ZONE_X0 =  16;   { left edge of zones (aligned to grid) }
  ZONE_Y0 =  16;   { top edge of zones }
  ZONE_GX =   8;   { horizontal gap between zones }
  ZONE_GY =   8;   { vertical gap between zones   }
  LINE_LEN = 160;  { test line length in pixels }

  { Line-drawing row offsets within a zone }
  ALIAS_Y  =  12;  { aliased line: y = zone_top + ALIAS_Y }
  CEG_Y1   =  28;  { CEG line band: rows zone_top+CEG_Y1 .. zone_top+CEG_Y2 }
  CEG_Y2   =  40;  { (12px band -- line is centred in it)  }

  { Colours }
  C_BG    = 0;
  C_ZONE  = 1;   { zone box: dark blue  }
  C_ALIAS = 4;   { aliased line: dark red   }
  C_CEG   = 3;   { CEG line: dark cyan      }
  C_LABEL = 6;   { labels: brown            }
  C_TICK  = 7;   { ticks / corner marks: gray }

  { 9 test angles }
  ANGLES : ARRAY[0..8] OF Integer = (0,15,30,45,60,75,90,120,150);

VAR
  GraphDriver, GraphMode : Integer;
  Ch : Char;
{$IFNDEF FRONTLINUX}
  GrErr : Integer;
{$ENDIF}

{ ---------------------------------------------------------------
  VGA direct pixel writer  (hardware path -- mode 12h)
  --------------------------------------------------------------- }
{$IFDEF HARDWARE}
VAR VgaColour : Byte;

PROCEDURE VgaSetup;
BEGIN
  Port[$03CE]:=5; Port[$03CF]:=0;
  Port[$03CE]:=3; Port[$03CF]:=0;
  Port[$03CE]:=1; Port[$03CF]:=$0F;
  VgaColour:=$FF;
END;

PROCEDURE VgaRestore;
BEGIN
  Port[$03CE]:=1; Port[$03CF]:=0;
  Port[$03CE]:=8; Port[$03CF]:=$FF;
END;

PROCEDURE VgaSetColour(C:Byte);
BEGIN
  if C<>VgaColour then begin Port[$03CE]:=0; Port[$03CF]:=C; VgaColour:=C; end;
END;

PROCEDURE VgaPixel(X,Y:Integer; C:Byte);
VAR Ofs:Word; Bit,Dummy:Byte;
BEGIN
  VgaSetColour(C);
  Ofs:=Word(Y)*80+Word(X) SHR 3;
  Bit:=$80 SHR (X AND 7);
  Port[$03CE]:=8; Port[$03CF]:=Bit;
  Dummy:=Mem[$A000:Ofs];
  Mem[$A000:Ofs]:=$FF;
END;
{$ENDIF}

{ ---------------------------------------------------------------
  DrawCegLine  --  Bresenham + CEG blend codes
  IMPORTANT: call VgaSetup before and VgaRestore after.
             All pixels of this line must be within a single
             dedicated scanline band so CEG context is clean.
  --------------------------------------------------------------- }
PROCEDURE DrawCegLine(X1,Y1,X2,Y2:Integer; Color,BlendTo:Byte);
VAR
  DX,DY,SX,SY,Err,E2,DivB : Integer;
  Blend : Double;
{$IFDEF HARDWARE}
  LastY,BlendCode : Integer;
{$ENDIF}
BEGIN
  DX:=Abs(X2-X1); DY:=Abs(Y2-Y1);
  if X1<X2 then SX:= 1 else SX:=-1;
  if Y1<Y2 then SY:= 1 else SY:=-1;
  Err:=DX-DY;
  CegOldColor:=BlendTo; CegNewColor:=Color;
{$IFDEF HARDWARE}
  LastY:=-1;
{$ENDIF}
  REPEAT
    if DX>=DY then begin DivB:=DY; if DivB=0 then DivB:=1; end
    else           begin DivB:=DX; if DivB=0 then DivB:=1; end;
    Blend:=Abs(Err)/DivB;
    if Blend>1.0 then Blend:=1.0;
{$IFDEF HARDWARE}
    if (Color=0) or (BlendTo=0) or (BlendTo=Color) then
    begin
      VgaPixel(X1,Y1,Color);
      { Y-dominant erase: clear the extra X1+SX pixel from draw pass }
      if (Color=0) and (DY>DX) and (Y1<>LastY) then
      begin
        VgaPixel(X1+SX,Y1,0);
        LastY:=Y1;
      end;
    end
    else if Y1<>LastY then
    begin
      { First pixel on new scanline: establish Mode C pair.
        Y-dominant lines (DY>DX) get an extra Color write at X1+SX
        to force the chip to emit the blend at the correct position.
        See raytest4.bmp analysis: without this, the single pixel per
        scanline is suppressed and the visible blend drifts to X+1. }
      VgaPixel(X1,Y1,BlendTo);
      VgaPixel(X1,Y1,Color);
      if DY>DX then
        VgaPixel(X1+SX,Y1,Color);   { Y-dominant: force visible blend }
      LastY:=Y1;
    end
    else if Blend<0.12 then
      VgaPixel(X1,Y1,Color)
    else
    begin
      BlendCode:=15-Round(Blend*7.0);
      VgaPixel(X1,Y1,BlendCode);
    end;
{$ELSE}
    if (BlendTo=0) or (BlendTo=Color) then PutPixel(X1,Y1,Color)
    else if Blend<0.12 then PutPixel(X1,Y1,Color)
    else CegBlendPixel(X1,Y1,Blend*0.6);
{$ENDIF}
    if NOT ((X1=X2) and (Y1=Y2)) then
    begin
      E2:=2*Err;
      if E2> -DY then begin Err:=Err-DY; X1:=X1+SX; end;
      if E2<  DX then begin Err:=Err+DX; Y1:=Y1+SY; end;
    end;
  UNTIL (X1=X2) and (Y1=Y2);
END;

{ ---------------------------------------------------------------
  DrawCheckerboard  --  16x16 grid, drawn with CEG OFF
  Cell (cx,cy) is filled dark green if (cx+cy) is odd, else black.
  All cell borders drawn in dark magenta.
  --------------------------------------------------------------- }
PROCEDURE DrawCheckerboard;
VAR cx,cy,px,py : Integer;
BEGIN
  { Fill alternating cells }
  for cy:=0 to (480 div CELL)-1 do
    for cx:=0 to (640 div CELL)-1 do
    begin
      if ((cx+cy) AND 1)=1 then
      begin
        SetFillStyle(SolidFill, C_FILL);
        Bar(cx*CELL, cy*CELL, cx*CELL+CELL-1, cy*CELL+CELL-1);
      end;
    end;

  { Horizontal grid lines }
  SetColor(C_GRID);
  py:=0;
  while py<=480 do
  begin
    Line(0,py,639,py);
    Inc(py,CELL);
  end;

  { Vertical grid lines }
  px:=0;
  while px<=640 do
  begin
    Line(px,0,px,479);
    Inc(px,CELL);
  end;
END;

{ ---------------------------------------------------------------
  DrawReferenceMarks  --  corners + rulers, drawn with CEG OFF
  --------------------------------------------------------------- }
PROCEDURE DrawReferenceMarks;
CONST ARM=6;
VAR x,y:Integer; S:STRING[6];
BEGIN
  SetColor(C_TICK);
  SetTextStyle(DefaultFont,HorizDir,1);

  { Corner marks with coordinates }
  SetTextJustify(LeftText,TopText);
  Line(0,0,ARM,0); Line(0,0,0,ARM);
  OutTextXY(ARM+2,2,'0,0');

  SetTextJustify(RightText,TopText);
  Line(639-ARM,0,639,0); Line(639,0,639,ARM);
  OutTextXY(639-ARM-2,2,'639,0');

  SetTextJustify(LeftText,TopText);
  Line(0,479-ARM,0,479); Line(0,479,ARM,479);
  OutTextXY(ARM+2,479-10,'0,479');

  SetTextJustify(RightText,TopText);
  Line(639,479-ARM,639,479); Line(639-ARM,479,639,479);
  OutTextXY(639-ARM-2,479-10,'639,479');

  { Horizontal ruler: ticks every 32px at bottom, labels every 64px }
  SetTextJustify(LeftText,TopText);
  SetFillStyle(SolidFill,0);
  Bar(0,471,607,479);
  SetColor(C_TICK);
  x:=0;
  while x<=640 do
  begin
    Line(x,471,x,474);
    if (x MOD 64)=0 then
    begin
      Str(x,S);
      if x<576 then OutTextXY(x+1,474,S)
      else begin SetTextJustify(RightText,TopText); OutTextXY(x-1,474,S);
                 SetTextJustify(LeftText,TopText); end;
    end;
    Inc(x,32);
  end;

  { Vertical ruler: ticks every 32px at right, labels every 64px }
  SetFillStyle(SolidFill,0);
  Bar(608,0,639,470);
  SetColor(C_TICK);
  y:=0;
  while y<=480 do
  begin
    Line(608,y,612,y);
    if (y MOD 64)=0 then
    begin
      Str(y,S);
      OutTextXY(614,y,S);
    end;
    Inc(y,32);
  end;
END;

{ ---------------------------------------------------------------
  DrawZoneFrame  --  box + labels for one test zone, CEG OFF
  --------------------------------------------------------------- }
PROCEDURE DrawZoneFrame(ZX,ZY,AngleDeg:Integer);
VAR S:STRING[8];
BEGIN
  { Zone box }
  SetColor(C_ZONE);
  Rectangle(ZX,ZY,ZX+ZONE_W-1,ZY+ZONE_H-1);

  { Labels }
  SetColor(C_LABEL);
  SetTextStyle(DefaultFont,HorizDir,1);
  SetTextJustify(LeftText,TopText);
  Str(AngleDeg,S);
  OutTextXY(ZX+2, ZY+2, S+'deg  alias->  CEG->');

  { Small marker at alias line start }
  SetColor(C_ALIAS);
  Line(ZX+2, ZY+ALIAS_Y-2, ZX+2, ZY+ALIAS_Y+2);

  { Small marker at CEG band centre }
  SetColor(C_CEG);
  Line(ZX+2, ZY+(CEG_Y1+CEG_Y2) div 2 - 2,
       ZX+2, ZY+(CEG_Y1+CEG_Y2) div 2 + 2);

  { Thin horizontal rules bounding the CEG scanline band }
  SetColor(C_ZONE);
  Line(ZX+1, ZY+CEG_Y1-1, ZX+ZONE_W-2, ZY+CEG_Y1-1);
  Line(ZX+1, ZY+CEG_Y2+1, ZX+ZONE_W-2, ZY+CEG_Y2+1);
END;

{ ---------------------------------------------------------------
  DrawAll  --  full screen repaint
  --------------------------------------------------------------- }
PROCEDURE DrawAll;
VAR
  I       : Integer;
  ZX, ZY  : Integer;
  LX, LY  : Integer;   { line start }
  EX, EY  : Integer;   { line end   }
  Ang     : Double;
  AngleDeg: Integer;
BEGIN
  { === Phase 1: background + grid (CEG OFF) === }
  SetCegMode(NO_CEG);
  SetFillStyle(SolidFill,C_BG);
  Bar(0,0,639,479);
  DrawCheckerboard;

  { === Phase 2: zone frames + aliased lines (CEG OFF) === }
  for I:=0 to 8 do
  begin
    AngleDeg := ANGLES[I];
    ZX := ZONE_X0 + (I MOD 3)*(ZONE_W+ZONE_GX);
    ZY := ZONE_Y0 + (I div 3)*(ZONE_H+ZONE_GY);

    DrawZoneFrame(ZX, ZY, AngleDeg);

    { Aliased line at fixed row inside zone }
    Ang := AngleDeg * Pi / 180.0;
    LX  := ZX + 16;
    LY  := ZY + ALIAS_Y;
    EX  := LX + Round(LINE_LEN * Cos(Ang));
    EY  := LY - Round(LINE_LEN * Sin(Ang));
    SetColor(C_ALIAS);
    Line(LX, LY, EX, EY);
  end;

  { === Phase 3: CEG lines, ONE ZONE AT A TIME === }
  { Each zone is drawn with a fresh SetCegMode call so the CEG chip's
    scanline context is always clean at the start of each test line.
    All pixels of the CEG line lie in the band [ZY+CEG_Y1..ZY+CEG_Y2]
    which is dedicated to that one line and touched by nothing else. }
  for I:=0 to 8 do
  begin
    AngleDeg := ANGLES[I];
    ZX := ZONE_X0 + (I MOD 3)*(ZONE_W+ZONE_GX);
    ZY := ZONE_Y0 + (I div 3)*(ZONE_H+ZONE_GY);

    { Activate CEG fresh for this zone's scanline band }
    SetCegMode(CEG_C);

    Ang := AngleDeg * Pi / 180.0;
    LX  := ZX + 16;
    LY  := ZY + (CEG_Y1+CEG_Y2) div 2;  { centre of CEG band }
    EX  := LX + Round(LINE_LEN * Cos(Ang));
    EY  := LY - Round(LINE_LEN * Sin(Ang));

{$IFDEF HARDWARE}
    VgaSetup;
    DrawCegLine(LX, LY, EX, EY, C_CEG, C_BG);
    VgaRestore;
{$ELSE}
    DrawCegLine(LX, LY, EX, EY, C_CEG, C_BG);
{$ENDIF}

    SetCegMode(NO_CEG);
  end;

  { === Phase 4: reference marks (CEG OFF, drawn last) === }
  DrawReferenceMarks;
END;

{ ---------------------------------------------------------------
  Main
  --------------------------------------------------------------- }
BEGIN
  GraphDriver:=VGA; GraphMode:=VGAHi;

{$IFDEF HARDWARE}
  InitGraph(GraphDriver,GraphMode,BGIPath);
  GrErr:=GraphResult;
  if GrErr<>grOk then begin InitGraph(GraphDriver,GraphMode,''); GrErr:=GraphResult; end;
  if GrErr<>grOk then begin WriteLn('BGI err=',GrErr); Halt(1); end;
  SetVgaPalette;
{$ELSE}
  WindowTitle:='CEG Line AA Test  640x480  ADV7146 Mode C';
  InitGraph(GraphDriver,GraphMode,'');
{$ENDIF}

  DrawAll;

  repeat
    Ch:=ReadKey;
    if Ch<>#27 then DrawAll;
  until Ch=#27;

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
