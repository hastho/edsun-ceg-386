{===================================================================
  CEGDEMO.PAS  --  Edsun CEG-DSP-DAC  Info Screen & Demo Launcher

  Entry point for the CEG demo suite.  Runs at 640x480 (VGA mode
  12h) using the standard Borland BGI driver (EGAVGA.BGI), which
  limits the resolution but allows all of TP's Graph unit drawing
  calls (OutTextXY, Line, Rectangle, Bar, Circle) to work without
  modification.

  Why 640x480 and not 800x600:
  The BGI calculates VRAM byte addresses as  y*80 + x/8  (80 bytes
  per row for 640px wide mode 12h).  The WD90C00 mode $58 uses a
  100-byte row stride; mixing BGI at 80 with hardware at 100 produces
  diagonally skewed output.  MYSTIFY.EXE demonstrates true 800x600 by
  bypassing BGI and using direct VGA Set/Reset writes with the correct
  100-byte stride.

  Screen layout  (640 x 480)
  --------------------------
  y   0.. 19   Title bar                         20px
  y  20.. 39   Subtitle / hardware line          20px
  y  40.. 41   Horizontal rule                    2px
  y  42..141   History + product context        100px
  y 142..143   Horizontal rule                    2px
  y 144..213   Chip architecture block diagram   70px
  y 214..215   Horizontal rule                    2px
  y 216..303   CEG mode reference table          88px
  y 304..305   Horizontal rule                    2px
  y 306..431   Live CEG technique showcases     126px
  y 432..433   Horizontal rule                    2px
  y 434..479   Launcher menu bar                 46px

  Hardware : WD90C00-JK SVGA + ADV7146KN50 CEG-DSP-DAC
             (ECS 386A / Intel 386DX-25 / IIT 3C87-25)
  Compiler : Turbo Pascal 5.5/6.0  (DOS, BGI mode 12h 640x480)
             Free Pascal 3.x       (Linux/WSL2, ptcgraph 800x600)
===================================================================}

PROGRAM CEGDemo;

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
  ptcgraph,
  SysUtils;
  {$ELSE}
  Crt,
  Dos,
  Graph;
  {$ENDIF}

{$I CEGMODE.INC}

{ ---------------------------------------------------------------
  Layout constants for 640x480 single-column design
  All measurements in pixels; text uses 8x8px DefaultFont size 1.
  --------------------------------------------------------------- }
CONST
  BGIPath = 'C:\TP\BGI';

  SCR_W = 640;
  SCR_H = 480;
  PAD   =   6;   { left margin / gutter inside sections }

  { Row positions -- single column, sections stacked vertically }
  TB_Y1  =   0;   TB_Y2  =  27;   { title bar (2 lines)    }
  CN_Y1  =  30;                    { content start          }
  MB_Y1  = 435;   MB_Y2  = 479;   { launcher menu bar (45px = 3 rows) }

  { Section top rows -- sized to actual content heights:
      History  y=30..101   72px  (T2+rule+3body+2quote)
      Arch     y=104..158  55px  (T2+rule+boxes+1note)
      Modes    y=161..270  110px (T2+rule+hdr+8rows+2notes)
      Demo     y=273..432  160px (colour blocks+gradient+radial)
      Menu     y=435..479  45px  }
  SEC_HIST  =  30;
  SEC_ARCH  = 104;
  SEC_MODES = 161;
  SEC_DEMO  = 273;
  SEC_END   = 433;

  { Colours }
  { CEG Mode C uses indices 0..7 as solid colours ONLY.
    Indices 8..15 are blend codes -- the ADV7146 intercepts them
    during the display scan and treats them as interpolation
    instructions, not palette lookups.  Every pixel written to
    VRAM must therefore use a value in 0..7.

    Standard EGA/VGA 16-colour palette, indices 0..7:
      0 = black          1 = dark blue
      2 = dark green     3 = dark cyan
      4 = dark red       5 = dark magenta
      6 = brown          7 = light gray  }
  C_BG       = 0;   { black background                          }
  C_TITLE_BG = 1;   { dark blue title bar                       }
  C_TITLE_FG = 7;   { light gray title text  (was 15=blend!)    }
  C_HEAD     = 6;   { brown/yellow section headers (was 14=blend)}
  C_BODY     = 7;   { light gray body text                      }
  C_DIM      = 1;   { dark blue for dim/subtle elements (was 8=blend) }
  C_ACCENT   = 3;   { dark cyan highlights  (was 11=blend!)     }
  C_PROD     = 2;   { dark green product names  (was 10=blend!) }
  C_MENU_BG  = 1;   { dark blue menu bar                        }
  C_MENU_KEY = 6;   { brown key labels  (was 14=blend!)         }
  C_MENU_TXT = 7;   { light gray menu text                      }
  C_RULE     = 1;   { dark blue rules  (was 8=blend!)           }
  C_DIAG_BOX = 3;   { dark cyan diagram boxes                   }
  C_DIAG_LBL = 7;   { light gray diagram labels                 }
  C_DEMO_AA  = 3;   { dark cyan CEG line  (was 11=blend!)       }
  C_DEMO_RAW = 4;   { dark red aliased line  (was 12=blend!)    }

VAR
  GraphDriver, GraphMode : Integer;
  ResStrX, ResStrY       : STRING;
  Choice                 : Char;
{$IFNDEF FRONTLINUX}
  GrErr : Integer;
{$ENDIF}

{ ---------------------------------------------------------------
  Typography helpers
  T1  -- 8x8px body text (DefaultFont size 1, 80 chars/row at 640px)
  T1C -- centred T1
  T2  -- 16x16px header (DefaultFont size 2, 40 chars/row)
  --------------------------------------------------------------- }
PROCEDURE T1(X, Y : Integer; S : STRING; Col : Byte);
BEGIN
  SetColor(Col);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(LeftText, TopText);
  OutTextXY(X, Y, S);
END;

PROCEDURE T1C(X, Y : Integer; S : STRING; Col : Byte);
BEGIN
  SetColor(Col);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(CenterText, TopText);
  OutTextXY(X, Y, S);
END;

PROCEDURE T2(X, Y : Integer; S : STRING; Col : Byte);
BEGIN
  SetColor(Col);
  SetTextStyle(DefaultFont, HorizDir, 2);
  SetTextJustify(LeftText, TopText);
  OutTextXY(X, Y, S);
END;

PROCEDURE HRule(Y : Integer);
BEGIN
  SetColor(C_RULE);
  Line(0, Y, SCR_W - 1, Y);
END;

{ ---------------------------------------------------------------
  Title bar  (y 0..27, 28px = 2 lines T1 + padding)
  Line 1: chip name and part numbers
  Line 2: validated reference hardware
  Both lines use C_TITLE_FG=7 (light gray) on C_TITLE_BG=1 (dark blue)
  -- high contrast, no CEG blend-code artefacts (all values 0..7).
  --------------------------------------------------------------- }
PROCEDURE DrawTitleBar;
BEGIN
  SetFillStyle(SolidFill, C_TITLE_BG);
  Bar(0, TB_Y1, SCR_W - 1, TB_Y2);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(CenterText, TopText);
  SetColor(C_TITLE_FG);
  OutTextXY(SCR_W div 2, TB_Y1 + 2,
    'Edsun CEG-DSP-DAC  ADV7141/7146/7148  --  Continuous Edge Graphics');
  SetColor(C_BODY);
  OutTextXY(SCR_W div 2, TB_Y1 + 12,
    'Validated: WD90C00-JK + ADV7146KN50  ECS 386A  Intel 386DX-25  IIT 3C87-25');
  SetTextJustify(LeftText, TopText);
END;

{ ---------------------------------------------------------------
  History section  (y 42..141, 100px)
  Two real 1991 shipping products + key quote
  --------------------------------------------------------------- }
{ History section: 72px
    T2 header:  18px  (y+0)
    HRule+gap:   4px  (y+18)
    3 body rows: 27px  (y+22, 9px each)
    gap:          5px  (y+49)
    2 quote rows:18px  (y+54, 9px each)
    Total: 72px  ->  SEC_HIST=30, section ends y=102  }
PROCEDURE DrawHistory;
CONST Y0 = SEC_HIST;
VAR   Y  : Integer;
BEGIN
  Y := Y0;
  T2(PAD, Y, 'CEG Hardware  (1991)', C_HEAD);
  Inc(Y, 18);
  HRule(Y);  Inc(Y, 4);

  T1(PAD, Y,
    'ADV7146 is a drop-in RAMDAC replacement.  On-board DSP reads blend-ratio',
    C_BODY);  Inc(Y, 9);
  T1(PAD, Y,
    'cue bytes from VGA VRAM and interpolates palette colours at the DAC output',
    C_BODY);  Inc(Y, 9);
  T1(PAD, Y,
    'in real time -- no CPU involvement per blended pixel.', C_BODY);
  Inc(Y, 14);

  { PC Mag Feb 1991 quote -- shipped products removed to save space }
  T1(PAD, Y,
    'PC Magazine Feb 1991: "video performance under AutoCAD was stunning,',
    C_BODY);  Inc(Y, 9);
  T1(PAD, Y,
    ' comparable to high-end proprietary systems."',
    C_ACCENT);
END;

{ ---------------------------------------------------------------
  Chip architecture diagram  (y 144..213, 70px)
  Horizontal block diagram: VRAM -> CEG DSP -> DAC -> Monitor
  with a Palette RAM spur below the DSP
  --------------------------------------------------------------- }
{ Arch diagram: 58px
    T2+rule:  20px  (y+0)
    gap:       2px  (y+20)
    boxes:    DY=Y0+22, BH=18  (y+22..y+40)
    1 annotation row: 9px  (y+46)
    Total: 55px  ->  SEC_ARCH=104, section ends y=159  }
PROCEDURE DrawArchDiagram;
CONST
  Y0      = SEC_ARCH;
  DY      = Y0 + 22;   { top of diagram boxes }
  BH      = 18;        { box height            }
  GAP     = 14;        { arrow gap             }
  BW_VRAM = 68;  BW_DSP = 80;  BW_DAC = 48;  BW_MON = 64;
VAR
  X, AY : Integer;

  PROCEDURE Arrow(X1, Y1, X2, Y2 : Integer);
  BEGIN
    SetColor(C_RULE);
    Line(X1, Y1, X2, Y2);
    Line(X2-4, Y2-3, X2, Y2);
    Line(X2-4, Y2+3, X2, Y2);
  END;

BEGIN
  T2(PAD, Y0, 'Chip Architecture', C_HEAD);
  HRule(Y0 + 18);

  AY := DY + BH div 2;

  X := PAD + 4;
  SetColor(C_DIAG_BOX);  Rectangle(X, DY, X+BW_VRAM, DY+BH);
  T1C(X+BW_VRAM div 2, DY+5, 'VGA VRAM', C_DIAG_LBL);
  Arrow(X+BW_VRAM, AY, X+BW_VRAM+GAP, AY);

  X := X + BW_VRAM + GAP;
  SetColor(C_ACCENT);  Rectangle(X, DY, X+BW_DSP, DY+BH);
  T1C(X+BW_DSP div 2, DY+2,  'CEG DSP',   C_ACCENT);
  T1C(X+BW_DSP div 2, DY+10, '(ADV7146)', C_DIM);
  Arrow(X+BW_DSP, AY, X+BW_DSP+GAP, AY);

  X := X + BW_DSP + GAP;
  SetColor(C_DIAG_BOX);  Rectangle(X, DY, X+BW_DAC, DY+BH);
  T1C(X+BW_DAC div 2, DY+5, 'DAC', C_DIAG_LBL);
  Arrow(X+BW_DAC, AY, X+BW_DAC+GAP, AY);

  X := X + BW_DAC + GAP;
  SetColor(C_DIAG_BOX);  Rectangle(X, DY, X+BW_MON, DY+BH);
  T1C(X+BW_MON div 2, DY+5, 'Monitor', C_DIAG_LBL);

  T1(PAD, DY+BH+6,
    'DSP reads blend-cue bytes from VRAM and interpolates at DAC output in real time.',
    C_DIM);
END;

{ ---------------------------------------------------------------
  CEG modes table  (y 216..303, 88px)
  Compact 8-row reference table: Byte / Mode / Colours / Steps / Note
  --------------------------------------------------------------- }
PROCEDURE DrawModeTable;
CONST
  Y0  = SEC_MODES;
  RH  = 9;    { row height }
  C0  = PAD;            { Byte column  }
  C1  = PAD + 28;       { Mode column  }
  C2  = PAD + 80;       { Clrs column  }
  C3  = PAD + 120;      { Steps column }
  C4  = PAD + 164;      { Notes column }
  TYPE TRow = RECORD
    MB, MN, CL, ST, NO : STRING[24];
  END;
CONST
  ROWS : ARRAY[0..7] OF TRow = (
    (MB:'0';  MN:'None';  CL:'256'; ST:'-';   NO:'standard DAC, full speed'),
    (MB:'1';  MN:'A';     CL:' 16'; ST:'16';  NO:'8-bit, prev-pixel old'),
    (MB:'3';  MN:'A+EDP'; CL:' 15'; ST:'16';  NO:'palette reload from VRAM'),
    (MB:'5';  MN:'B';     CL:' 16'; ST:' 8';  NO:'bit4 = old/new flag'),
    (MB:'9';  MN:'C';     CL:'  8'; ST:' 8';  NO:'4-bit, all 16-col modes'),
    (MB:'13'; MN:'D';     CL:'223'; ST:'32';  NO:'8-bit, 792096 colours'),
    (MB:'15'; MN:'D+EDP'; CL:'223'; ST:'32';  NO:'pseudo-truecolour'),
    (MB:'14'; MN:'D+REP'; CL:'223'; ST:'32';  NO:'pixel-double low-res')
  );
VAR I, Y : Integer;
    Col  : Byte;
BEGIN
  T2(PAD, Y0, 'CEG Modes', C_HEAD);
  HRule(Y0 + 18);
  Y := Y0 + 22;

  T1(C0, Y,'Byte',C_DIM); T1(C1,Y,'Mode',C_DIM); T1(C2,Y,'Clrs',C_DIM);
  T1(C3, Y,'Steps',C_DIM); T1(C4,Y,'Notes',C_DIM);
  Inc(Y, RH);
  HRule(Y);  Inc(Y, 2);

  for I := 0 to 7 do
  begin
    Col := C_BODY;
    if (I = 4) or (I = 5) then Col := C_ACCENT;  { Modes C and D highlighted }
    T1(C0,Y,ROWS[I].MB,Col); T1(C1,Y,ROWS[I].MN,Col);
    T1(C2,Y,ROWS[I].CL,Col); T1(C3,Y,ROWS[I].ST,Col);
    T1(C4,Y,ROWS[I].NO,C_DIM);
    Inc(Y, RH);
  end;

  Inc(Y, 2);
  T1(PAD, Y, 'Activate: write EDSUNCEG+mode_byte in 3 hops to $03C9 (addr $03C7:=$DE).',
    C_DIM);
  Inc(Y, 9);
  T1(PAD, Y, 'Disable:  write any value to palette register 191 ($BF).',
    C_DIM);
END;

{ ---------------------------------------------------------------
  Live CEG showcase  (y 306..431, 126px = 4 sections of ~31px each)
  Full 640px width, 4 compact horizontal sections:
    1. Aliased vs CEG line  (left half / right half)
    2. Mode C blend gradient bars
    3. EDP colour ramp
    4. Radial blend disc
  --------------------------------------------------------------- }
PROCEDURE DrawSectionHead(Y : Integer; S : STRING);
BEGIN
  T1(PAD, Y, S, C_HEAD);
  HRule(Y + 9);
END;

PROCEDURE DrawDemoLines;
{ Section 1: CEG horizontal colour-blend demonstration.

  Each pair of rows shows one colour transition:
    Top row:    solid colour A | solid colour B  (hard step, no CEG)
    Bottom row: CegHLine A->B across full width  (smooth CEG blend)

  CegHLine writes the Mode C sequence for a full-width gradient:
    pixel 0     = solid A  (establishes "old colour" for the chip)
    pixel 1     = solid B  (suppressed -- chip shows A, registers B)
    pixels 2..N = blend codes, ratio 0.0 -> 1.0 across the span
  The ADV7146 interpolates each blend pixel between A and B at DAC
  output -- the CPU writes only the cue bytes, chip does the mixing.

  Four colour pairs demonstrate different blend combinations. Each
  pair occupies its own independent scanlines, so the CEG chip's
  old/new state resets at the start of each new row. }
CONST
  Y0    = SEC_DEMO;
  HALF  = SCR_W div 2;
  { Colour pairs: (plain A, plain B) for each demonstration row }
  PAIRS : ARRAY[0..3, 0..1] OF Byte = ((4,1),(6,2),(5,3),(7,1));
  LBLS  : ARRAY[0..3] OF STRING[14] = (
    'red  -> blue ', 'brown-> green', 'mgta -> cyan ', 'gray -> blue ');
VAR
  I, Y : Integer;
BEGIN
  DrawSectionHead(Y0, '1. Solid step (top) vs CEG full-width blend (bottom):');

  for I := 0 to 3 do
  begin
    { Label }
    T1(PAD, Y0 + 12 + I * 16, LBLS[I], C_DIM);

    { Top: hard step -- left half solid A, right half solid B }
    for Y := Y0 + 12 + I*16 + 1 to Y0 + 12 + I*16 + 5 do
    begin
      SetColor(PAIRS[I][0]);
      Line(PAD + 80, Y, HALF - 1, Y);   { left half = colour A }
      SetColor(PAIRS[I][1]);
      Line(HALF, Y, SCR_W - PAD - 1, Y); { right half = colour B }
    end;

    { Bottom: CEG blend -- smooth gradient from A to B across full row }
    for Y := Y0 + 12 + I*16 + 6 to Y0 + 12 + I*16 + 10 do
      CegHLine(PAD + 80, SCR_W - PAD - 1, Y, PAIRS[I][0], PAIRS[I][1]);
  end;
END;

PROCEDURE DrawDemoGradient;
{ Section 2: Mode C blend codes 8..15 as gradient bars.
  Each bar shows one blend code: code 8 = 30/32 new (nearly new colour),
  code 15 = 16/32 new (50/50).  Uses the full 640px width. }
CONST
  Y0   = SEC_DEMO + 74;   { after 74px of demo lines section }
  { Solid colours 0..7 only -- Mode C blend codes are 8..15 }
  HUES : ARRAY[0..7] OF Byte = (4, 6, 2, 3, 1, 5, 7, 4);
  BX1  = PAD;
  BX2  = SCR_W - 80;
VAR I, BY : Integer;
    CS    : STRING[3];
BEGIN
  DrawSectionHead(Y0, '2. Mode C blend codes 8..15  (Kasten 4, c''t 11/91):');
  { 8 codes x 4px bar + 2px gap = 48px total + 10px header = 58px }
  for I := 0 to 7 do
  begin
    BY := Y0 + 12 + I * 6;
    CegHLine(BX1, BX2, BY,   HUES[I], 0);
    CegHLine(BX1, BX2, BY+1, HUES[I], 0);
    CegHLine(BX1, BX2, BY+2, HUES[I], 0);
    CegHLine(BX1, BX2, BY+3, HUES[I], 0);
    Str(8+I, CS);
    T1(BX2+4, BY, CS + ':' + Chr(Ord('0')+(46-2*(8+I)) div 10) +
                             Chr(Ord('0')+(46-2*(8+I)) mod 10) + '/32n', C_DIM);
  end;
END;

PROCEDURE DrawDemoRadial;
{ Section 3+4 combined: EDP ramp bar + radial blend disc,
  side by side in the remaining space. }
CONST
  Y0  = SEC_DEMO + 74 + 62;   { below gradient section: 74 lines + 10hdr + 48bars + 4gap }
  BX1 = PAD;
  BX2 = SCR_W div 2 - PAD;
  CX  = SCR_W * 3 div 4;      { disc centre x = 480 }
  CY  = Y0 + 14;               { disc centre y       }
  R   = 12;
VAR
  X   : Integer;
  T   : Double;
  R8, G8, B8 : Byte;
  Pidx : Byte;
  Row  : Integer;
  DX, DY : Integer;
  Dist   : Double;
  Blend  : Double;
BEGIN
  { EDP ramp label }
  T1(BX1, Y0, '3. EDP ramp (top=16col, bot=smooth):', C_HEAD);

  { Upper bar: 16-step palette indices }
  for X := BX1 to BX2 do
  begin
    T := (X - BX1) / (BX2 - BX1);
    { Cap at 7: indices 8..15 are CEG blend codes in Mode C }
    Pidx := Trunc(T * 7.0);
    if Pidx > 7 then Pidx := 7;
    for Row := Y0 + 10 to Y0 + 14 do
      PutPixel(X, Row, Pidx);
  end;

  { Lower bar: smooth 24-bit gradient (FPC) / CEG blend approx (hw) }
  for X := BX1 to BX2 do
  begin
    T := (X - BX1) / (BX2 - BX1);
{$IFDEF FRONTLINUX}
    R8 := Round((1.0-T)*255.0);  G8 := Round(Sin(T*Pi)*160.0);
    B8 := Round(T*255.0);
    for Row := Y0+16 to Y0+20 do
      PutPixel(X, Row, (R8 SHL 16) OR (G8 SHL 8) OR B8);
{$ELSE}
    { Cap at 6 so Pidx+1 <= 7 -- Mode C blend codes start at 8 }
    Pidx := Trunc(T * 6.0);  if Pidx > 6 then Pidx := 6;
    CegHLine(X, X, Y0+16, Pidx, Pidx+1);
    CegHLine(X, X, Y0+17, Pidx, Pidx+1);
    CegHLine(X, X, Y0+18, Pidx, Pidx+1);
    CegHLine(X, X, Y0+19, Pidx, Pidx+1);
    CegHLine(X, X, Y0+20, Pidx, Pidx+1);
{$ENDIF}
  end;

  { Radial disc -- right half of the row }
  T1(CX-28, Y0, '4. Radial blend:', C_HEAD);
  for DY := -R to R do
    for DX := -R to R do
    begin
      Dist := Sqrt(DX*DX + DY*DY);
      if Dist <= R then
      begin
        Blend := Dist / R;
        CegOldColor := 9;   CegNewColor := 11;
        CegBlendPixel(CX+DX, CY+DY, Blend);
      end;
    end;
  SetColor(C_DIM);
  Circle(CX, CY, R);
  T1C(CX, CY+R+3, 'Blue->Cyan', C_DIM);
END;

{ ---------------------------------------------------------------
  Menu bar  (y 434..479)
  --------------------------------------------------------------- }
PROCEDURE DrawMenuBar;
BEGIN
  SetFillStyle(SolidFill, C_MENU_BG);
  Bar(0, MB_Y1, SCR_W-1, MB_Y2);
  SetColor(C_RULE);
  Line(0, MB_Y1, SCR_W-1, MB_Y1);

  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(LeftText, TopText);

  T1(PAD,         MB_Y1+4,  'LAUNCH:',            C_ACCENT);
  T1(PAD+56,      MB_Y1+4,  '[1]',                C_MENU_KEY);
  T1(PAD+80,      MB_Y1+4,  'ACADCEG  AutoCAD R10 CEG', C_MENU_TXT);
  T1(PAD+56,      MB_Y1+14, '[2]',                C_MENU_KEY);
  T1(PAD+80,      MB_Y1+14, 'MYSTIFY  Lissajous 800x600', C_MENU_TXT);
  T1(PAD+56,      MB_Y1+24, '[3]',                C_MENU_KEY);
  T1(PAD+80,      MB_Y1+24, 'FRACTAL  Mandelbrot + Raytrace', C_MENU_TXT);

  T1(SCR_W-104,   MB_Y1+4,  '[Q]',                C_MENU_KEY);
  T1(SCR_W-80,    MB_Y1+4,  'Quit',               C_MENU_TXT);
  T1(SCR_W-104,   MB_Y1+14, '[R]',                C_MENU_KEY);
  T1(SCR_W-80,    MB_Y1+14, 'Redraw',             C_MENU_TXT);

  { CEG status badge }
  T1(SCR_W-104,   MB_Y1+28, 'Edsun', C_DIM);
  T1(SCR_W-104,   MB_Y1+36, 'CEG ON', C_ACCENT);
END;

{ ---------------------------------------------------------------
  Full repaint
  --------------------------------------------------------------- }
PROCEDURE PaintScreen;
BEGIN
  SetFillStyle(SolidFill, C_BG);
  Bar(0, 0, SCR_W-1, SCR_H-1);

  DrawTitleBar;

  HRule(CN_Y1);
  DrawHistory;

  HRule(SEC_ARCH - 2);
  DrawArchDiagram;

  HRule(SEC_MODES - 2);
  DrawModeTable;

  HRule(SEC_DEMO - 2);
  SetCegMode(CEG_C);   { activate CEG for the live demo sections below }
  DrawDemoLines;
  DrawDemoGradient;
  DrawDemoRadial;

  HRule(SEC_END);
  DrawMenuBar;
END;

{ ---------------------------------------------------------------
  Demo launcher  (close graphics, run child, re-enter)
  --------------------------------------------------------------- }
PROCEDURE LaunchDemo(ProgName : STRING);
BEGIN
  SetCegMode(NO_CEG);
  CloseGraph;

{$IFDEF FRONTLINUX}
  if ExecuteProcess('./' + ProgName, '') <> 0 then
    ExecuteProcess(ProgName, '');
{$ELSE}
  SwapVectors;
  Exec(GetEnv('COMSPEC'), '/C ' + ProgName + '.EXE');
  SwapVectors;
{$ENDIF}

{$IFDEF FRONTLINUX}
  WindowTitle := 'Edsun CEG Demo Suite  800x600  ADV7146';
  GraphDriver := VESA;
  GraphMode   := m800x600x16;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    GraphDriver := Detect;
    InitGraph(GraphDriver, GraphMode, '');
  end;
{$ELSE}
  GraphDriver := VGA;
  GraphMode   := VGAHi;
  InitGraph(GraphDriver, GraphMode, BGIPath);
  if GraphResult <> grOk then
    InitGraph(GraphDriver, GraphMode, '');
{$ENDIF}

  SetCegMode(CEG_C);
  PaintScreen;
END;

{ ---------------------------------------------------------------
  Main program
  --------------------------------------------------------------- }
BEGIN
{$IFDEF FRONTLINUX}
  WindowTitle := 'Edsun CEG Demo Suite  640x480  ADV7146';
  GraphDriver := VGA;
  GraphMode   := VGAHi;
  InitGraph(GraphDriver, GraphMode, '');
  Str(GetMaxX+1, ResStrX);  Str(GetMaxY+1, ResStrY);
  WindowTitle := 'CEG Demo  ' + ResStrX + 'x' + ResStrY;
{$ELSE}
  { BGI at 640x480 (mode 12h) -- compatible with EGAVGA.BGI.
    The WD90C00 supports mode $58 (800x600) natively, but mixing
    the BGI's 80-byte row stride with 800x600's 100-byte stride
    produces skewed rendering.  MYSTIFY.EXE demonstrates true
    800x600 by bypassing BGI with direct VGA Set/Reset writes. }
  GraphDriver := VGA;
  GraphMode   := VGAHi;
  InitGraph(GraphDriver, GraphMode, BGIPath);
  GrErr := GraphResult;
  if GrErr <> grOk then
  begin
    InitGraph(GraphDriver, GraphMode, '');
    GrErr := GraphResult;
  end;
  if GrErr <> grOk then
  begin
    WriteLn('CEGDEMO  BGI=', BGIPath, '  err=', GrErr);
    WriteLn('Graphics error: ', GraphErrorMsg(GrErr));
    Halt(1);
  end;
  { SetVgaPalette before SetCegMode: palette write to entry 191
    disables the CEG chip; SetVgaPalette writes only entries 0..15. }
  SetVgaPalette;
{$ENDIF}

  SetCegMode(CEG_C);
  PaintScreen;

  repeat
    Choice := UpCase(ReadKey);
    case Choice of
      '1': LaunchDemo('ACADCEG');
      '2': LaunchDemo('MYSTIFY');
      '3': LaunchDemo('FRACTAL');
      'R': PaintScreen;
    end;
  until (Choice = 'Q') or (Choice = #27);

  SetCegMode(NO_CEG);

{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
