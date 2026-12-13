{===================================================================
  CEGMD.PAS  --  CEGWRITE's document format: a Markdown subset
  (a unit of its own: TP6 gives each unit a 64 KB code segment)
  Markdown (a subset), the document format
    # / ##          heading 1 / heading 2 (headings are bold)
    paragraphs      separated by a blank line; &nbsp; alone = empty
    ``` fence       mono paragraphs without bold, italic or colour,
                    one line each
    `code`          a paragraph of code spans only is mono (mono
                    text with bold, italic or colour)
    **b** *i* ***bi***   bold, italic, both (_ and __ are read too)
    <span style="color:#aa0000">  one of the 16 VGA colours
    ![](NAME.PGM)   a greyscale image
  Read as well: setext headings (=== / ---), list items and quotes
  as plain paragraphs, links as their text, &amp; &lt; &gt; &quot;
  &nbsp; &#NN;, UTF-8 punctuation and German umlauts as ASCII.
===================================================================}
UNIT CEGMD;

INTERFACE

TYPE
  TMdText = ARRAY[0..65519] OF Char;
  PMdText = ^TMdText;
  TMdAttr = ARRAY[0..65519] OF Byte;
  PMdAttr = ^TMdAttr;
  { the program's image slots: a slot's file name; load a file into a
    free slot (the slot, or -1) }
  TMdImgName = FUNCTION(Slot : Integer) : STRING;
  TMdImgLoad = FUNCTION(Name : STRING) : Integer;

VAR
  MdPalR, MdPalG, MdPalB : ARRAY[0..15] OF Byte;   { the 16 colours }
  MdMissing : Integer;             { images that did not load }
  MdFull : Boolean;                { the text did not fit }
  MdNoMem : Boolean;               { no heap for reading }

FUNCTION IsMd(Name : STRING) : Boolean;
PROCEDURE MdWriteDoc(VAR F : FILE; Txt : PMdText; Att : PMdAttr;
                     TLen : Word; ImgName : TMdImgName);
PROCEDURE MdReadDoc(VAR F : FILE; T : PMdText; A : PMdAttr;
                    VAR Len : Word; MaxLen : Word; ImgLoad : TMdImgLoad);

IMPLEMENTATION

CONST
  CH_PARA = #13;  CH_IMG = #1;
  A_BOLD = $10;  A_ITAL = $20;
  COL_NAME : ARRAY[0..15] OF STRING[12] = (
    'Black', 'Blue', 'Green', 'Cyan', 'Red', 'Magenta', 'Brown',
    'LightGray', 'DarkGray', 'LightBlue', 'LightGreen', 'LightCyan',
    'LightRed', 'LightMagenta', 'Yellow', 'White');

CONST
  MD_PARA = 32000;                 { longest paragraph read, bytes }
  MD_PUNCT : SET OF Char = ['!'..'/', ':'..'@', '['..'`', '{'..'~'];
  HEXD : STRING[16] = '0123456789abcdef';
  CSS_N = 18;
  CSS_NAME : ARRAY[0..CSS_N - 1] OF STRING[8] = (
    'BLACK', 'WHITE', 'RED', 'GREEN', 'BLUE', 'YELLOW', 'CYAN', 'AQUA',
    'MAGENTA', 'FUCHSIA', 'GRAY', 'GREY', 'SILVER', 'MAROON', 'NAVY',
    'TEAL', 'OLIVE', 'PURPLE');
  CSS_RGB : ARRAY[0..CSS_N - 1] OF LongInt = (
    $000000, $FFFFFF, $FF0000, $008000, $0000FF, $FFFF00, $00FFFF,
    $00FFFF, $FF00FF, $FF00FF, $808080, $808080, $C0C0C0, $800000,
    $000080, $008080, $808000, $800080);

FUNCTION UpStr(S : STRING) : STRING;
VAR I : Integer;
BEGIN
  for I := 1 to Length(S) do S[I] := UpCase(S[I]);
  UpStr := S;
END;

FUNCTION HeapFree : LongInt;
BEGIN
  {$IFDEF FPC}
  HeapFree := 100000000;
  {$ELSE}
  HeapFree := MaxAvail;
  {$ENDIF}
END;

FUNCTION IsMd(Name : STRING) : Boolean;
BEGIN
  IsMd := (Length(Name) > 3) and
          (UpStr(Copy(Name, Length(Name) - 2, 3)) = '.MD');
END;

FUNCTION ColHex(C : Integer) : STRING;
  FUNCTION H2(B : Byte) : STRING;
  BEGIN
    H2 := HEXD[B SHR 4 + 1] + HEXD[B AND 15 + 1];
  END;
BEGIN
  ColHex := '#' + H2(MdPalR[C]) + H2(MdPalG[C]) + H2(MdPalB[C]);
END;

{ the VGA colour nearest to R, G, B }
FUNCTION NearCol(R, G, B : Integer) : Integer;
VAR
  I, Best : Integer;
  D, BD : LongInt;
BEGIN
  Best := 0;  BD := $7FFFFFFF;
  for I := 0 to 15 do
  begin
    D := Sqr(LongInt(R - MdPalR[I])) + Sqr(LongInt(G - MdPalG[I])) +
         Sqr(LongInt(B - MdPalB[I]));
    if D < BD then
    begin
      BD := D;  Best := I;
    end;
  end;
  NearCol := Best;
END;

{ the colour in a tag's style="color:...": #rrggbb, #rgb, one of our
  colour names or a CSS name; -1 if none }
FUNCTION TagCol(S : STRING) : Integer;
VAR
  P, I, N, R : Integer;
  V : LongInt;
  W : STRING;
BEGIN
  TagCol := -1;
  S := UpStr(S);
  P := Pos('COLOR', S);
  if P = 0 then Exit;
  P := P + 5;
  while (P <= Length(S)) and (S[P] in [' ', ':', '"', '''']) do Inc(P);
  if (P <= Length(S)) and (S[P] = '#') then
  begin
    Inc(P);  V := 0;  N := 0;
    while (P <= Length(S)) and (Pos(S[P], '0123456789ABCDEF') > 0) do
    begin
      V := V * 16 + Pos(S[P], '0123456789ABCDEF') - 1;
      Inc(P);  Inc(N);
    end;
    if N = 6 then
      TagCol := NearCol((V SHR 16) AND 255, (V SHR 8) AND 255, V AND 255)
    else if N = 3 then
      TagCol := NearCol(((V SHR 8) AND 15) * 17, ((V SHR 4) AND 15) * 17,
                        (V AND 15) * 17);
    Exit;
  end;
  W := '';
  while (P <= Length(S)) and (S[P] in ['A'..'Z']) do
  begin
    W := W + S[P];
    Inc(P);
  end;
  R := -1;
  for I := 0 to 15 do
    if UpStr(COL_NAME[I]) = W then R := I;
  if R < 0 then
    for I := 0 to CSS_N - 1 do
      if CSS_NAME[I] = W then
        R := NearCol((CSS_RGB[I] SHR 16) AND 255,
                     (CSS_RGB[I] SHR 8) AND 255, CSS_RGB[I] AND 255);
  TagCol := R;
END;

{ ---- writing ---- }
PROCEDURE MdWriteDoc(VAR F : FILE; Txt : PMdText; Att : PMdAttr;
                     TLen : Word; ImgName : TMdImgName);
VAR
  Buf : ARRAY[0..511] OF Char;
  BN : Integer;
  P, Q, X : Word;
  Cls : Integer;
  InFence, NeedBlank, Plain, Last : Boolean;

  PROCEDURE Flush;
  BEGIN
    if BN > 0 then BlockWrite(F, Buf, BN);
    BN := 0;
  END;

  PROCEDURE Ch(C : Char);
  BEGIN
    if BN >= SizeOf(Buf) then Flush;
    Buf[BN] := C;
    Inc(BN);
  END;

  PROCEDURE Str(S : STRING);
  VAR I : Integer;
  BEGIN
    for I := 1 to Length(S) do Ch(S[I]);
  END;

  PROCEDURE NL;
  BEGIN
    Ch(#13);  Ch(#10);
  END;

  { a paragraph's style: its first character's, or its end's }
  FUNCTION ParaCls(P, Q : Word) : Integer;
  VAR X : Word;
  BEGIN
    X := P;
    while (X < Q) and (Txt^[X] = CH_IMG) do Inc(X);
    if X < Q then ParaCls := Att^[X] SHR 6
    else if Q < TLen then ParaCls := Att^[Q] SHR 6
    else ParaCls := 0;
  END;

  { mono without bold, italic or colour: goes into a fence }
  FUNCTION PlainRange(P, Q : Word) : Boolean;
  VAR
    X : Word;
    R : Boolean;
  BEGIN
    R := True;
    X := P;
    while X < Q do
    begin
      if (Txt^[X] = CH_IMG) or
         ((Txt^[X] <> ' ') and (Att^[X] AND $3F <> 0)) then R := False;
      Inc(X);
    end;
    if (Q - P >= 3) and (Txt^[P] = '`') and (Txt^[P + 1] = '`') and
       (Txt^[P + 2] = '`') then R := False;
    PlainRange := R;
  END;

  FUNCTION Key(X : Word) : Byte;
  VAR K : Byte;
  BEGIN
    K := Att^[X] AND $3F;
    if (Cls = 1) or (Cls = 2) then K := K AND NOT A_BOLD;
    Key := K;
  END;

  PROCEDURE Esc(C : Char; AtStart, IsDot : Boolean);
  BEGIN
    if (C in ['\', '`', '*', '_', '[', ']', '<', '>', '&']) or IsDot or
       (AtStart and (C in ['#', '-', '+', '='])) then Ch('\');
    Ch(C);
  END;

  PROCEDURE Marks(K : Byte);
  BEGIN
    if (K AND A_BOLD <> 0) and (K AND A_ITAL <> 0) then Str('***')
    else if K AND A_BOLD <> 0 then Str('**')
    else if K AND A_ITAL <> 0 then Str('*');
  END;

  PROCEDURE Para(P, Q : Word);
  VAR
    X, E, S0, S1, Y, Dot : Word;
    K : Byte;
    Start, Mono : Boolean;
  BEGIN
    Mono := Cls = 3;
    if Cls = 1 then Str('# ') else if Cls = 2 then Str('## ');
    if (P = Q) and (Cls = 0) then Str('&nbsp;');
    Dot := $FFFF;
    X := P;
    while (X < Q) and (Txt^[X] >= '0') and (Txt^[X] <= '9') do Inc(X);
    if (X > P) and (X < Q) and ((Txt^[X] = '.') or (Txt^[X] = ')')) then
      Dot := X;
    Start := True;
    X := P;
    while X < Q do
    begin
      if Txt^[X] = CH_IMG then
      begin
        Str('![](' + ImgName(Att^[X]) + ')');
        Start := False;
        Inc(X);
      end
      else
      begin
        K := Key(X);
        E := X;
        while (E < Q) and (Txt^[E] <> CH_IMG) and (Key(E) = K) do Inc(E);
        { spaces at the ends of a run go outside its marks }
        S0 := X;
        while (S0 < E) and (Txt^[S0] = ' ') do
        begin
          if Start then Str('&nbsp;') else Ch(' ');
          Inc(S0);
        end;
        S1 := E;
        while (S1 > S0) and (Txt^[S1 - 1] = ' ') do Dec(S1);
        if S0 < S1 then
        begin
          if K AND 15 <> 0 then
            Str('<span style="color:' + ColHex(K AND 15) + '">');
          Marks(K);
          if Mono then Ch('`');
          for Y := S0 to S1 - 1 do
            if Mono then Ch(Txt^[Y])
            else Esc(Txt^[Y], Start and (Y = S0) and (K = 0), Y = Dot);
          if Mono then Ch('`');
          Marks(K);
          if K AND 15 <> 0 then Str('</span>');
          Start := False;
          for Y := S1 to E - 1 do Ch(' ');
        end;
        X := E;
      end;
    end;
    NL;
  END;

BEGIN
  BN := 0;  InFence := False;  NeedBlank := False;
  P := 0;  Last := False;
  while not Last do
  begin
    Q := P;
    while (Q < TLen) and (Txt^[Q] <> CH_PARA) do Inc(Q);
    Last := Q >= TLen;
    if not (Last and (P = Q)) then
    begin
      Cls := ParaCls(P, Q);
      Plain := (Cls = 3) and PlainRange(P, Q);
      if Plain then
      begin
        if not InFence then
        begin
          if NeedBlank then NL;
          Str('```');  NL;
          InFence := True;
        end;
        X := P;
        while X < Q do
        begin
          Ch(Txt^[X]);
          Inc(X);
        end;
        NL;
      end
      else
      begin
        if InFence then
        begin
          Str('```');  NL;
          InFence := False;
          NeedBlank := True;
        end;
        if NeedBlank then NL;
        Para(P, Q);
        NeedBlank := True;
      end;
    end;
    P := Q + 1;
  end;
  if InFence then
  begin
    Str('```');  NL;
  end;
  Flush;
END;

{ ---- reading ---- }
VAR
  Txt : PMdText;                   { the document being read }
  Att : PMdAttr;
  TLen, MAX_TEXT : Word;
  LoadImg : TMdImgLoad;

{ one paragraph's inline Markdown into the document; Cls becomes 3
  (mono) if all its text is code spans }
PROCEDURE MdInline(B : PMdText; N : Word; VAR Cls : Integer);
VAR
  I, J, K, T0, LinkB, LinkE, R : Word;
  Bold, Ital, Can0, Can1, HasLink, Cl : Boolean;
  Col : ARRAY[0..7] OF Byte;
  CN, Code, Vis, S, V : Integer;
  C, Pv, Nx : Char;
  Nm : STRING;
  U : Word;

  PROCEDURE Put(Ch : Char; IsCode : Boolean);
  VAR A : Byte;
  BEGIN
    if TLen >= MAX_TEXT - 1 then
    begin
      MdFull := True;
      Exit;
    end;
    A := (Cls SHL 6) OR Col[CN];
    if Bold or (Cls = 1) or (Cls = 2) then A := A OR A_BOLD;
    if Ital then A := A OR A_ITAL;
    Txt^[TLen] := Ch;  Att^[TLen] := A;  Inc(TLen);
    if IsCode then Inc(Code) else if Ch <> ' ' then Inc(Vis);
  END;

  PROCEDURE PutS(S : STRING);
  VAR X : Integer;
  BEGIN
    for X := 1 to Length(S) do Put(S[X], False);
  END;

  FUNCTION Copy0(A, E : Word) : STRING;     { B^[A..E-1], at most 255 }
  VAR S : STRING;
  BEGIN
    S := '';
    while (A < E) and (Length(S) < 255) do
    begin
      S := S + B^[A];
      Inc(A);
    end;
    Copy0 := S;
  END;

  FUNCTION AlNum(C : Char) : Boolean;
  BEGIN
    AlNum := C in ['0'..'9', 'A'..'Z', 'a'..'z'];
  END;

BEGIN
  T0 := TLen;
  Bold := False;  Ital := False;  HasLink := False;
  Col[0] := 0;  CN := 0;  Code := 0;  Vis := 0;
  LinkB := 0;  LinkE := 0;
  I := 0;
  while I < N do
  begin
    C := B^[I];
    if HasLink and (I = LinkB) then
    begin
      I := LinkE + 1;
      HasLink := False;
    end
    else if (C = '\') and (I + 1 < N) and (B^[I + 1] in MD_PUNCT) then
    begin
      Put(B^[I + 1], False);
      I := I + 2;
    end
    else if C = '`' then
    begin
      J := I + 1;
      while (J < N) and (B^[J] <> '`') do Inc(J);
      if J < N then
      begin
        K := I + 1;
        while K < J do
        begin
          Put(B^[K], True);
          Inc(K);
        end;
        I := J + 1;
      end
      else
      begin
        Put(C, False);
        Inc(I);
      end;
    end
    else if (C = '*') or (C = '_') then
    begin
      K := 0;
      while (I + K < N) and (B^[I + K] = C) do Inc(K);
      if I > 0 then Pv := B^[I - 1] else Pv := ' ';
      if I + K < N then Nx := B^[I + K] else Nx := ' ';
      Can1 := Pv <> ' ';
      Can0 := Nx <> ' ';
      if (C = '_') and AlNum(Pv) and AlNum(Nx) then
      begin
        Can0 := False;  Can1 := False;
      end;
      R := K;
      if Can1 then
      begin
        if Ital and (R >= 1) then
        begin
          Ital := False;  Dec(R);
        end;
        if Bold and (R >= 2) then
        begin
          Bold := False;  R := R - 2;
        end;
      end;
      if Can0 then
      begin
        if (not Bold) and (R >= 2) then
        begin
          Bold := True;  R := R - 2;
        end;
        if (not Ital) and (R >= 1) then
        begin
          Ital := True;  Dec(R);
        end;
      end;
      while R > 0 do
      begin
        Put(C, False);
        Dec(R);
      end;
      I := I + K;
    end
    else if C = '<' then
    begin
      J := I + 1;
      Cl := (J < N) and (B^[J] = '/');
      if Cl then Inc(J);
      K := J;
      while (K < N) and (B^[K] <> '>') and (K - I < 250) do Inc(K);
      if (J < N) and (UpCase(B^[J]) in ['A'..'Z']) and (K < N) and
         (B^[K] = '>') then
      begin
        Nm := UpStr(Copy0(J, K));
        if Copy(Nm, 1, 4) = 'SPAN' then
        begin
          if Cl then
          begin
            if CN > 0 then Dec(CN);
          end
          else if CN < 7 then
          begin
            S := TagCol(Nm);
            if S < 0 then S := Col[CN];
            Inc(CN);
            Col[CN] := S;
          end;
        end
        else if Copy(Nm, 1, 2) = 'BR' then Put(' ', False);
        I := K + 1;
      end
      else
      begin
        Put(C, False);
        Inc(I);
      end;
    end
    else if C = '&' then
    begin
      J := I + 1;
      while (J < N) and (B^[J] <> ';') and (J - I < 10) do Inc(J);
      Nm := '';
      if (J < N) and (B^[J] = ';') then Nm := UpStr(Copy0(I + 1, J));
      if Nm = 'NBSP' then Put(' ', False)
      else if Nm = 'AMP' then Put('&', False)
      else if Nm = 'LT' then Put('<', False)
      else if Nm = 'GT' then Put('>', False)
      else if Nm = 'QUOT' then Put('"', False)
      else if Nm = 'APOS' then Put('''', False)
      else if (Length(Nm) > 1) and (Nm[1] = '#') then
      begin
        Val(Copy(Nm, 2, 5), V, S);
        if (S = 0) and (V >= 32) and (V <= 126) then Put(Chr(V), False)
        else if (S = 0) and (V = 160) then Put(' ', False)
        else Put('?', False);
      end
      else
        Nm := '';
      if Nm = '' then
      begin
        Put('&', False);
        Inc(I);
      end
      else
        I := J + 1;
    end
    else if (C = '!') and (I + 1 < N) and (B^[I + 1] = '[') then
    begin
      J := I + 2;
      while (J < N) and (B^[J] <> ']') do Inc(J);
      K := J + 2;
      while (K < N) and (B^[K] <> ')') do Inc(K);
      if (J + 1 < N) and (B^[J + 1] = '(') and (K < N) then
      begin
        Nm := Copy0(J + 2, K);
        while (Length(Nm) > 0) and (Nm[1] = ' ') do Delete(Nm, 1, 1);
        if Pos(' ', Nm) > 0 then Nm := Copy(Nm, 1, Pos(' ', Nm) - 1);
        if (Length(Nm) > 1) and (Nm[1] = '<') then
          Nm := Copy(Nm, 2, Length(Nm) - 2);
        S := -1;
        if TLen < MAX_TEXT - 1 then S := LoadImg(Nm);
        if S >= 0 then
        begin
          Txt^[TLen] := CH_IMG;  Att^[TLen] := S;  Inc(TLen);
          Inc(Vis);
        end
        else
        begin
          Inc(MdMissing);
          PutS('[' + Nm + ']');
        end;
        I := K + 1;
      end
      else
      begin
        Put(C, False);
        Inc(I);
      end;
    end
    else if C = '[' then
    begin
      J := I + 1;
      while (J < N) and (B^[J] <> ']') do Inc(J);
      K := J + 2;
      while (K < N) and (B^[K] <> ')') do Inc(K);
      if (J + 1 < N) and (B^[J + 1] = '(') and (K < N) then
      begin
        HasLink := True;  LinkB := J;  LinkE := K;
      end
      else
        Put(C, False);
      Inc(I);
    end
    else if C >= #128 then
    begin
      { UTF-8 }
      V := Ord(C);  U := 0;
      if (V AND $E0 = $C0) and (I + 1 < N) then
      begin
        U := ((V AND $1F) SHL 6) OR (Ord(B^[I + 1]) AND $3F);
        I := I + 2;
      end
      else if (V AND $F0 = $E0) and (I + 2 < N) then
      begin
        U := ((V AND $0F) SHL 12) OR ((Ord(B^[I + 1]) AND $3F) SHL 6) OR
             (Ord(B^[I + 2]) AND $3F);
        I := I + 3;
      end
      else if V AND $F8 = $F0 then
        I := I + 4
      else
        Inc(I);
      case U of
        $A0: Put(' ', False);
        $C4: PutS('Ae');
        $D6: PutS('Oe');
        $DC: PutS('Ue');
        $DF: PutS('ss');
        $E4: PutS('ae');
        $F6: PutS('oe');
        $FC: PutS('ue');
        $E8, $E9, $EA: Put('e', False);
        $2013, $2014: Put('-', False);
        $2018, $2019: Put('''', False);
        $201C, $201D, $201E: Put('"', False);
        $2026: PutS('...');
      else
        Put('?', False);
      end;
    end
    else if C = #9 then
    begin
      Put(' ', False);
      Inc(I);
    end
    else
    begin
      if C >= ' ' then Put(C, False);
      Inc(I);
    end;
  end;
  { only code spans: a mono paragraph }
  if (Cls = 0) and (Code > 0) and (Vis = 0) then
  begin
    Cls := 3;
    J := T0;
    while J < TLen do
    begin
      if Txt^[J] <> CH_IMG then Att^[J] := (Att^[J] AND $3F) OR $C0;
      Inc(J);
    end;
  end;
END;

PROCEDURE MdReadDoc(VAR F : FILE; T : PMdText; A : PMdAttr;
                    VAR Len : Word; MaxLen : Word; ImgLoad : TMdImgLoad);
VAR
  B, PB : PMdText;
  Size : LongInt;
  Got, I, L0, L1, PN, PMax : Word;
  PCls : Integer;
  InFence : Boolean;

  PROCEDURE PAdd(C : Char);
  BEGIN
    if PN < PMax then
    begin
      PB^[PN] := C;
      Inc(PN);
    end;
  END;

  PROCEDURE EndPara(Cls : Integer);
  VAR A : Byte;
  BEGIN
    if TLen >= MAX_TEXT then
    begin
      MdFull := True;
      Exit;
    end;
    A := Cls SHL 6;
    if (Cls = 1) or (Cls = 2) then A := A OR A_BOLD;
    Txt^[TLen] := CH_PARA;  Att^[TLen] := A;  Inc(TLen);
  END;

  PROCEDURE FlushPara(Force : Boolean);
  VAR Cls : Integer;
  BEGIN
    if (PN = 0) and not Force then Exit;
    if (PN = 6) and (PB^[0] = '&') and (UpCase(PB^[1]) = 'N') and
       (PB^[5] = ';') then PN := 0;
    Cls := PCls;
    if PN > 0 then MdInline(PB, PN, Cls);
    EndPara(Cls);
    PN := 0;  PCls := 0;
  END;

  FUNCTION IsFence(S, E : Word) : Boolean;
  BEGIN
    IsFence := (E - S >= 3) and
      (((B^[S] = '`') and (B^[S + 1] = '`') and (B^[S + 2] = '`')) or
       ((B^[S] = '~') and (B^[S + 1] = '~') and (B^[S + 2] = '~')));
  END;

  { only C (and spaces), at least Min of them }
  FUNCTION AllOf(S, E : Word; C : Char; Min : Integer) : Boolean;
  VAR
    X : Word;
    N : Integer;
    R : Boolean;
  BEGIN
    R := True;  N := 0;
    X := S;
    while X < E do
    begin
      if B^[X] = C then Inc(N)
      else if B^[X] <> ' ' then R := False;
      Inc(X);
    end;
    AllOf := R and (N >= Min);
  END;

  FUNCTION IsItem(S, E : Word) : Boolean;
  VAR X : Word;
  BEGIN
    IsItem := False;
    if (E - S >= 2) and (B^[S] in ['-', '*', '+']) and (B^[S + 1] = ' ') then
      IsItem := True
    else
    begin
      X := S;
      while (X < E) and (B^[X] in ['0'..'9']) do Inc(X);
      if (X > S) and (X + 1 < E) and (B^[X] in ['.', ')']) and
         (B^[X + 1] = ' ') then IsItem := True;
    end;
  END;

  PROCEDURE DoLine(L0, L1 : Word);
  VAR
    S, X, H, E : Word;
    C : Char;
  BEGIN
    if InFence then
    begin
      if IsFence(L0, L1) then InFence := False
      else
      begin
        X := L0;
        while X < L1 do
        begin
          C := B^[X];
          if C = #9 then C := ' '
          else if (C < ' ') or (C > '~') then C := '?';
          if TLen < MAX_TEXT - 1 then
          begin
            Txt^[TLen] := C;  Att^[TLen] := $C0;  Inc(TLen);
          end
          else MdFull := True;
          Inc(X);
        end;
        EndPara(3);
      end;
      Exit;
    end;
    S := L0;
    while (S < L1) and (B^[S] = ' ') do Inc(S);
    if S >= L1 then FlushPara(False)
    else if IsFence(S, L1) then
    begin
      FlushPara(False);
      InFence := True;
    end
    else if (B^[S] = '#') and
            ((S + 1 >= L1) or (B^[S + 1] = ' ') or
             ((B^[S + 1] = '#') and
              ((S + 2 >= L1) or (B^[S + 2] in [' ', '#'])))) then
    begin
      H := 0;
      while (S + H < L1) and (B^[S + H] = '#') do Inc(H);
      FlushPara(False);
      if H = 1 then PCls := 1 else PCls := 2;
      X := S + H;
      while (X < L1) and (B^[X] = ' ') do Inc(X);
      E := L1;
      while (E > X) and (B^[E - 1] = ' ') do Dec(E);
      while X < E do
      begin
        PAdd(B^[X]);
        Inc(X);
      end;
      FlushPara(True);
    end
    else if (PN > 0) and AllOf(S, L1, '=', 1) then
    begin
      PCls := 1;
      FlushPara(True);
    end
    else if (PN > 0) and AllOf(S, L1, '-', 2) then
    begin
      PCls := 2;
      FlushPara(True);
    end
    else if (PN = 0) and (AllOf(S, L1, '-', 3) or AllOf(S, L1, '*', 3) or
                          AllOf(S, L1, '_', 3)) then
      FlushPara(True)                { a rule: an empty paragraph }
    else
    begin
      if B^[S] = '>' then
      begin
        Inc(S);
        if (S < L1) and (B^[S] = ' ') then Inc(S);
      end;
      if IsItem(S, L1) then FlushPara(False);
      if PN > 0 then PAdd(' ');
      X := S;
      while X < L1 do
      begin
        PAdd(B^[X]);
        Inc(X);
      end;
    end;
  END;

BEGIN
  Txt := T;  Att := A;  TLen := Len;  MAX_TEXT := MaxLen;  LoadImg := ImgLoad;
  MdMissing := 0;  MdFull := False;  MdNoMem := False;
  Size := FileSize(F);
  if Size > 65000 then
  begin
    Size := 65000;
    MdFull := True;
  end;
  { a paragraph is never longer than the file: keep the heap for the
    images that load while reading }
  PMax := MD_PARA;
  if Size + 16 < PMax then PMax := Word(Size) + 16;
  if HeapFree < 2 * Size + 4096 then
  begin
    MdNoMem := True;
    Exit;
  end;
  GetMem(B, Word(Size) + 1);
  GetMem(PB, PMax);
  BlockRead(F, B^, Word(Size), Got);
  PN := 0;  PCls := 0;  InFence := False;
  I := 0;
  while I < Got do
  begin
    L0 := I;
    while (I < Got) and (B^[I] <> #10) do Inc(I);
    L1 := I;
    if (L1 > L0) and (B^[L1 - 1] = #13) then Dec(L1);
    if I < Got then Inc(I);
    DoLine(L0, L1);
  end;
  FlushPara(False);
  FreeMem(PB, PMax);
  FreeMem(B, Word(Size) + 1);
  Len := TLen;
END;


END.
