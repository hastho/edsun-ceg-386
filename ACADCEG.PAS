{===================================================================
  ACADCEG.PAS - AutoCAD Release 10 + Edsun CEG Demo

  Recreates the experience of running AutoCAD R10 on a DOS PC
  equipped with an Edsun CEG-DSP-DAC (ADV7141/7146/7148).

  Background
  ----------
  The Edsun CEG-DSP-DAC is a drop-in RAMDAC replacement for
  ISA VGA cards.  An on-board DSP intercepts the VGA pixel
  stream and performs real-time anti-aliasing by reading blend-
  ratio cue bytes that a CEG-aware driver writes into VRAM
  alongside the ordinary pixel data.

  Two products shipped with the chip in early 1991 (PC Magazine,
  February 12, 1991, by Matthew J. Ross):
    - Icon PhotoBoard ($475, Tseng Labs ET4000, 1 MB DRAM)
    - Northgate SlimLine 386/33 ($3,349, ATI 28800, 512 K VRAM)

  The AutoCAD CEG driver was supplied by Panacea Computer
  Graphics Software as a display list driver (DLD) for AutoCAD's
  ADI interface.  The reviewer called the AutoCAD performance
  "stunning, comparable to high-end proprietary systems."

  Driver overhead: approx. 10-20 % per Edsun Laboratories.

  Screen layout (authentic AutoCAD R10, 640x480, mode 12h)
  ---------------------------------------------------------
    x 0..519  y  0..15   status / coordinate bar
    x 0..519  y 16..399  drawing viewport (black background)
    x 520..639 y  0..399 right-side screen menu column (120 px)
    x 0..639  y 400..479 command-prompt area (5 text rows)

  Drawing content
  ---------------
  A mechanical SHAFT SUPPORT BRACKET front/section view.
  Chosen to maximise diagonal line density -- the feature that
  the Edsun chip's anti-aliasing most visibly improves:
    - chamfered outer corners (4 x 45-deg diagonals)
    - circular bore as 32-segment polygon (32 short chords)
    - 4 x M8 bolt holes on a 45-deg bolt circle
    - dense 45-deg section hatching (the primary showcase)
    - angled dimension leaders and arrow ticks

  Press A to toggle the CEG pipeline on/off in real time.

  Compiler : Turbo Pascal 5.5/6.0  (DOS, real ADV714x hardware)
             Free Pascal 3.x       (Linux/WSL2, ptcgraph window)
===================================================================}

PROGRAM ACADCEG;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}
{$IFNDEF FRONTLINUX}
  {$N+}{$E-}   { Enable IIT 3C87 / Intel 387 FPU for blend ratio arithmetic }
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
  { Path to EGAVGA.BGI -- adjust to match the installation on this machine.
    Common locations:  'C:\TP\BGI'   'C:\TP6\BGI'   'C:\TURBO\BGI'
    Use '' to search the current directory only. }
  BGIPath = 'C:\TP\BGI';

{ ---------------------------------------------------------------
  Authentic AutoCAD R10 screen-zone constants (640x480 VGA)
  Character cell: 8 wide x 16 tall (VGA hardware font)
  --------------------------------------------------------------- }
  { Zone boundaries }
  VP_X1  =   0;   { viewport left  }
  VP_X2  = 519;   { viewport right }
  VP_Y1  =  16;   { viewport top   }
  VP_Y2  = 399;   { viewport bottom}
  SM_X1  = 520;   { screen menu left  }
  SM_X2  = 639;   { screen menu right }
  SM_Y1  =   0;   { screen menu top   }
  SM_Y2  = 399;   { screen menu bottom}
  ST_Y1  =   0;   { status bar top    }
  ST_Y2  =  15;   { status bar bottom }
  CP_Y1  = 400;   { command prompt top    }
  CP_Y2  = 479;   { command prompt bottom }

  { Character cell size }
  CH_W = 8;
  CH_H = 16;

  { Drawing viewport centre }
  DV_CX  = 260;   { (VP_X1+VP_X2) div 2 }
  DV_CY  = 207;   { (VP_Y1+VP_Y2) div 2 }

  { Mechanical drawing geometry (world coords inside viewport) }
  { Outer bracket rectangle }
  BK_X1  =  50;  BK_Y1 =  60;  BK_X2 = 470;  BK_Y2 = 360;
  { Chamfer size at corners (45 deg) }
  CHAM   =  20;
  { Bore centre and radius }
  BORE_CX = 260;  BORE_CY = 210;  BORE_R = 58;
  { Bolt circle radius and hole radius }
  BOLT_R  =  95;  HOLE_R  =  8;
  { Section hatch strip (horizontal band through the material) }
  HAT_Y1  =  90;  HAT_Y2 = 125;   { upper rail }
  HAT_Y3  = 295;  HAT_Y4 = 330;   { lower rail }
  { Hatch line spacing }
  HATCH_STEP = 6;

  { Colour assignments (AutoCAD R10 / VGA palette) }
  COL_BG      =  0;   { black - drawing background      }
  COL_ENTITY  =  7;   { gray/white - Layer 0 entities   }
  COL_CENTRE  =  3;   { cyan - construction centrelines }
  COL_HATCH   =  2;   { green - section hatch lines     }
  COL_DIM     = 14;   { yellow - dimension lines        }
  COL_HIDDEN  =  8;   { dark gray - hidden / phantom    }
  COL_MENUBAR =  7;   { screen menu normal text         }
  COL_MENUTIT = 15;   { screen menu title (bright)      }
  COL_MENUHLT = 11;   { screen menu highlight item      }
  COL_STATUS  = 11;   { status bar coordinate text      }
  COL_PROMPT  =  7;   { command prompt text             }
  COL_PROMPTH = 15;   { command prompt bright text      }
  COL_CURSOR  =  8;   { crosshair colour                }
  COL_GRID    =  8;   { grid dots                       }
  COL_CEGON   = 10;   { bright green - CEG ON indicator }
  COL_CEGOFF  = 12;   { bright red   - CEG OFF          }

  { Number of segments used to approximate the circular bore }
  BORE_SEGS = 32;
  { Number of bolt holes on the bolt circle }
  BOLT_HOLES = 4;

VAR
  GraphDriver, GraphMode : Integer;
  ResStrX, ResStrY       : STRING;
  Ch                     : Char;
  {$IFNDEF FRONTLINUX}
  GrErr : Integer;   { stored GraphResult -- read once, never twice }
  {$ENDIF}
  AAOn                   : Boolean;

{ ===============================================================
  Low-level drawing helpers
  =============================================================== }

{---------------------------------------------------------------
  AaLine - draw a line either aliased or via CEG pipeline

  When AAOn is true every pixel is fed through CegLine() which
  uses the Bresenham error term as the blend ratio, exactly
  replicating what the ADV714x chip does in hardware Mode C.
  When AAOn is false a plain Line() call is used.
---------------------------------------------------------------}
PROCEDURE AaLine(X1, Y1, X2, Y2 : Integer; Color, BgColor : Byte);
BEGIN
  if AAOn then
    CegLine(X1, Y1, X2, Y2, Color, BgColor)
  else
  begin
    SetColor(Color);
    Line(X1, Y1, X2, Y2);
  end;
END;

{---------------------------------------------------------------
  AaLineC - like AaLine but background is always black
---------------------------------------------------------------}
PROCEDURE AaLineC(X1, Y1, X2, Y2 : Integer; Color : Byte);
BEGIN
  AaLine(X1, Y1, X2, Y2, Color, COL_BG);
END;

{---------------------------------------------------------------
  ClipLine - draw a line only if fully inside the viewport
  (simple guard; a proper Cohen-Sutherland is overkill here)
---------------------------------------------------------------}
PROCEDURE ClipLine(X1, Y1, X2, Y2 : Integer; Color : Byte);
BEGIN
  if (X1 >= VP_X1) and (X1 <= VP_X2) and
     (Y1 >= VP_Y1) and (Y1 <= VP_Y2) and
     (X2 >= VP_X1) and (X2 <= VP_X2) and
     (Y2 >= VP_Y1) and (Y2 <= VP_Y2) then
    AaLineC(X1, Y1, X2, Y2, Color);
END;

{ ===============================================================
  UI chrome
  =============================================================== }

{---------------------------------------------------------------
  OutStr8 - write an 8-char left-justified text item at a
  character-cell position inside the screen menu column.
  (col, row) are in character cells; one cell = CH_W x CH_H px.
---------------------------------------------------------------}
PROCEDURE OutStr8(Col, Row : Integer; S : STRING; Color : Byte);
BEGIN
  SetColor(Color);
  SetTextJustify(LeftText, TopText);
  OutTextXY(SM_X1 + Col * CH_W, Row * CH_H, S);
END;

{---------------------------------------------------------------
  DrawScreenMenu - authentic AutoCAD R10 right-side screen menu

  Reproduces the ACAD.MNU ***SCREEN section root menu items and
  the current DRAW submenu items below a separator rule.
  Layout: 120px wide column, items at 16px row spacing (CH_H).
---------------------------------------------------------------}
PROCEDURE DrawScreenMenu;
CONST
  { Root menu items - as they appear in ACAD.MNU ***SCREEN / **S }
  { Padded to 8 chars with leading space like the real menu.     }
  ROOT_ITEMS : ARRAY[0..16] OF STRING[9] = (
    'AutoCAD',     { [0] brand title / return-to-root          }
    '* * * *',     { [1] return to root from any submenu       }
    '  BLOCKS',    { [2]                                       }
    '  DIM:  ',    { [3]                                       }
    ' DISPLAY',    { [4]                                       }
    '  DRAW  ',    { [5]  <-- highlighted as active submenu    }
    '  EDIT  ',    { [6]                                       }
    ' INQUIRY',    { [7]                                       }
    '  LAYER:',    { [8]                                       }
    '  MVIEW ',    { [9]  R10: multiple viewports              }
    '   PLOT ',    { [10]                                      }
    ' SETTINGS',   { [11]                                      }
    ' SURFACES',   { [12] R10: 3D surface meshes               }
    '  UCS:  ',    { [13] R10: user coordinate system          }
    ' UTILITY',    { [14]                                      }
    '  ASHADE',    { [15] AutoShade rendering link             }
    '  SAVE: '     { [16]                                      }
  );
  { Active DRAW submenu items shown below a horizontal rule }
  DRAW_ITEMS : ARRAY[0..14] OF STRING[9] = (
    '  DRAW  ',    { submenu title }
    ' -------',    { separator     }
    '  LINE: ',
    '  ARC:  ',
    ' CIRCLE:',
    '  POINT:',
    '  PLINE:',
    '  DONUT:',
    ' ELLIPSE',
    ' POLYGON',
    ' INSERT:',
    ' 3DFACE:',
    '  HATCH:',
    '   TEXT:',
    '   DIM: '
  );
VAR
  Row  : Integer;
  I    : Integer;
  XPad : Integer;
BEGIN
  { Fill screen menu background with black }
  SetFillStyle(SolidFill, COL_BG);
  Bar(SM_X1, SM_Y1, SM_X2, SM_Y2);

  { Vertical divider between viewport and screen menu }
  SetColor(COL_MENUBAR);
  Line(SM_X1 - 1, SM_Y1, SM_X1 - 1, SM_Y2);

  XPad := 2;   { left padding in pixels inside menu column }

  { -- Root menu items (rows 0..16) -- }
  for I := 0 to 16 do
  begin
    Row := I;
    if I = 0 then
    begin
      { 'AutoCAD' title: bright white, centred }
      SetColor(COL_MENUTIT);
      SetTextJustify(CenterText, TopText);
      OutTextXY((SM_X1 + SM_X2) div 2, Row * CH_H, ROOT_ITEMS[I]);
      SetTextJustify(LeftText, TopText);
    end
    else if I = 5 then
    begin
      { 'DRAW' is the active menu group: shown in highlight colour
        with a filled reverse-video bar (like AutoCAD's selected item) }
      SetFillStyle(SolidFill, COL_MENUHLT);
      Bar(SM_X1 + 1, Row * CH_H, SM_X2 - 1, Row * CH_H + CH_H - 2);
      SetColor(COL_BG);
      OutTextXY(SM_X1 + XPad, Row * CH_H, ROOT_ITEMS[I]);
    end
    else
    begin
      SetColor(COL_MENUBAR);
      OutTextXY(SM_X1 + XPad, Row * CH_H, ROOT_ITEMS[I]);
    end;
  end;

  { Horizontal rule separating root list from DRAW submenu }
  SetColor(COL_MENUHLT);
  Line(SM_X1 + 2, 17 * CH_H + 1, SM_X2 - 2, 17 * CH_H + 1);

  { -- DRAW submenu items (rows 18..32) -- }
  I := 0;
  while I <= 14 do
  begin
    Row := 18 + I;
    if Row * CH_H <= SM_Y2 - CH_H then  { guard against overflow }
    begin
      if I = 0 then
      begin
        { Submenu title }
        SetColor(COL_MENUHLT);
        OutTextXY(SM_X1 + XPad, Row * CH_H, DRAW_ITEMS[I]);
      end
      else if I = 1 then
      begin
        { Separator dashes }
        SetColor(COL_HIDDEN);
        OutTextXY(SM_X1 + XPad, Row * CH_H, DRAW_ITEMS[I]);
      end
      else
      begin
        SetColor(COL_MENUBAR);
        OutTextXY(SM_X1 + XPad, Row * CH_H, DRAW_ITEMS[I]);
      end;
    end;
    Inc(I);
  end;
END;

{---------------------------------------------------------------
  DrawStatusBar - top coordinate / mode status line

  AutoCAD R10 format:
    <x.xxxx,y.yyyy,z.zzzz>   LAYER <name>  [Ortho] [Snap]
  The coordinate display is on the left, updating live as the
  cursor moves.  Layer name and mode flags are on the right.
---------------------------------------------------------------}
PROCEDURE DrawStatusBar;
BEGIN
  SetFillStyle(SolidFill, COL_BG);
  Bar(0, ST_Y1, VP_X2, ST_Y2);

  SetColor(COL_STATUS);
  SetTextJustify(LeftText, TopText);
  { Live-style coordinate readout (static in this demo) }
  OutTextXY(4, ST_Y1 + 1, '  260.0000,207.0000,0.0000');

  { Layer and mode indicators right-justified area }
  OutTextXY(270, ST_Y1 + 1, 'LAYER 0');
  OutTextXY(360, ST_Y1 + 1, 'Ortho');
  OutTextXY(415, ST_Y1 + 1, 'Snap');
  OutTextXY(460, ST_Y1 + 1, 'MODEL');   { R10 tiled model space }
END;

{---------------------------------------------------------------
  DrawCommandArea - 5-row command prompt at screen bottom

  Reproduces the scrolling text area showing the last few
  commands and the active 'Command:' prompt with blinking cursor.
---------------------------------------------------------------}
PROCEDURE DrawCommandArea(AAOn : Boolean);
BEGIN
  SetFillStyle(SolidFill, COL_BG);
  Bar(0, CP_Y1, 639, CP_Y2);

  { Horizontal rule at top of command area }
  SetColor(COL_MENUBAR);
  Line(0, CP_Y1, 639, CP_Y1);

  SetColor(COL_PROMPT);
  SetTextJustify(LeftText, TopText);

  { Command history lines (rows 1-3 of 5) }
  OutTextXY(4, CP_Y1 + CH_H * 0,
    'Loaded menu  C:\ACAD\SUPPORT\ACAD.MNU');
  OutTextXY(4, CP_Y1 + CH_H * 1,
    'Command: HATCH  Select hatch boundary or RETURN for direct hatch.');
  OutTextXY(4, CP_Y1 + CH_H * 2,
    'Select objects:  1 found  -- Press ENTER to start hatch pattern --');

  { Current prompt line }
  SetColor(COL_PROMPTH);
  OutTextXY(4, CP_Y1 + CH_H * 3, 'Command:_');

  { Key-hint line at bottom }
  SetColor(COL_DIM);
  if AAOn then
    OutTextXY(4, CP_Y1 + CH_H * 4,
      'Edsun CEG: ON  [A] toggle anti-alias  [R] redraw  [ESC] quit')
  else
    OutTextXY(4, CP_Y1 + CH_H * 4,
      'Edsun CEG: OFF [A] toggle anti-alias  [R] redraw  [ESC] quit');
END;

{---------------------------------------------------------------
  DrawCegIndicator - small status badge inside the screen menu
  showing whether the Edsun CEG chip is active.
---------------------------------------------------------------}
PROCEDURE DrawCegIndicator(AAOn : Boolean);
BEGIN
  { Clear the badge area (bottom of screen menu) }
  SetFillStyle(SolidFill, COL_BG);
  Bar(SM_X1 + 1, SM_Y2 - 30, SM_X2 - 1, SM_Y2);

  SetColor(COL_HIDDEN);
  Line(SM_X1 + 2, SM_Y2 - 31, SM_X2 - 2, SM_Y2 - 31);

  SetTextJustify(CenterText, TopText);
  SetColor(COL_MENUBAR);
  OutTextXY((SM_X1 + SM_X2) div 2, SM_Y2 - 28, 'EDSUN CEG');
  if AAOn then
  begin
    SetColor(COL_CEGON);
    OutTextXY((SM_X1 + SM_X2) div 2, SM_Y2 - 13, 'ON');
  end
  else
  begin
    SetColor(COL_CEGOFF);
    OutTextXY((SM_X1 + SM_X2) div 2, SM_Y2 - 13, 'OFF');
  end;
  SetTextJustify(LeftText, TopText);
END;

{---------------------------------------------------------------
  DrawCrosshair - full-viewport crosshair reticle

  AutoCAD R10 default CURSORSIZE=100, so the cross spans the
  full drawing viewport.  Drawn in dark gray (XOR mode would be
  ideal on real hardware; we approximate with dark gray here so
  it remains visible on the black background without hiding
  light-colored entities too aggressively).
---------------------------------------------------------------}
PROCEDURE DrawCrosshair(CX, CY : Integer);
BEGIN
  SetColor(COL_CURSOR);
  { Do not draw the reticle if it would cover the viewport rule }
  if (CX > VP_X1) and (CX < VP_X2) and
     (CY > VP_Y1) and (CY < VP_Y2) then
  begin
    Line(VP_X1 + 1, CY, VP_X2 - 1, CY);  { horizontal arm }
    Line(CX, VP_Y1 + 1, CX, VP_Y2 - 1);  { vertical arm   }

    { Small OSNAP aperture box around intersection }
    Rectangle(CX - 5, CY - 5, CX + 5, CY + 5);
  end;
END;

{---------------------------------------------------------------
  DrawGrid - dot-matrix drafting grid
  AutoCAD's default grid spacing is configurable; here we use
  every 20 pixels (~1 unit), which gives a fine reference mesh
  typical of mechanical drawing work.
---------------------------------------------------------------}
PROCEDURE DrawGrid;
VAR
  gx, gy : Integer;
BEGIN
  SetColor(COL_GRID);
  gx := VP_X1 + 10;
  while gx <= VP_X2 - 1 do
  begin
    gy := VP_Y1 + 4;
    while gy <= VP_Y2 - 1 do
    begin
      PutPixel(gx, gy, COL_GRID);
      Inc(gy, 20);
    end;
    Inc(gx, 20);
  end;
END;

{ ===============================================================
  Mechanical drawing routines
  =============================================================== }

{---------------------------------------------------------------
  DrawBracketOutline - outer profile with chamfered corners

  The bracket outer boundary is a rectangle with 45-degree
  chamfers at all four corners.  These chamfers are the first
  source of diagonal lines in the drawing.

  The profile is drawn as 8 connected line segments:
    top-left chamfer, top edge, top-right chamfer,
    right edge, bottom-right chamfer, bottom edge,
    bottom-left chamfer, left edge.
---------------------------------------------------------------}
PROCEDURE DrawBracketOutline;
BEGIN
  SetColor(COL_ENTITY);
  { Top edge with chamfered corners }
  ClipLine(BK_X1 + CHAM, BK_Y1,      BK_X2 - CHAM, BK_Y1,      COL_ENTITY);
  { Top-right chamfer (SW-NE diagonal) }
  ClipLine(BK_X2 - CHAM, BK_Y1,      BK_X2,        BK_Y1 + CHAM, COL_ENTITY);
  { Right edge }
  ClipLine(BK_X2,        BK_Y1 + CHAM, BK_X2,       BK_Y2 - CHAM, COL_ENTITY);
  { Bottom-right chamfer (NW-SE diagonal) }
  ClipLine(BK_X2,        BK_Y2 - CHAM, BK_X2 - CHAM, BK_Y2,      COL_ENTITY);
  { Bottom edge }
  ClipLine(BK_X2 - CHAM, BK_Y2,      BK_X1 + CHAM, BK_Y2,      COL_ENTITY);
  { Bottom-left chamfer (SW-NE diagonal) }
  ClipLine(BK_X1 + CHAM, BK_Y2,      BK_X1,        BK_Y2 - CHAM, COL_ENTITY);
  { Left edge }
  ClipLine(BK_X1,        BK_Y2 - CHAM, BK_X1,       BK_Y1 + CHAM, COL_ENTITY);
  { Top-left chamfer (NW-SE diagonal) }
  ClipLine(BK_X1,        BK_Y1 + CHAM, BK_X1 + CHAM, BK_Y1,      COL_ENTITY);
END;

{---------------------------------------------------------------
  DrawBorePoly - central bore rendered as an N-segment polygon

  AutoCAD represents circles as polygon approximations in VGA
  16-colour mode (no smooth curves at this resolution without
  CEG).  A 32-segment polygon gives a convincing circle while
  generating 32 short diagonal line segments - each a prime
  candidate for CEG anti-aliasing.
---------------------------------------------------------------}
PROCEDURE DrawBorePoly;
VAR
  I            : Integer;
  Angle        : Real;
  AngleStep    : Real;
  X2, Y2       : Integer;
  PrevX, PrevY : Integer;
BEGIN
  AngleStep := 2.0 * Pi / BORE_SEGS;

  { First vertex }
  PrevX := BORE_CX + Round(BORE_R * Cos(0.0));
  PrevY := BORE_CY + Round(BORE_R * Sin(0.0));

  for I := 1 to BORE_SEGS do
  begin
    Angle := I * AngleStep;
    X2 := BORE_CX + Round(BORE_R * Cos(Angle));
    Y2 := BORE_CY + Round(BORE_R * Sin(Angle));
    ClipLine(PrevX, PrevY, X2, Y2, COL_ENTITY);
    PrevX := X2;
    PrevY := Y2;
  end;
END;

{---------------------------------------------------------------
  DrawBoltHoles - four M8 bolt holes on a 45-deg bolt circle

  The holes sit at 45, 135, 225, 315 degrees on the bolt circle.
  Each hole is itself rendered as a small polygon (8 segments).
  The lines connecting BORE_CX/CY to each hole centre are the
  construction centrelines - drawn in cyan as per AutoCAD Layer
  conventions for centrelines.
---------------------------------------------------------------}
PROCEDURE DrawBoltHoles;
CONST
  HOLE_SEGS = 8;
VAR
  H            : Integer;
  S            : Integer;
  HAngle       : Real;
  HX, HY       : Integer;
  SegAngle     : Real;
  X2, Y2       : Integer;
  PrevX, PrevY : Integer;
BEGIN
  for H := 0 to BOLT_HOLES - 1 do
  begin
    { Bolt hole centres at 45, 135, 225, 315 degrees }
    HAngle := (Pi / 4.0) + H * (Pi / 2.0);
    HX := BORE_CX + Round(BOLT_R * Cos(HAngle));
    HY := BORE_CY + Round(BOLT_R * Sin(HAngle));

    { Centreline from bore centre to bolt hole centre (cyan) }
    if AAOn then
      CegLine(BORE_CX, BORE_CY, HX, HY, COL_CENTRE, COL_BG)
    else
    begin
      SetColor(COL_CENTRE);
      if (HX >= VP_X1) and (HX <= VP_X2) and
         (HY >= VP_Y1) and (HY <= VP_Y2) then
        Line(BORE_CX, BORE_CY, HX, HY);
    end;

    { Bolt hole polygon (8 segments = octagon approx. of circle) }
    SegAngle := 2.0 * Pi / HOLE_SEGS;
    PrevX := HX + Round(HOLE_R * Cos(0.0));
    PrevY := HY + Round(HOLE_R * Sin(0.0));
    for S := 1 to HOLE_SEGS do
    begin
      X2 := HX + Round(HOLE_R * Cos(S * SegAngle));
      Y2 := HY + Round(HOLE_R * Sin(S * SegAngle));
      ClipLine(PrevX, PrevY, X2, Y2, COL_ENTITY);
      PrevX := X2;
      PrevY := Y2;
    end;
  end;
END;

{---------------------------------------------------------------
  DrawCentrelines - construction centrelines through the bore

  AutoCAD convention: thin cyan lines through the centre of
  any circular feature.  The horizontal and vertical centrelines
  extend slightly beyond the outer profile.  The diagonal
  centrelines to the bolt holes are drawn in DrawBoltHoles.
---------------------------------------------------------------}
PROCEDURE DrawCentrelines;
VAR
  Ext : Integer;  { extension beyond outer profile }
BEGIN
  Ext := 12;
  { Horizontal centreline }
  if AAOn then
    CegLine(BK_X1 - Ext, BORE_CY, BK_X2 + Ext, BORE_CY, COL_CENTRE, COL_BG)
  else
  begin
    SetColor(COL_CENTRE);
    Line(BK_X1 - Ext, BORE_CY, BK_X2 + Ext, BORE_CY);
  end;

  { Vertical centreline }
  if AAOn then
    CegLine(BORE_CX, BK_Y1 - Ext, BORE_CX, BK_Y2 + Ext, COL_CENTRE, COL_BG)
  else
  begin
    SetColor(COL_CENTRE);
    Line(BORE_CX, BK_Y1 - Ext, BORE_CX, BK_Y2 + Ext);
  end;
END;

{---------------------------------------------------------------
  DrawSectionHatch - 45-degree cross-section hatching

  This is THE money shot for CEG anti-aliasing.  A series of
  parallel lines at exactly 45 degrees is drawn through the
  upper and lower rail strips of the bracket material
  (i.e. the solid steel on either side of the bore).

  With CEG OFF: the classic staircase aliasing is immediately
  obvious - each line shows the same integer-pixel stepping.
  With CEG ON:  the lines smooth out to near-continuous edges.

  The hatch is drawn only in the material zones (above and
  below the bore) to look like a genuine section view cut.
  Left and right of the bore are also hatched.
---------------------------------------------------------------}
PROCEDURE DrawSectionHatch;
VAR
  StartX, StartY : Integer;
  EndX,   EndY   : Integer;
  Offset         : Integer;
  MaxOff         : Integer;
  HalfW          : Integer;  { half-width of hatch zone }
BEGIN
  SetColor(COL_HATCH);

  { --- Upper rail: y = HAT_Y1 .. HAT_Y2 --- }
  { The hatch band runs from BK_X1+CHAM to BK_X2-CHAM horizontally.
    Diagonal lines at 45 deg: dy/dx = 1.
    Enumerate by the X-intercept at the top of the band. }
  MaxOff := (BK_X2 - CHAM) - (BK_X1 + CHAM) + (HAT_Y2 - HAT_Y1) + 4;
  Offset := 0;
  while Offset <= MaxOff do
  begin
    { Line starts at top of band or left edge, ends at bottom or right edge }
    StartX := (BK_X1 + CHAM) + Offset;
    StartY := HAT_Y1;
    EndX   := StartX - (HAT_Y2 - HAT_Y1);   { 45 deg: X drops by same as Y rises }
    EndY   := HAT_Y2;

    { Clip StartX to left boundary }
    if StartX > BK_X2 - CHAM then
    begin
      StartY := StartY + (StartX - (BK_X2 - CHAM));
      StartX := BK_X2 - CHAM;
    end;
    { Clip EndX to left boundary }
    if EndX < BK_X1 + CHAM then
    begin
      EndY := EndY - ((BK_X1 + CHAM) - EndX);
      EndX := BK_X1 + CHAM;
    end;

    if (StartY <= HAT_Y2) and (EndY >= HAT_Y1) and (StartX >= BK_X1 + CHAM) then
      ClipLine(StartX, StartY, EndX, EndY, COL_HATCH);

    Inc(Offset, HATCH_STEP);
  end;

  { --- Lower rail: y = HAT_Y3 .. HAT_Y4 --- }
  MaxOff := (BK_X2 - CHAM) - (BK_X1 + CHAM) + (HAT_Y4 - HAT_Y3) + 4;
  Offset := 0;
  while Offset <= MaxOff do
  begin
    StartX := (BK_X1 + CHAM) + Offset;
    StartY := HAT_Y3;
    EndX   := StartX - (HAT_Y4 - HAT_Y3);
    EndY   := HAT_Y4;

    if StartX > BK_X2 - CHAM then
    begin
      StartY := StartY + (StartX - (BK_X2 - CHAM));
      StartX := BK_X2 - CHAM;
    end;
    if EndX < BK_X1 + CHAM then
    begin
      EndY := EndY - ((BK_X1 + CHAM) - EndX);
      EndX := BK_X1 + CHAM;
    end;

    if (StartY <= HAT_Y4) and (EndY >= HAT_Y3) and (StartX >= BK_X1 + CHAM) then
      ClipLine(StartX, StartY, EndX, EndY, COL_HATCH);

    Inc(Offset, HATCH_STEP);
  end;

  { --- Left wing: x = BK_X1+CHAM .. BORE_CX-BORE_R
        spanning full vertical range BK_Y1+CHAM .. BK_Y2-CHAM --- }
  HalfW  := BORE_CX - BORE_R - (BK_X1 + CHAM);
  MaxOff := HalfW + (BK_Y2 - CHAM - (BK_Y1 + CHAM)) + 4;
  Offset := 0;
  while Offset <= MaxOff do
  begin
    StartX := (BK_X1 + CHAM) + Offset;
    StartY := BK_Y1 + CHAM;
    EndX   := StartX - (BK_Y2 - CHAM - (BK_Y1 + CHAM));
    EndY   := BK_Y2 - CHAM;

    { Clip to left wing x range }
    if StartX > BORE_CX - BORE_R then
    begin
      StartY := StartY + (StartX - (BORE_CX - BORE_R));
      StartX := BORE_CX - BORE_R;
    end;
    if EndX < BK_X1 + CHAM then
    begin
      EndY := EndY - ((BK_X1 + CHAM) - EndX);
      EndX := BK_X1 + CHAM;
    end;

    { Skip lines that fall inside the bore area (between rails) }
    if NOT ( ((EndY > HAT_Y1) and (StartY < HAT_Y2)) or
             ((EndY > HAT_Y3) and (StartY < HAT_Y4)) ) then
    begin
      if (StartX >= BK_X1 + CHAM) and (StartX <= BORE_CX - BORE_R) then
        ClipLine(StartX, StartY, EndX, EndY, COL_HATCH);
    end;

    Inc(Offset, HATCH_STEP);
  end;

  { --- Right wing: x = BORE_CX+BORE_R .. BK_X2-CHAM --- }
  HalfW  := (BK_X2 - CHAM) - (BORE_CX + BORE_R);
  MaxOff := HalfW + (BK_Y2 - CHAM - (BK_Y1 + CHAM)) + 4;
  Offset := 0;
  while Offset <= MaxOff do
  begin
    StartX := (BORE_CX + BORE_R) + Offset;
    StartY := BK_Y1 + CHAM;
    EndX   := StartX - (BK_Y2 - CHAM - (BK_Y1 + CHAM));
    EndY   := BK_Y2 - CHAM;

    if StartX > BK_X2 - CHAM then
    begin
      StartY := StartY + (StartX - (BK_X2 - CHAM));
      StartX := BK_X2 - CHAM;
    end;
    if EndX < BORE_CX + BORE_R then
    begin
      EndY := EndY - ((BORE_CX + BORE_R) - EndX);
      EndX := BORE_CX + BORE_R;
    end;

    if NOT ( ((EndY > HAT_Y1) and (StartY < HAT_Y2)) or
             ((EndY > HAT_Y3) and (StartY < HAT_Y4)) ) then
    begin
      if (StartX >= BORE_CX + BORE_R) and (StartX <= BK_X2 - CHAM) then
        ClipLine(StartX, StartY, EndX, EndY, COL_HATCH);
    end;

    Inc(Offset, HATCH_STEP);
  end;
END;

{---------------------------------------------------------------
  DrawDimensions - dimension lines and leaders (yellow)

  AutoCAD R10 dimension entities:
  - Two horizontal dimension lines with tick marks below the
    drawing, showing overall width and bore diameter.
  - A diagonal leader arrow pointing at the bore outline.
  - A radius notation "R58" with a radial leader.
  These add more diagonal content (the angled leaders) and
  give the drawing an authentic engineering drawing appearance.
---------------------------------------------------------------}
PROCEDURE DrawDimensions;
VAR
  DimY  : Integer;   { Y of dimension line }
BEGIN
  { ---- Overall width dimension (below drawing) ---- }
  DimY := BK_Y2 + 24;

  SetColor(COL_DIM);
  { Extension lines down from the bracket corners }
  Line(BK_X1, BK_Y2 - CHAM, BK_X1, DimY + 2);
  Line(BK_X2, BK_Y2 - CHAM, BK_X2, DimY + 2);
  { Dimension line with arrows }
  Line(BK_X1, DimY, BK_X2, DimY);
  { Arrow ticks (small 45-deg diagonals) }
  AaLineC(BK_X1,     DimY, BK_X1 + 6, DimY - 4, COL_DIM);
  AaLineC(BK_X1,     DimY, BK_X1 + 6, DimY + 4, COL_DIM);
  AaLineC(BK_X2,     DimY, BK_X2 - 6, DimY - 4, COL_DIM);
  AaLineC(BK_X2,     DimY, BK_X2 - 6, DimY + 4, COL_DIM);
  { Dimension text }
  SetColor(COL_DIM);
  SetTextJustify(CenterText, TopText);
  OutTextXY(BORE_CX, DimY + 4, '420');

  { ---- Bore diameter dimension (diagonal leader) ---- }
  { Leader from bore outline to annotation }
  AaLineC(BORE_CX + Round(BORE_R * 0.707),
          BORE_CY - Round(BORE_R * 0.707),
          BORE_CX + BORE_R + 30,
          BORE_CY - BORE_R - 25,
          COL_DIM);
  { Short horizontal tail }
  SetColor(COL_DIM);
  Line(BORE_CX + BORE_R + 30, BORE_CY - BORE_R - 25,
       BORE_CX + BORE_R + 65, BORE_CY - BORE_R - 25);
  SetTextJustify(LeftText, TopText);
  OutTextXY(BORE_CX + BORE_R + 32, BORE_CY - BORE_R - 40, 'O116');

  { ---- Bolt circle diameter (diagonal leader from a hole) ---- }
  { Pick top-right bolt hole (H=0, 45 deg) }
  AaLineC(Round(BORE_CX + BOLT_R * Cos(Pi / 4.0)) + 6,
          Round(BORE_CY + BOLT_R * Sin(Pi / 4.0)) - 6,
          BK_X2 - CHAM + 20,
          BK_Y1 + CHAM - 20,
          COL_HIDDEN);
  SetColor(COL_HIDDEN);
  Line(BK_X2 - CHAM + 20, BK_Y1 + CHAM - 20,
       BK_X2 - CHAM + 48, BK_Y1 + CHAM - 20);
  SetTextJustify(LeftText, TopText);
  OutTextXY(BK_X2 - CHAM + 22, BK_Y1 + CHAM - 35, '4xM8');

  SetTextJustify(LeftText, TopText);
END;

{---------------------------------------------------------------
  DrawTitleBlock - minimal title block inside the drawing

  AutoCAD drawings always showed a title block with drawing
  name, scale, and drawing number.  We put a compact one in
  the lower-right of the viewport.
---------------------------------------------------------------}
PROCEDURE DrawTitleBlock;
VAR
  TX1, TY1, TX2, TY2 : Integer;
BEGIN
  TX1 := 340;  TY1 := 340;
  TX2 := VP_X2 - 4;  TY2 := VP_Y2 - 4;

  SetColor(COL_ENTITY);
  Rectangle(TX1, TY1, TX2, TY2);
  Line(TX1, TY1 + 16, TX2, TY1 + 16);
  Line(TX1, TY1 + 32, TX2, TY1 + 32);

  SetTextJustify(LeftText, TopText);
  SetColor(COL_DIM);
  OutTextXY(TX1 + 4, TY1 + 2,  'SHAFT SUPPORT BRACKET');
  SetColor(COL_MENUBAR);
  OutTextXY(TX1 + 4, TY1 + 18, 'DWG: SHB-042-A       SCALE 1:1');
  OutTextXY(TX1 + 4, TY1 + 34, 'MAT: ST52-3  REV: A  DATE:1991');
  OutTextXY(TX1 + 4, TY1 + 50, 'Icon PhotoBoard / Edsun ADV7146');
END;

{ ===============================================================
  Scene management
  =============================================================== }

{---------------------------------------------------------------
  ClearViewport - fill drawing area with black
---------------------------------------------------------------}
PROCEDURE ClearViewport;
BEGIN
  SetFillStyle(SolidFill, COL_BG);
  Bar(VP_X1, VP_Y1, VP_X2, VP_Y2);
END;

{---------------------------------------------------------------
  RedrawScene - full viewport repaint

  Order matches AutoCAD's painter order: grid first (background
  decoration), then construction geometry, then entities, then
  section hatch, then dimensions, then reticle on top.
---------------------------------------------------------------}
PROCEDURE RedrawScene;
BEGIN
  ClearViewport;

  DrawGrid;

  { Construction centrelines (cyan, behind everything else) }
  DrawCentrelines;

  { Main entity geometry }
  DrawBracketOutline;
  DrawBorePoly;
  DrawBoltHoles;

  { Section hatch - most diagonal-heavy element }
  DrawSectionHatch;

  { Dimensioning }
  DrawDimensions;

  { Title block }
  DrawTitleBlock;

  { Crosshair reticle (topmost, over all entities) }
  DrawCrosshair(BORE_CX, BORE_CY);

  { Refresh dynamic UI elements }
  DrawCommandArea(AAOn);
  DrawCegIndicator(AAOn);
END;

{ ===============================================================
  Main Program
  =============================================================== }
BEGIN
  GraphDriver := VGA;
  GraphMode   := VGAHi;   { mode 12h: 640x480, 16 colours }

  {$IFDEF HARDWARE}
  InitGraph(GraphDriver, GraphMode, BGIPath);
  GrErr := GraphResult;
  if GrErr <> grOk then
  begin
    { Retry: BGI may be in current directory or alongside the EXE }
    GraphDriver := VGA;
    GraphMode   := VGAHi;
    InitGraph(GraphDriver, GraphMode, '');
    GrErr := GraphResult;
  end;
  if GrErr <> grOk then
  begin
    WriteLn('ACADCEG  BGI=', BGIPath, '  err=', GrErr);
    WriteLn('Graphics error: ', GraphErrorMsg(GrErr));
    WriteLn('Copy EGAVGA.BGI to the current directory or set BGIPath.');
    Halt(1);
  end;
  SetVgaPalette;
  SetCegMode(CEG_C);
  {$ELSE}
  WindowTitle := 'AutoCAD R10 + Edsun ADV7146 CEG  [Icon PhotoBoard / Northgate SlimLine 386/33]';
  InitGraph(GraphDriver, GraphMode, '');
  Str(GetMaxX + 1, ResStrX);
  Str(GetMaxY + 1, ResStrY);
  WindowTitle := 'ACAD R10 + CEG  ' + ResStrX + 'x' + ResStrY + '  VGA';
  if (GetMaxX + 1 <> 640) or (GetMaxY + 1 <> 480) then
  begin
    Bar(0, 0, GetMaxX, GetMaxY);
    SetColor(10);
    OutTextXY(10, 10, 'Warning: canvas is not 640x480 (mode 12h)');
  end;
  SetCegMode(CEG_C);
  {$ENDIF}

  { Fill entire screen black once, then paint static chrome }
  SetFillStyle(SolidFill, COL_BG);
  Bar(0, 0, 639, 479);

  { Static chrome (drawn once; only dynamic parts are redrawn) }
  DrawScreenMenu;
  DrawStatusBar;

  { Viewport frame rules }
  SetColor(COL_MENUBAR);
  Rectangle(VP_X1, VP_Y1, VP_X2, VP_Y2);

  { Initial render: CEG OFF to show the aliased baseline first }
  AAOn := False;
  SetCegMode(NO_CEG);
  RedrawScene;

  { ---- Interactive event loop ---- }
  Ch := #0;
  repeat
    Ch := ReadKey;

    case UpCase(Ch) of
      'A':
        begin
          { Toggle Edsun CEG anti-aliasing }
          AAOn := NOT AAOn;
          if AAOn then
            SetCegMode(CEG_C)
          else
            SetCegMode(NO_CEG);
          RedrawScene;
        end;

      'R':
        begin
          { Force a full redraw (REDRAW command equivalent) }
          RedrawScene;
        end;
    end;

  until Ch = #27;   { ESC = quit }

  SetCegMode(NO_CEG);

  {$IFDEF HARDWARE}
  SetVideoMode($03);   { text mode restores BIOS palette }
  {$ENDIF}

  CloseGraph;
END.
