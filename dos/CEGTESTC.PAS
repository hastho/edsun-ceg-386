{===================================================================
  CEGTESTC.PAS  --  CEG Mode C (Advanced-4) measurement, 800x600

  Purpose: measure how the ADV7146 behaves in Mode C before building
  an 800x600 "mono for GEOS + CEG shades" video driver.  Three open
  questions:
    Q1  blend table: what does each code 8..15 show?  (Kalwa's
        (46-2c)/32 only spans 50..94 %, so it cannot be the whole
        story)
    Q2  latch model: which solids form the pair (A, B) a code blends?
        first-of-row + latest (as in Mode D)?  the two most recent?
        left + right neighbour (look-ahead)?
    Q3  what do latch pixels and isolated solids look like on screen,
        and do solids of the pair's own colours disturb the pair?

  Pages (one run per page: fresh mode + palette every time):
    CEGTESTC 1    code table: 8 bands (codes 8..15), each row
                  R B [X] G W [Y] K [Z] Ye [V]
                  -- the hue of X/Y/Z/V tells which pair is blended
    CEGTESTC 2    latch / edge / disturbance tests, codes 8..15 as a
                  ramp across the row (100 px per code)
    CEGTESTC 3    CEG OFF calibration: 16 solid bars (0..7 colours,
                  8..15 greys k/7) to undo the capture gamma
    CEGTESTC 1 D  render page 1, dump VRAM read back from the
                  4 planes to CEGTESTC.VRM, quit (planar-writer audit)
  Capture names: CEGTESTC_1.PNG, CEGTESTC_2.PNG, CEGTESTC_3.PNG
  (title line on screen starts with the page number).

  Palette (identical on every page, loaded before CEG is enabled):
    0 K black   1 R red    2 B blue   3 G green
    4 grey 50%  5 cyan     6 Ye yellow 7 W white
    8..15 greys 0/7..7/7 (only visible with CEG off, page 3)
  The attribute controller is set to identity (pixel n -> DAC n):
  the BIOS default maps 6 -> 20 and 8..15 -> 56..63, which would
  hide what the DAC really receives.

  Hardware: mode $58 (WD90C00 800x600x16 planar), CEG mode 9 (C).
  Whole rows are written plane by plane (map mask), so the chip sees
  exactly the row buffer: no draw-order effects.

  FPC preview: exact model of the behaviour these pages measured
  (CEGMODEC.INC), so preview and hardware captures should match.

  Build: FPC:  fpc -Mtp -O2 CEGTESTC.PAS
         TPC:  tpc CEGTESTC.PAS
===================================================================}

PROGRAM CEGTESTC;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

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
  Dos;
  {$ENDIF}

{$I CEGMODE.INC}
{$I CEGMODEC.INC}

CONST
  SCR_W  = 800;
  SCR_H  = 600;
  STRIDE = 100;                 { bytes per plane row in mode $58 }

  CK = 0;  CR = 1;  CB = 2;  CG = 3;
  CGR = 4; CC = 5;  CY = 6;  CW = 7;

  PAL : ARRAY[0..15, 0..2] OF Byte = (
    (  0,   0,   0), (255,   0,   0), (  0,   0, 255), (  0, 255,   0),
    (128, 128, 128), (  0, 255, 255), (255, 255,   0), (255, 255, 255),
    (  0,   0,   0), ( 36,  36,  36), ( 73,  73,  73), (109, 109, 109),
    (146, 146, 146), (182, 182, 182), (219, 219, 219), (255, 255, 255));

  MAXTXT = 16;

TYPE
  TRow = TRowC;

VAR
  Row     : TRow;
  Strip   : ARRAY[0..7] OF TRow;
  TxtN    : Integer;
  TxtX    : ARRAY[1..MAXTXT] OF Integer;
  TxtS    : ARRAY[1..MAXTXT] OF STRING[100];
  Page    : Integer;
  DoDump  : Boolean;
  DumpF   : FILE;
  Arg     : STRING;
  Ch      : Char;
  {$IFDEF HARDWARE}
  FontSeg, FontOfs : Word;
  {$ELSE}
  GraphDriver, GraphMode : Integer;
  {$ENDIF}

{ ===============================================================
  Row output
  =============================================================== }

PROCEDURE DumpRow(Y : Integer; VAR R : TRow);
{ packed nibbles, 400 bytes per row: high nibble = even pixel.
  Hardware: read back from the 4 planes (proves the writer).
  FPC: the intended row. }
VAR
  Buf : ARRAY[0..SCR_W DIV 2 - 1] OF Byte;
  X : Integer;
  {$IFDEF HARDWARE}
  P, Bx, I : Integer;
  V : Byte;
  Pix : TRow;
  {$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  for X := 0 to SCR_W - 1 do Pix[X] := 0;
  for P := 0 to 3 do
  begin
    Port[$03CE] := 4;  Port[$03CF] := P;        { read map select }
    for Bx := 0 to STRIDE - 1 do
    begin
      V := Mem[$A000 : Word(Y) * STRIDE + Bx];
      for I := 0 to 7 do
        if (V AND ($80 SHR I)) <> 0 then
          Pix[Bx * 8 + I] := Pix[Bx * 8 + I] OR (1 SHL P);
    end;
  end;
  for X := 0 to SCR_W DIV 2 - 1 do
    Buf[X] := (Pix[2 * X] SHL 4) OR Pix[2 * X + 1];
  {$ELSE}
  for X := 0 to SCR_W DIV 2 - 1 do
    Buf[X] := (R[2 * X] SHL 4) OR R[2 * X + 1];
  {$ENDIF}
  BlockWrite(DumpF, Buf, SizeOf(Buf));
END;

PROCEDURE PutRow(Y : Integer; VAR R : TRow);
{ HW: planar writer.  FPC: exact model of the measured chip
  (CEGMODEC.INC) -- no longer a hypothesis. }
BEGIN
  CmcPutRow(Y, R);
  if DoDump then DumpRow(Y, R);
END;

PROCEDURE Fill(VAR R : TRow; X0, X1 : Integer; V : Byte);
VAR X : Integer;
BEGIN
  if X0 < 0 then X0 := 0;
  if X1 > SCR_W - 1 then X1 := SCR_W - 1;
  for X := X0 to X1 do R[X] := V;
END;

PROCEDURE BlankRows(Y0, Y1 : Integer);
VAR Y : Integer;
BEGIN
  Fill(Row, 0, SCR_W - 1, CK);
  for Y := Y0 to Y1 do PutRow(Y, Row);
END;

{ ===============================================================
  Label strips: 10 rows (8 font rows + 2 blank), white solids on
  black.  They sit on their own scanlines, away from test rows.
  Hardware: BIOS 8x8 ROM font into the row buffers.
  FPC: rows are written black, then OutTextXY on top.
  =============================================================== }
PROCEDURE StripClear;
VAR I : Integer;
BEGIN
  for I := 0 to 7 do Fill(Strip[I], 0, SCR_W - 1, CK);
  TxtN := 0;
END;

PROCEDURE StripText(X : Integer; S : STRING);
{$IFDEF HARDWARE}
VAR
  C, Ry, Bt : Integer;
  Bits : Byte;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  for C := 1 to Length(S) do
    for Ry := 0 to 7 do
    begin
      Bits := Mem[FontSeg : FontOfs + Ord(S[C]) * 8 + Ry];
      for Bt := 0 to 7 do
        if (Bits AND ($80 SHR Bt)) <> 0 then
          if X + (C - 1) * 8 + Bt < SCR_W then
            Strip[Ry][X + (C - 1) * 8 + Bt] := CW;
    end;
  {$ELSE}
  if TxtN < MAXTXT then
  begin
    Inc(TxtN);
    TxtX[TxtN] := X;
    TxtS[TxtN] := S;
  end;
  {$ENDIF}
END;

PROCEDURE StripFlush(Y0 : Integer);
VAR I : Integer;
BEGIN
  for I := 0 to 7 do PutRow(Y0 + I, Strip[I]);
  BlankRows(Y0 + 8, Y0 + 9);
  {$IFDEF FRONTLINUX}
  SetColor($FFFFFF);
  for I := 1 to TxtN do OutTextXY(TxtX[I], Y0, TxtS[I]);
  {$ENDIF}
  StripClear;
END;

FUNCTION IStr(V : Integer) : STRING;
VAR S : STRING;
BEGIN
  Str(V, S);
  IStr := S;
END;

{ ===============================================================
  Page 1 -- code table.
  Row: [0-31 R][32-63 B][64-223 X][224-255 G][256-287 W][288-447 Y]
       [448-479 K][480-639 Z][640-671 Ye][672-799 V]
  Expected pair per region:
               X      Y      Z      V
    first+latest  R+B    R+W    R+K    R+Ye
    two most recent R+B  G+W    W+K    K+Ye
    left+right    B+G    W+K    K+Ye   Ye+(none)
  =============================================================== }
PROCEDURE Page1;
VAR
  C, Y, Y0 : Integer;
BEGIN
  StripText(0, '1 CEGTESTC Mode C code table   row = R B [X] G W [Y] K [Z] Ye [V]');
  StripFlush(0);
  for C := 8 to 15 do
  begin
    Y0 := 10 + (C - 8) * 73;
    StripText(0, 'code ' + IStr(C));
    StripText(64, 'X');  StripText(288, 'Y');
    StripText(480, 'Z'); StripText(672, 'V');
    StripFlush(Y0);
    Fill(Row,   0,  31, CR);
    Fill(Row,  32,  63, CB);
    Fill(Row,  64, 223, C);
    Fill(Row, 224, 255, CG);
    Fill(Row, 256, 287, CW);
    Fill(Row, 288, 447, C);
    Fill(Row, 448, 479, CK);
    Fill(Row, 480, 639, C);
    Fill(Row, 640, 671, CY);
    Fill(Row, 672, 799, C);
    for Y := Y0 + 10 to Y0 + 69 do PutRow(Y, Row);
    BlankRows(Y0 + 70, Y0 + 72);
  end;
  BlankRows(594, SCR_H - 1);
END;

{ ===============================================================
  Page 2 -- latch / edge / disturbance.
  Codes ramp 8..15 across the row: code = 8 + X div 100.
  Bands (setup pixels overwrite the ramp):
    1  x0=W x1=K, codes                (CEGTEXT v1 layout)
    2  x0=K x1=W, codes                (CEGTEXT v2 layout)
    3  x0=W only, codes
    4  codes only (nothing latched)
    5  as 1 + one W solid at 450        (A's colour again)
    6  as 1 + one K solid at 450        (B's colour again)
    7  as 1 + one R solid at 450        (a third colour)
    8  dither K W K W .. x0-399 (ends W), codes 400-799
    9  dither W K W K .. x0-399 (ends K), codes 400-799
   10  solids only: W background, R runs of 1,2,3,4,8 px at
       100..500, K runs of 1,2,3 px at 600,650,700
  =============================================================== }
PROCEDURE Ramp(VAR R : TRow; X0 : Integer);
VAR X : Integer;
BEGIN
  for X := X0 to SCR_W - 1 do R[X] := 8 + X DIV 100;
END;

PROCEDURE Page2;
CONST
  NB = 10;
  BH = 58;                       { 10 label + 46 test + 2 gap }
  DESC : ARRAY[1..NB] OF STRING[40] = (
    '1 x0=W x1=K codes', '2 x0=K x1=W codes', '3 x0=W only codes',
    '4 codes only', '5 as 1 + W solid @450', '6 as 1 + K solid @450',
    '7 as 1 + R solid @450', '8 dither KW..W  codes @400',
    '9 dither WK..K  codes @400', '10 solids: R runs 1,2,3,4,8 K runs 1,2,3');
VAR
  Bd, C, X, Y, Y0 : Integer;
BEGIN
  StripText(0, '2 CEGTESTC latch tests   ramp: code = 8 + x div 100');
  StripFlush(0);
  for Bd := 1 to NB do
  begin
    Y0 := 10 + (Bd - 1) * BH;
    StripText(0, DESC[Bd]);
    if Bd <= 9 then
      for C := 8 to 15 do
        if (Bd < 8) or (C >= 12) then
          if (C - 8) * 100 + 4 > Length(DESC[Bd]) * 8 + 8 then
            StripText((C - 8) * 100 + 4, IStr(C));
    StripFlush(Y0);
    Ramp(Row, 0);
    case Bd of
      1: begin Row[0] := CW; Row[1] := CK; end;
      2: begin Row[0] := CK; Row[1] := CW; end;
      3: Row[0] := CW;
      4: ;
      5: begin Row[0] := CW; Row[1] := CK; Row[450] := CW; end;
      6: begin Row[0] := CW; Row[1] := CK; Row[450] := CK; end;
      7: begin Row[0] := CW; Row[1] := CK; Row[450] := CR; end;
      8: for X := 0 to 399 do
           if Odd(X) then Row[X] := CW else Row[X] := CK;
      9: for X := 0 to 399 do
           if Odd(X) then Row[X] := CK else Row[X] := CW;
     10: begin
           Fill(Row, 0, SCR_W - 1, CW);
           Fill(Row, 100, 100, CR);
           Fill(Row, 200, 201, CR);
           Fill(Row, 300, 302, CR);
           Fill(Row, 400, 403, CR);
           Fill(Row, 500, 507, CR);
           Fill(Row, 600, 600, CK);
           Fill(Row, 650, 651, CK);
           Fill(Row, 700, 702, CK);
         end;
    end;
    for Y := Y0 + 10 to Y0 + 55 do PutRow(Y, Row);
    BlankRows(Y0 + 56, Y0 + 57);
  end;
  BlankRows(590, SCR_H - 1);
END;

{ ===============================================================
  Page 3 -- CEG OFF calibration: 16 bars of 50 px, values 0..15.
  =============================================================== }
PROCEDURE Page3;
VAR
  I, Y : Integer;
BEGIN
  StripText(0, '3 CEGTESTC CEG OFF calibration: 0-7 colours, 8-15 greys k/7');
  StripFlush(0);
  for I := 0 to 15 do StripText(I * 50 + 4, IStr(I));
  StripFlush(10);
  for I := 0 to 15 do Fill(Row, I * 50, I * 50 + 49, I);
  for Y := 20 to SCR_H - 1 do PutRow(Y, Row);
END;

{ ===============================================================
  Setup
  =============================================================== }
{$IFDEF HARDWARE}
PROCEDURE GetRomFont;
{ INT 10h AX=1130h BH=3: ES:BP -> 8x8 font, chars 0..127 }
VAR Reg : Registers;
BEGIN
  Reg.AX := $1130;
  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;
  FontOfs := Reg.BP;
END;
{$ENDIF}

PROCEDURE CegOffBoth;
{ Page 3 must run with CEG really off.  The first hardware run showed
  codes 8..15 behaving as blend codes on page 3 although CEG was never
  enabled in that run, so: both documented disable sequences.
  [KW] $BF -> $3C7, 0 -> $3C9    [DS] $DF -> $3C8, 0 -> $3C9 }
BEGIN
  SetCegMode(NO_CEG);              { now does both sequences }
END;

PROCEDURE LoadPalette;
VAR
  I : Integer;
  {$IFDEF HARDWARE}
  Reg : Registers;
  Att : ARRAY[0..16] OF Byte;
  {$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  { attribute controller: identity map, overscan 0 }
  for I := 0 to 15 do Att[I] := I;
  Att[16] := 0;
  Reg.AX := $1002;
  Reg.ES := Seg(Att);
  Reg.DX := Ofs(Att);
  Intr($10, Reg);
  {$ENDIF}
  for I := 0 to 15 do
    CegSetPalette(I, PAL[I, 0], PAL[I, 1], PAL[I, 2]);
END;

BEGIN
  Page := 1;
  DoDump := False;
  if ParamCount > 0 then
  begin
    Arg := ParamStr(1);
    case Arg[1] of
      '2': Page := 2;
      '3': Page := 3;
    end;
  end;
  if ParamCount > 1 then
  begin
    Arg := ParamStr(2);
    DoDump := UpCase(Arg[1]) = 'D';
  end;
  if DoDump then
  begin
    Assign(DumpF, 'CEGTESTC.VRM');
    Rewrite(DumpF, 1);
  end;

{$IFDEF HARDWARE}
  SetVideoMode($58);              { WD90C00 800x600x16 planar }
  CmcGcSetup;
  GetRomFont;
{$ELSE}
  WindowTitle := 'CEGTESTC  Mode C 800x600  (measured model)';
  GraphDriver := VESA;
  GraphMode   := m800x600x16m;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('CEGTESTC: 800x600 true-colour mode not available');
    Halt;
  end;
{$ENDIF}

  CegEnsurePalInit;
  LoadPalette;
  if Page <> 3 then
    SetCegMode(CEG_C)
  else
    CegOffBoth;

  StripClear;
  case Page of
    1: Page1;
    2: Page2;
    3: Page3;
  end;

  if DoDump then
    Close(DumpF)
  else
    Ch := ReadKey;                 { any key ends the page }

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
