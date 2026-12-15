{===================================================================
  CEGPRN.PAS  --  PCL 5 output for CEGWRITE (HP LaserJet, 300 dpi)

    PrnOpen(Name)        to a file, or to a DOS printer device (LPT1,
                         PRN): then in raw mode, so every byte goes
                         through, and a NetWare capture sees the job
    PrnClose             flush; on a device also ask the NetWare shell
                         to end the captured job now, not at its timeout
    PrnStr, PrnBlock     bytes
    PrnNum(Pre, N, Suf)  ESC + Pre + number + Suf, e.g. *p 120 X

    PrnFontsOpen         CEGWRITE.PCF, the 300 dpi soft fonts (MKPCL.PY)
    PrnFontFind(F, P)    the font set for face F at screen ppem P
    PrnFontSend(S, Id, Adv)  download set S as font Id, with the screen
                         advances Adv (1/64 px; 1 px = 4 dots = 16
                         quarter dots) as delta X: printed text spaces
                         exactly as on screen

    PrnRasterBegin(X, Y, W)  a 150 dpi raster image at X, Y (dots), from
                         greyscale rows W pixels wide (75 dpi);
    PrnRasterRow(G)      one row (0 black .. 255 white, gamma encoded)
                         gives two printed rows, error diffused
                         (Floyd-Steinberg, serpentine) in linear light;
    PrnRasterEnd

  The job, the same for both printer languages (PrnPS: PostScript,
  else PCL 5); positions in dots of 300 dpi from the top left of
  PCL's logical page (PostScript adds PrnXOfs, PCL's left offset):
    PrnJobBegin(Letter)  PrnJobEnd     PrnPageBegin  PrnPageEnd
    PrnMoveTo(X, Y)      the baseline start of the text that follows
    PrnFont(Id)          a downloaded font     PrnText(S)  its text
    PrnRule(X, Y, W, H, Shade)  a filled rectangle, Shade percent
    PrnShade(Shade)      text from now on: 100 black, else grey
  PostScript fonts are Type 3, the same 300 dpi bitmaps as imagemask
  procedures, with the screen advances as their widths.

  PrnDot: Epson 9-pin graphics (ESC *), DotH x DotV dpi (120 or 240 by
  72 or 216).  The page is drawn once per band of 8 pin rows times the
  passes (three passes 1/216 inch apart for 216 dpi): the caller loops
  PrnBandBegin / draw the page / until not PrnBandEnd.  Glyphs are the
  300 dpi bitmaps sampled at the printer's dots (read from the font
  file, kept in the heap up to a budget), images and greys an ordered
  dither.  PrnSees(Y0, Y1): rows Y0..Y1 (dots) touch the band.

  Build: part of CEGWRITE (tpc /M CEGWRITE.PAS).
===================================================================}
{$IFNDEF FPC}
{$O+,F+}                           { overlaid in CEGWRITE (CEGOVR.PAS) }
{$ENDIF}
UNIT CEGPRN;

{$IFNDEF FPC}
  {$N+}
  {$E-}
{$ENDIF}

INTERFACE

CONST
  PRN_MAXW = 640;                  { widest raster source row }
  { the glyphs of every font: ASCII 32..126, then these Latin-1 letters
    (MKGLYPH.PY and MKPCL.PY have the same list): ÄÖÜäöüß éèêëàâçîïôûùñ
    ÉÀ áíóú Ç § ° £ « » }
  NGLY  = 127;
  GLY_X : ARRAY[0..31] OF Byte = (196, 214, 220, 228, 246, 252, 223, 233,
    232, 234, 235, 224, 226, 231, 238, 239, 244, 251, 249, 241, 201, 192,
    225, 237, 243, 250, 199, 167, 176, 163, 171, 187);
  { the same letters in the DOS code page 850 (437 agrees but for A
    grave and the section sign): keyboard input, plain text files }
  GLY_DOS : ARRAY[0..31] OF Byte = (142, 153, 154, 132, 148, 129, 225, 130,
    138, 136, 137, 133, 131, 135, 140, 139, 147, 150, 151, 164, 144, 183,
    160, 161, 162, 163, 128, 245, 248, 156, 174, 175);

TYPE
  TPrnAdv  = ARRAY[0..NGLY - 1] OF Word;
  TPrnGrey = ARRAY[0..PRN_MAXW - 1] OF Byte;

VAR
  GlyOf    : ARRAY[Char] OF Byte;  { a character's glyph, 255 = none }
  DosToL1, L1ToDos : ARRAY[Char] OF Char;   { #0 = none }
  PrnOk    : Boolean;              { no write error so far }
  PrnBytes : LongInt;
  PrnPS    : Boolean;              { PostScript instead of PCL }
  PrnDot   : Boolean;              { Epson 9-pin graphics }
  DotH, DotV : Integer;            { its resolution: 120 / 240, 72 / 216 }
  PrnXOfs  : LongInt;              { PCL's left offset, dots (PostScript) }

FUNCTION GlyCode(G : Integer) : Byte;
FUNCTION PrnOpen(Name : STRING) : Boolean;
PROCEDURE PrnClose;
PROCEDURE PrnStr(S : STRING);
PROCEDURE PrnBlock(VAR B; N : Word);
PROCEDURE PrnNum(Pre : STRING; N : LongInt; Suf : Char);

FUNCTION PrnFontsOpen(Name : STRING) : Boolean;
PROCEDURE PrnFontsClose;
FUNCTION PrnFontFind(Face, Ppem : Integer) : Integer;
PROCEDURE PrnFontSend(S, Id : Integer; VAR Adv : TPrnAdv);

PROCEDURE PrnRasterBegin(X, Y : LongInt; W : Integer);
PROCEDURE PrnRasterRow(VAR G : TPrnGrey);
PROCEDURE PrnRasterEnd;

PROCEDURE PrnJobBegin(Letter : Boolean);
PROCEDURE PrnJobEnd;
PROCEDURE PrnPageBegin;
PROCEDURE PrnPageEnd;
PROCEDURE PrnMoveTo(X, Y : LongInt);
PROCEDURE PrnFont(Id : Integer);
PROCEDURE PrnText(S : STRING);
PROCEDURE PrnRule(X, Y, W, H : LongInt; Shade : Integer);
PROCEDURE PrnShade(Shade : Integer);
PROCEDURE PrnBandBegin(B : Integer; PageDots : LongInt);
FUNCTION PrnBandEnd : Boolean;
FUNCTION PrnSees(Y0, Y1 : LongInt) : Boolean;

IMPLEMENTATION

{$IFNDEF FPC}
USES Dos;
{$ENDIF}

CONST
  BUF_N = 4096;
  MAX_PS = 24;

TYPE
  TPcfHdr = PACKED RECORD
    Face, Ppem, Pad1, Pad2 : Byte;
    Ofs, Size : LongInt;
  END;
  TErrRow = ARRAY[-1..2 * PRN_MAXW] OF Integer;
  TBytes  = ARRAY[0..65519] OF Byte;
  PBytes  = ^TBytes;
  PErrRow = ^TErrRow;

VAR
  OutF  : FILE;
  IsDev : Boolean;
  Buf   : ARRAY[0..BUF_N - 1] OF Byte;
  BufN  : Word;
  PcfF  : FILE;
  PcfOpen : Boolean;
  NPs   : Word;
  PHdr  : ARRAY[0..MAX_PS - 1] OF TPcfHdr;
  { raster state }
  RW    : Integer;                 { source width }
  EA, EB : PErrRow;                { errors: this row, next row }
  RRow  : Integer;
  RX, RY : LongInt;                { PostScript: the next raster row }
  PageH : Integer;                 { PostScript: the page height, points }
  RSY   : LongInt;                 { dot mode: the next source row, dots }
  LinT  : ARRAY[0..255] OF Integer;   { gamma encoded -> linear 0..4080 }
  LinOk : Boolean;

PROCEDURE Flush;
VAR Done : Word;
BEGIN
  if BufN = 0 then Exit;
  {$I-}
  BlockWrite(OutF, Buf, BufN, Done);
  {$I+}
  if (IOResult <> 0) or (Done <> BufN) then PrnOk := False;
  PrnBytes := PrnBytes + BufN;
  BufN := 0;
END;

PROCEDURE PrnBlock(VAR B; N : Word);
VAR K, O : Word;
BEGIN
  O := 0;
  while N > 0 do
  begin
    K := BUF_N - BufN;
    if K > N then K := N;
    Move(TBytes(B)[O], Buf[BufN], K);
    BufN := BufN + K;
    N := N - K;
    O := O + K;
    if BufN = BUF_N then Flush;
  end;
END;

PROCEDURE PrnStr(S : STRING);
BEGIN
  if Length(S) > 0 then PrnBlock(S[1], Length(S));
END;

PROCEDURE PrnNum(Pre : STRING; N : LongInt; Suf : Char);
VAR T : STRING;
BEGIN
  Str(N, T);
  PrnStr(#27 + Pre + T + Suf);
END;

{ the character code of glyph G }
FUNCTION GlyCode(G : Integer) : Byte;
BEGIN
  if G < 95 then GlyCode := G + 32 else GlyCode := GLY_X[G - 95];
END;

FUNCTION LStr(V : LongInt) : STRING;
VAR S : STRING;
BEGIN
  Str(V, S);
  LStr := S;
END;

{ N bytes as hex, 40 to a line }
PROCEDURE PrnHex(VAR B; N : Word);
CONST HX : STRING[16] = '0123456789ABCDEF';
VAR
  T : TBytes ABSOLUTE B;
  I : Word;
  S : STRING;
BEGIN
  S := '';
  if N > 0 then
    for I := 0 to N - 1 do
    begin
      S := S + HX[T[I] SHR 4 + 1] + HX[T[I] AND 15 + 1];
      if Length(S) >= 80 then
      begin
        PrnStr(S + #10);  S := '';
      end;
    end;
  if S <> '' then PrnStr(S);
END;

FUNCTION PrnOpen(Name : STRING) : Boolean;
VAR
  I : Integer;
  U : STRING;
  {$IFNDEF FPC}
  R : Registers;
  {$ENDIF}
BEGIN
  U := Name;
  for I := 1 to Length(U) do U[I] := UpCase(U[I]);
  if (Length(U) > 0) and (U[Length(U)] = ':') then Dec(U[0]);
  IsDev := (U = 'PRN') or (U = 'LPT1') or (U = 'LPT2') or (U = 'LPT3');
  Assign(OutF, U);
  {$I-}
  Rewrite(OutF, 1);
  {$I+}
  PrnOk := IOResult = 0;
  BufN := 0;  PrnBytes := 0;
  {$IFNDEF FPC}
  if PrnOk and IsDev then
  begin
    { raw mode: no Ctrl-Z or Ctrl-C handling in the data }
    R.AX := $4400;  R.BX := FileRec(OutF).Handle;
    MsDos(R);
    if (R.Flags AND FCarry) = 0 then
    begin
      R.AX := $4401;  R.BX := FileRec(OutF).Handle;
      R.DX := (R.DX AND $00FF) OR $20;
      MsDos(R);
    end;
  end;
  {$ENDIF}
  PrnOpen := PrnOk;
END;

PROCEDURE PrnClose;
{$IFNDEF FPC}
VAR R : Registers;
{$ENDIF}
BEGIN
  Flush;
  {$I-}
  Close(OutF);
  {$I+}
  if IOResult <> 0 then PrnOk := False;
  {$IFNDEF FPC}
  if IsDev then
  begin
    { NetWare shell, flush capture (INT 21h AH=DFh DL=03h): the job is
      queued now.  Without NetWare DOS ignores function DFh. }
    R.AH := $DF;  R.DL := 3;
    MsDos(R);
  end;
  {$ENDIF}
END;

{ ---------------------------------------------------------------
  Soft fonts
  --------------------------------------------------------------- }
FUNCTION PrnFontsOpen(Name : STRING) : Boolean;
VAR
  Id : ARRAY[0..3] OF Char;
  Got : Word;
BEGIN
  PrnFontsOpen := False;
  if PcfOpen then
  begin
    PrnFontsOpen := True;  Exit;
  end;
  Assign(PcfF, Name);
  {$I-}
  Reset(PcfF, 1);
  {$I+}
  if IOResult <> 0 then Exit;
  BlockRead(PcfF, Id, 4, Got);
  BlockRead(PcfF, NPs, 2, Got);
  if (Got <> 2) or (Id <> 'CPF2') or (NPs > MAX_PS) then
  begin
    Close(PcfF);  Exit;
  end;
  BlockRead(PcfF, PHdr, NPs * SizeOf(TPcfHdr), Got);
  PcfOpen := True;
  PrnFontsOpen := True;
END;

PROCEDURE PrnFontsClose;
BEGIN
  if PcfOpen then Close(PcfF);
  PcfOpen := False;
END;

FUNCTION PrnFontFind(Face, Ppem : Integer) : Integer;
VAR I, R : Integer;
BEGIN
  R := -1;
  for I := 0 to NPs - 1 do
    if (PHdr[I].Face = Face) and (PHdr[I].Ppem = Ppem) then R := I;
  PrnFontFind := R;
END;

FUNCTION BE16(VAR D : TBytes; O : Word) : Integer;
BEGIN
  BE16 := Integer((Word(D[O]) SHL 8) OR D[O + 1]);
END;

{ a space and a number }
PROCEDURE PrnL(V : LongInt);
BEGIN
  PrnStr(' ' + LStr(V));
END;

{ a width in 1/64 px as dots (1 px = 4 dots), exactly }
FUNCTION DotStr(A : Word) : STRING;
VAR F : STRING;
BEGIN
  F := LStr(10000 + LongInt(A AND 15) * 625);
  DotStr := LStr(A SHR 4) + '.' + Copy(F, 2, 4);
END;

{ font set S as the PostScript Type 3 font /F<Id>, and /f<Id> to
  select it }
PROCEDURE PsFontSend(S, Id : Integer; VAR Adv : TPrnAdv);
VAR
  H : ARRAY[0..63] OF Byte;
  D : ^TBytes;
  C, Got, N, K : Word;
  L, T, W, Ht : Integer;
BEGIN
  GetMem(D, 8192);
  Seek(PcfF, PHdr[S].Ofs);
  BlockRead(PcfF, H, 64, Got);
  PrnStr('/F');
  PrnStr(LStr(Id));
  PrnStr(' 8 dict dup begin /FontType 3 def' +
         ' /FontMatrix [1 0 0 -1 0 0] def /FontBBox [0 0 0 0] def' + #10 +
         '/Encoding StandardEncoding def /G 256 array def' + #10);
  for C := 0 to NGLY - 1 do
  begin
    BlockRead(PcfF, N, 2, Got);
    K := N;
    if K > 8192 then K := 8192;
    BlockRead(PcfF, D^, K, Got);
    if K < N then Seek(PcfF, FilePos(PcfF) + (N - K));
    L := BE16(D^, 6);  T := BE16(D^, 8);
    W := BE16(D^, 10);  Ht := BE16(D^, 12);
    PrnStr('G ');
    PrnStr(LStr(GlyCode(C)));
    PrnStr(' {');
    PrnStr(DotStr(Adv[C]));
    if (W > 0) and (Ht > 0) and (16 + LongInt(Ht) * ((W + 7) DIV 8) <= K) then
    begin
      PrnStr(' 0');
      PrnL(L);  PrnL(T - Ht);  PrnL(L + W);  PrnL(T);
      PrnStr(' setcachedevice');
      PrnL(W);  PrnL(Ht);
      PrnStr(' true [1 0 0 -1');
      PrnL(-L);  PrnL(T);
      PrnStr('] <'#10);
      PrnHex(D^[16], Ht * ((W + 7) DIV 8));
      PrnStr('> imagemask} put'#10);
    end
    else
      PrnStr(' 0 0 0 0 0 setcachedevice} put'#10);
  end;
  PrnStr('/BuildChar {exch /G get exch get exec} bind def'#10 +
         'end definefont pop /f');
  PrnStr(LStr(Id));
  PrnStr(' {/F');
  PrnStr(LStr(Id));
  PrnStr(' findfont setfont} bind def'#10);
  FreeMem(D, 8192);
END;

PROCEDURE DotFontSend(S, Id : Integer; VAR Adv : TPrnAdv); FORWARD;

PROCEDURE PrnFontSend(S, Id : Integer; VAR Adv : TPrnAdv);
VAR
  H : ARRAY[0..63] OF Byte;
  D : ARRAY[0..4095] OF Byte;
  C, Got, N, K : Word;
  Q : Integer;
BEGIN
  if PrnPS then
  begin
    PsFontSend(S, Id, Adv);
    Exit;
  end;
  if PrnDot then
  begin
    DotFontSend(S, Id, Adv);
    Exit;
  end;
  Seek(PcfF, PHdr[S].Ofs);
  BlockRead(PcfF, H, 64, Got);
  PrnNum('*c', Id, 'D');
  PrnNum(')s', 64, 'W');
  PrnBlock(H, 64);
  for C := 0 to NGLY - 1 do
  begin
    BlockRead(PcfF, N, 2, Got);
    PrnNum('*c', GlyCode(C), 'E');
    PrnNum('(s', N, 'W');
    K := N;
    if K > SizeOf(D) then K := SizeOf(D);
    BlockRead(PcfF, D, K, Got);
    { delta X: the screen advance, 1/64 px -> quarter dots }
    Q := (Adv[C] + 2) DIV 4;
    D[14] := Hi(Word(Q));  D[15] := Lo(Word(Q));
    PrnBlock(D, K);
    while K < N do                 { a glyph larger than D: pass on }
    begin
      BlockRead(PcfF, D, 1, Got);
      PrnBlock(D, 1);
      Inc(K);
    end;
  end;
END;

{ ---------------------------------------------------------------
  Epson 9-pin graphics: a band of the page in the heap
  --------------------------------------------------------------- }
CONST
  MAX_FID  = 32;                   { font ids }
  GLY_BUDGET = 40000;              { bytes of glyphs kept in the heap }
  BAYER : ARRAY[0..7, 0..7] OF Byte = (
    (0, 32, 8, 40, 2, 34, 10, 42), (48, 16, 56, 24, 50, 18, 58, 26),
    (12, 44, 4, 36, 14, 46, 6, 38), (60, 28, 52, 20, 62, 30, 54, 22),
    (3, 35, 11, 43, 1, 33, 9, 41), (51, 19, 59, 27, 49, 17, 57, 25),
    (15, 47, 7, 39, 13, 45, 5, 37), (63, 31, 55, 23, 61, 29, 53, 21));
TYPE
  TDotFont = RECORD
    Ofs : ARRAY[0..NGLY - 1] OF LongInt;   { each glyph in the font file }
    Len : ARRAY[0..NGLY - 1] OF Word;
    Adv : TPrnAdv;
    Gly : ARRAY[0..NGLY - 1] OF PBytes;   { kept in the heap, or NIL }
  END;
  PDotFont = ^TDotFont;
VAR
  DF     : ARRAY[1..MAX_FID] OF PDotFont;
  DBand  : PBytes;                 { Rows x RowB bits, MSB first }
  DRows, DRowB, DCols, DPasses : Integer;
  DY0    : LongInt;                { the band's first row, printer dots }
  DS0, DS1 : LongInt;              { the rows it covers, 300 dpi dots }
  DPage  : LongInt;                { the page height, 300 dpi dots }
  DFeed  : Integer;                { paper still to feed, 1/216 inch }
  DGlyB  : LongInt;                { glyph bytes in the heap }
  DScr   : PBytes;                 { a glyph not kept }
  DFont  : Integer;
  DPenQ, DPenY : LongInt;          { the pen: 1/16 dot, dots }
  DShade : Integer;

{ printer row TY: its centre in 300 dpi dots }
FUNCTION SrcY(TY : LongInt) : LongInt;
BEGIN
  SrcY := (TY * 300 + 150) DIV DotV;
END;

FUNCTION SrcX(TX : LongInt) : LongInt;
BEGIN
  SrcX := (TX * 300 + 150) DIV DotH - PrnXOfs;
END;

FUNCTION Ink(TX, TY : LongInt; Shade : Integer) : Boolean;
BEGIN
  Ink := (Shade >= 100) or
         (BAYER[TY AND 7, TX AND 7] < (Shade * 64) DIV 100);
END;

PROCEDURE DotSet(TX, TY : LongInt);
VAR R : Integer;
BEGIN
  if (TX < 0) or (TX >= DCols) then Exit;
  R := Integer(TY - DY0);
  if (R < 0) or (R >= DRows) then Exit;
  DBand^[R * DRowB + Integer(TX SHR 3)] :=
    DBand^[R * DRowB + Integer(TX SHR 3)] OR ($80 SHR (TX AND 7));
END;

PROCEDURE DotJobBegin(Letter : Boolean);
VAR W300 : LongInt;
BEGIN
  if DotH <> 240 then DotH := 120;
  if DotV <> 72 then DotV := 216;
  DPasses := DotV DIV 72;
  DRows := 8 * DPasses;
  if Letter then W300 := 2550 else W300 := 2480;
  DCols := Integer(W300 * DotH DIV 300);
  DRowB := (DCols + 7) DIV 8;
  GetMem(DBand, DRows * DRowB);
  GetMem(DScr, 8192);
  DGlyB := 0;
  PrnStr(#27'@');                    { reset }
  PrnStr(#27'3'#36);                 { lines of 36/216 inch }
  if Letter then PrnStr(#27'C'#66) else PrnStr(#27'C'#70);   { page length }
  DFeed := 0;
END;

PROCEDURE DotJobEnd;
VAR I, C : Integer;
BEGIN
  for I := 1 to MAX_FID do
    if DF[I] <> NIL then
    begin
      for C := 0 to NGLY - 1 do
        if DF[I]^.Gly[C] <> NIL then FreeMem(DF[I]^.Gly[C], DF[I]^.Len[C]);
      Dispose(DF[I]);
      DF[I] := NIL;
    end;
  FreeMem(DBand, DRows * DRowB);
  FreeMem(DScr, 8192);
  PrnStr(#27'@');
END;

{ font set S as id Id: where its glyphs are, and its advances }
PROCEDURE DotFontSend(S, Id : Integer; VAR Adv : TPrnAdv);
VAR
  C, N, Got : Word;
  P : LongInt;
BEGIN
  if (Id < 1) or (Id > MAX_FID) then Exit;
  if DF[Id] = NIL then New(DF[Id]);
  with DF[Id]^ do
  begin
    P := PHdr[S].Ofs + 64;
    for C := 0 to NGLY - 1 do
    begin
      Seek(PcfF, P);
      BlockRead(PcfF, N, 2, Got);
      Ofs[C] := P + 2;  Len[C] := N;  Gly[C] := NIL;
      P := P + 2 + N;
    end;
  end;
  Move(Adv, DF[Id]^.Adv, SizeOf(TPrnAdv));
END;

FUNCTION HeapLeft : LongInt;
BEGIN
  {$IFDEF FPC}
  HeapLeft := 1000000;
  {$ELSE}
  HeapLeft := MaxAvail;
  {$ENDIF}
END;

{ glyph C of the current font: kept, or read into the scratch }
FUNCTION DotGlyph(C : Integer) : PBytes;
VAR
  F : PDotFont;
  N, Got : Word;
BEGIN
  DotGlyph := NIL;
  if (DFont < 1) or (DFont > MAX_FID) or (DF[DFont] = NIL) then Exit;
  F := DF[DFont];
  if F^.Gly[C] <> NIL then
  begin
    DotGlyph := F^.Gly[C];  Exit;
  end;
  N := F^.Len[C];
  if (N < 16) or (N > 8192) then Exit;
  if (DGlyB + N <= GLY_BUDGET) and (HeapLeft > 30000) then
  begin
    GetMem(F^.Gly[C], N);
    DGlyB := DGlyB + N;
    Seek(PcfF, F^.Ofs[C]);
    BlockRead(PcfF, F^.Gly[C]^, N, Got);
    DotGlyph := F^.Gly[C];
  end
  else
  begin
    Seek(PcfF, F^.Ofs[C]);
    BlockRead(PcfF, DScr^, N, Got);
    DotGlyph := DScr;
  end;
END;

PROCEDURE DotChar(C : Integer);
VAR
  D : PBytes;
  L, T, W, H, BPR, GX, GY : Integer;
  X0, Y0, TY, TX, TXA, TXB, SX : LongInt;
BEGIN
  if (C < 0) or (C >= NGLY) then Exit;
  if C > 0 then
  begin
    D := DotGlyph(C);
    if D <> NIL then
    begin
      L := BE16(D^, 6);  T := BE16(D^, 8);
      W := BE16(D^, 10);  H := BE16(D^, 12);
      BPR := (W + 7) DIV 8;
      X0 := DPenQ DIV 16 + L;  Y0 := DPenY - T;
      if (W > 0) and (Y0 < DS1) and (Y0 + H > DS0) then
      begin
        TXA := ((X0 + PrnXOfs) * DotH) DIV 300;
        TXB := ((X0 + W + PrnXOfs) * DotH + 299) DIV 300;
        for TY := DY0 to DY0 + DRows - 1 do
        begin
          GY := Integer(SrcY(TY) - Y0);
          if (GY >= 0) and (GY < H) then
            for TX := TXA to TXB do
            begin
              SX := SrcX(TX) - X0;
              if (SX >= 0) and (SX < W) then
                if D^[16 + GY * BPR + Integer(SX SHR 3)] AND
                   ($80 SHR (SX AND 7)) <> 0 then
                  if Ink(TX, TY, DShade) then DotSet(TX, TY);
            end;
        end;
      end;
    end;
  end;
  if DF[DFont] <> NIL then DPenQ := DPenQ + DF[DFont]^.Adv[C];
END;

{ a rectangle in 300 dpi dots: every printer dot it touches }
PROCEDURE DotRect(X, Y, W, H : LongInt; Shade : Integer);
VAR TX, TY, TX0, TX1, TY0, TY1 : LongInt;
BEGIN
  TX0 := ((X + PrnXOfs) * DotH) DIV 300;
  TX1 := ((X + W + PrnXOfs) * DotH - 1) DIV 300;
  TY0 := (Y * DotV) DIV 300;
  TY1 := ((Y + H) * DotV - 1) DIV 300;
  if TY0 < DY0 then TY0 := DY0;
  if TY1 > DY0 + DRows - 1 then TY1 := DY0 + DRows - 1;
  for TY := TY0 to TY1 do
    for TX := TX0 to TX1 do
      if Ink(TX, TY, Shade) then DotSet(TX, TY);
END;

{ an image row (75 dpi, 4 dots square) at RX, RSY: ordered dither }
PROCEDURE DotRaster(VAR G : TPrnGrey);
VAR
  TY, TX, TX0, TX1, SX : LongInt;
  V, I : Integer;
  Lin : Double;
BEGIN
  if not LinOk then
  begin
    for I := 0 to 255 do
    begin
      Lin := I / 255.0;
      if I = 0 then LinT[I] := 0
      else LinT[I] := Round(4080.0 * Exp(2.2 * Ln(Lin)));
    end;
    LinOk := True;
  end;
  if (RSY < DS1) and (RSY + 4 > DS0) then
  begin
    TX0 := ((RX + PrnXOfs) * DotH) DIV 300;
    TX1 := ((RX + 4 * LongInt(RW) + PrnXOfs) * DotH) DIV 300;
    for TY := DY0 to DY0 + DRows - 1 do
      if (SrcY(TY) >= RSY) and (SrcY(TY) < RSY + 4) then
        for TX := TX0 to TX1 do
        begin
          SX := (SrcX(TX) - RX) DIV 4;
          if (SX >= 0) and (SX < RW) then
          begin
            V := LinT[G[SX]];
            if V < (LongInt(BAYER[TY AND 7, TX AND 7]) * 4080 + 2040) DIV 64 then
              DotSet(TX, TY);
          end;
        end;
  end;
  RSY := RSY + 4;
END;

PROCEDURE PrnBandBegin(B : Integer; PageDots : LongInt);
BEGIN
  if not PrnDot then Exit;
  DPage := PageDots;
  DY0 := LongInt(B) * DRows;
  DS0 := (DY0 * 300) DIV DotV - 8;
  DS1 := ((DY0 + DRows) * 300) DIV DotV + 8;
  FillChar(DBand^, DRows * DRowB, 0);
END;

FUNCTION PrnSees(Y0, Y1 : LongInt) : Boolean;
BEGIN
  PrnSees := not PrnDot or ((Y0 < DS1) and (Y1 > DS0));
END;

{ the paper on by N/216 inch, when something is printed after it }
PROCEDURE DotFeed;
VAR N : Integer;
BEGIN
  while DFeed > 0 do
  begin
    N := DFeed;
    if N > 255 then N := 255;
    PrnStr(#27'J' + Chr(N));
    DFeed := DFeed - N;
  end;
END;

{ the band to the printer: each pass, its 8 pins a column a byte }
FUNCTION PrnBandEnd : Boolean;
VAR
  Pass, J, Sub, NSub, Last : Integer;
  X : Integer;
  B : Byte;
  Cols : PBytes;
BEGIN
  PrnBandEnd := False;
  if not PrnDot then Exit;
  GetMem(Cols, DCols);
  if DotH = 240 then NSub := 2 else NSub := 1;
  for Pass := 0 to DPasses - 1 do
  begin
    for Sub := 0 to NSub - 1 do
    begin
      Last := -1;
      for X := 0 to DCols - 1 do
      begin
        B := 0;
        if (NSub = 1) or ((X AND 1) = Sub) then
          for J := 0 to 7 do
            if DBand^[(Pass + J * DPasses) * DRowB + X SHR 3] AND
               ($80 SHR (X AND 7)) <> 0 then
              B := B OR ($80 SHR J);
        Cols^[X] := B;
        if B <> 0 then Last := X;
      end;
      if Last >= 0 then
      begin
        DotFeed;
        if DotH = 240 then PrnStr(#27'*'#3) else PrnStr(#27'*'#1);
        PrnStr(Chr((Last + 1) AND 255) + Chr((Last + 1) SHR 8));
        PrnBlock(Cols^, Last + 1);
        PrnStr(#13);
      end;
    end;
    if Pass < DPasses - 1 then DFeed := DFeed + 1
    else DFeed := DFeed + 24 - (DPasses - 1);
  end;
  FreeMem(Cols, DCols);
  PrnBandEnd := (DY0 + DRows) * 300 DIV DotV < DPage;
END;

{ ---------------------------------------------------------------
  Raster images, 150 dpi
  --------------------------------------------------------------- }
PROCEDURE PrnRasterBegin(X, Y : LongInt; W : Integer);
VAR
  I : Integer;
  V : Double;
BEGIN
  if not LinOk then
  begin
    for I := 0 to 255 do
    begin
      V := I / 255.0;
      if I = 0 then LinT[I] := 0
      else LinT[I] := Round(4080.0 * Exp(2.2 * Ln(V)));
    end;
    LinOk := True;
  end;
  if W > PRN_MAXW then W := PRN_MAXW;
  RW := W;  RRow := 0;
  if PrnDot then
  begin
    RX := X;  RSY := Y;
    Exit;
  end;
  New(EA);  New(EB);
  FillChar(EA^, SizeOf(TErrRow), 0);
  FillChar(EB^, SizeOf(TErrRow), 0);
  if PrnDot then
  begin
    RX := X;  RSY := Y;  RW := W;
    Exit;
  end;
  if PrnPS then
  begin
    RX := X + PrnXOfs;  RY := Y;
    Exit;
  end;
  PrnNum('*t', 150, 'R');           { resolution, before the start }
  PrnNum('*p', X, 'X');
  PrnNum('*p', Y, 'Y');
  PrnStr(#27'*r1A');                 { start at the cursor }
END;

PROCEDURE PrnRasterRow(VAR G : TPrnGrey);
VAR
  Bits : ARRAY[0..2 * PRN_MAXW DIV 8] OF Byte;
  T : PErrRow;
  Pass, X, XS, Dir, N, V, E, NB : Integer;
BEGIN
  if PrnDot then
  begin
    DotRaster(G);
    Exit;
  end;
  N := 2 * RW;
  NB := (N + 7) DIV 8;
  for Pass := 0 to 1 do
  begin
    FillChar(Bits, NB, 0);
    if Odd(RRow) then
    begin
      X := N - 1;  Dir := -1;
    end
    else
    begin
      X := 0;  Dir := 1;
    end;
    while (X >= 0) and (X < N) do
    begin
      XS := X SHR 1;
      V := LinT[G[XS]] + EA^[X];
      if V < 2040 then
      begin
        Bits[X SHR 3] := Bits[X SHR 3] OR ($80 SHR (X AND 7));   { black }
        E := V;
      end
      else
        E := V - 4080;
      { 7/16 ahead, 3/16 behind below, 5/16 below, 1/16 ahead below }
      EA^[X + Dir] := EA^[X + Dir] + (E * 7) DIV 16;
      EB^[X - Dir] := EB^[X - Dir] + (E * 3) DIV 16;
      EB^[X] := EB^[X] + (E * 5) DIV 16;
      EB^[X + Dir] := EB^[X + Dir] + E DIV 16;
      X := X + Dir;
    end;
    T := EA;  EA := EB;  EB := T;
    FillChar(EB^, SizeOf(TErrRow), 0);
    Inc(RRow);
    if PrnPS then
    begin
      { one row of 150 dpi pixels, 2 dots each way }
      PrnStr('gsave');
      PrnL(RX);  PrnL(RY);
      PrnStr(' translate');
      PrnL(2 * N);
      PrnStr(' 2 scale');
      PrnL(N);
      PrnStr(' 1 true [');
      PrnStr(LStr(N));
      PrnStr(' 0 0 1 0 0] <');
      PrnHex(Bits, NB);
      PrnStr('> imagemask grestore' + #10);
      RY := RY + 2;
    end
    else
    begin
      PrnNum('*b', NB, 'W');
      PrnBlock(Bits, NB);
    end;
  end;
END;

PROCEDURE PrnRasterEnd;
BEGIN
  if PrnDot then Exit;
  if not PrnPS then PrnStr(#27'*rB');
  Dispose(EA);  Dispose(EB);
END;

{ ---------------------------------------------------------------
  The job, in PCL or PostScript
  --------------------------------------------------------------- }
VAR
  PclTxtShade : Integer;           { PCL: the text's shade (PrnShade) }

PROCEDURE PrnJobBegin(Letter : Boolean);
BEGIN
  PclTxtShade := 100;              { after ESC E: solid black }
  if PrnDot then
  begin
    DotJobBegin(Letter);
    Exit;
  end;
  if PrnPS then
  begin
    if Letter then PageH := 792 else PageH := 842;
    PrnStr(#27'%-12345X@PJL ENTER LANGUAGE=POSTSCRIPT'#13#10);
    PrnStr('%!PS-Adobe-3.0'#10'%%Creator: CEGWRITE'#10);
    if Letter then PrnStr('<< /PageSize [612 792] >> setpagedevice'#10)
    else PrnStr('<< /PageSize [595 842] >> setpagedevice'#10);
    PrnStr('/m {moveto} bind def /s {show} bind def' +
           ' /g {100 div 1 exch sub setgray} bind def' + #10 +
           '/r {gsave 100 div 1 exch sub setgray rectfill grestore} bind def'#10);
    Exit;
  end;
  PrnStr(#27'%-12345X@PJL ENTER LANGUAGE=PCL'#13#10);
  PrnStr(#27'E');
  if Letter then PrnNum('&l', 2, 'A')          { Letter }
  else PrnNum('&l', 26, 'A');                  { A4 }
  PrnNum('&l', 0, 'O');             { portrait }
  PrnNum('&l', 0, 'E');             { no top margin: y = 0 at the top }
  PrnNum('&l', 0, 'L');             { no perforation skip }
  PrnNum('&u', 300, 'D');           { units: dots of 300 dpi }
END;

PROCEDURE PrnJobEnd;
BEGIN
  if PrnDot then DotJobEnd
  else if PrnPS then PrnStr('%%EOF'#10#27'%-12345X')
  else
  begin
    PrnStr(#27'E');
    PrnStr(#27'%-12345X');
  end;
END;

PROCEDURE PrnPageBegin;
BEGIN
  if PrnPS then
    PrnStr('gsave 0 ' + LStr(PageH) + ' translate 0.24 -0.24 scale 100 g'#10);
END;

PROCEDURE PrnPageEnd;
BEGIN
  if PrnDot then
  begin
    DFeed := 0;
    PrnStr(#12);
  end
  else if PrnPS then PrnStr('grestore showpage'#10)
  else PrnStr(#12);
END;

PROCEDURE PrnMoveTo(X, Y : LongInt);
BEGIN
  if PrnDot then
  begin
    DPenQ := X * 16;  DPenY := Y;
  end
  else if PrnPS then
  begin
    PrnL(X + PrnXOfs);  PrnL(Y);
    PrnStr(' m'#10);
  end
  else
  begin
    PrnNum('*p', X, 'x');
    PrnStr(LStr(Y) + 'Y');
  end;
END;

PROCEDURE PrnFont(Id : Integer);
BEGIN
  if PrnDot then DFont := Id
  else if PrnPS then PrnStr('f' + LStr(Id) + #10)
  else PrnNum('(', Id, 'X');
END;

PROCEDURE PrnText(S : STRING);
VAR
  I : Integer;
  T : STRING;
BEGIN
  if PrnDot then
  begin
    for I := 1 to Length(S) do DotChar(GlyOf[S[I]]);
    Exit;
  end;
  if not PrnPS then
  begin
    PrnStr(S);  Exit;
  end;
  T := '(';
  for I := 1 to Length(S) do
  begin
    if S[I] in ['(', ')', '\'] then T := T + '\';
    T := T + S[I];
    if Length(T) > 240 then
    begin
      PrnStr(T + ') s'#10);  T := '(';
    end;
  end;
  if T <> '(' then PrnStr(T + ') s'#10);
END;

PROCEDURE PrnRule(X, Y, W, H : LongInt; Shade : Integer);
BEGIN
  if PrnDot then DotRect(X, Y, W, H, Shade)
  else if PrnPS then
  begin
    if Shade > 100 then Shade := 100;
    PrnL(X + PrnXOfs);  PrnL(Y);  PrnL(W);  PrnL(H);  PrnL(Shade);
    PrnStr(' r'#10);
  end
  else
  begin
    PrnNum('*p', X, 'x');
    PrnStr(LStr(Y) + 'Y');
    PrnNum('*c', W, 'a');
    if Shade >= 100 then PrnStr(LStr(H) + 'b0P')
    else
    begin
      PrnStr(LStr(H) + 'b' + LStr(Shade) + 'g2P');
      { the fill set the pattern ID; grey text keeps its own (HP
        latches it at *v2T, but a printer that does not would print the
        next grey text in the fill's shade) }
      if (PclTxtShade < 100) and (PclTxtShade <> Shade) then
        PrnNum('*c', PclTxtShade, 'G');
    end;
  end;
END;

PROCEDURE PrnShade(Shade : Integer);
BEGIN
  if PrnDot then DShade := Shade
  else if PrnPS then PrnStr(LStr(Shade) + ' g'#10)
  else if Shade >= 100 then
  begin
    PrnStr(#27'*v0T');
    PclTxtShade := 100;
  end
  else
  begin
    PrnNum('*c', Shade, 'G');
    PrnStr(#27'*v2T');
    PclTxtShade := Shade;
  end;
END;

BEGIN
  PcfOpen := False;  LinOk := False;  PrnOk := False;
  PrnPS := False;  PrnXOfs := 0;  PageH := 842;
  PrnDot := False;  DotH := 120;  DotV := 216;  DShade := 100;  DFont := 1;
  for RW := 1 to MAX_FID do DF[RW] := NIL;
  FillChar(GlyOf, SizeOf(GlyOf), 255);
  for RW := 0 to NGLY - 1 do GlyOf[Chr(GlyCode(RW))] := RW;
  FillChar(DosToL1, SizeOf(DosToL1), 0);
  FillChar(L1ToDos, SizeOf(L1ToDos), 0);
  for RW := 32 to 126 do
  begin
    DosToL1[Chr(RW)] := Chr(RW);  L1ToDos[Chr(RW)] := Chr(RW);
  end;
  for RW := 0 to 31 do
  begin
    DosToL1[Chr(GLY_DOS[RW])] := Chr(GLY_X[RW]);
    L1ToDos[Chr(GLY_X[RW])] := Chr(GLY_DOS[RW]);
  end;
END.
