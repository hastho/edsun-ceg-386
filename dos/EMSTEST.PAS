{===================================================================
  EMSTEST.PAS  --  checks the EMS calls CEGWRITE's document store
                   uses, one at a time, against the EMS driver

  On the 386 (MS-DOS 5 EMM386) the long-document tests read wrong
  text back from the store, while DOSBox-X's EMS passes them.  Each
  check here writes a known pattern and reads it back another way:

    1  map + write through the page frame, read with 57h (aligned)
    2  57h writes in 5003-byte pieces (across page ends), read mapped
    3  57h reads in 5003-byte pieces (across page ends)
    4  57h pieces that stay inside one page, both ways
    5  51h: grow a handle page by page while writing (as the store)
    6  51h: shrink, grow again, the kept part must stay
    7  two handles growing and shrinking in turn (as the store)
    8  the page frame mapping after 57h calls

  EMSTEST > EMSTEST.TXT; every line must say ok.
  Build: tpc EMSTEST.PAS (uses CEGEMS.PAS).
===================================================================}
PROGRAM EMSTEST;

USES CEGEMS;

CONST
  PIECE = 5003;
  NPG = 6;                           { pages per test handle }

TYPE
  TBuf = ARRAY[0..16383] OF Byte;
  PBuf = ^TBuf;

VAR
  B : PBuf;
  Bad : LongInt;

FUNCTION Pat(K : Integer; P : LongInt) : Byte;
BEGIN
  Pat := Byte(P * 7 + (P SHR 8) * 13 + (P SHR 14) * 101 + K * 31);
END;

PROCEDURE Result(N : Integer; S : STRING);
BEGIN
  Write(N, '  ', S, ': ');
  if Bad < 0 then WriteLn('ok')
  else WriteLn('BAD from byte ', Bad);
END;

PROCEDURE Note(P : LongInt);
BEGIN
  if Bad < 0 then Bad := P;
END;

{ write N bytes of pattern K from At with 57h }
FUNCTION PutPat(H : Word; K : Integer; At : LongInt; N : Word) : Boolean;
VAR I : Word;
BEGIN
  for I := 0 to N - 1 do B^[I] := Pat(K, At + I);
  PutPat := EmsCopy(True, H, At, B^, N);
END;

{ read N bytes from At with 57h, compare with pattern K }
PROCEDURE GetPat(H : Word; K : Integer; At : LongInt; N : Word);
VAR I : Word;
BEGIN
  FillChar(B^, N, 0);
  if not EmsCopy(False, H, At, B^, N) then
  begin
    Note(At);  Exit;
  end;
  for I := 0 to N - 1 do
    if B^[I] <> Pat(K, At + I) then
    begin
      Note(At + I);  Exit;
    end;
END;

{ compare logical pages 0..Pages-1 (up to Len bytes) through the frame }
PROCEDURE CheckMapped(H : Word; K : Integer; Len : LongInt);
VAR
  L : Word;
  I : Word;
  P : PBuf;
  N : LongInt;
BEGIN
  L := 0;
  while LongInt(L) * EMS_PAGE < Len do
  begin
    if not EmsMap(H, 0, L) then
    begin
      Note(LongInt(L) * EMS_PAGE);  Exit;
    end;
    P := EmsPtr(0, 0);
    N := Len - LongInt(L) * EMS_PAGE;
    if N > EMS_PAGE then N := EMS_PAGE;
    for I := 0 to Word(N) - 1 do
      if P^[I] <> Pat(K, LongInt(L) * EMS_PAGE + I) then
      begin
        Note(LongInt(L) * EMS_PAGE + I);  Exit;
      end;
    Inc(L);
  end;
END;

VAR
  H, H2, L, I, Pages, Pages2 : Word;
  At, Len, Len2 : LongInt;
  P : PBuf;
  S, Round : Integer;

BEGIN
  New(B);
  if not EmsInit then
  begin
    WriteLn('no EMS driver');  Halt(1);
  end;
  WriteLn('EMS version ', EmsVersion SHR 4, '.', EmsVersion AND 15,
          ', frame ', EmsFrame, ', free pages ', EmsFreePages);
  if not EmsAlloc(NPG, H) then
  begin
    WriteLn('cannot allocate ', NPG, ' pages');  Halt(1);
  end;
  Len := LongInt(NPG) * EMS_PAGE;

  { 1 }
  Bad := -1;
  for L := 0 to NPG - 1 do
  begin
    if not EmsMap(H, 0, L) then Note(LongInt(L) * EMS_PAGE);
    P := EmsPtr(0, 0);
    for I := 0 to EMS_PAGE - 1 do P^[I] := Pat(1, LongInt(L) * EMS_PAGE + I);
  end;
  for L := 0 to NPG - 1 do GetPat(H, 1, LongInt(L) * EMS_PAGE, EMS_PAGE);
  Result(1, 'mapped writes, 57h page reads');

  { 2 }
  Bad := -1;
  At := 0;
  while At < Len do
  begin
    I := PIECE;
    if At + I > Len then I := Word(Len - At);
    if not PutPat(H, 2, At, I) then Note(At);
    At := At + I;
  end;
  CheckMapped(H, 2, Len);
  Result(2, '57h writes across page ends, read mapped');

  { 3 }
  Bad := -1;
  At := 0;
  while At < Len do
  begin
    I := PIECE;
    if At + I > Len then I := Word(Len - At);
    GetPat(H, 2, At, I);
    At := At + I;
  end;
  Result(3, '57h reads across page ends');

  { 4 }
  Bad := -1;
  At := 0;
  while At < Len do
  begin
    I := PIECE;
    if At + I > Len then I := Word(Len - At);
    if (At MOD EMS_PAGE) + I > EMS_PAGE then I := Word(EMS_PAGE - At MOD EMS_PAGE);
    if not PutPat(H, 4, At, I) then Note(At);
    At := At + I;
  end;
  CheckMapped(H, 4, Len);
  At := 0;
  while At < Len do
  begin
    I := PIECE;
    if At + I > Len then I := Word(Len - At);
    if (At MOD EMS_PAGE) + I > EMS_PAGE then I := Word(EMS_PAGE - At MOD EMS_PAGE);
    GetPat(H, 4, At, I);
    At := At + I;
  end;
  Result(4, '57h pieces inside one page, both ways');
  EmsFree(H);

  { 5: as StPush }
  Bad := -1;
  if not EmsAlloc(1, H) then
  begin
    WriteLn('cannot allocate');  Halt(1);
  end;
  Pages := 1;  Len := 0;
  while Len < 12 * LongInt(EMS_PAGE) do
  begin
    if Len + PIECE > LongInt(Pages) * EMS_PAGE then
    begin
      Pages := Word((Len + PIECE + EMS_PAGE - 1) DIV EMS_PAGE) + 1;
      if not EmsRealloc(H, Pages) then Note(Len);
    end;
    if not PutPat(H, 5, Len, PIECE) then Note(Len);
    Len := Len + PIECE;
  end;
  CheckMapped(H, 5, Len);
  At := 0;
  while At + PIECE <= Len do
  begin
    GetPat(H, 5, At, PIECE);  At := At + PIECE;
  end;
  Result(5, '51h grow while writing');

  { 6 }
  Bad := -1;
  Len := 5 * LongInt(PIECE);
  if not EmsRealloc(H, Word(Len DIV EMS_PAGE) + 2) then Note(0);
  Pages := Word(Len DIV EMS_PAGE) + 2;
  CheckMapped(H, 5, Len);
  while Len < 10 * LongInt(EMS_PAGE) do
  begin
    if Len + PIECE > LongInt(Pages) * EMS_PAGE then
    begin
      Pages := Word((Len + PIECE + EMS_PAGE - 1) DIV EMS_PAGE) + 1;
      if not EmsRealloc(H, Pages) then Note(Len);
    end;
    if not PutPat(H, 5, Len, PIECE) then Note(Len);
    Len := Len + PIECE;
  end;
  CheckMapped(H, 5, Len);
  Result(6, '51h shrink and grow again');
  EmsFree(H);

  { 7: two stacks }
  Bad := -1;
  if not EmsAlloc(1, H) or not EmsAlloc(1, H2) then
  begin
    WriteLn('cannot allocate');  Halt(1);
  end;
  Pages := 1;  Pages2 := 1;  Len := 0;  Len2 := 0;
  for Round := 1 to 6 do
  begin
    { grow the first, shrink the second; then the other way }
    for S := 1 to 7 do
    begin
      if Len + PIECE > LongInt(Pages) * EMS_PAGE then
      begin
        Pages := Word((Len + PIECE + EMS_PAGE - 1) DIV EMS_PAGE) + 1;
        if not EmsRealloc(H, Pages) then Note(Len);
      end;
      if not PutPat(H, 7, Len, PIECE) then Note(Len);
      Len := Len + PIECE;
    end;
    Len2 := Len2 DIV 3;
    if Word((Len2 + EMS_PAGE - 1) DIV EMS_PAGE) + 1 + 1 < Pages2 then
    begin
      Pages2 := Word((Len2 + EMS_PAGE - 1) DIV EMS_PAGE) + 1;
      if not EmsRealloc(H2, Pages2) then Note(Len2);
    end;
    for S := 1 to 7 do
    begin
      if Len2 + PIECE > LongInt(Pages2) * EMS_PAGE then
      begin
        Pages2 := Word((Len2 + PIECE + EMS_PAGE - 1) DIV EMS_PAGE) + 1;
        if not EmsRealloc(H2, Pages2) then Note(Len2);
      end;
      if not PutPat(H2, 8, Len2, PIECE) then Note(Len2);
      Len2 := Len2 + PIECE;
    end;
    Len := Len DIV 2;
    if Word((Len + EMS_PAGE - 1) DIV EMS_PAGE) + 1 + 1 < Pages then
    begin
      Pages := Word((Len + EMS_PAGE - 1) DIV EMS_PAGE) + 1;
      if not EmsRealloc(H, Pages) then Note(Len);
    end;
    CheckMapped(H, 7, Len);
    CheckMapped(H2, 8, Len2);
  end;
  Result(7, 'two handles growing and shrinking in turn');

  { 8 }
  Bad := -1;
  if not EmsMap(H, 1, 0) then Note(0);
  P := EmsPtr(1, 0);
  P^[100] := $5A;
  for S := 1 to 20 do
    if not PutPat(H2, 8, 0, PIECE) then Note(1);
  if P^[100] <> $5A then Note(100);
  P^[100] := $A5;
  if not EmsMap(H, 1, 0) then Note(0);
  GetPat(H, 7, 0, 100);
  Result(8, 'page frame mapping kept by 57h');
  EmsFree(H);  EmsFree(H2);
END.
