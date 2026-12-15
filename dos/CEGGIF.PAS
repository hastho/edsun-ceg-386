{===================================================================
  CEGGIF.PAS  --  CEGWRITE's GIF reader (GIF87a and GIF89a)
  Reads the first image of a GIF row by row as grey (0..255) for
  CEGWDOC's image loader: palette colours become their luminance,
  the transparent colour white (the page).  The LZW tables take
  16.6 KB of heap while a file is open.  An interlaced GIF is
  unpacked first into a temporary file (TEMP, or the current
  directory: width x height bytes), so that the rows come in order.
  Overlaid in CEGWRITE (CEGOVR.PAS): called once per image row from
  resident code, it stays in the overlay buffer while an image loads.
===================================================================}
{$IFNDEF FPC}
{$O+,F+}                           { overlaid in CEGWRITE (CEGOVR.PAS) }
{$ENDIF}
UNIT CEGGIF;

INTERFACE

{ open Name and read up to the first image: its width and height;
  False with GifErr set when it is not a GIF or cannot be read }
FUNCTION GifOpen(Name : STRING; VAR W, H : Word) : Boolean;
{ the next row, W bytes of grey (a damaged file ends in white) }
PROCEDURE GifRow(VAR Row);
PROCEDURE GifClose;

VAR GifErr : STRING;

IMPLEMENTATION

USES {$IFNDEF FPC} Dos, {$ENDIF} CEGWBASE;

CONST
  NONE = $FFFF;

TYPE
  TLzw = RECORD
    Prefix : ARRAY[0..4095] OF Word;
    Suffix : ARRAY[0..4095] OF Byte;
    Stack  : ARRAY[0..4096] OF Byte;
    Inp    : ARRAY[0..255] OF Byte;  { a sub-block and the next length }
  END;
  PLzw = ^TLzw;
  TBytes = ARRAY[0..65519] OF Byte;
  PBytes = ^TBytes;

VAR
  F, T : FILE;
  FOpen, TOpen : Boolean;
  TName : STRING;
  Z : PLzw;
  Grey : ARRAY[0..255] OF Byte;
  GW, GH : Word;
  { the code reader }
  InN, InP : Word;                   { bytes in Inp, the next one }
  NextLen : Word;                    { the next sub-block's length }
  Ended : Boolean;                   { end code, or the data ran out }
  BitBuf : LongInt;
  NBits : Integer;
  MinSize, CodeSize : Integer;
  ClearC, EndC, Avail, OldC, CodeMask : Word;
  First : Byte;
  StkN : Word;                         { bytes on Z^.Stack }

FUNCTION GetByte(VAR B : Byte) : Boolean;
VAR L, Got : Word;
BEGIN
  GetByte := False;
  if InP >= InN then
  begin
    if NextLen = 0 then Exit;
    L := NextLen;
    { the sub-block and the length byte of the one after it }
    BlockRead(F, Z^.Inp, L + 1, Got);
    if Got > L then NextLen := Z^.Inp[L]
    else
    begin
      NextLen := 0;
      L := Got;
    end;
    InN := L;  InP := 0;
    if L = 0 then Exit;
  end;
  B := Z^.Inp[InP];
  Inc(InP);
  GetByte := True;
END;

FUNCTION GetCode : Word;
VAR B : Byte;
BEGIN
  while NBits < CodeSize do
  begin
    if not GetByte(B) then
    begin
      GetCode := EndC;
      Exit;
    end;
    BitBuf := BitBuf OR (LongInt(B) SHL NBits);
    Inc(NBits, 8);
  end;
  GetCode := Word(BitBuf) AND CodeMask;
  BitBuf := BitBuf SHR CodeSize;
  Dec(NBits, CodeSize);
END;

PROCEDURE ResetCodes;
BEGIN
  CodeSize := MinSize + 1;
  CodeMask := (1 SHL CodeSize) - 1;
  Avail := ClearC + 2;
  OldC := NONE;
END;

{ decode N pixels as grey }
PROCEDURE Decode(VAR Row : TBytes; N : Word);
VAR X, C, Code : Word;
BEGIN
  X := 0;
  while X < N do
  begin
    if StkN > 0 then
    begin
      Dec(StkN);
      Row[X] := Grey[Z^.Stack[StkN]];
      Inc(X);
    end
    else if Ended then
    begin
      Row[X] := 255;
      Inc(X);
    end
    else
    begin
      C := GetCode;
      if C = ClearC then ResetCodes
      else if C = EndC then Ended := True
      else if OldC = NONE then
      begin
        if C > ClearC then Ended := True
        else
        begin
          Z^.Stack[0] := C;  StkN := 1;
          First := C;  OldC := C;
        end;
      end
      else if C > Avail then Ended := True
      else
      begin
        Code := C;
        if C = Avail then
        begin
          Z^.Stack[0] := First;  StkN := 1;
          C := OldC;
        end;
        while C > EndC do
        begin
          Z^.Stack[StkN] := Z^.Suffix[C];  Inc(StkN);
          C := Z^.Prefix[C];
        end;
        First := C;
        Z^.Stack[StkN] := First;  Inc(StkN);
        if Avail < 4096 then
        begin
          Z^.Prefix[Avail] := OldC;
          Z^.Suffix[Avail] := First;
          Inc(Avail);
          if (Avail AND CodeMask = 0) and (CodeSize < 12) then
          begin
            Inc(CodeSize);
            CodeMask := (1 SHL CodeSize) - 1;
          end;
        end;
        OldC := Code;
      end;
    end;
  end;
END;

PROCEDURE GifClose;
BEGIN
  if Z <> NIL then FreeMem(Z, SizeOf(TLzw));
  Z := NIL;
  if FOpen then Close(F);
  FOpen := False;
  if TOpen then
  begin
    Close(T);
    {$I-}
    Erase(T);
    {$I+}
    if IOResult <> 0 then;
  end;
  TOpen := False;
END;

FUNCTION GifOpen(Name : STRING; VAR W, H : Word) : Boolean;
VAR
  B : ARRAY[0..12] OF Byte;
  Pal : ARRAY[0..767] OF Byte;
  Got, I, N, Y, Pass, Step : Word;
  Transp : Integer;
  Inter : Boolean;
  Buf : PBytes;

  FUNCTION Rd(VAR D; Len : Word) : Boolean;
  BEGIN
    BlockRead(F, D, Len, Got);
    Rd := Got = Len;
  END;

  { a colour table of 2^(Bits+1) entries as grey }
  FUNCTION Table(Bits : Byte) : Boolean;
  VAR J, K : Word;
  BEGIN
    K := 2 SHL (Bits AND 7);
    Table := Rd(Pal, K * 3);
    for J := 0 to K - 1 do
      Grey[J] := (Word(Pal[J * 3]) * 77 + Word(Pal[J * 3 + 1]) * 150 +
                  Word(Pal[J * 3 + 2]) * 29) SHR 8;
  END;

  { skip an extension's sub-blocks }
  FUNCTION Skip : Boolean;
  BEGIN
    Skip := False;
    repeat
      if not Rd(B, 1) then Exit;
      if B[0] > 0 then
        if not Rd(Pal, B[0]) then Exit;
    until B[0] = 0;
    Skip := True;
  END;

  FUNCTION Fail(E : STRING) : Boolean;
  BEGIN
    GifErr := Name + E;
    GifClose;
    Fail := False;
  END;

BEGIN
  GifOpen := False;
  Z := NIL;  FOpen := False;  TOpen := False;
  Assign(F, Name);
  {$I-}
  Reset(F, 1);
  {$I+}
  if IOResult <> 0 then
  begin
    GifErr := 'Cannot open ' + Name;
    Exit;
  end;
  FOpen := True;
  if not Rd(B, 13) or (B[0] <> Ord('G')) or (B[1] <> Ord('I')) or
     (B[2] <> Ord('F')) then
  begin
    GifOpen := Fail(' is not a GIF');
    Exit;
  end;
  for I := 0 to 255 do Grey[I] := I;
  if B[10] AND $80 <> 0 then
    if not Table(B[10]) then
    begin
      GifOpen := Fail(': damaged GIF');
      Exit;
    end;
  Transp := -1;
  { extensions up to the first image }
  repeat
    if not Rd(B, 1) or (B[0] = $3B) then
    begin
      GifOpen := Fail(' holds no image');
      Exit;
    end;
    if B[0] = $21 then
    begin
      if not Rd(B, 1) then B[0] := 0;
      if B[0] = $F9 then
      begin
        { graphic control: the transparent colour }
        if Rd(B, 5) and (B[0] = 4) then
        begin
          if B[1] AND 1 <> 0 then Transp := B[4];
          B[0] := 0;
          if not Skip then B[0] := 1;
        end
        else B[0] := 1;
      end
      else if Skip then B[0] := 0
      else B[0] := 1;
      if B[0] <> 0 then
      begin
        GifOpen := Fail(': damaged GIF');
        Exit;
      end;
      B[0] := $21;
    end
    else if B[0] <> $2C then
    begin
      GifOpen := Fail(': damaged GIF');
      Exit;
    end;
  until B[0] = $2C;
  if not Rd(B, 9) then
  begin
    GifOpen := Fail(': damaged GIF');
    Exit;
  end;
  GW := B[4] + Word(B[5]) SHL 8;
  GH := B[6] + Word(B[7]) SHL 8;
  Inter := B[8] AND $40 <> 0;
  if B[8] AND $80 <> 0 then
    if not Table(B[8]) then
    begin
      GifOpen := Fail(': damaged GIF');
      Exit;
    end;
  if Transp >= 0 then Grey[Transp] := 255;
  if not Rd(B, 2) or (B[0] < 2) or (B[0] > 11) or (GW = 0) or (GH = 0) or
     (GW > 65520) then
  begin
    GifOpen := Fail(': damaged GIF');
    Exit;
  end;
  MinSize := B[0];
  NextLen := B[1];
  if not HeapFor(SizeOf(TLzw)) then
  begin
    GifOpen := Fail(': too large for memory');
    Exit;
  end;
  GetMem(Z, SizeOf(TLzw));
  ClearC := 1 SHL MinSize;
  EndC := ClearC + 1;
  ResetCodes;
  for I := 0 to ClearC - 1 do Z^.Suffix[I] := I;
  InN := 0;  InP := 0;  Ended := False;
  BitBuf := 0;  NBits := 0;  StkN := 0;  First := 0;
  if Inter then
  begin
    { rows 0, 8, 16 .. then 4, 12 .. then 2, 6 .. then 1, 3 ..: put
      each where it belongs in a temporary file, read that in order }
    {$IFDEF FPC}
    TName := 'CEGWGIF.TMP';
    {$ELSE}
    TName := GetEnv('TEMP');
    if (TName <> '') and (TName[Length(TName)] <> '\') then
      TName := TName + '\';
    TName := TName + 'CEGWGIF.TMP';
    {$ENDIF}
    if not HeapFor(GW) then
    begin
      GifOpen := Fail(': too large for memory');
      Exit;
    end;
    Assign(T, TName);
    {$I-}
    Rewrite(T, 1);
    {$I+}
    if IOResult <> 0 then
    begin
      GifOpen := Fail(': cannot write ' + TName);
      Exit;
    end;
    TOpen := True;
    GetMem(Buf, GW);
    N := 0;
    for Pass := 0 to 3 do
    begin
      if Pass = 0 then Y := 0 else Y := 8 SHR Pass;
      if Pass = 0 then Step := 8 else Step := 16 SHR Pass;
      while Y < GH do
      begin
        Decode(Buf^, GW);
        Seek(T, LongInt(Y) * GW);
        BlockWrite(T, Buf^, GW, Got);
        if Got <> GW then N := 1;
        Inc(Y, Step);
      end;
      Progress('Unpacking ' + Name, Pass + 1, 4);
    end;
    FreeMem(Buf, GW);
    FreeMem(Z, SizeOf(TLzw));
    Z := NIL;
    Close(F);
    FOpen := False;
    if N <> 0 then
    begin
      GifOpen := Fail(': no room for ' + TName);
      Exit;
    end;
    Reset(T, 1);
  end;
  W := GW;  H := GH;
  GifOpen := True;
END;

PROCEDURE GifRow(VAR Row);
VAR Got : Word;
BEGIN
  if TOpen then
  begin
    BlockRead(T, Row, GW, Got);
    if Got < GW then FillChar(TBytes(Row)[Got], GW - Got, 255);
  end
  else Decode(TBytes(Row), GW);
END;

BEGIN
  Z := NIL;
  FOpen := False;
  TOpen := False;
END.
