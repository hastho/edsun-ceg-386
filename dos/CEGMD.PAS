{===================================================================
  CEGMD.PAS  --  CEGWRITE's document format: a Markdown subset
  (a unit of its own: TP6 gives each unit a 64 KB code segment)
  Markdown (a subset), the document format
    # / ##          heading 1 / heading 2 (headings are bold)
    ### .. ######   heading 3 (heading 2's size), 4..6 (bold text)
    - item / 1. item  bullet and numbered lists, two levels (indented
                    by the parent's marker width)
    > quote         a quote paragraph (> > for a second level)
    ---             a rule
    paragraphs      separated by a blank line; &nbsp; alone = empty
    ``` fence       mono paragraphs without bold, italic or colour,
                    one line each
    `code`          a paragraph of code spans only is mono (mono
                    text with bold, italic or colour)
    **b** *i* ***bi***   bold, italic, both (_ and __ are read too)
    <span style="color:#aa0000">  one of the 16 VGA colours
    <mark>          highlighted: yellow, or <mark style="background:
                    #55ff55"> green (the nearer of the two)
    ![](NAME.GIF)   an image (GIF or PGM), shown in grey
  Read as well: setext headings (=== / ---), * + and 1) items,
  links as their text, &amp; &lt; &gt; &quot;
  &nbsp; &#NN;, UTF-8 punctuation and German umlauts as ASCII.
===================================================================}
{$IFNDEF FPC}
{$O+,F+}                           { overlaid in CEGWRITE (CEGOVR.PAS) }
{$ENDIF}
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
  { reading a long document: called after a paragraph when the text
    is longer than MdSpillAt; it may move text out and make Len less }
  TMdSpill = PROCEDURE(VAR Len : Word);
  { reading: Done of Total bytes (when MdProgOn) }
  TMdProgress = PROCEDURE(Done, Total : LongInt);

CONST
  ST_U = $10;  ST_S = $20;  ST_FREE = $FF;   { style slots, see MdSty }
  ST_HL = $C0;  ST_HLSH = 6;       { the highlight: 0 none, 1 yellow, 2 green }
  HL_N = 2;
  HL_COL : ARRAY[1..HL_N] OF Byte = (14, 10);   { Yellow, LightGreen }

VAR
  MdPalR, MdPalG, MdPalB : ARRAY[0..15] OF Byte;   { the 16 colours }
  MdMissing : Integer;             { images that did not load }
  MdFull : Boolean;                { the text did not fit }
  MdNoMem : Boolean;               { no heap for reading }
  MdSpill : TMdSpill;
  MdSpillAt : Word;                { 0: no spilling }
  MdProgress : TMdProgress;
  MdProgOn : Boolean;
  { the page settings, written first as an HTML comment (only what is
    not the default): justified, page numbers (0 none, 1 bottom, 2
    right, 3 top), header text, margins (1/10 mm), paper (0 A4, 1
    Letter) }
  MdJustify : Boolean;
  MdHyph    : Boolean;              { hyphenate }
  MdGrey    : Boolean;              { colours printed as grey }
  MdNumPos, MdPaper : Integer;
  { the style slots: an attribute's low four bits pick one; each holds
    a colour (bits 0..3), underline / strikethrough and the highlight
    (bits 6, 7), ST_FREE if unused.  Reading Markdown fills them in order of use; a new
    document has the 15 plain colours. }
  MdSty : ARRAY[0..15] OF Byte;
  MdHeader : STRING[60];
  MdMargin : ARRAY[0..3] OF Integer;
  MdTabs : Integer;                { tab stops, 1/10 mm }

FUNCTION IsMd(Name : STRING) : Boolean;
PROCEDURE MdWriteDoc(VAR F : FILE; Txt : PMdText; Att : PMdAttr;
                     TLen : Word; ImgName : TMdImgName);
{ the same in parts of whole paragraphs (each part but the last ends
  with a paragraph mark), First and Final as the parts come }
PROCEDURE MdWritePart(VAR F : FILE; Txt : PMdText; Att : PMdAttr;
                      TLen : Word; ImgName : TMdImgName;
                      First, Final : Boolean);
PROCEDURE MdReadDoc(VAR F : FILE; T : PMdText; A : PMdAttr;
                    VAR Len : Word; MaxLen : Word; ImgLoad : TMdImgLoad);
PROCEDURE MdStyReset;
FUNCTION MdSlot(Col, Dec : Byte) : Integer;


IMPLEMENTATION

USES CEGPRN;                       { GlyOf: the letters there are glyphs for }

CONST
  CH_PARA = #13;  CH_IMG = #1;  CH_FMT = #2;
  F_BULLET = 1;  F_NUM = 2;  F_QUOTE = 3;  F_RULE = 4;
  F_H3 = 5;  F_H4 = 6;  F_H5 = 7;  F_H6 = 8;  F_TABLE = 9;
  F_KIND = $0F;  F_LVL = $10;
  CH_TAB = #9;
  A_BOLD = $10;  A_ITAL = $20;
  COL_NAME : ARRAY[0..15] OF STRING[12] = (
    'Black', 'Blue', 'Green', 'Cyan', 'Red', 'Magenta', 'Brown',
    'LightGray', 'DarkGray', 'LightBlue', 'LightGreen', 'LightCyan',
    'LightRed', 'LightMagenta', 'Yellow', 'White');

CONST
  MD_PARA = 32000;                 { longest paragraph read, bytes }
  MD_BUF  = 16384;                 { the file is read in pieces }
  MD_PUNCT : SET OF Char = ['!'..'/', ':'..'@', '['..'`', '{'..'~'];
  HEXD : STRING[16] = '0123456789abcdef';
  CSS_N = 19;
  CSS_NAME : ARRAY[0..CSS_N - 1] OF STRING[8] = (
    'BLACK', 'WHITE', 'RED', 'GREEN', 'BLUE', 'YELLOW', 'CYAN', 'AQUA',
    'MAGENTA', 'FUCHSIA', 'GRAY', 'GREY', 'SILVER', 'MAROON', 'NAVY',
    'TEAL', 'OLIVE', 'PURPLE', 'LIME');
  CSS_RGB : ARRAY[0..CSS_N - 1] OF LongInt = (
    $000000, $FFFFFF, $FF0000, $008000, $0000FF, $FFFF00, $00FFFF,
    $00FFFF, $FF00FF, $FF00FF, $808080, $808080, $C0C0C0, $800000,
    $000080, $008080, $808000, $800080, $00FF00);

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

FUNCTION IntStr(V : LongInt) : STRING;
VAR S : STRING;
BEGIN
  Str(V, S);
  IntStr := S;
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

{ the highlight of a <mark> tag: its style's background, the nearer
  of the highlight colours; yellow without one }
FUNCTION TagHl(S : STRING) : Byte;
VAR
  P, C, I, R : Integer;
  D, BD : LongInt;
BEGIN
  TagHl := 1;
  S := UpStr(S);
  P := Pos('BACKGROUND', S);
  if P = 0 then Exit;
  S := Copy(S, P + 10, 255);
  if Copy(S, 1, 6) = '-COLOR' then Delete(S, 1, 6);
  C := TagCol('COLOR' + S);
  if C < 0 then Exit;
  R := 1;  BD := $7FFFFFFF;
  for I := 1 to HL_N do
  begin
    D := Sqr(LongInt(MdPalR[C]) - MdPalR[HL_COL[I]]) +
         Sqr(LongInt(MdPalG[C]) - MdPalG[HL_COL[I]]) +
         Sqr(LongInt(MdPalB[C]) - MdPalB[HL_COL[I]]);
    if D < BD then
    begin
      BD := D;  R := I;
    end;
  end;
  TagHl := R;
END;

{ ---- writing ---- }
{ the writer's state between parts }
VAR
  Buf : ARRAY[0..511] OF Char;
  BN : Integer;
  InFence, NeedBlank : Boolean;
  NumCnt : ARRAY[0..1] OF Integer;   { numbered items so far, per level }
  NumW0 : Integer;                   { marker width of the last item }
  PrevItem : Boolean;                { the last paragraph was an item }
  TabRows : Integer;                 { rows written of the table going on }
  PrevFmt : Byte;                    { its format }

CONST
  MD_MARGIN0 : ARRAY[0..3] OF Integer = (183, 183, 200, 200);
  NUM_NAME : ARRAY[1..3] OF STRING[6] = ('bottom', 'right', 'top');

{ the 15 plain colours in slots 0..14 }
PROCEDURE MdStyReset;
VAR I : Integer;
BEGIN
  for I := 0 to 14 do MdSty[I] := I;
  MdSty[15] := ST_FREE;
END;

{ the slot holding colour Col with decoration Dec (underline,
  strikethrough, highlight), or a free one made so; -1 when all are
  taken }
FUNCTION MdSlot(Col, Dec : Byte) : Integer;
VAR
  I, F : Integer;
  V : Byte;
BEGIN
  V := (Col AND 15) OR (Dec AND (ST_U OR ST_S OR ST_HL));
  F := -1;
  for I := 15 downto 0 do
    if MdSty[I] = V then F := I + 16;
  if F >= 16 then MdSlot := F - 16
  else
  begin
    for I := 15 downto 0 do
      if MdSty[I] = ST_FREE then F := I;
    if F >= 0 then MdSty[F] := V;
    MdSlot := F;
  end;
END;

{ 1/10 mm as text: 183 -> 18.3 }
FUNCTION Tenth(V : Integer) : STRING;
BEGIN
  if V MOD 10 = 0 then Tenth := IntStr(V DIV 10)
  else Tenth := IntStr(V DIV 10) + '.' + IntStr(V MOD 10);
END;

{ the settings that are not the defaults, for the comment line }
FUNCTION Settings : STRING;
VAR
  S : STRING;
  I : Integer;
  M : Boolean;

  PROCEDURE Add(T : STRING);
  BEGIN
    if S <> '' then S := S + '; ';
    S := S + T;
  END;

BEGIN
  S := '';
  if MdJustify then Add('justify');
  if MdHyph then Add('hyphenate');
  if MdGrey then Add('greys');
  if (MdNumPos >= 1) and (MdNumPos <= 3) then Add('numbers=' + NUM_NAME[MdNumPos]);
  if MdHeader <> '' then Add('header=' + MdHeader);
  M := False;
  for I := 0 to 3 do if MdMargin[I] <> MD_MARGIN0[I] then M := True;
  if M then
    Add('margins=' + Tenth(MdMargin[0]) + ',' + Tenth(MdMargin[1]) + ',' +
        Tenth(MdMargin[2]) + ',' + Tenth(MdMargin[3]));
  if MdPaper = 1 then Add('paper=letter');
  if MdTabs <> 127 then Add('tabs=' + Tenth(MdTabs));
  Settings := S;
END;

{ read the settings from a comment's text }
PROCEDURE ReadSettings(S : STRING);
VAR
  P, I, K, V, D : Integer;
  T, Key, Val : STRING;
BEGIN
  P := Pos('cegwrite:', S);
  if P = 0 then Exit;
  S := Copy(S, P + 9, 255);
  P := Pos('-->', S);
  if P > 0 then S := Copy(S, 1, P - 1);
  S := S + ';';
  while S <> '' do
  begin
    P := Pos(';', S);
    T := Copy(S, 1, P - 1);
    Delete(S, 1, P);
    while (T <> '') and (T[1] = ' ') do Delete(T, 1, 1);
    while (T <> '') and (T[Length(T)] = ' ') do Delete(T, Length(T), 1);
    P := Pos('=', T);
    if P > 0 then
    begin
      Key := Copy(T, 1, P - 1);  Val := Copy(T, P + 1, 255);
    end
    else
    begin
      Key := T;  Val := '';
    end;
    if Key = 'justify' then MdJustify := True
    else if Key = 'hyphenate' then MdHyph := True
    else if Key = 'greys' then MdGrey := True
    else if Key = 'header' then MdHeader := Copy(Val, 1, 60)
    else if Key = 'paper' then
    begin
      if UpStr(Val) = 'LETTER' then MdPaper := 1;
    end
    else if Key = 'numbers' then
    begin
      for I := 1 to 3 do if Val = NUM_NAME[I] then MdNumPos := I;
    end
    else if Key = 'tabs' then
    begin
      V := 0;  D := -1;
      for K := 1 to Length(Val) do
        if Val[K] in ['0'..'9'] then
        begin
          if D < 1 then V := V * 10 + Ord(Val[K]) - 48;
          if D >= 0 then Inc(D);
        end
        else if Val[K] = '.' then D := 0;
      if D <= 0 then V := V * 10;
      if (V >= 20) and (V <= 1000) then MdTabs := V;
    end
    else if Key = 'margins' then
    begin
      { four numbers in mm, one decimal }
      Val := Val + ',';
      for I := 0 to 3 do
      begin
        P := Pos(',', Val);
        if P > 0 then
        begin
          T := Copy(Val, 1, P - 1);  Delete(Val, 1, P);
          V := 0;  D := -1;
          for K := 1 to Length(T) do
            if T[K] in ['0'..'9'] then
            begin
              if D < 1 then V := V * 10 + Ord(T[K]) - 48;
              if D >= 0 then Inc(D);
            end
            else if T[K] = '.' then D := 0;
          if D <= 0 then V := V * 10;
          if (V >= 0) and (V <= 1000) then MdMargin[I] := V;
        end;
      end;
    end;
  end;
END;

PROCEDURE MdWritePart(VAR F : FILE; Txt : PMdText; Att : PMdAttr;
                      TLen : Word; ImgName : TMdImgName;
                      First, Final : Boolean);
VAR
  P, P1, Q, X : Word;
  Cls : Integer;
  Plain, Last : Boolean;
  Fmt : Byte;
  S : STRING;

  PROCEDURE Flush;
  BEGIN
    if BN > 0 then BlockWrite(F, Buf, BN);
    BN := 0;
  END;

  PROCEDURE Ch0(C : Char);
  BEGIN
    if BN >= SizeOf(Buf) then Flush;
    Buf[BN] := C;
    Inc(BN);
  END;

  { a character; a Latin-1 letter as UTF-8 }
  PROCEDURE Ch(C : Char);
  BEGIN
    if C < #128 then Ch0(C)
    else
    begin
      Ch0(Chr($C0 OR (Ord(C) SHR 6)));
      Ch0(Chr($80 OR (Ord(C) AND $3F)));
    end;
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

  { a run's style: bold and italic, and the slot's colour and
    decoration above them }
  FUNCTION Key(X : Word) : Word;
  VAR K : Word;
  BEGIN
    K := Att^[X] AND $30;
    if (Cls = 1) or (Cls = 2) or (Fmt AND F_KIND in [F_H4..F_H6]) then
      K := K AND NOT A_BOLD;
    if MdSty[Att^[X] AND 15] <> ST_FREE then
      K := K OR (Word(MdSty[Att^[X] AND 15]) SHL 8);
    Key := K;
  END;

  PROCEDURE Esc(C : Char; AtStart, IsDot : Boolean);
  BEGIN
    if C = CH_TAB then Str('&#9;')
    else
    begin
      if (C in ['\', '`', '*', '_', '[', ']', '<', '>', '&', '~', '|']) or
         IsDot or (AtStart and (C in ['#', '-', '+', '='])) then Ch('\');
      Ch(C);
    end;
  END;

  PROCEDURE Marks(K : Byte);
  BEGIN
    if (K AND A_BOLD <> 0) and (K AND A_ITAL <> 0) then Str('***')
    else if K AND A_BOLD <> 0 then Str('**')
    else if K AND A_ITAL <> 0 then Str('*');
  END;

  { a paragraph's format code: list marker, quote, heading level }
  PROCEDURE Prefix;
  VAR
    L, I : Integer;
    S : STRING[12];
  BEGIN
    L := 0;
    if Fmt AND F_LVL <> 0 then L := 1;
    case Fmt AND F_KIND of
      F_BULLET, F_NUM:
        begin
          if L = 1 then
          begin
            for I := 1 to NumW0 do Ch(' ');
          end
          else
            NumCnt[1] := 0;
          if Fmt AND F_KIND = F_NUM then
          begin
            Inc(NumCnt[L]);
            Str(IntStr(NumCnt[L]) + '. ');
            if L = 0 then NumW0 := Length(IntStr(NumCnt[L])) + 2;
          end
          else
          begin
            NumCnt[L] := 0;
            Str('- ');
            if L = 0 then NumW0 := 2;
          end;
        end;
      F_QUOTE:
        if L = 1 then Str('> > ') else Str('> ');
      F_TABLE: Str('| ');
      F_H3..F_H6:
        begin
          S := '###';
          for I := F_H3 + 1 to Fmt AND F_KIND do S := S + '#';
          Str(S + ' ');
        end;
    end;
  END;

  PROCEDURE Para(P, Q : Word);
  VAR
    X, E, S0, S1, Y, Dot : Word;
    K : Word;
    Start, Mono : Boolean;
    HlOpen : Byte;

    { the highlight H from here: <mark> outside the other tags, so it
      goes on across changes of style }
    PROCEDURE Mark(H : Byte);
    BEGIN
      if H = HlOpen then Exit;
      if HlOpen <> 0 then Str('</mark>');
      case H of
        1: Str('<mark>');
        2: Str('<mark style="background:' + ColHex(HL_COL[2]) + '">');
      end;
      HlOpen := H;
    END;

  BEGIN
    Mono := Cls = 3;
    HlOpen := 0;
    Prefix;
    if Fmt AND F_KIND in [F_H3..F_H6] then
    else if Cls = 1 then Str('# ') else if Cls = 2 then Str('## ');
    if (P = Q) and ((Cls = 0) or (Fmt <> 0)) then Str('&nbsp;');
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
        Mark(0);
        Str('![](' + ImgName(Att^[X]) + ')');
        Start := False;
        Inc(X);
      end
      else if (Txt^[X] = CH_TAB) and (Fmt AND F_KIND = F_TABLE) then
      begin
        Mark(0);
        Str(' | ');
        Start := True;
        Inc(X);
      end
      else
      begin
        K := Key(X);
        E := X;
        while (E < Q) and (Txt^[E] <> CH_IMG) and (Key(E) = K) and
              not ((Txt^[E] = CH_TAB) and (Fmt AND F_KIND = F_TABLE)) do Inc(E);
        { spaces at the ends of a run go outside its marks (a
          highlight's, too, where it starts or ends) }
        if (K SHR (8 + ST_HLSH)) AND 3 <> HlOpen then Mark(0);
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
          Mark((K SHR (8 + ST_HLSH)) AND 3);
          if (K SHR 8) AND 15 <> 0 then
            Str('<span style="color:' + ColHex((K SHR 8) AND 15) + '">');
          if K AND (ST_U SHL 8) <> 0 then Str('<u>');
          if K AND (ST_S SHL 8) <> 0 then Str('~~');
          Marks(Lo(K));
          if Mono then Ch('`');
          for Y := S0 to S1 - 1 do
            if Mono then Ch(Txt^[Y])
            else Esc(Txt^[Y], Start and (Y = S0) and (K = 0), Y = Dot);
          if Mono then Ch('`');
          Marks(Lo(K));
          if K AND (ST_S SHL 8) <> 0 then Str('~~');
          if K AND (ST_U SHL 8) <> 0 then Str('</u>');
          if (K SHR 8) AND 15 <> 0 then Str('</span>');
          Start := False;
          for Y := S1 to E - 1 do Ch(' ');
        end;
        X := E;
      end;
    end;
    Mark(0);
    if Fmt AND F_KIND = F_TABLE then Str(' |');
    NL;
  END;

BEGIN
  if First then
  begin
    BN := 0;  InFence := False;  NeedBlank := False;
    NumCnt[0] := 0;  NumCnt[1] := 0;  NumW0 := 2;
    PrevItem := False;  PrevFmt := 0;  TabRows := 0;
    S := Settings;
    if S <> '' then
    begin
      Str('<!-- cegwrite: ' + S + ' -->');  NL;
      NeedBlank := True;
    end;
  end;
  P := 0;  Last := False;
  while not Last do
  begin
    Q := P;
    while (Q < TLen) and (Txt^[Q] <> CH_PARA) do Inc(Q);
    Last := Q >= TLen;
    if not (Last and (P = Q)) then
    begin
      Fmt := 0;  P1 := P;
      if (P < Q) and (Txt^[P] = CH_FMT) then
      begin
        Fmt := Att^[P];  P1 := P + 1;
      end;
      { numbering runs on over items and their deeper items only }
      if not (Fmt AND F_KIND in [F_BULLET, F_NUM]) then
      begin
        NumCnt[0] := 0;  NumCnt[1] := 0;
      end;
      Cls := ParaCls(P1, Q);
      Plain := (Cls = 3) and (Fmt = 0) and PlainRange(P, Q);
      if Plain then
      begin
        PrevItem := False;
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
          PrevItem := False;
        end;
        { a list is tight: no blank line between its items; a table
          has none between its rows }
        if (Fmt AND F_KIND = F_TABLE) and (TabRows > 0) then
        else if NeedBlank and not (PrevItem and
             (Fmt AND F_KIND in [F_BULLET, F_NUM]) and
             ((Fmt AND F_LVL <> 0) or (PrevFmt AND F_LVL <> 0) or
              (Fmt AND F_KIND = PrevFmt AND F_KIND))) then NL;
        PrevItem := Fmt AND F_KIND in [F_BULLET, F_NUM];
        if PrevItem and (Fmt AND F_LVL = 0) then PrevFmt := Fmt
        else if not PrevItem then PrevFmt := 0;
        if Fmt AND F_KIND = F_RULE then
        begin
          Str('---');  NL;
          if P1 < Q then
          begin
            NL;  Fmt := 0;
            Para(P1, Q);
          end;
        end
        else
          Para(P1, Q);
        if Fmt AND F_KIND = F_TABLE then
        begin
          if TabRows = 0 then
          begin
            { GFM: the first row is the header, then its underline }
            Str('|');
            for X := P1 to Q do
              if (X = Q) or (Txt^[X] = CH_TAB) then Str(' --- |');
            NL;
          end;
          Inc(TabRows);
        end
        else
          TabRows := 0;
        NeedBlank := True;
      end;
    end;
    P := Q + 1;
  end;
  if Final and InFence then
  begin
    Str('```');  NL;
  end;
  Flush;
END;

PROCEDURE MdWriteDoc(VAR F : FILE; Txt : PMdText; Att : PMdAttr;
                     TLen : Word; ImgName : TMdImgName);
BEGIN
  MdWritePart(F, Txt, Att, TLen, ImgName, True, True);
END;

{ ---- reading ---- }
VAR
  MdHeadBold : Boolean;            { a heading 4..6: its text is bold }
  Txt : PMdText;                   { the document being read }
  Att : PMdAttr;
  TLen, MAX_TEXT : Word;
  LoadImg : TMdImgLoad;

{ one paragraph's inline Markdown into the document; Cls becomes 3
  (mono) if all its text is code spans }
PROCEDURE MdInline(B : PMdText; N : Word; VAR Cls : Integer);
VAR
  I, J, K, T0, LinkB, LinkE, R : Word;
  Bold, Ital, Can0, Can1, HasLink, Cl, Und, Stk : Boolean;
  Hl : Byte;
  Col : ARRAY[0..7] OF Byte;
  CN, Code, Vis, S, V : Integer;
  C, Pv, Nx : Char;
  Nm : STRING;
  U : Word;

  PROCEDURE Put(Ch : Char; IsCode : Boolean);
  VAR
    A, D : Byte;
    Sl : Integer;
  BEGIN
    if TLen >= MAX_TEXT - 1 then
    begin
      MdFull := True;
      Exit;
    end;
    D := 0;
    if Und then D := ST_U;
    if Stk then D := D OR ST_S;
    D := D OR (Hl SHL ST_HLSH);
    Sl := MdSlot(Col[CN], D);
    if Sl < 0 then Sl := MdSlot(Col[CN], 0);
    if Sl < 0 then Sl := 0;
    A := (Cls SHL 6) OR Sl;
    if Bold or MdHeadBold or (Cls = 1) or (Cls = 2) then A := A OR A_BOLD;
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
  Und := False;  Stk := False;  Hl := 0;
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
    else if (C = '~') and (I + 1 < N) and (B^[I + 1] = '~') then
    begin
      Stk := not Stk;              { ~~strikethrough~~ }
      I := I + 2;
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
        else if (Nm = 'MARK') or (Copy(Nm, 1, 5) = 'MARK ') then
        begin
          if Cl then Hl := 0 else Hl := TagHl(Nm);
        end
        else if Copy(Nm, 1, 2) = 'BR' then Put(' ', False)
        else if (Nm = 'U') or (Nm = 'INS') then Und := not Cl
        else if (Nm = 'S') or (Nm = 'DEL') or (Nm = 'STRIKE') then Stk := not Cl;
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
        if (S = 0) and (V >= 32) and (V <= 255) and (GlyOf[Chr(V)] <> 255) then
          Put(Chr(V), False)
        else if (S = 0) and (V = 160) then Put(' ', False)
        else if (S = 0) and (V = 9) then Put(CH_TAB, False)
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
      if (U >= $A1) and (U <= $FF) and (GlyOf[Chr(U)] <> 255) then
        Put(Chr(U), False)               { a Latin-1 letter with a glyph }
      else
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
    else if C = #11 then
    begin
      Put(CH_TAB, False);          { a table's cell border }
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
  Got, I, L0, L1, PN, PMax, BMax, Have : Word;
  PCls : Integer;
  PFmt : Byte;                     { the paragraph's format code, or 0 }
  InFence, Eof0, Done : Boolean;

  PROCEDURE PAdd(C : Char);
  BEGIN
    if PN < PMax then
    begin
      PB^[PN] := C;
      Inc(PN);
    end
    else MdFull := True;           { a paragraph longer than PB }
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
    if (Cls = 1) or (Cls = 2) or MdHeadBold then A := A OR A_BOLD;
    Txt^[TLen] := CH_PARA;  Att^[TLen] := A;  Inc(TLen);
    if (MdSpillAt > 0) and (TLen > MdSpillAt) then MdSpill(TLen);
  END;

  PROCEDURE FlushPara(Force : Boolean);
  VAR Cls : Integer;
  BEGIN
    if (PN = 0) and not Force and (PFmt = 0) then Exit;
    if (PN = 6) and (PB^[0] = '&') and (UpCase(PB^[1]) = 'N') and
       (PB^[5] = ';') then PN := 0;
    Cls := PCls;
    MdHeadBold := PFmt AND F_KIND in [F_H4..F_H6];
    if PFmt <> 0 then
      if TLen < MAX_TEXT - 1 then
      begin
        Txt^[TLen] := CH_FMT;  Att^[TLen] := PFmt;  Inc(TLen);
      end
      else
        MdFull := True;
    if PN > 0 then MdInline(PB, PN, Cls);
    EndPara(Cls);
    MdHeadBold := False;
    PN := 0;  PCls := 0;  PFmt := 0;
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
    QL : Integer;
    Cm : STRING;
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
          if (C >= #$C2) and (C <= #$C3) and (X + 1 < L1) then
          begin
            { UTF-8 for a Latin-1 letter }
            C := Chr(((Ord(C) AND 3) SHL 6) OR (Ord(B^[X + 1]) AND $3F));
            Inc(X);
          end
          else if C >= #128 then
          begin
            while (X + 1 < L1) and (B^[X + 1] >= #$80) and (B^[X + 1] < #$C0) do
              Inc(X);
            C := '?';
          end;
          if C = #9 then C := ' '
          else if GlyOf[C] = 255 then C := '?';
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
    if (PN = 0) and (L1 - S >= 4) and (B^[S] = '<') and (B^[S + 1] = '!') and
       (B^[S + 2] = '-') and (B^[S + 3] = '-') then
    begin
      { a comment line: ours holds the page settings }
      Cm := '';
      X := S;
      while (X < L1) and (Length(Cm) < 255) do
      begin
        Cm := Cm + B^[X];
        Inc(X);
      end;
      ReadSettings(Cm);
    end
    else if S >= L1 then FlushPara(False)
    else if B^[S] = '|' then
    begin
      { a table row: its cells joined by tabs; |---|---| under the
        header is left out }
      FlushPara(False);
      X := S;
      while (X < L1) and (B^[X] in ['|', '-', ':', ' ']) do Inc(X);
      if X < L1 then
      begin
        PFmt := F_TABLE;
        X := S + 1;
        E := L1;
        while (E > X) and (B^[E - 1] = ' ') do Dec(E);
        if (E > X) and (B^[E - 1] = '|') and not
           ((E - 2 >= X) and (B^[E - 2] = '\')) then Dec(E);
        while X < E do
        begin
          while (X < E) and (B^[X] = ' ') do Inc(X);
          H := X;
          while (H < E) and not ((B^[H] = '|') and (B^[H - 1] <> '\')) do Inc(H);
          QL := H;
          while (QL > X) and (B^[QL - 1] = ' ') do Dec(QL);
          while X < QL do
          begin
            PAdd(B^[X]);
            Inc(X);
          end;
          X := H;
          if X < E then
          begin
            PAdd(#11);                 { MdInline makes it a tab }
            Inc(X);
          end;
        end;
        FlushPara(True);
      end;
    end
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
      if H = 1 then PCls := 1
      else if H <= 3 then PCls := 2
      else PCls := 0;
      if H > 6 then H := 6;
      if H >= 3 then PFmt := F_H3 + H - 3;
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
    begin
      PFmt := F_RULE;                { a rule }
      FlushPara(True);
    end
    else
    begin
      QL := 0;
      while (S < L1) and (B^[S] = '>') and (QL < 2) do
      begin
        Inc(S);  Inc(QL);
        if (S < L1) and (B^[S] = ' ') then Inc(S);
      end;
      if (QL > 0) and (S >= L1) then
        FlushPara(False)             { an empty quote line ends one }
      else
      begin
        if IsItem(S, L1) then
        begin
          FlushPara(False);
          H := S - L0;                 { its indent }
          if B^[S] in ['-', '*', '+'] then
          begin
            PFmt := F_BULLET;  S := S + 2;
          end
          else
          begin
            PFmt := F_NUM;
            while B^[S] in ['0'..'9'] do Inc(S);
            S := S + 2;
          end;
          if H >= 2 then PFmt := PFmt OR F_LVL;    { indented }
          while (S < L1) and (B^[S] = ' ') do Inc(S);
        end
        else if (QL > 0) and (PN = 0) then
        begin
          PFmt := F_QUOTE;
          if QL > 1 then PFmt := PFmt OR F_LVL;
        end;
        if PN > 0 then PAdd(' ');
        X := S;
        while X < L1 do
        begin
          PAdd(B^[X]);
          Inc(X);
        end;
      end;
    end;
  END;

BEGIN
  Txt := T;  Att := A;  TLen := Len;  MAX_TEXT := MaxLen;  LoadImg := ImgLoad;
  MdMissing := 0;  MdFull := False;  MdNoMem := False;
  Size := FileSize(F);
  { the file is read in pieces of BMax bytes; a paragraph is never
    longer than the file: keep the heap for the images that load
    while reading }
  BMax := MD_BUF;
  if Size + 16 < BMax then BMax := Word(Size) + 16;
  PMax := MD_PARA;
  if Size + 16 < PMax then PMax := Word(Size) + 16;
  { short of heap (a 386 with drivers loaded): smaller pieces, and a
    paragraph buffer as large as what is left allows }
  if HeapFree < LongInt(BMax) + PMax + 4096 then
  begin
    if BMax > 4096 then BMax := 4096;
    if HeapFree < LongInt(BMax) + 4096 + 4096 then
    begin
      MdNoMem := True;
      Exit;
    end;
  end;
  GetMem(B, BMax);
  if HeapFree - 4096 < PMax then PMax := Word(HeapFree - 4096);
  GetMem(PB, PMax);
  PN := 0;  PCls := 0;  PFmt := 0;  InFence := False;  MdHeadBold := False;
  for I := 1 to 15 do MdSty[I] := ST_FREE;
  MdSty[0] := 0;
  MdJustify := False;  MdHyph := False;  MdGrey := False;  MdNumPos := 0;  MdPaper := 0;  MdHeader := '';
  for I := 0 to 3 do MdMargin[I] := MD_MARGIN0[I];
  MdTabs := 127;
  Have := 0;  Eof0 := False;
  repeat
    if not Eof0 then
    begin
      BlockRead(F, B^[Have], BMax - Have, Got);
      if Got < BMax - Have then Eof0 := True;
      if MdProgOn then MdProgress(FilePos(F), Size);
      Have := Have + Got;
    end;
    I := 0;
    Done := False;
    while not Done do
    begin
      L0 := I;
      while (I < Have) and (B^[I] <> #10) do Inc(I);
      if (I < Have) or Eof0 or (L0 = 0) then
      begin
        { a whole line (or the last one, or one longer than B) }
        L1 := I;
        if (L1 > L0) and (B^[L1 - 1] = #13) then Dec(L1);
        if I < Have then Inc(I);
        if (L1 > L0) or (I > L0) then DoLine(L0, L1);
        Done := I >= Have;
      end
      else
      begin
        I := L0;  Done := True;    { an unfinished line: read more }
      end;
    end;
    { the unfinished line to the front }
    if I < Have then Move(B^[I], B^[0], Have - I);
    Have := Have - I;
  until Eof0 and (Have = 0);
  FlushPara(False);
  FreeMem(PB, PMax);
  FreeMem(B, BMax);
  Len := TLen;
END;


BEGIN
  MdSpillAt := 0;  MdProgOn := False;
  MdStyReset;
END.
