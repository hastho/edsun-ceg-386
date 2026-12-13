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

  Build: part of CEGWRITE (tpc /M CEGWRITE.PAS).
===================================================================}
UNIT CEGPRN;

{$IFNDEF FPC}
  {$N+}
  {$E-}
{$ENDIF}

INTERFACE

CONST
  PRN_MAXW = 640;                  { widest raster source row }

TYPE
  TPrnAdv  = ARRAY[0..94] OF Word;
  TPrnGrey = ARRAY[0..PRN_MAXW - 1] OF Byte;

VAR
  PrnOk    : Boolean;              { no write error so far }
  PrnBytes : LongInt;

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
  if (Got <> 2) or (Id <> 'CPF1') or (NPs > MAX_PS) then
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

PROCEDURE PrnFontSend(S, Id : Integer; VAR Adv : TPrnAdv);
VAR
  H : ARRAY[0..63] OF Byte;
  D : ARRAY[0..4095] OF Byte;
  C, Got, N, K : Word;
  Q : Integer;
BEGIN
  Seek(PcfF, PHdr[S].Ofs);
  BlockRead(PcfF, H, 64, Got);
  PrnNum('*c', Id, 'D');
  PrnNum(')s', 64, 'W');
  PrnBlock(H, 64);
  for C := 0 to 94 do
  begin
    BlockRead(PcfF, N, 2, Got);
    PrnNum('*c', C + 32, 'E');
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
  New(EA);  New(EB);
  FillChar(EA^, SizeOf(TErrRow), 0);
  FillChar(EB^, SizeOf(TErrRow), 0);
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
    PrnNum('*b', NB, 'W');
    PrnBlock(Bits, NB);
  end;
END;

PROCEDURE PrnRasterEnd;
BEGIN
  PrnStr(#27'*rB');
  Dispose(EA);  Dispose(EB);
END;

BEGIN
  PcfOpen := False;  LinOk := False;  PrnOk := False;
END.
