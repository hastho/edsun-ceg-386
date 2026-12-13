{===================================================================
  CEGSPELL.PAS  --  spelling for CEGWRITE, from an OpenSpellGEOS
                    dictionary (.DCT, format OLX1)

  The dictionary is read where it lies, as OpenSpellGEOS does on
  PC/GEOS: a 64-byte header, a sparse index of 65-byte entries (the
  first key of each leaf) and 1 KB leaves of sorted, front-coded
  keys, each with a one-byte value: 1 = lower case (the word may also
  start with a capital or be all capitals), 2 = only as stored
  ("London", "NASA").  EN_GB.DCT: 108,778 words in 790 leaves.

    SpOpen(Name, Ems)   read the header and the index; False if the
                        file is missing or not a dictionary
    SpKnown(W)          in the dictionary, the user's words or the
                        words ignored in this session
    SpSuggest(W, L)     up to SP_MAXSUG corrections, closest first
    SpIgnore(W)         known for the rest of the session
    SpAdd(W)            known from now on: also appended to the user
                        dictionary file (SpUserOpen)

  Memory: the index keys stay in the heap (about 7 KB for EN_GB, one
  binary search per word), four leaves are cached in the heap, and
  with EMS every leaf read from disk is kept in EMS as well (50 pages
  for EN_GB), so each leaf is read from disk only once.  Recent
  answers are kept in a table of 256 words.

  Suggestions: every word one edit away (two letters swapped, one
  deleted, one changed, one inserted, or a space inserted) is looked
  up; then the leaves around the word are scanned for words two edits
  away (restricted Damerau-Levenshtein, as the GEOS library).

  Build: part of CEGWRITE (tpc /M CEGWRITE.PAS).
===================================================================}
UNIT CEGSPELL;

{$V-}                              { any string to a VAR STRING }

INTERFACE

CONST
  SP_MAXSUG = 8;
  SP_MAXW   = 64;                  { the longest key }

TYPE
  TSpWord = STRING[SP_MAXW];
  TSpList = ARRAY[0..SP_MAXSUG - 1] OF TSpWord;

VAR
  SpOk     : Boolean;              { a dictionary is open }
  SpEms    : Boolean;              { its leaves are kept in EMS }
  SpWords  : LongInt;              { records in the dictionary }
  SpLeaves : Word;
  SpLang   : STRING[8];
  SpReads, SpProbes, SpChecks : LongInt;   { statistics }

FUNCTION SpOpen(Name : STRING; UseEms : Boolean) : Boolean;
FUNCTION SpUserOpen(Name : STRING) : Boolean;
FUNCTION SpKnown(W : STRING) : Boolean;
FUNCTION SpSuggest(W : STRING; VAR L : TSpList) : Integer;
PROCEDURE SpIgnore(W : STRING);
FUNCTION SpAdd(W : STRING) : Boolean;

IMPLEMENTATION

USES CEGEMS;

CONST
  LEAF     = 1024;
  NLC      = 4;                    { leaves cached in the heap }
  NMEMO    = 256;
  MEMO_W   = 23;
  UBUF     = 8192;                 { user and ignored words }
  NUHEAD   = 64;
  EMS_PHYS = 3;                    { shared with the image rows }
  LEAVES_PER_PAGE = EMS_PAGE DIV LEAF;

TYPE
  TBytes = ARRAY[0..65519] OF Byte;
  PBytes = ^TBytes;
  TWords = ARRAY[0..32759] OF Word;
  PWords = ^TWords;
  TLeaf  = ARRAY[0..LEAF - 1] OF Byte;
  PLeaf  = ^TLeaf;
  TMemo  = RECORD
    W : STRING[MEMO_W];
    R : Byte;                      { 0 empty, 1 known, 2 unknown }
  END;
  TMemos = ARRAY[0..NMEMO - 1] OF TMemo;
  PMemos = ^TMemos;

VAR
  F        : FILE;
  LeafOfs  : LongInt;
  IdxOfs   : PWords;               { leaf -> its first key in IdxKeys }
  IdxKeys  : PBytes;               { length byte + key, for each leaf }
  IdxSize  : Word;
  LC       : ARRAY[0..NLC - 1] OF PLeaf;
  LCId     : ARRAY[0..NLC - 1] OF LongInt;
  LCAge    : ARRAY[0..NLC - 1] OF LongInt;
  Clock    : LongInt;
  EH       : Word;
  EHave    : PBytes;               { a bit per leaf: in EMS }
  Memo     : PMemos;
  UB       : PBytes;               { [next u16][kind][len][bytes] }
  UUsed    : Word;
  UHead    : ARRAY[0..NUHEAD - 1] OF Word;    { $FFFF = none }
  UName    : STRING;
  OpenOnce : Boolean;

{ ---------------------------------------------------------------
  case
  --------------------------------------------------------------- }
FUNCTION Lower(S : STRING) : STRING;
VAR I : Integer;
BEGIN
  for I := 1 to Length(S) do
    if (S[I] >= 'A') and (S[I] <= 'Z') then S[I] := Chr(Ord(S[I]) + 32);
  Lower := S;
END;

FUNCTION Title(S : STRING) : STRING;
BEGIN
  S := Lower(S);
  if (Length(S) > 0) and (S[1] >= 'a') and (S[1] <= 'z') then
    S[1] := Chr(Ord(S[1]) - 32);
  Title := S;
END;

FUNCTION HasUpper(VAR S : STRING; From : Integer) : Boolean;
VAR I : Integer;
BEGIN
  HasUpper := False;
  for I := From to Length(S) do
    if (S[I] >= 'A') and (S[I] <= 'Z') then
    begin
      HasUpper := True;  Exit;
    end;
END;

FUNCTION HasLower(VAR S : STRING) : Boolean;
VAR I : Integer;
BEGIN
  HasLower := False;
  for I := 1 to Length(S) do
    if (S[I] >= 'a') and (S[I] <= 'z') then
    begin
      HasLower := True;  Exit;
    end;
END;

{ first letter a capital, no other capital }
FUNCTION IsTitle(VAR S : STRING) : Boolean;
BEGIN
  IsTitle := (Length(S) > 0) and (S[1] >= 'A') and (S[1] <= 'Z') and
             not HasUpper(S, 2);
END;

FUNCTION IsCaps(VAR S : STRING) : Boolean;
BEGIN
  IsCaps := HasUpper(S, 1) and not HasLower(S);
END;

{ ---------------------------------------------------------------
  the dictionary file
  --------------------------------------------------------------- }
FUNCTION RdLong(VAR B; O : Word) : LongInt;
VAR T : TBytes ABSOLUTE B;
BEGIN
  RdLong := LongInt(T[O]) OR (LongInt(T[O + 1]) SHL 8) OR
            (LongInt(T[O + 2]) SHL 16) OR (LongInt(T[O + 3]) SHL 24);
END;

FUNCTION ReadAt(Pos : LongInt; VAR B; N : Word) : Boolean;
VAR Got : Word;
BEGIN
  {$I-}
  Seek(F, Pos);
  if IOResult = 0 then
  begin
    BlockRead(F, B, N, Got);
    ReadAt := (IOResult = 0) and (Got = N);
  end
  else
    ReadAt := False;
  {$I+}
END;

FUNCTION IdxKey(I : Word) : TSpWord;
VAR S : TSpWord;
BEGIN
  Move(IdxKeys^[IdxOfs^[I]], S, IdxKeys^[IdxOfs^[I]] + 1);
  IdxKey := S;
END;

{ the leaf that would hold K: the last whose first key is <= K }
FUNCTION FindLeaf(VAR K : STRING) : Integer;
VAR Lo, Hi, Mid : Integer;
BEGIN
  Lo := 0;  Hi := SpLeaves - 1;
  if (SpLeaves = 0) or (K < IdxKey(0)) then
  begin
    FindLeaf := -1;  Exit;
  end;
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) DIV 2;
    if IdxKey(Mid) <= K then Lo := Mid else Hi := Mid - 1;
  end;
  FindLeaf := Lo;
END;

FUNCTION GetLeaf(I : Integer) : PLeaf;
VAR
  S, V : Integer;
  Ok : Boolean;
BEGIN
  GetLeaf := NIL;
  Inc(Clock);
  V := 0;
  for S := 0 to NLC - 1 do
  begin
    if LCId[S] = I then
    begin
      LCAge[S] := Clock;
      GetLeaf := LC[S];
      Exit;
    end;
    if LCAge[S] < LCAge[V] then V := S;
  end;
  LCId[V] := -1;
  if SpEms and ((EHave^[I SHR 3] AND (1 SHL (I AND 7))) <> 0) and
     EmsMap(EH, EMS_PHYS, I DIV LEAVES_PER_PAGE) then
  begin
    Move(EmsPtr(EMS_PHYS, (I MOD LEAVES_PER_PAGE) * LEAF)^, LC[V]^, LEAF);
    Ok := True;
  end
  else
  begin
    Ok := ReadAt(LeafOfs + LongInt(I) * LEAF, LC[V]^, LEAF);
    Inc(SpReads);
    if Ok and SpEms and EmsMap(EH, EMS_PHYS, I DIV LEAVES_PER_PAGE) then
    begin
      Move(LC[V]^, EmsPtr(EMS_PHYS, (I MOD LEAVES_PER_PAGE) * LEAF)^, LEAF);
      EHave^[I SHR 3] := EHave^[I SHR 3] OR (1 SHL (I AND 7));
    end;
  end;
  if Ok then
  begin
    LCId[V] := I;  LCAge[V] := Clock;
    GetLeaf := LC[V];
  end;
END;

{ the value of K in leaf L, 0 if K is not there }
FUNCTION LeafFind(L : PLeaf; VAR K : STRING) : Byte;
VAR
  Key : TSpWord;
  P, N, R, SP, SL, VL : Word;
BEGIN
  LeafFind := 0;
  N := L^[2] OR (Word(L^[3]) SHL 8);
  P := 4;  Key := '';
  for R := 1 to N do
  begin
    SP := L^[P];  SL := L^[P + 1];
    VL := L^[P + 2] OR (Word(L^[P + 3]) SHL 8);
    if (SP > Length(Key)) or (SP + SL > SP_MAXW) or
       (P + 5 + SL > LEAF) then Exit;           { damaged }
    Move(L^[P + 4], Key[SP + 1], SL);
    Key[0] := Chr(SP + SL);
    if Key >= K then
    begin
      if (Key = K) and (VL > 0) then LeafFind := L^[P + 4 + SL];
      Exit;
    end;
    if VL > 96 then VL := 4;
    P := P + 4 + SL + VL;
  end;
END;

FUNCTION Lookup(VAR K : STRING) : Byte;
VAR
  I : Integer;
  L : PLeaf;
BEGIN
  Lookup := 0;
  if (Length(K) = 0) or (Length(K) > SP_MAXW) then Exit;
  Inc(SpProbes);
  I := FindLeaf(K);
  if I < 0 then Exit;
  L := GetLeaf(I);
  if L <> NIL then Lookup := LeafFind(L, K);
END;

FUNCTION SpOpen(Name : STRING; UseEms : Boolean) : Boolean;
VAR
  H : ARRAY[0..63] OF Byte;
  Buf : PBytes;
  I, J, N, Chunk : Word;
  Pass : Integer;
  Total : LongInt;
  Ok : Boolean;
BEGIN
  SpOpen := False;
  SpOk := False;  SpEms := False;
  SpReads := 0;  SpProbes := 0;  SpChecks := 0;
  if not OpenOnce then
  begin
    OpenOnce := True;
    for I := 0 to NLC - 1 do New(LC[I]);
    New(Memo);
    GetMem(UB, UBUF);
    UUsed := 0;
    for I := 0 to NUHEAD - 1 do UHead[I] := $FFFF;
  end;
  for I := 0 to NLC - 1 do
  begin
    LCId[I] := -1;  LCAge[I] := 0;
  end;
  Clock := 0;
  FillChar(Memo^, SizeOf(TMemos), 0);
  Assign(F, Name);
  {$I-}
  FileMode := 0;
  Reset(F, 1);
  FileMode := 2;
  {$I+}
  if IOResult <> 0 then Exit;
  if not ReadAt(0, H, 64) or (H[0] <> Ord('O')) or (H[1] <> Ord('L')) or
     (H[2] <> Ord('X')) or (H[3] <> Ord('1')) or (H[4] <> 1) or
     (RdLong(H, 8) AND $FFFF <> 64) or
     (RdLong(H, 8) SHR 16 <> LEAF) or (RdLong(H, 20) <> 64) or
     (RdLong(H, 16) > 32000) then
  begin
    Close(F);  Exit;
  end;
  SpWords := RdLong(H, 12);
  SpLeaves := Word(RdLong(H, 16));
  LeafOfs := RdLong(H, 24);
  SpLang := '';
  I := 36;
  while (I < 44) and (H[I] <> 0) do
  begin
    SpLang := SpLang + Chr(H[I]);  Inc(I);
  end;
  { the index: count the key bytes, then keep them }
  Chunk := 60;                       { entries per read }
  GetMem(Buf, Chunk * 65);
  Total := 0;  Ok := True;
  GetMem(IdxOfs, SpLeaves * 2);
  for Pass := 1 to 2 do
  begin
    if Pass = 2 then
    begin
      IdxSize := Word(Total);
      GetMem(IdxKeys, IdxSize);
      Total := 0;
    end;
    I := 0;
    while Ok and (I < SpLeaves) do
    begin
      N := SpLeaves - I;
      if N > Chunk then N := Chunk;
      Ok := ReadAt(64 + LongInt(I) * 65, Buf^, N * 65);
      if Ok then
        for J := 0 to N - 1 do
        begin
          if (Buf^[J * 65] = 0) or (Buf^[J * 65] > SP_MAXW) then Ok := False
          else if Pass = 2 then
          begin
            IdxOfs^[I + J] := Word(Total);
            Move(Buf^[J * 65], IdxKeys^[Total], Buf^[J * 65] + 1);
          end;
          Total := Total + Buf^[J * 65] + 1;
        end;
      I := I + N;
    end;
    if Total > 65000 then Ok := False;
    if not Ok then
    begin
      FreeMem(Buf, Chunk * 65);
      FreeMem(IdxOfs, SpLeaves * 2);
      if Pass = 2 then FreeMem(IdxKeys, IdxSize);
      Close(F);
      Exit;
    end;
  end;
  FreeMem(Buf, Chunk * 65);
  { EMS: room for every leaf, filled as they are read }
  if UseEms and EmsOk and
     EmsAlloc((SpLeaves + LEAVES_PER_PAGE - 1) DIV LEAVES_PER_PAGE, EH) then
  begin
    SpEms := True;
    GetMem(EHave, (SpLeaves + 7) DIV 8);
    FillChar(EHave^, (SpLeaves + 7) DIV 8, 0);
  end;
  SpOk := True;
  SpOpen := True;
END;

{ ---------------------------------------------------------------
  the user's words and the ignored ones
  --------------------------------------------------------------- }
FUNCTION UHash(VAR S : STRING) : Word;
VAR
  I : Integer;
  H : Word;
BEGIN
  H := 0;
  for I := 1 to Length(S) do H := (H * 31 + Ord(S[I])) AND $7FFF;
  UHash := H MOD NUHEAD;
END;

FUNCTION UFind(VAR S : STRING) : Boolean;
VAR
  P : Word;
  T : TSpWord;
BEGIN
  UFind := False;
  P := UHead[UHash(S)];
  while P <> $FFFF do
  begin
    Move(UB^[P + 3], T, UB^[P + 3] + 1);
    if T = S then
    begin
      UFind := True;  Exit;
    end;
    P := UB^[P] OR (Word(UB^[P + 1]) SHL 8);
  end;
END;

FUNCTION UAdd(VAR S : STRING; Kind : Byte) : Boolean;
VAR H : Word;
BEGIN
  UAdd := False;
  if (Length(S) = 0) or (Length(S) > SP_MAXW) then Exit;
  if UFind(S) then
  begin
    UAdd := True;  Exit;
  end;
  if UUsed + 4 + Length(S) > UBUF then Exit;
  H := UHash(S);
  UB^[UUsed] := Lo(UHead[H]);  UB^[UUsed + 1] := Hi(UHead[H]);
  UB^[UUsed + 2] := Kind;
  Move(S, UB^[UUsed + 3], Length(S) + 1);
  UHead[H] := UUsed;
  UUsed := UUsed + 4 + Length(S);
  FillChar(Memo^, SizeOf(TMemos), 0);
  UAdd := True;
END;

FUNCTION SpUserOpen(Name : STRING) : Boolean;
VAR
  T : Text;
  S : STRING;
BEGIN
  UName := Name;
  SpUserOpen := False;
  Assign(T, Name);
  {$I-}
  Reset(T);
  {$I+}
  if IOResult <> 0 then Exit;
  while not Eof(T) do
  begin
    ReadLn(T, S);
    while (Length(S) > 0) and (S[Length(S)] <= ' ') do
      Delete(S, Length(S), 1);
    if S <> '' then
      if UAdd(S, 1) then;
  end;
  Close(T);
  SpUserOpen := True;
END;

PROCEDURE SpIgnore(W : STRING);
BEGIN
  if UAdd(W, 0) then;
END;

FUNCTION SpAdd(W : STRING) : Boolean;
VAR T : Text;
BEGIN
  SpAdd := False;
  if not UAdd(W, 1) then Exit;
  if UName = '' then Exit;
  Assign(T, UName);
  {$I-}
  Append(T);
  if IOResult <> 0 then Rewrite(T);
  {$I+}
  if IOResult <> 0 then Exit;
  {$I-}
  WriteLn(T, W);
  Close(T);
  {$I+}
  SpAdd := IOResult = 0;
END;

{ ---------------------------------------------------------------
  checking
  --------------------------------------------------------------- }
FUNCTION Known(VAR W : STRING) : Boolean;
VAR T : TSpWord;
BEGIN
  Known := True;
  if (Lookup(W) > 0) or UFind(W) then Exit;
  if IsTitle(W) or IsCaps(W) then
  begin
    T := Lower(W);
    if (Lookup(T) = 1) or UFind(T) then Exit;
  end;
  if IsCaps(W) and (Length(W) > 1) then
  begin
    T := Title(W);                   { LONDON }
    if (Lookup(T) > 0) or UFind(T) then Exit;
  end;
  Known := False;
END;

FUNCTION SpKnown(W : STRING) : Boolean;
VAR
  I : Integer;
  H : Word;
  Ok : Boolean;
BEGIN
  SpKnown := True;
  if not SpOk or (Length(W) = 0) or (Length(W) > SP_MAXW) then Exit;
  Inc(SpChecks);
  H := 0;
  for I := 1 to Length(W) do H := (H * 7 + Ord(W[I])) AND $FFF;
  H := H MOD NMEMO;
  if (Length(W) <= MEMO_W) and (Memo^[H].R <> 0) and (Memo^[H].W = W) then
  begin
    SpKnown := Memo^[H].R = 1;  Exit;
  end;
  Ok := Known(W);
  SpKnown := Ok;
  if Length(W) <= MEMO_W then
  begin
    Memo^[H].W := W;
    if Ok then Memo^[H].R := 1 else Memo^[H].R := 2;
  end;
END;

{ ---------------------------------------------------------------
  suggestions
  --------------------------------------------------------------- }
VAR
  SugN : Integer;
  SugCaps : Boolean;               { the word started with a capital }
  SugL : ^TSpList;

PROCEDURE Offer(S : STRING);
VAR I : Integer;
BEGIN
  if SugN >= SP_MAXSUG then Exit;
  for I := 0 to SugN - 1 do
    if SugL^[I] = S then Exit;
  SugL^[SugN] := S;
  Inc(SugN);
END;

{ V, in lower case: is it a word, and in which form? }
PROCEDURE Probe(V : STRING);
VAR T : TSpWord;
BEGIN
  if SugN >= SP_MAXSUG then Exit;
  case Lookup(V) of
    1: if SugCaps then Offer(Title(V)) else Offer(V);
    2: Offer(V);
  else
    if UFind(V) then Offer(V)
    else if SugCaps then
    begin
      T := Title(V);
      if (Lookup(T) > 0) or UFind(T) then Offer(T);
    end;
  end;
END;

{ restricted Damerau-Levenshtein (optimal string alignment) distance
  of two lower-case words, capped at 3 }
FUNCTION Dist(VAR A, B : STRING) : Integer;
VAR
  P2, P1, C0 : ARRAY[0..SP_MAXW + 1] OF Byte;
  I, J, C, V, M : Integer;
BEGIN
  if Abs(Length(A) - Length(B)) > 2 then
  begin
    Dist := 3;  Exit;
  end;
  for J := 0 to Length(B) do P1[J] := J;
  P2 := P1;
  for I := 1 to Length(A) do
  begin
    C0[0] := I;
    M := I;
    for J := 1 to Length(B) do
    begin
      if A[I] = B[J] then C := 0 else C := 1;
      V := P1[J - 1] + C;
      if P1[J] + 1 < V then V := P1[J] + 1;
      if C0[J - 1] + 1 < V then V := C0[J - 1] + 1;
      if (I > 1) and (J > 1) and (A[I] = B[J - 1]) and (A[I - 1] = B[J]) and
         (P2[J - 2] + 1 < V) then V := P2[J - 2] + 1;
      if V > 3 then V := 3;
      C0[J] := V;
      if V < M then M := V;
    end;
    P2 := P1;  P1 := C0;
    if M >= 3 then
    begin
      Dist := 3;  Exit;
    end;
  end;
  Dist := P1[Length(B)];
END;

FUNCTION SpSuggest(W : STRING; VAR L : TSpList) : Integer;
CONST
  ALPHA : STRING[27] = 'abcdefghijklmnopqrstuvwxyz''';
  VOWELS : STRING[6] = 'aeiouy';
  { neighbouring keys, QWERTY and QWERTZ together }
  NEAR : ARRAY[0..25] OF STRING[8] = (
    'qwszy', 'vghn', 'xdfv', 'serfcx', 'wrsd', 'drtgvc', 'ftyhbvz',
    'gyujnbz', 'uokj', 'huikmn', 'jiolm', 'kop', 'njk', 'bhjm', 'ipkl',
    'ol', 'wa', 'etdf', 'awedxzy', 'ryfgz', 'yijhz', 'cfgb', 'qeas',
    'zsdcy', 'tughasx', 'asxtugh');
VAR
  B, V, K : TSpWord;
  I, C, N, D, Pass, LI, Leaf0 : Integer;
  Lf : PLeaf;
  P, R, Cnt, SP, SL, VL : Word;
  Ch : Char;
BEGIN
  SugN := 0;  SugL := @L;
  SpSuggest := 0;
  if not SpOk or (Length(W) = 0) or (Length(W) >= SP_MAXW) then Exit;
  SugCaps := (W[1] >= 'A') and (W[1] <= 'Z');
  B := Lower(W);
  N := Length(B);
  { the same letters in another case: London, NASA }
  V := Title(B);
  if (V <> W) and (Lookup(V) = 2) then Offer(V);
  V := B;
  for I := 1 to N do V[I] := UpCase(V[I]);
  if (V <> W) and (Lookup(V) > 0) then Offer(V);
  { one edit away, the usual slips first }
  for I := 1 to N - 1 do                       { two letters swapped }
    if B[I] <> B[I + 1] then
    begin
      V := B;  Ch := V[I];  V[I] := V[I + 1];  V[I + 1] := Ch;
      Probe(V);
    end;
  for I := 1 to N - 1 do                       { a letter doubled ... }
    if B[I] = B[I + 1] then
    begin
      V := B;  Delete(V, I, 1);
      Probe(V);
    end;
  for I := 1 to N do                           { ... or not doubled }
    if (I = N) or (B[I] <> B[I + 1]) then
    begin
      V := B;  Insert(B[I], V, I);
      Probe(V);
    end;
  for I := 1 to N do                           { a wrong vowel }
    if Pos(B[I], VOWELS) > 0 then
      for C := 1 to Length(VOWELS) do
        if VOWELS[C] <> B[I] then
        begin
          V := B;  V[I] := VOWELS[C];
          Probe(V);
        end;
  for I := 1 to N do                           { the key next to it }
    if (B[I] >= 'a') and (B[I] <= 'z') then
    begin
      K := NEAR[Ord(B[I]) - Ord('a')];
      for C := 1 to Length(K) do
      begin
        V := B;  V[I] := K[C];
        Probe(V);
      end;
    end;
  for I := 1 to N + 1 do                       { a letter left out }
    for C := 1 to Length(ALPHA) do
    begin
      V := B;  Insert(ALPHA[C], V, I);
      Probe(V);
    end;
  for I := 2 to N - 1 do                       { a space left out }
    if ((I >= 4) and (I <= N - 2)) or ((I = 2) and (B[1] = 'a')) then
    begin
      V := Copy(B, 1, I - 1);  K := Copy(B, I, N);
      if (Lookup(V) = 1) and (Lookup(K) = 1) then
      begin
        if SugCaps then V := Title(V);
        Offer(V + ' ' + K);
      end;
    end;
  for I := 1 to N do                           { one too many }
    if (I = 1) or (B[I] <> B[I - 1]) then
    begin
      V := B;  Delete(V, I, 1);
      Probe(V);
    end;
  for I := 1 to N do                           { any other letter }
    for C := 1 to Length(ALPHA) do
      if ALPHA[C] <> B[I] then
      begin
        V := B;  V[I] := ALPHA[C];
        Probe(V);
      end;
  { two edits away: the words around it in the dictionary }
  Leaf0 := FindLeaf(B);
  if Leaf0 < 0 then Leaf0 := 0;
  for Pass := 1 to 2 do
    for LI := Leaf0 - 1 to Leaf0 + 1 do
      if (LI >= 0) and (LI < SpLeaves) and (SugN < SP_MAXSUG) then
      begin
        Lf := GetLeaf(LI);
        if Lf <> NIL then
        begin
          Cnt := Lf^[2] OR (Word(Lf^[3]) SHL 8);
          P := 4;  K := '';  R := 0;
          while R < Cnt do
          begin
            Inc(R);
            SP := Lf^[P];  SL := Lf^[P + 1];
            VL := Lf^[P + 2] OR (Word(Lf^[P + 3]) SHL 8);
            if (SP > Length(K)) or (SP + SL > SP_MAXW) or
               (P + 5 + SL > LEAF) then
              R := Cnt                                 { damaged: stop }
            else
            begin
              Move(Lf^[P + 4], K[SP + 1], SL);
              K[0] := Chr(SP + SL);
              if VL > 0 then
              begin
                V := Lower(K);
                D := Dist(B, V);
                if D = Pass then
                  if Lf^[P + 4 + SL] = 1 then
                  begin
                    if SugCaps then Offer(Title(K)) else Offer(K);
                  end
                  else
                    Offer(K);
              end;
              if VL > 96 then VL := 4;
              P := P + 4 + SL + VL;
            end;
          end;
        end;
      end;
  SpSuggest := SugN;
END;

BEGIN
  SpOk := False;  SpEms := False;  OpenOnce := False;  UName := '';
END.
