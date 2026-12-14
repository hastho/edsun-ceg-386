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
  HyOk     : Boolean;              { a hyphenation file is open }
  HyReads  : LongInt;
  ThOk     : Boolean;              { a thesaurus file is open }

FUNCTION SpOpen(Name : STRING; UseEms : Boolean) : Boolean;
FUNCTION SpUserOpen(Name : STRING) : Boolean;
FUNCTION SpKnown(W : STRING) : Boolean;
FUNCTION SpSuggest(W : STRING; VAR L : TSpList) : Integer;
PROCEDURE SpIgnore(W : STRING);
FUNCTION SpAdd(W : STRING) : Boolean;
FUNCTION HyOpen(Name : STRING; UseEms : Boolean) : Boolean;
FUNCTION HyBreaks(W : STRING; VAR B : STRING) : Boolean;
FUNCTION ThOpen(Name : STRING) : Boolean;
FUNCTION ThLookup(W : STRING; VAR B; Max : Word; VAR N : Word) : Boolean;
FUNCTION SpFromGeos(S : STRING) : STRING;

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

  { an open OLX1 file: .DCT (spelling) or .HYP (hyphenation) }
  TOlx = RECORD
    F        : FILE;
    LeafOfs  : LongInt;
    Leaves   : Word;
    Words    : LongInt;
    Lang     : STRING[8];
    IdxOfs   : PWords;             { leaf -> its first key in IdxKeys }
    IdxKeys  : PBytes;             { length byte + key, for each leaf }
    IdxSize  : Word;
    LC       : ARRAY[0..NLC - 1] OF PLeaf;
    LCId     : ARRAY[0..NLC - 1] OF LongInt;
    LCAge    : ARRAY[0..NLC - 1] OF LongInt;
    Clock    : LongInt;
    Ems      : Boolean;
    EH       : Word;
    EHave    : PBytes;             { a bit per leaf: in EMS }
    Reads    : LongInt;
  END;

VAR
  Dct, Hyp : TOlx;
  Memo     : PMemos;
  UB       : PBytes;               { [next u16][kind][len][bytes] }
  UUsed    : Word;
  UHead    : ARRAY[0..NUHEAD - 1] OF Word;    { $FFFF = none }
  UName    : STRING;
  OpenOnce : Boolean;

{ ---------------------------------------------------------------
  the GEOS character set of the dictionaries (Mac Roman, but for a
  few codes) and the Latin-1 of the text; case in GEOS
  --------------------------------------------------------------- }
CONST
  L1_GEOS : ARRAY[$A0..$FF] OF Byte = (
    202, 193, 162, 163, 219, 180, 0, 164, 172, 169, 187, 199, 194, 0, 168, 248,
    161, 177, 0, 0, 171, 181, 166, 225, 252, 0, 188, 200, 0, 0, 0, 192,
    203, 231, 229, 204, 128, 129, 174, 130, 233, 131, 230, 232, 237, 234, 235, 236,
    0, 132, 241, 238, 239, 205, 133, 0, 175, 244, 242, 243, 134, 223, 0, 167,
    136, 135, 137, 139, 138, 140, 190, 141, 143, 142, 144, 145, 147, 146, 148, 149,
    0, 150, 152, 151, 153, 155, 154, 214, 191, 157, 156, 158, 159, 222, 0, 216);
VAR
  ToG, FromG, GLo, GUp : ARRAY[Char] OF Char;

PROCEDURE CaseInit;
VAR
  I : Integer;
  U, L : Char;
BEGIN
  for I := 0 to 255 do
  begin
    ToG[Chr(I)] := Chr(I);  FromG[Chr(I)] := Chr(I);
    GLo[Chr(I)] := Chr(I);  GUp[Chr(I)] := Chr(I);
  end;
  for I := $A0 to $FF do
  begin
    if L1_GEOS[I] <> 0 then
    begin
      ToG[Chr(I)] := Chr(L1_GEOS[I]);  FromG[Chr(L1_GEOS[I])] := Chr(I);
    end
    else ToG[Chr(I)] := '?';
  end;
  { capitals and their small letters: A..Z, and Latin-1 C0..DE }
  for I := 0 to 62 do
  begin
    if I < 26 then U := Chr(Ord('A') + I) else U := Chr($C0 + I - 26);
    if (U <> #$D7) and (U <= #$DE) then
    begin
      L := Chr(Ord(U) + 32);
      if (ToG[U] <> '?') and (ToG[L] <> '?') then
      begin
        GLo[ToG[U]] := ToG[L];  GUp[ToG[L]] := ToG[U];
      end;
    end;
  end;
END;

FUNCTION ToGeos(S : STRING) : STRING;
VAR I : Integer;
BEGIN
  for I := 1 to Length(S) do S[I] := ToG[S[I]];
  ToGeos := S;
END;

FUNCTION SpFromGeos(S : STRING) : STRING;
VAR I : Integer;
BEGIN
  for I := 1 to Length(S) do S[I] := FromG[S[I]];
  SpFromGeos := S;
END;

FUNCTION IsUp(C : Char) : Boolean;
BEGIN
  IsUp := GLo[C] <> C;
END;

FUNCTION IsLo(C : Char) : Boolean;
BEGIN
  IsLo := GUp[C] <> C;
END;

FUNCTION Lower(S : STRING) : STRING;
VAR I : Integer;
BEGIN
  for I := 1 to Length(S) do S[I] := GLo[S[I]];
  Lower := S;
END;

FUNCTION Title(S : STRING) : STRING;
BEGIN
  S := Lower(S);
  if Length(S) > 0 then S[1] := GUp[S[1]];
  Title := S;
END;

FUNCTION HasUpper(VAR S : STRING; From : Integer) : Boolean;
VAR I : Integer;
BEGIN
  HasUpper := False;
  for I := From to Length(S) do
    if IsUp(S[I]) then
    begin
      HasUpper := True;  Exit;
    end;
END;

FUNCTION HasLower(VAR S : STRING) : Boolean;
VAR I : Integer;
BEGIN
  HasLower := False;
  for I := 1 to Length(S) do
    if IsLo(S[I]) then
    begin
      HasLower := True;  Exit;
    end;
END;

{ first letter a capital, no other capital }
FUNCTION IsTitle(VAR S : STRING) : Boolean;
BEGIN
  IsTitle := (Length(S) > 0) and IsUp(S[1]) and not HasUpper(S, 2);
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

FUNCTION ReadAt(VAR D : TOlx; Pos : LongInt; VAR B; N : Word) : Boolean;
VAR Got : Word;
BEGIN
  {$I-}
  Seek(D.F, Pos);
  if IOResult = 0 then
  begin
    BlockRead(D.F, B, N, Got);
    ReadAt := (IOResult = 0) and (Got = N);
  end
  else
    ReadAt := False;
  {$I+}
END;

FUNCTION IdxKey(VAR D : TOlx; I : Word) : TSpWord;
VAR S : TSpWord;
BEGIN
  with D do Move(IdxKeys^[IdxOfs^[I]], S, IdxKeys^[IdxOfs^[I]] + 1);
  IdxKey := S;
END;

{ the leaf that would hold K: the last whose first key is <= K }
FUNCTION FindLeaf(VAR D : TOlx; VAR K : STRING) : Integer;
VAR Lo, Hi, Mid : Integer;
BEGIN
  Lo := 0;  Hi := D.Leaves - 1;
  if (D.Leaves = 0) or (K < IdxKey(D, 0)) then
  begin
    FindLeaf := -1;  Exit;
  end;
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) DIV 2;
    if IdxKey(D, Mid) <= K then Lo := Mid else Hi := Mid - 1;
  end;
  FindLeaf := Lo;
END;

FUNCTION GetLeaf(VAR D : TOlx; I : Integer) : PLeaf;
VAR
  S, V : Integer;
  Ok : Boolean;
BEGIN
  GetLeaf := NIL;
  with D do
  begin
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
  if Ems and ((EHave^[I SHR 3] AND (1 SHL (I AND 7))) <> 0) and
     EmsMap(EH, EMS_PHYS, I DIV LEAVES_PER_PAGE) then
  begin
    Move(EmsPtr(EMS_PHYS, (I MOD LEAVES_PER_PAGE) * LEAF)^, LC[V]^, LEAF);
    Ok := True;
  end
  else
  begin
    Ok := ReadAt(D, LeafOfs + LongInt(I) * LEAF, LC[V]^, LEAF);
    Inc(Reads);
    if Ok and Ems and EmsMap(EH, EMS_PHYS, I DIV LEAVES_PER_PAGE) then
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
  end;
END;

{ K in leaf L: where its value starts and how long it is; a value of
  more than 96 bytes is in the blob area, and VP is where its 4-byte
  file position is }
FUNCTION LeafVal(L : PLeaf; VAR K : STRING; VAR VP, VN : Word) : Boolean;
VAR
  Key : TSpWord;
  P, N, R, SP, SL, VL : Word;
BEGIN
  LeafVal := False;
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
      if (Key = K) and ((VL <= 96) and (P + 4 + SL + VL <= LEAF) or
         (VL > 96) and (P + 8 + SL <= LEAF)) then
      begin
        VP := P + 4 + SL;  VN := VL;
        LeafVal := True;
      end;
      Exit;
    end;
    if VL > 96 then VL := 4;
    P := P + 4 + SL + VL;
  end;
END;

{ the leaf of D that holds K, NIL if none }
FUNCTION LeafOf(VAR D : TOlx; VAR K : STRING) : PLeaf;
VAR I : Integer;
BEGIN
  LeafOf := NIL;
  if (Length(K) = 0) or (Length(K) > SP_MAXW) then Exit;
  I := FindLeaf(D, K);
  if I >= 0 then LeafOf := GetLeaf(D, I);
END;

{ the value of K in the dictionary (1 or 2), 0 if K is not there }
FUNCTION Lookup(VAR K : STRING) : Byte;
VAR
  L : PLeaf;
  VP, VN : Word;
BEGIN
  Lookup := 0;
  Inc(SpProbes);
  L := LeafOf(Dct, K);
  if (L <> NIL) and LeafVal(L, K, VP, VN) then
    if (VN > 0) and (VN <= 96) then Lookup := L^[VP];
  SpReads := Dct.Reads;
END;

{ open an OLX1 file: the header, the index keys into the heap, four
  leaves cached in the heap, and with EMS every leaf once read }
FUNCTION OlxOpen(VAR D : TOlx; Name : STRING; Kind : Byte;
                 UseEms : Boolean) : Boolean;
VAR
  H : ARRAY[0..63] OF Byte;
  Buf : PBytes;
  I, J, N, Chunk : Word;
  Pass : Integer;
  Total : LongInt;
  Ok : Boolean;
BEGIN
  OlxOpen := False;
  D.Ems := False;  D.Reads := 0;  D.Clock := 0;
  for I := 0 to NLC - 1 do
  begin
    D.LCId[I] := -1;  D.LCAge[I] := 0;
  end;
  Assign(D.F, Name);
  {$I-}
  FileMode := 0;
  Reset(D.F, 1);
  FileMode := 2;
  {$I+}
  if IOResult <> 0 then Exit;
  if not ReadAt(D, 0, H, 64) or (H[0] <> Ord('O')) or (H[1] <> Ord('L')) or
     (H[2] <> Ord('X')) or (H[3] <> Ord('1')) or (H[4] <> Kind) or
     (H[5] <> 1) or
     (RdLong(H, 8) AND $FFFF <> 64) or
     (RdLong(H, 8) SHR 16 <> LEAF) or (RdLong(H, 20) <> 64) or
     (RdLong(H, 16) > 32000) then
  begin
    Close(D.F);  Exit;
  end;
  D.Words := RdLong(H, 12);
  D.Leaves := Word(RdLong(H, 16));
  D.LeafOfs := RdLong(H, 24);
  D.Lang := '';
  I := 36;
  while (I < 44) and (H[I] <> 0) do
  begin
    D.Lang := D.Lang + Chr(H[I]);  Inc(I);
  end;
  { the index: count the key bytes, then keep them }
  Chunk := 60;                       { entries per read }
  GetMem(Buf, Chunk * 65);
  Total := 0;  Ok := True;
  GetMem(D.IdxOfs, D.Leaves * 2);
  for Pass := 1 to 2 do
  begin
    if Pass = 2 then
    begin
      D.IdxSize := Word(Total);
      GetMem(D.IdxKeys, D.IdxSize);
      Total := 0;
    end;
    I := 0;
    while Ok and (I < D.Leaves) do
    begin
      N := D.Leaves - I;
      if N > Chunk then N := Chunk;
      Ok := ReadAt(D, 64 + LongInt(I) * 65, Buf^, N * 65);
      if Ok then
        for J := 0 to N - 1 do
        begin
          if (Buf^[J * 65] = 0) or (Buf^[J * 65] > SP_MAXW) then Ok := False
          else if Pass = 2 then
          begin
            D.IdxOfs^[I + J] := Word(Total);
            Move(Buf^[J * 65], D.IdxKeys^[Total], Buf^[J * 65] + 1);
          end;
          Total := Total + Buf^[J * 65] + 1;
        end;
      I := I + N;
    end;
    if Total > 65000 then Ok := False;
    if not Ok then
    begin
      FreeMem(Buf, Chunk * 65);
      FreeMem(D.IdxOfs, D.Leaves * 2);
      if Pass = 2 then FreeMem(D.IdxKeys, D.IdxSize);
      Close(D.F);
      Exit;
    end;
  end;
  FreeMem(Buf, Chunk * 65);
  for I := 0 to NLC - 1 do New(D.LC[I]);
  { EMS: room for every leaf, filled as they are read }
  if UseEms and EmsOk and
     EmsAlloc((D.Leaves + LEAVES_PER_PAGE - 1) DIV LEAVES_PER_PAGE, D.EH) then
  begin
    D.Ems := True;
    GetMem(D.EHave, (D.Leaves + 7) DIV 8);
    FillChar(D.EHave^, (D.Leaves + 7) DIV 8, 0);
  end;
  OlxOpen := True;
END;

FUNCTION SpOpen(Name : STRING; UseEms : Boolean) : Boolean;
VAR I : Integer;
BEGIN
  SpOpen := SpOk;
  if SpOk then Exit;                 { once per run }
  SpEms := False;
  SpReads := 0;  SpProbes := 0;  SpChecks := 0;
  if not OpenOnce then
  begin
    OpenOnce := True;
    New(Memo);
    GetMem(UB, UBUF);
    UUsed := 0;
    for I := 0 to NUHEAD - 1 do UHead[I] := $FFFF;
  end;
  FillChar(Memo^, SizeOf(TMemos), 0);
  if not OlxOpen(Dct, Name, 1, UseEms) then Exit;
  SpWords := Dct.Words;  SpLeaves := Dct.Leaves;  SpLang := Dct.Lang;
  SpEms := Dct.Ems;
  SpOk := True;
  SpOpen := True;
END;

{ ---------------------------------------------------------------
  hyphenation: the .HYP file of the same release; a word's value is
  its break positions, one byte each (a break after that many
  letters).  The last answers are kept.
  --------------------------------------------------------------- }
CONST
  NHMEMO = 32;
TYPE
  THMemo = RECORD
    W : STRING[23];
    B : STRING[11];
  END;
VAR
  HMemo : ARRAY[0..NHMEMO - 1] OF THMemo;
  HNext : Integer;

FUNCTION HyOpen(Name : STRING; UseEms : Boolean) : Boolean;
VAR I : Integer;
BEGIN
  HyOpen := HyOk;
  if HyOk then Exit;
  for I := 0 to NHMEMO - 1 do HMemo[I].W := '';
  HNext := 0;
  HyOk := OlxOpen(Hyp, Name, 3, UseEms);
  HyOpen := HyOk;
END;

{ ---------------------------------------------------------------
  thesaurus: the .THS file; a headword's value is its meanings, each
  a part of speech, a label and synonyms (read by the caller)
  --------------------------------------------------------------- }
VAR
  Ths : TOlx;

FUNCTION ThOpen(Name : STRING) : Boolean;
BEGIN
  if not ThOk then ThOk := OlxOpen(Ths, Name, 2, False);
  ThOpen := ThOk;
END;

FUNCTION ThLookup(W : STRING; VAR B; Max : Word; VAR N : Word) : Boolean;
VAR
  K : TSpWord;
  L : PLeaf;
  VP, VN : Word;
BEGIN
  ThLookup := False;
  N := 0;
  if not ThOk or (Length(W) = 0) or (Length(W) > SP_MAXW) then Exit;
  K := Lower(ToGeos(W));
  L := LeafOf(Ths, K);
  if (L = NIL) or not LeafVal(L, K, VP, VN) or (VN = 0) then Exit;
  if VN > Max then VN := Max;
  if VN <= 96 then Move(L^[VP], B, VN)
  else if not ReadAt(Ths, RdLong(L^, VP), B, VN) then Exit;
  N := VN;
  ThLookup := True;
END;

FUNCTION HyBreaks(W : STRING; VAR B : STRING) : Boolean;
VAR
  K : TSpWord;
  L : PLeaf;
  VP, VN, I : Word;
BEGIN
  B := '';
  HyBreaks := False;
  if not HyOk or (Length(W) < 4) or (Length(W) > SP_MAXW) then Exit;
  K := Lower(ToGeos(W));
  if Length(K) <= 23 then
    for I := 0 to NHMEMO - 1 do
      if HMemo[I].W = K then
      begin
        B := HMemo[I].B;
        HyBreaks := B <> '';
        Exit;
      end;
  L := LeafOf(Hyp, K);
  if (L <> NIL) and LeafVal(L, K, VP, VN) and (VN <= 96) then
  begin
    if VN > 11 then VN := 11;
    B[0] := Chr(VN);
    Move(L^[VP], B[1], VN);
  end;
  HyReads := Hyp.Reads;
  if Length(K) <= 23 then
  begin
    HMemo[HNext].W := K;  HMemo[HNext].B := B;
    HNext := (HNext + 1) MOD NHMEMO;
  end;
  HyBreaks := B <> '';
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
    S := ToGeos(S);
    if S <> '' then
      if UAdd(S, 1) then;
  end;
  Close(T);
  SpUserOpen := True;
END;

PROCEDURE SpIgnore(W : STRING);
BEGIN
  W := ToGeos(W);
  if UAdd(W, 0) then;
END;

FUNCTION SpAdd(W : STRING) : Boolean;
VAR
  T : Text;
  S : STRING;
BEGIN
  SpAdd := False;
  S := ToGeos(W);                  { the file keeps the text's Latin-1 }
  if not UAdd(S, 1) then Exit;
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
  W := ToGeos(W);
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

{ GEOS umlaut or sharp s for a typed pair, else #0 }
FUNCTION Umlaut(A, B : Char) : Char;
BEGIN
  Umlaut := #0;
  if B = 'e' then
    case A of
      'a': Umlaut := #138;
      'o': Umlaut := #154;
      'u': Umlaut := #159;
    end
  else if (A = 's') and (B = 's') then Umlaut := #167;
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
  ALPHA : STRING[31] = 'abcdefghijklmnopqrstuvwxyz'#138#154#159#167'''';   { GEOS a o u umlaut, sharp s }
  VOWELS : STRING[6] = 'aeiouy';
  { neighbouring keys, QWERTY and QWERTZ together }
  NEAR : ARRAY[0..25] OF STRING[8] = (
    'qwszy', 'vghn', 'xdfv', 'serfcx', 'wrsd', 'drtgvc', 'ftyhbvz',
    'gyujnbz', 'uokj', 'huikmn', 'jiolm', 'kop', 'njk', 'bhjm', 'ipkl',
    'ol', 'wa', 'etdf', 'awedxzy', 'ryfgz', 'yijhz', 'cfgb', 'qeas',
    'zsdcy', 'tughasx', 'asxtugh');
VAR
  B, V, K, T : TSpWord;
  I, C, N, D, Pass, LI, Leaf0, NU : Integer;
  Lf : PLeaf;
  P, R, Cnt, SP, SL, VL : Word;
  Ch : Char;
BEGIN
  SugN := 0;  SugL := @L;
  SpSuggest := 0;
  if not SpOk or (Length(W) = 0) or (Length(W) >= SP_MAXW) then Exit;
  W := ToGeos(W);
  SugCaps := IsUp(W[1]);
  B := Lower(W);
  N := Length(B);
  { the same letters in another case: London, NASA }
  V := Title(B);
  if (V <> W) and (Lookup(V) = 2) then Offer(V);
  V := B;
  for I := 1 to N do V[I] := GUp[V[I]];
  if (V <> W) and (Lookup(V) > 0) then Offer(V);
  { ae oe ue ss for an umlaut or sharp s (German typewriter spelling):
    each one alone, then all of them }
  V := B;  NU := 0;
  for I := N - 1 downto 1 do
  begin
    Ch := Umlaut(B[I], B[I + 1]);
    if Ch <> #0 then
    begin
      T := B;  Delete(T, I, 1);  T[I] := Ch;
      Probe(T);
      K := Title(T);
      if not SugCaps and (Lookup(K) = 2) then Offer(K);
      Delete(V, I, 1);  V[I] := Ch;  Inc(NU);
    end;
  end;
  if NU > 1 then
  begin
    Probe(V);
    K := Title(V);
      if not SugCaps and (Lookup(K) = 2) then Offer(K);
  end;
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
  Leaf0 := FindLeaf(Dct, B);
  if Leaf0 < 0 then Leaf0 := 0;
  for Pass := 1 to 2 do
    for LI := Leaf0 - 1 to Leaf0 + 1 do
      if (LI >= 0) and (LI < SpLeaves) and (SugN < SP_MAXSUG) then
      begin
        Lf := GetLeaf(Dct, LI);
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
  for I := 0 to SugN - 1 do L[I] := SpFromGeos(L[I]);
  SpSuggest := SugN;
END;

BEGIN
  SpOk := False;  SpEms := False;  OpenOnce := False;  UName := '';
  HyOk := False;  HyReads := 0;  ThOk := False;
  CaseInit;
END.
