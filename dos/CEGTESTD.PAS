{===================================================================
  CEGTESTD.PAS  --  CEG Mode D (Advanced-8) measurement, 320x200

  Purpose: settle what FRACTAL and RAYDEMO rely on before their
  encoder is rebuilt.  Open questions:
    Q1  EDP (dynamic palette load) data: does the chip take the
        three colour bytes as 6-bit (0..63) or 8-bit (0..255)
        values?  The RAYDEMO sky sawtooth suggests 8-bit.
    Q2  a palette entry written through the DAC ports while CEG is
        on: 6-bit or 8-bit?  (an earlier leftover-CEG bug stored a
        palette at exactly 1/4 brightness)
    Q3  pair rules: is Color A the FIRST solid of the scanline (the
        model the encoders assume), or the left neighbour of the
        latest solid, as measured for Mode C?
    Q4  what do the 5 EDP pixels and the latch pixels show?

  Pages (one run per page: fresh mode + palette every time):
    CEGTESTD 1    EDP / palette value range (Q1, Q2, Q4)
    CEGTESTD 2    pair rules, codes 192..223 as a ramp (Q3, Q4)
    CEGTESTD 3    CEG OFF calibration bars
    CEGTESTD n D  render page n, dump VRAM (64000 bytes) to
                  CEGTESTD.VRM, quit
  Capture names: CEGTESTD_1.PNG .. CEGTESTD_3.PNG (title line on
  screen starts with the page number).

  Palette (loaded before CEG is enabled, BIOS 6-bit):
    0 K black  1 R red  2 G green  3 Bl blue  4 W white
    5 grey 50 % (128)   16 EDP target, magenta until reloaded
    17 ochre (160,96,32) = reference for Q1/Q2
    20, 21 magenta, rewritten with CEG on (page 1, Q2)
    22 grey 25 % (64)   32..47 greys k*17

  Page 1 rows (bands 1-6):
    x 0-99 reference | x 100-109 W | x 110-114 EDP (reload 16) |
    x 115-219 target entry | x 220-319 reference
    The target matches the reference only if the data/value range
    guessed for that band is the one the chip uses.  The 10 W pixels
    before the EDP show what the 5 EDP pixels display (W again =
    previous colour repeated).
  Page 1 bands 7-9: the FRACTAL/RAYDEMO run layout,
    EDP at x0 (reload 16 := grey 25 %), x5 = 16, x6 = W, then codes
    192 + x div 10; band 9 is the same ramp from a normally loaded
    grey 25 % (entry 22) as reference.

  Page 2: codes 192 + x div 10 across the row (192 = B, 223 = 31/32
  A), setup solids overwrite the ramp.  Bands 5-9 tell the two
  models apart:
    band  first solid + latest (assumed)   left neighbour + latest (Mode C)
     5    R / W                            G / W
     6    R / W                            G / W
     7    W / G  right of x 160            R / G
     8    W / G                            W / G (G after codes)
     9    W / Bl                           G / Bl

  FPC preview: the ASSUMED model (first solid + latest, 6-bit EDP
  data, EDP pixels repeat the previous colour).  Only the real screen
  answers the questions.

  Build: FPC:  fpc -Mtp -O2 CEGTESTD.PAS
         TPC:  tpc CEGTESTD.PAS
===================================================================}

PROGRAM CEGTESTD;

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

CONST
  SCR_W = 320;
  SCR_H = 200;

  CK = 0;  CR = 1;  CG = 2;  CBL = 3;  CW = 4;  CGR = 5;
  CT = 16;  CREF = 17;  CON8 = 20;  CON6 = 21;  CQ = 22;

  MAXTXT = 8;

TYPE
  TRow = ARRAY[0..SCR_W - 1] OF Byte;

VAR
  Row    : TRow;
  Strip  : ARRAY[0..7] OF TRow;
  TxtN   : Integer;
  TxtX   : ARRAY[1..MAXTXT] OF Integer;
  TxtS   : ARRAY[1..MAXTXT] OF STRING[40];
  Page   : Integer;
  DoDump : Boolean;
  DumpF  : FILE;
  Arg    : STRING;
  Ch     : Char;
  {$IFDEF HARDWARE}
  FontSeg, FontOfs : Word;
  {$ELSE}
  GraphDriver, GraphMode : Integer;
  { preview: virtual 8-bit CLUT of the assumed model }
  PR, PG, PB : ARRAY[0..255] OF Integer;
  {$ENDIF}

{ ===============================================================
  Palette
  =============================================================== }
PROCEDURE SetPal(I, R, G, B : Byte);
BEGIN
  CegSetPalette(I, R, G, B);
  {$IFDEF FRONTLINUX}
  PR[I] := R;  PG[I] := G;  PB[I] := B;
  {$ENDIF}
END;

PROCEDURE LoadPalette;
VAR I : Integer;
BEGIN
  for I := 0 to 255 do SetPal(I, 0, 0, 0);
  SetPal(CK,    0,   0,   0);
  SetPal(CR,  255,   0,   0);
  SetPal(CG,    0, 255,   0);
  SetPal(CBL,   0,   0, 255);
  SetPal(CW,  255, 255, 255);
  SetPal(CGR, 128, 128, 128);
  SetPal(CT,  255,   0, 255);
  SetPal(CREF, 160, 96,  32);
  SetPal(CON8, 255,  0, 255);
  SetPal(CON6, 255,  0, 255);
  SetPal(CQ,   64,  64,  64);
  for I := 0 to 15 do SetPal(32 + I, I * 17, I * 17, I * 17);
END;

PROCEDURE PalWriteCegOn(I, R, G, B : Byte);
{ Q2: write a DAC entry through the ports while CEG is on, with the
  raw values given (no shift).  Index is never 191/223, so this
  cannot hit the CEG disable sequences. }
BEGIN
  {$IFDEF HARDWARE}
  Port[$03C8] := I;
  Port[$03C9] := R;
  Port[$03C9] := G;
  Port[$03C9] := B;
  {$ELSE}
  { assumed: DAC stays 6-bit }
  PR[I] := (R AND 63) SHL 2;
  PG[I] := (G AND 63) SHL 2;
  PB[I] := (B AND 63) SHL 2;
  {$ENDIF}
END;

{ ===============================================================
  Row output
  =============================================================== }
{$IFDEF FRONTLINUX}
PROCEDURE PreviewRow(Y : Integer; VAR R : TRow);
{ Assumed Mode 15 model: A = first solid of the row, B = latest
  solid, code C = (B*(224-C) + A*(C-192) + 16) / 32, EDP data 6-bit,
  EDP pixels repeat the previous output. }
VAR
  X, V, EdpN, A, B, OR_, OG, OB, ER, EG, EB : Integer;
  HaveA : Boolean;
BEGIN
  A := 0;  B := 0;  HaveA := False;  EdpN := 0;
  OR_ := 0;  OG := 0;  OB := 0;  ER := 0;  EG := 0;  EB := 0;
  for X := 0 to SCR_W - 1 do
  begin
    V := R[X];
    if CegActive = NO_CEG then
    begin
      OR_ := PR[V];  OG := PG[V];  OB := PB[V];
    end
    else if EdpN > 0 then
    begin
      case EdpN of
        4: ER := V;
        3: EG := V;
        2: EB := V;
        1: begin
             PR[V] := (ER AND 63) SHL 2;
             PG[V] := (EG AND 63) SHL 2;
             PB[V] := (EB AND 63) SHL 2;
           end;
      end;
      Dec(EdpN);
    end
    else if V = 191 then
      EdpN := 4
    else if (V >= 192) and (V <= 223) then
    begin
      OR_ := (PR[B] * (224 - V) + PR[A] * (V - 192) + 16) DIV 32;
      OG  := (PG[B] * (224 - V) + PG[A] * (V - 192) + 16) DIV 32;
      OB  := (PB[B] * (224 - V) + PB[A] * (V - 192) + 16) DIV 32;
    end
    else
    begin
      if not HaveA then
      begin
        A := V;
        HaveA := True;
      end;
      B := V;
      OR_ := PR[V];  OG := PG[V];  OB := PB[V];
    end;
    PutPixel(X, Y, CegPackColor(OR_, OG, OB));
  end;
END;
{$ENDIF}

PROCEDURE PutRow(Y : Integer; VAR R : TRow);
BEGIN
  {$IFDEF HARDWARE}
  Move(R, Mem[$A000 : Word(Y) * SCR_W], SCR_W);
  {$ELSE}
  PreviewRow(Y, R);
  {$ENDIF}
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

PROCEDURE Ramp(VAR R : TRow);
VAR X : Integer;
BEGIN
  for X := 0 to SCR_W - 1 do R[X] := 192 + X DIV 10;
END;

PROCEDURE PutEdp(VAR R : TRow; X : Integer; Rv, Gv, Bv, Idx : Byte);
BEGIN
  R[X] := 191;  R[X + 1] := Rv;  R[X + 2] := Gv;  R[X + 3] := Bv;
  R[X + 4] := Idx;
END;

{ ===============================================================
  Label strips: 8 font rows, white solids on black, on their own
  scanlines.  HW: BIOS 8x8 font.  FPC: black rows + OutTextXY.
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
  Page 1 -- EDP and palette value range.  Band = 8 label rows,
  1 blank, 10 test rows, 1 blank (20 rows); title 10 rows.
  =============================================================== }
PROCEDURE Page1;
CONST
  NB = 9;
  DESC : ARRAY[1..NB] OF STRING[40] = (
    '1 EDP ochre as 6-bit (40,24,8)',
    '2 EDP ochre as 8-bit (160,96,32)',
    '3 EDP grey50 as 6-bit (32,32,32)',
    '4 EDP grey50 as 8-bit (128,128,128)',
    '5 CEG-on load 8-bit (160,96,32)',
    '6 CEG-on load 6-bit (40,24,8)',
    '7 run layout, EDP grey25 6-bit',
    '8 run layout, EDP grey25 8-bit',
    '9 same ramp from loaded grey25');
VAR
  Bd, Y, Y0 : Integer;
  Ref, Tgt : Byte;
BEGIN
  StripText(0, '1 CEGTESTD EDP  ref|W|EDP|tgt|ref');
  StripFlush(0);
  BlankRows(8, 9);
  PalWriteCegOn(CON8, 160, 96, 32);
  PalWriteCegOn(CON6,  40, 24,  8);
  for Bd := 1 to NB do
  begin
    Y0 := 10 + (Bd - 1) * 20;
    StripText(0, DESC[Bd]);
    StripFlush(Y0);
    BlankRows(Y0 + 8, Y0 + 8);
    if Bd <= 6 then
    begin
      if (Bd = 3) or (Bd = 4) then Ref := CGR else Ref := CREF;
      case Bd of
        5: Tgt := CON8;
        6: Tgt := CON6;
      else
        Tgt := CT;
      end;
      Fill(Row,   0,  99, Ref);
      Fill(Row, 100, 109, CW);
      Fill(Row, 110, 114, CW);
      Fill(Row, 115, 219, Tgt);
      Fill(Row, 220, 319, Ref);
      case Bd of
        1: PutEdp(Row, 110,  40,  24,   8, CT);
        2: PutEdp(Row, 110, 160,  96,  32, CT);
        3: PutEdp(Row, 110,  32,  32,  32, CT);
        4: PutEdp(Row, 110, 128, 128, 128, CT);
      end;
    end
    else
    begin
      Ramp(Row);
      case Bd of
        7: PutEdp(Row, 0, 16, 16, 16, CT);
        8: PutEdp(Row, 0, 64, 64, 64, CT);
        9: Fill(Row, 0, 4, CQ);
      end;
      if Bd = 9 then Row[5] := CQ else Row[5] := CT;
      Row[6] := CW;
    end;
    for Y := Y0 + 9 to Y0 + 18 do PutRow(Y, Row);
    BlankRows(Y0 + 19, Y0 + 19);
  end;
  BlankRows(190, SCR_H - 1);
END;

{ ===============================================================
  Page 2 -- pair rules.  Band = 8 label rows, 1 blank, 9 test rows,
  1 blank (19 rows); title 10 rows.
  =============================================================== }
PROCEDURE Page2;
CONST
  NB = 10;
  DESC : ARRAY[1..NB] OF STRING[40] = (
    '1 x0=W x1=K codes',
    '2 x0=K x1=W codes',
    '3 x0=W only codes',
    '4 codes only',
    '5 R0-29 G30-59 W60-89 codes',
    '6 R0-29 G30 W31 codes',
    '7 as 1, @160 R G codes',
    '8 as 1, @160 G codes',
    '9 as 1, @160 R G Bl codes',
    '10 solids: R runs 1-8, K runs 1-3');
VAR
  Bd, Y, Y0 : Integer;
BEGIN
  StripText(0, '2 CEGTESTD pairs  code=192+x div 10');
  StripFlush(0);
  BlankRows(8, 9);
  for Bd := 1 to NB do
  begin
    Y0 := 10 + (Bd - 1) * 19;
    StripText(0, DESC[Bd]);
    StripFlush(Y0);
    BlankRows(Y0 + 8, Y0 + 8);
    Ramp(Row);
    case Bd of
      1: begin Row[0] := CW; Row[1] := CK; end;
      2: begin Row[0] := CK; Row[1] := CW; end;
      3: Row[0] := CW;
      4: ;
      5: begin
           Fill(Row, 0, 29, CR);  Fill(Row, 30, 59, CG);
           Fill(Row, 60, 89, CW);
         end;
      6: begin Fill(Row, 0, 29, CR); Row[30] := CG; Row[31] := CW; end;
      7: begin
           Row[0] := CW; Row[1] := CK; Row[160] := CR; Row[161] := CG;
         end;
      8: begin Row[0] := CW; Row[1] := CK; Row[160] := CG; end;
      9: begin
           Row[0] := CW; Row[1] := CK;
           Row[160] := CR; Row[161] := CG; Row[162] := CBL;
         end;
     10: begin
           Fill(Row, 0, SCR_W - 1, CW);
           Fill(Row,  20,  20, CR);
           Fill(Row,  60,  61, CR);
           Fill(Row, 100, 102, CR);
           Fill(Row, 140, 143, CR);
           Fill(Row, 180, 187, CR);
           Fill(Row, 240, 240, CK);
           Fill(Row, 270, 271, CK);
           Fill(Row, 300, 302, CK);
         end;
    end;
    for Y := Y0 + 9 to Y0 + 17 do PutRow(Y, Row);
    BlankRows(Y0 + 18, Y0 + 18);
  end;
END;

{ ===============================================================
  Page 3 -- CEG OFF calibration.
  Bars of 16 px: 0..5, 16, 17, 20, 21, 22 (x 0-175), then greys
  32..47 in 9 px bars (x 176-319).
  =============================================================== }
PROCEDURE Page3;
CONST
  NE = 11;
  ENT : ARRAY[0..NE - 1] OF Byte = (0, 1, 2, 3, 4, 5, 16, 17, 20, 21, 22);
VAR
  I, Y : Integer;
BEGIN
  StripText(0, '3 CEGTESTD CEG OFF calibration');
  StripFlush(0);
  StripText(0, '0-5,16,17,20,21,22 | greys k*17');
  StripFlush(10);
  BlankRows(18, 19);
  for I := 0 to NE - 1 do Fill(Row, I * 16, I * 16 + 15, ENT[I]);
  for I := 0 to 15 do Fill(Row, 176 + I * 9, 176 + I * 9 + 8, 32 + I);
  for Y := 20 to SCR_H - 1 do PutRow(Y, Row);
END;

{ ===============================================================
  Setup
  =============================================================== }
{$IFDEF HARDWARE}
PROCEDURE GetRomFont;
VAR Reg : Registers;
BEGIN
  Reg.AX := $1130;
  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;
  FontOfs := Reg.BP;
END;
{$ENDIF}

PROCEDURE DumpVram;
{ HW: read mode-13h VRAM back.  FPC: nothing meaningful to read
  (32bpp preview), the file is not written. }
{$IFDEF HARDWARE}
VAR
  Buf : TRow;
  Y : Integer;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  Assign(DumpF, 'CEGTESTD.VRM');
  Rewrite(DumpF, 1);
  for Y := 0 to SCR_H - 1 do
  begin
    Move(Mem[$A000 : Word(Y) * SCR_W], Buf, SCR_W);
    BlockWrite(DumpF, Buf, SCR_W);
  end;
  Close(DumpF);
  {$ENDIF}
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

{$IFDEF HARDWARE}
  SetVideoMode($13);               { also switches CEG off first }
  GetRomFont;
{$ELSE}
  WindowTitle := 'CEGTESTD  Mode D 320x200  (assumed model)';
  GraphDriver := VESA;
  GraphMode   := $10F;              { VESA 320x200 32bpp }
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('CEGTESTD: VESA 320x200 true-colour mode not available');
    Halt;
  end;
{$ENDIF}

  CegEnsurePalInit;
  LoadPalette;
  if Page <> 3 then
    SetCegMode(CEG_D + EDP_ON)     { Mode 15, as FRACTAL/RAYDEMO }
  else
    SetCegMode(NO_CEG);

  StripClear;
  case Page of
    1: Page1;
    2: Page2;
    3: Page3;
  end;

  if DoDump then
    DumpVram
  else
    Ch := ReadKey;                 { any key ends the page }

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
