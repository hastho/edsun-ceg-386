{===================================================================
  CEGWDOC.PAS -- CEGWRITE's document: layout, the window, editing, files

  Line layout and pagination, the document window with its segments
  in EMS, positions and the cursor, the words for spelling, drawing
  lines, editing, images and loading and saving.
===================================================================}
UNIT CEGWDOC;

{$I CEGWDEF.INC}

INTERFACE

USES
  {$IFDEF FRONTLINUX}
  ptccrt, ptcgraph,
  {$ELSE}
  Crt, Dos,
  {$ENDIF}
  CEGVID, CEGMD, CEGEMS, CEGPRN, CEGSPELL, CEGSTORE, CEGWBASE, CEGGIF;


FUNCTION LayoutLine(P : Word; VAR L : TLine) : Boolean;
PROCEDURE MarkDirty(A, B : Integer);
PROCEDURE MarkDirtyToEnd(A : Integer);
PROCEDURE Paginate(A, Fresh : Integer);
PROCEDURE LayoutAll;
FUNCTION LineOf(P : LongInt) : Integer;
PROCEDURE Relayout(CS, CEOld : Word; Delta : Integer);
FUNCTION RealLines : Integer;
FUNCTION DocLen : LongInt;
FUNCTION ParaLine(I : Integer) : Boolean;
FUNCTION SegBytes(VAR G : TSeg) : LongInt;
FUNCTION RoomFor(VAR G : TSeg) : Boolean;
PROCEDURE WinReset;
FUNCTION SegOut(S : Integer; A, B : Word; LA, LB : Integer; VAR G : TSeg) : Boolean;
PROCEDURE ShiftIdx(K : Integer);
PROCEDURE ClipIdx;
FUNCTION PushHead(Lim : Integer) : Boolean;
FUNCTION PushTail(Lim : Integer) : Boolean;
FUNCTION PullHead : Boolean;
FUNCTION PullTail : Boolean;
PROCEDURE WinBalance;
PROCEDURE WinSpill(VAR Len : Word);
FUNCTION LineEndPos(I : Integer) : Word;
FUNCTION PenAt(I : Integer; P : Word) : Integer;
FUNCTION PosAtX(I, X : Integer) : Word;
FUNCTION HasSel : Boolean;
PROCEDURE SelRange(VAR A, B : Word);
PROCEDURE UpdateTypeAttr;
FUNCTION IsWC(C : Char) : Boolean;
FUNCTION BadWord(VAR A, B : Word) : Boolean;
PROCEDURE FindBad(VAR L : TLine);
PROCEDURE Beep;
PROCEDURE CheckTyped(E : Word);
FUNCTION ImgRow(S, Y : Integer) : Pointer;
PROCEDURE RenderImageLine(I, Y, Rows : Integer);
PROCEDURE RenderLine(I, Y, Avail : Integer);
FUNCTION KeyTag(S : STRING) : STRING;
PROCEDURE DrawStatus;
FUNCTION FirstY : Integer;
FUNCTION ViewDelta(A, B : Integer) : LongInt;
PROCEDURE Redraw;
FUNCTION MaxTop : Integer;
PROCEDURE EnsureVisible;
PROCEDURE WinSeek(A : LongInt);
FUNCTION SegAt(S, J : Integer) : LongInt;
FUNCTION MaxSegLen : Word;
FUNCTION PartBufs(VAR TB : PTextBuf; VAR AB : PAttBuf; VAR ML : Word) : Boolean;
FUNCTION DocParts : Integer;
PROCEDURE DocPart(K : Integer; T : PTextBuf; A : PAttBuf; VAR PT : PTextBuf; VAR PA : PAttBuf; VAR N : Word);
FUNCTION InsertAt(P : Word; VAR S; VAR A; N : Word) : Boolean;
PROCEDURE DeleteAt(P, N : Word);
PROCEDURE DeleteSel;
PROCEDURE TypeChar(C : Char; A : Byte);
PROCEDURE SetAttrs(A, B : Word; Mask, Value : Byte);
FUNCTION ParaStart(P : Word) : Word;
FUNCTION ParaEnd(P : Word) : Word;
PROCEDURE SetStyle(Cls : Byte);
PROCEDURE ToggleBits(Bit : Byte);
PROCEDURE NextColour;
PROCEDURE NextMark;
PROCEDURE CopySel;
PROCEDURE Paste;
FUNCTION ImgInUse(S : Integer) : Boolean;
PROCEDURE FreeImg(S : Integer);
FUNCTION LoadImage(Name : STRING; S : Integer) : Boolean;
FUNCTION FreeSlot : Integer;
PROCEDURE InsertImage(Name : STRING);
FUNCTION IsCGW(Name : STRING) : Boolean;
FUNCTION MdImageName(S : Integer) : STRING;
FUNCTION MdLoadImage(Name : STRING) : Integer;
PROCEDURE NewDoc;
FUNCTION SaveDoc(Name : STRING) : Boolean;
FUNCTION LoadDoc(Name : STRING) : Boolean;
PROCEDURE UndoClear;
PROCEDURE UndoStart;
FUNCTION UndoAdd(Kind : Byte; P : Word; N, Bytes : Word) : Boolean;
PROCEDURE UndoIns(P, N : Word);
PROCEDURE UndoDel(P, N : Word);
PROCEDURE UndoAtt(P, N : Word);
FUNCTION UndoUsesImg(Slot : Integer) : Boolean;
PROCEDURE UndoLast;
FUNCTION ParaHead(P : Word) : Word;
FUNCTION FmtAt(PS : Word) : Byte;
FUNCTION FmtIndent(F : Byte) : Integer;
FUNCTION DocCh(X : LongInt; VAR A : Byte) : Char;
FUNCTION ItemNum(PS : Word) : Integer;
PROCEDURE CovPix(R, X, C : Integer; Rows : Integer);
PROCEDURE CovDisc(CX, CY, RD, Rows : Integer);
FUNCTION LineAttr(VAR L : TLine) : Byte;
PROCEDURE PutDeco(I, Rows : Integer; Screen : Boolean);
PROCEDURE CleanCodes(A, B : Word);
PROCEDURE SetCodeAttr(P : Word; V : Byte);
PROCEDURE SetParaFmt(PS : Word; F : Byte);
FUNCTION ParaRange(VAR A, B : Word) : Boolean;
PROCEDURE CycleFmt(Quote : Boolean);
FUNCTION ItemLevel(Deeper : Boolean) : Boolean;
PROCEDURE InsertRule;
FUNCTION HeadLevel(PS : Word) : Integer;
PROCEDURE SetHeading(Level : Integer);
PROCEDURE StyleKey(Cls : Integer);
FUNCTION HasCode(A, B : Word) : Boolean;
PROCEDURE SetPage;
PROCEDURE Reflow;
PROCEDURE MdSettingsIn;
PROCEDURE MdSettingsOut;
FUNCTION StyCol(A : Byte) : Byte;
FUNCTION StyDec(A : Byte) : Byte;
FUNCTION StyHl(A : Byte) : Byte;
PROCEDURE DecoPos(Pp, K : Integer; VAR T, H : Integer);
FUNCTION LastVis(VAR L : TLine) : Word;
PROCEDURE DecoCov(A : Byte; X0, X1, Base, Rows : Integer);
PROCEDURE ToggleDeco(Bit : Byte);
PROCEDURE DrawReveal;
PROCEDURE ToggleReveal;
FUNCTION TabNext(Rel : LongInt; Tw : Word) : LongInt;
FUNCTION TableHead(VAR L : TLine) : Boolean;
PROCEDURE RedrawRows(Y0, Y1 : Integer);
PROCEDURE MovePointer(X, Y : Integer);
FUNCTION LineAtY(Y : Integer) : Integer;
PROCEDURE StyApply(A, B : Word; Op, V : Byte);
FUNCTION IsLetter(C : Char) : Boolean;


IMPLEMENTATION

{ ===============================================================
  Layout
  =============================================================== }
{ the start of the paragraph holding P (an image is one of its own) }
FUNCTION ParaHead(P : Word) : Word;
BEGIN
  while (P > 0) and (Txt^[P - 1] <> CH_PARA) and (Txt^[P - 1] <> CH_IMG) do
    Dec(P);
  ParaHead := P;
END;

{ the format code of the paragraph starting at PS, or 0 }
FUNCTION FmtAt(PS : Word) : Byte;
BEGIN
  if (PS < TLen) and (Txt^[PS] = CH_FMT) then FmtAt := Att^[PS]
  else FmtAt := 0;
END;

{ the indent of a paragraph format }
FUNCTION FmtIndent(F : Byte) : Integer;
BEGIN
  case F AND F_KIND of
    F_BULLET, F_NUM, F_QUOTE:
      if F AND F_LVL <> 0 then FmtIndent := 2 * IND_STEP
      else FmtIndent := IND_STEP;
  else
    FmtIndent := 0;
  end;
END;

{ a tab at pen Rel (1/64 px from the line's text start) goes on to
  the next stop of step Tw }
FUNCTION TabNext(Rel : LongInt; Tw : Word) : LongInt;
BEGIN
  if Tw < 64 then Tw := 64;
  if Rel < 0 then Rel := 0;
  TabNext := (Rel DIV Tw + 1) * LongInt(Tw);
END;

FUNCTION IsLetter(C : Char) : Boolean;
BEGIN
  IsLetter := ((C >= 'a') and (C <= 'z')) or ((C >= 'A') and (C <= 'Z')) or
              ((C >= #$C0) and (C <> #$D7) and (C <> #$F7));
END;

{ the word overflowing at I (pen Pen, 1/64 px from P) broken at its
  last break from the .HYP file that leaves room for a hyphen: the
  cut, and the pen there with the hyphen }
FUNCTION HyphenAt(P, I : Word; Pen, W64 : LongInt;
                  VAR Cut : Word; VAR PenCut : LongInt) : Boolean;
VAR
  WS, WE, J : Word;
  K : Integer;
  W, B : STRING;
  PC : LongInt;
BEGIN
  HyphenAt := False;
  if not IsLetter(Txt^[I]) or (Att^[I] SHR 6 = 3) then Exit;
  WS := I;
  while (WS > 0) and IsLetter(Txt^[WS - 1]) do Dec(WS);
  if (WS > 0) and not (Txt^[WS - 1] in [' ', CH_PARA, CH_TAB, '(', '"']) then
    Exit;                              { not a word on its own }
  WE := I;
  while (WE < TLen) and IsLetter(Txt^[WE]) do Inc(WE);
  if (WE - WS < 5) or (WE - WS > 40) then Exit;
  W[0] := Chr(WE - WS);
  Move(Txt^[WS], W[1], WE - WS);
  if not HyBreaks(W, B) then Exit;
  for K := Length(B) downto 1 do
  begin
    Cut := WS + Ord(B[K]);
    if (Cut > P) and (Cut <= I) then
    begin
      PC := Pen;
      for J := Cut to I - 1 do PC := PC - Adv64(SetOfAttr(Att^[J]), Txt^[J]);
      if PC + Adv64(SetOfAttr(Att^[Cut - 1]), '-') <= W64 then
      begin
        PenCut := PC + Adv64(SetOfAttr(Att^[Cut - 1]), '-');
        Inc(HyLines);
        HyphenAt := True;
        Exit;
      end;
    end;
  end;
END;

FUNCTION LayoutLine(P : Word; VAR L : TLine) : Boolean;
VAR
  I, E, Brk, PS, NSp, Cut : Word;
  Pen, A, W64, PenBrk : LongInt;
  F : Byte;
  C : Char;
  MA, MD, SI : Integer;
  EndPara, Fin, Done, HasTab : Boolean;
BEGIN
  L.Start := P;  L.Img := -1;  EndPara := False;  Fin := False;
  L.Gap := 0;  L.Pg := 0;  L.X := 0;  L.Jx := 0;  L.Tw := TabW64;
  if (P >= TLen) and (NTail > 0) then
  begin
    { the window's end, the document goes on in the store: a line of
      no height }
    L.Len := 0;  Fin := True;
    L.H := 0;  L.Base := 0;  L.Desc := 0;
  end
  else if P >= TLen then
  begin
    { empty last line, in the style of the paragraph mark before it }
    L.Len := 0;  Fin := True;
    if (P > 0) and (Txt^[P - 1] = CH_PARA) then SI := SetOfAttr(Att^[P - 1])
    else SI := SetOfAttr(CurAttr);
    MA := Hdr[SI].Asc;  MD := -Hdr[SI].Desc;
    L.H := MA + MD + LEAD;  L.Base := MA + 1;  L.Desc := MD;
  end
  else if Txt^[P] = CH_IMG then
  begin
    L.Img := Att^[P];
    L.Len := 1;
    if (P + 1 < TLen) and (Txt^[P + 1] = CH_PARA) then L.Len := 2;
    if (L.Img < MAX_IMG) and Img[L.Img].Used then
      L.H := Img[L.Img].H + 2 * IMG_PAD
    else
      L.H := 24;
    L.Base := 0;  L.Desc := 0;
    Fin := (P + 1 >= TLen);
  end
  else
  begin
    PS := ParaHead(P);
    F := FmtAt(PS);
    L.X := FmtIndent(F);
    W64 := LongInt(TXT_W - L.X) * 64;
    if F AND F_KIND = F_TABLE then
    begin
      { equal columns, one more than the row's tabs }
      NSp := 1;  I := PS;
      while (I < TLen) and (Txt^[I] <> CH_PARA) and (Txt^[I] <> CH_IMG) do
      begin
        if Txt^[I] = CH_TAB then Inc(NSp);
        Inc(I);
      end;
      L.Tw := Word(W64 DIV NSp);
    end;
    HasTab := False;
    Pen := 0;  Brk := $FFFF;  I := P;  Done := False;  E := P;
    while not Done do
    begin
      if I >= TLen then
      begin
        E := TLen;  Fin := True;  Done := True;
      end
      else
      begin
        C := Txt^[I];
        if C = CH_PARA then
        begin
          E := I + 1;  EndPara := True;  Done := True;
        end
        else if C = CH_IMG then
        begin
          E := I;  Done := True;
        end
        else
        begin
          if C = CH_TAB then
          begin
            A := TabNext(Pen, L.Tw) - Pen;
            HasTab := True;
          end
          else
            A := Adv64(SetOfAttr(Att^[I]), C);
          if (C <> ' ') and (Pen + A > W64) and (I > P) then
          begin
            if Brk <> $FFFF then E := Brk + 1 else E := I;
            if Hyphen and HyOk and (C <> CH_TAB) then
              if HyphenAt(P, I, Pen, W64, Cut, PenBrk) then
              begin
                E := Cut;  L.Img := -2;  Brk := $FFFF;
              end;
            Done := True;
          end
          else
          begin
            if C = ' ' then
            begin
              Brk := I;  PenBrk := Pen;
            end;
            Pen := Pen + A;
            Inc(I);
          end;
        end;
      end;
    end;
    L.Len := E - P;
    { justified: a line broken at a space gets the rest of the width
      spread over its spaces (not mono, not a paragraph's last line) }
    if (L.Img = -2) then Brk := E;          { the spaces before the cut }
    if Justify and not EndPara and not Fin and (Brk <> $FFFF) and
       ((E = Brk + 1) or (L.Img = -2)) and (Att^[P] SHR 6 <> 3) and
       not HasTab then
    begin
      NSp := 0;
      for I := P to Brk - 1 do
        if Txt^[I] = ' ' then Inc(NSp);
      if (NSp > 0) and (W64 > PenBrk) then
        L.Jx := Word((W64 - PenBrk) DIV NSp);
    end;
    MA := 0;  MD := 0;
    for I := P to E - 1 do
      if Txt^[I] <> CH_FMT then
      begin
        SI := SetOfAttr(Att^[I]);
        if Hdr[SI].Asc > MA then MA := Hdr[SI].Asc;
        if -Hdr[SI].Desc > MD then MD := -Hdr[SI].Desc;
      end;
    L.H := MA + MD + LEAD;
    if EndPara then L.H := L.H + PARA_GAP;
    L.Base := MA + 1;  L.Desc := MD;
    if (F AND F_KIND = F_RULE) and (P = PS) then
      if (L.Len <= 2) and EndPara or (E = PS + 1) then
      begin
        { a rule alone: its own height, the line across the middle }
        L.H := 20;  L.Base := 14;  L.Desc := 3;
      end
      else
      begin
        L.H := L.H + RULE_H;  L.Base := L.Base + RULE_H;
      end;
  end;
  LayoutLine := Fin;
END;

PROCEDURE MarkDirty(A, B : Integer);
BEGIN
  if A < 0 then A := 0;
  if B >= NLines then B := NLines - 1;
  if B < A then Exit;
  if DirtyA < 0 then
  begin
    DirtyA := A;  DirtyB := B;
  end
  else
  begin
    if A < DirtyA then DirtyA := A;
    if B > DirtyB then DirtyB := B;
  end;
END;

PROCEDURE MarkDirtyToEnd(A : Integer);
BEGIN
  MarkDirty(A, NLines - 1);
  DirtyEnd := True;
END;

{ Break lines A.. into pages (lines are never split): a line that
  does not fit below the ones before it starts a page and gets the
  break gap on screen.  Stops where a page starts as it did before,
  from line Fresh on (lines before Fresh have new layouts).  A line
  whose gap changes is redrawn, with everything below it. }
PROCEDURE Paginate(A, Fresh : Integer);
VAR
  I, P : Integer;
  Y : LongInt;
  G : Byte;
  CH : Word;
BEGIN
  if A >= NLines then Exit;
  if A <= 0 then
  begin
    A := 0;  P := WinPg0;
  end
  else
  begin
    P := Lines^[A - 1].Pg;
    A := A - 1;
    while (A > 0) and (Lines^[A - 1].Pg = P) do Dec(A);
  end;
  { the window's first line may start below the top of its page }
  if A = 0 then Y := WinY0 else Y := 0;
  I := A;
  while I < NLines do
  begin
    CH := Lines^[I].H - Lines^[I].Gap;
    if (Y > 0) and (Y + CH > BODY_H) then
    begin
      Inc(P);  Y := 0;
    end;
    if (Y = 0) and (P > 0) and (CH > 0) then G := PB_H else G := 0;
    if (I >= Fresh) and (Y = 0) and (Lines^[I].Pg = P) and
       (Lines^[I].Gap = G) and (I > A) then
      I := NLines                  { the rest is as it was }
    else
    begin
      if Lines^[I].Gap <> G then
      begin
        Lines^[I].H := CH + G;
        Lines^[I].Gap := G;
        MarkDirtyToEnd(I);
        if (LayoutMin < 0) or (I < LayoutMin) then LayoutMin := I;
      end;
      Lines^[I].Pg := P;
      Y := Y + CH;
      Inc(I);
    end;
  end;
END;

PROCEDURE LayoutAll;
VAR
  P : Word;
  Fin : Boolean;
BEGIN
  NLines := 0;  P := 0;
  repeat
    Fin := LayoutLine(P, Lines^[NLines]);
    P := P + Lines^[NLines].Len;
    Inc(NLines);
  until Fin or (NLines >= MAX_LINES);
  LayoutTouched := True;
  LayoutMin := 0;
  Paginate(0, 0);
END;

{ the line holding position P: the last line starting at or before P }
FUNCTION LineOf(P : LongInt) : Integer;
VAR Lo, Hi, Mid : Integer;
BEGIN
  Lo := 0;  Hi := NLines - 1;
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) DIV 2;
    if Lines^[Mid].Start <= P then Lo := Mid else Hi := Mid - 1;
  end;
  LineOf := Lo;
END;

{ text changed: old positions CS..CEOld-1 became Delta longer.  Lay
  out again from the line before the change until a new line starts
  where an old one did; the rest moves by Delta. }
PROCEDURE Relayout(CS, CEOld : Word; Delta : Integer);
VAR
  I0, J, N, K, I : Integer;
  P : Word;
  Fin, Resync, Shift : Boolean;
BEGIN
  I0 := LineOf(CS);
  if I0 > 0 then Dec(I0);
  if (LayoutMin < 0) or (I0 < LayoutMin) then LayoutMin := I0;
  P := Lines^[I0].Start;
  J := I0 + 1;  N := 0;  Resync := False;
  repeat
    Fin := LayoutLine(P, Tmp^[N]);
    P := P + Tmp^[N].Len;
    Inc(N);
    if not Fin then
    begin
      while (J < NLines) and ((Lines^[J].Start < CEOld) or
            (LongInt(Lines^[J].Start) + Delta < P)) do Inc(J);
      if (J < NLines) and (LongInt(Lines^[J].Start) + Delta = P) then
        Resync := True;
    end;
  until Fin or Resync or (I0 + N >= MAX_LINES - 1) or (N >= TMP_LINES);

  if not Fin and not Resync and (N >= TMP_LINES) then
  begin
    { a long change: the rest of the window is laid out again, in place }
    Move(Tmp^[0], Lines^[I0], N * SizeOf(TLine));
    I := I0 + N;
    repeat
      Fin := LayoutLine(P, Lines^[I]);
      P := P + Lines^[I].Len;
      Inc(I);
    until Fin or (I >= MAX_LINES - 1);
    NLines := I;
    LayoutTouched := True;
    MarkDirtyToEnd(I0);
    Paginate(I0, NLines - 1);
    Exit;
  end;
  if Resync then K := NLines - J else K := 0;
  Shift := (not Resync) or (N <> J - I0);
  if not Shift then
    for I := 0 to N - 1 do
      if Tmp^[I].H <> Lines^[I0 + I].H - Lines^[I0 + I].Gap then
        Shift := True;
  if K > 0 then
  begin
    Move(Lines^[J], Lines^[I0 + N], K * SizeOf(TLine));
    for I := I0 + N to I0 + N + K - 1 do
      Lines^[I].Start := Word(LongInt(Lines^[I].Start) + Delta);
  end;
  Move(Tmp^[0], Lines^[I0], N * SizeOf(TLine));
  NLines := I0 + N + K;
  LayoutTouched := True;
  if Shift then MarkDirtyToEnd(I0) else MarkDirty(I0, I0 + N - 1);
  Paginate(I0, I0 + N);
END;

{ ===============================================================
  The document window
  The heap holds a window of the document (Txt, Att, Lines).  With a
  store (EMS 4.0, CEGSTORE) the text before and after it lies in
  segments of whole paragraphs on two stacks, as WordPerfect 5.1 kept
  only part of a long document in memory.  A segment keeps its text,
  its attributes and the heights of its lines, and one before the
  window the page and row its first line starts at, so the window's
  first line knows where on its page it stands (WinPg0, WinY0).  The
  window starts and ends at a paragraph start, so its lines lay out
  as in the whole document.  While there is text after it, its last
  line is an empty one of no height.
  =============================================================== }
FUNCTION RealLines : Integer;      { the lines without that empty one }
BEGIN
  if NTail > 0 then RealLines := NLines - 1 else RealLines := NLines;
END;

FUNCTION DocLen : LongInt;
BEGIN
  DocLen := HeadLen + TLen + TailLen;
END;

{ line I starts a paragraph (so the window may be cut there) }
FUNCTION ParaLine(I : Integer) : Boolean;
BEGIN
  ParaLine := (I > 0) and (Lines^[I].Start > 0) and
              (Txt^[Lines^[I].Start - 1] = CH_PARA);
END;

FUNCTION SegBytes(VAR G : TSeg) : LongInt;
BEGIN
  SegBytes := 2 * LongInt(G.Len) + 2 * LongInt(G.NL);
END;

FUNCTION RoomFor(VAR G : TSeg) : Boolean;
BEGIN
  RoomFor := (LongInt(TLen) + G.Len <= WIN_HIGH) and
             (NLines + G.NL <= WIN_ROOM);
END;

PROCEDURE WinReset;
BEGIN
  NHead := 0;  NTail := 0;
  HeadLen := 0;  TailLen := 0;  HeadLines := 0;  TailLines := 0;
  WinPg0 := 0;  WinY0 := 0;
  StClear;
END;

{ positions A..B-1, lines LA..LB-1 of the window onto stack S }
FUNCTION SegOut(S : Integer; A, B : Word; LA, LB : Integer;
                VAR G : TSeg) : Boolean;
VAR
  Hs : ARRAY[0..SEG_LINES - 1] OF Word;
  I : Integer;
  P : Word;
  Ok : Boolean;
BEGIN
  G.Len := B - A;  G.NL := LB - LA;  G.Sets := 0;  G.Imgs := 0;  G.Cols := 0;
  for I := LA to LB - 1 do Hs[I - LA] := Lines^[I].H - Lines^[I].Gap;
  for P := A to B - 1 do
    if Txt^[P] = CH_IMG then G.Imgs := G.Imgs OR (1 SHL (Att^[P] AND 7))
    else if Txt^[P] <> CH_FMT then
    begin
      if Txt^[P] > ' ' then G.Sets := G.Sets OR (1 SHL (Att^[P] SHR 4));
      G.Cols := G.Cols OR (Word(1) SHL (Att^[P] AND 15));
    end;
  Ok := StPush(S, Txt^[A], G.Len);
  if Ok then
  begin
    Ok := StPush(S, Att^[A], G.Len);
    if Ok then
    begin
      Ok := StPush(S, Hs, G.NL * 2);
      if not Ok then StDrop(S, 2 * LongInt(G.Len));
    end
    else
      StDrop(S, G.Len);
  end;
  SegOut := Ok;
  if Ok then Inc(WinMoves);
END;

{ K lines came in (K > 0) or went (K < 0) at the window's start }
PROCEDURE ShiftIdx(K : Integer);
BEGIN
  TopLine := TopLine + K;
  if TopLine < 0 then TopLine := 0;
  if DrawnTop + K < 0 then
  begin
    FullRedraw := True;  DrawnTop := 0;
  end
  else
    DrawnTop := DrawnTop + K;
  CurLineIdx := CurLineIdx + K;
  if CurLineIdx < 0 then CurLineIdx := 0;
  if DirtyA >= 0 then
  begin
    DirtyA := DirtyA + K;  DirtyB := DirtyB + K;
    if DirtyA < 0 then DirtyA := 0;
    if (DirtyB < 0) and not DirtyEnd then
    begin
      DirtyA := -1;  DirtyB := -1;
    end;
  end;
  if LayoutMin >= 0 then
  begin
    LayoutMin := LayoutMin + K;
    if LayoutMin < 0 then LayoutMin := 0;
  end;
END;

{ lines were cut off at the window's end }
PROCEDURE ClipIdx;
BEGIN
  if TopLine > NLines - 1 then TopLine := NLines - 1;
  if DrawnTop > NLines - 1 then
  begin
    DrawnTop := NLines - 1;  FullRedraw := True;
  end;
  if CurLineIdx > NLines - 1 then CurLineIdx := NLines - 1;
  if DirtyB > NLines - 1 then DirtyB := NLines - 1;
  if DirtyA > DirtyB then
  begin
    DirtyA := -1;  DirtyB := -1;
  end;
  if LayoutMin > NLines - 1 then LayoutMin := NLines - 1;
END;

{ the front of the window, up to a paragraph start before line Lim,
  into the store }
FUNCTION PushHead(Lim : Integer) : Boolean;
VAR
  I, K, K1 : Integer;
  N, Pg, Y : Word;
  G : TSeg;
BEGIN
  PushHead := False;
  if not WinOk or (NHead >= MAX_SEGS) then Exit;
  if Lim > RealLines - 1 then Lim := RealLines - 1;
  { the last paragraph start within SEG_BYTES, else the first one }
  K := 0;  K1 := 0;  I := 1;
  while (I <= Lim) and (I <= SEG_LINES) and
        (Lines^[I].Start <= WIN_HIGH DIV 2) do
  begin
    if ParaLine(I) then
      if Lines^[I].Start <= SEG_BYTES then K := I
      else if K1 = 0 then K1 := I;
    Inc(I);
  end;
  if K = 0 then K := K1;
  if K = 0 then Exit;
  N := Lines^[K].Start;
  { where line K starts on its page }
  Pg := WinPg0;  Y := WinY0;
  for I := 0 to K - 1 do
  begin
    if Lines^[I].Pg <> Pg then
    begin
      Pg := Lines^[I].Pg;  Y := 0;
    end;
    Y := Y + Lines^[I].H - Lines^[I].Gap;
  end;
  if Lines^[K].Pg <> Pg then Y := 0;
  G.Pg := WinPg0;  G.Y := WinY0;
  if not SegOut(0, 0, N, 0, K, G) then Exit;
  G.Pg := WinPg0;  G.Y := WinY0;
  HeadS^[NHead] := G;  Inc(NHead);
  HeadLen := HeadLen + N;  HeadLines := HeadLines + K;
  WinPg0 := Lines^[K].Pg;  WinY0 := Y;
  Move(Txt^[N], Txt^[0], TLen - N);
  Move(Att^[N], Att^[0], TLen - N);
  TLen := TLen - N;
  Move(Lines^[K], Lines^[0], (NLines - K) * SizeOf(TLine));
  NLines := NLines - K;
  for I := 0 to NLines - 1 do Lines^[I].Start := Lines^[I].Start - N;
  if Cur >= N then Cur := Cur - N else Cur := 0;
  if SelA >= 0 then
    if SelA >= N then SelA := SelA - N else SelA := -1;
  ShiftIdx(-K);
  PushHead := True;
END;

{ the back of the window, from a paragraph start at or after line Lim,
  into the store }
FUNCTION PushTail(Lim : Integer) : Boolean;
VAR
  I, K, K1, R : Integer;
  N : Word;
  G : TSeg;
  Fin : Boolean;
BEGIN
  PushTail := False;
  if not WinOk or (NTail >= MAX_SEGS) then Exit;
  R := RealLines;
  if Lim < 1 then Lim := 1;
  K := 0;  K1 := 0;  I := R - 1;
  while (I >= Lim) and (R - I <= SEG_LINES) and
        (TLen - Lines^[I].Start <= WIN_HIGH DIV 2) do
  begin
    if ParaLine(I) then
      if TLen - Lines^[I].Start <= SEG_BYTES then K := I
      else if K1 = 0 then K1 := I;
    Dec(I);
  end;
  if K = 0 then K := K1;
  if K = 0 then Exit;
  N := Lines^[K].Start;
  if not SegOut(1, N, TLen, K, R, G) then Exit;
  TailS^[NTail] := G;  Inc(NTail);
  TailLen := TailLen + (TLen - N);  TailLines := TailLines + (R - K);
  TLen := N;
  if Cur > TLen then Cur := TLen;
  if SelA > TLen then SelA := -1;
  NLines := K;
  Fin := LayoutLine(TLen, Lines^[NLines]);      { the empty end line }
  Inc(NLines);
  Paginate(NLines - 1, NLines - 1);
  ClipIdx;
  PushTail := True;
END;

{ the segment before the window back into it }
FUNCTION PullHead : Boolean;
VAR
  G : TSeg;
  I, K, DA, DB, LM : Integer;
  N, P : Word;
  At : LongInt;
  Fin, DE : Boolean;
BEGIN
  PullHead := False;
  if NHead = 0 then Exit;
  G := HeadS^[NHead - 1];
  N := G.Len;  K := G.NL;
  if (LongInt(TLen) + N > MAX_TEXT) or (NLines + K > MAX_LINES - 50) then
    Exit;
  At := StUsed[0] - SegBytes(G);
  Move(Txt^[0], Txt^[N], TLen);
  Move(Att^[0], Att^[N], TLen);
  if not (StRead(0, At, Txt^[0], N) and StRead(0, At + N, Att^[0], N)) then
  begin
    Move(Txt^[N], Txt^[0], TLen);
    Move(Att^[N], Att^[0], TLen);
    Exit;
  end;
  StDrop(0, SegBytes(G));
  Dec(NHead);
  HeadLen := HeadLen - N;  HeadLines := HeadLines - K;
  TLen := TLen + N;
  Move(Lines^[0], Lines^[K], NLines * SizeOf(TLine));
  NLines := NLines + K;
  for I := K to NLines - 1 do Lines^[I].Start := Lines^[I].Start + N;
  P := 0;
  for I := 0 to K - 1 do
  begin
    Fin := LayoutLine(P, Lines^[I]);
    P := P + Lines^[I].Len;
  end;
  Cur := Cur + N;
  if SelA >= 0 then SelA := SelA + N;
  ShiftIdx(K);
  WinPg0 := G.Pg;  WinY0 := G.Y;
  Inc(WinMoves);
  if P <> N then
  begin
    { cannot happen: the segment laid out differently; start again }
    LayoutAll;
    FullRedraw := True;
  end
  else
  begin
    { the new lines are above the view: nothing to draw now }
    DA := DirtyA;  DB := DirtyB;  DE := DirtyEnd;  LM := LayoutMin;
    Paginate(0, K);
    DirtyA := DA;  DirtyB := DB;  DirtyEnd := DE;  LayoutMin := LM;
  end;
  PullHead := True;
END;

{ the segment after the window into it }
FUNCTION PullTail : Boolean;
VAR
  G : TSeg;
  L, L0 : Integer;
  N, P : Word;
  At : LongInt;
  Fin : Boolean;
BEGIN
  PullTail := False;
  if NTail = 0 then Exit;
  G := TailS^[NTail - 1];
  N := G.Len;
  if (LongInt(TLen) + N > MAX_TEXT) or (NLines + G.NL > MAX_LINES - 50) then
    Exit;
  At := StUsed[1] - SegBytes(G);
  if not (StRead(1, At, Txt^[TLen], N) and StRead(1, At + N, Att^[TLen], N)) then
    Exit;
  StDrop(1, SegBytes(G));
  Dec(NTail);
  TailLen := TailLen - N;  TailLines := TailLines - G.NL;
  L0 := NLines - 1;                    { the empty end line goes }
  L := L0;  P := TLen;
  TLen := TLen + N;
  repeat
    Fin := LayoutLine(P, Lines^[L]);
    P := P + Lines^[L].Len;
    Inc(L);
  until Fin or (L >= MAX_LINES - 1);
  NLines := L;
  Inc(WinMoves);
  LayoutTouched := True;
  if (LayoutMin < 0) or (L0 < LayoutMin) then LayoutMin := L0;
  MarkDirty(L0, NLines - 1);
  Paginate(L0, L0);
  PullTail := True;
END;

{ keep WIN_MARGIN lines on both sides of the lines in use (the view,
  the cursor, the selection) and the window within WIN_HIGH, moving
  segments in and out of the store }
PROCEDURE WinBalance;
VAR
  Lo, Hi, S, Iter : Integer;
  Act : Boolean;
BEGIN
  if not WinOk then Exit;
  Iter := 0;
  repeat
    CurLineIdx := LineOf(Cur);
    Lo := TopLine;  Hi := TopLine + 40;
    if CurLineIdx < Lo then Lo := CurLineIdx;
    if CurLineIdx > Hi then Hi := CurLineIdx;
    if SelA >= 0 then
    begin
      S := LineOf(SelA);
      if S < Lo then Lo := S;
      if S > Hi then Hi := S;
    end;
    Act := False;
    if (NHead > 0) and (Lo < WIN_MARGIN) then
    begin
      if RoomFor(HeadS^[NHead - 1]) then Act := PullHead
      else Act := PushTail(Hi + WIN_MARGIN);
    end
    else if (NTail > 0) and (RealLines - 1 - Hi < WIN_MARGIN) then
    begin
      if RoomFor(TailS^[NTail - 1]) then Act := PullTail
      else Act := PushHead(Lo - WIN_MARGIN);
    end
    else if (TLen > WIN_HIGH) or (NLines > WIN_ROOM) then
    begin
      if Lo > RealLines - 1 - Hi then
      begin
        Act := PushHead(Lo - WIN_MARGIN);
        if not Act then Act := PushTail(Hi + WIN_MARGIN);
      end
      else
      begin
        Act := PushTail(Hi + WIN_MARGIN);
        if not Act then Act := PushHead(Lo - WIN_MARGIN);
      end;
    end;
    Inc(Iter);
  until not Act or (Iter > 40);
  CurLineIdx := LineOf(Cur);
END;

{ the page settings from and to the Markdown unit }
PROCEDURE MdSettingsIn;
BEGIN
  Justify := MdJustify;  NumPos := MdNumPos;  Paper := MdPaper;
  HeaderS := MdHeader;
  Hyphen := MdHyph;  PrnGrey := MdGrey;
  if Hyphen and not HyOk then
    if not HyOpen(HyFile, HyEms) then
    begin
      Hyphen := False;
      Msg := 'No hyphenation file (' + HyFile + ')';
    end;
  Move(MdMargin, MarginT, SizeOf(MarginT));
  TabMm := MdTabs;
  SetPage;
END;

PROCEDURE MdSettingsOut;
BEGIN
  MdJustify := Justify;  MdNumPos := NumPos;  MdPaper := Paper;
  MdHeader := HeaderS;  MdHyph := Hyphen;  MdGrey := PrnGrey;
  Move(MarginT, MdMargin, SizeOf(MarginT));
  MdTabs := TabMm;
END;

{ reading a long document: the window is laid out and all but its
  last SEG_BYTES go to the store }
{$F+}
PROCEDURE WinSpill(VAR Len : Word);
BEGIN
  MdSettingsIn;                    { the page, as read so far }
  TLen := Len;
  LayoutAll;
  while (TLen > SEG_BYTES) and PushHead(RealLines - 1) do ;
  Len := TLen;
END;
{$F-}

{ ===============================================================
  Positions and the cursor
  =============================================================== }
FUNCTION LineEndPos(I : Integer) : Word;
VAR L : TLine;
BEGIN
  L := Lines^[I];
  if L.Len = 0 then LineEndPos := L.Start
  else if L.Img >= 0 then LineEndPos := L.Start + 1
  else if (L.Start + L.Len >= TLen) and (Txt^[TLen - 1] <> CH_PARA) then
    LineEndPos := TLen
  else LineEndPos := L.Start + L.Len - 1;
END;

FUNCTION PenAt(I : Integer; P : Word) : Integer;
VAR
  Q : Word;
  Pen : LongInt;
BEGIN
  Pen := 0;
  Q := Lines^[I].Start;
  while Q < P do
  begin
    if Txt^[Q] = CH_TAB then Pen := TabNext(Pen, Lines^[I].Tw)
    else Pen := Pen + Adv64(SetOfAttr(Att^[Q]), Txt^[Q]);
    if (Txt^[Q] = ' ') then Pen := Pen + Lines^[I].Jx;
    Inc(Q);
  end;
  PenAt := TXT_X0 + Lines^[I].X + Integer((Pen + 32) DIV 64);
END;

FUNCTION PosAtX(I, X : Integer) : Word;
VAR
  L : TLine;
  Q, EP : Word;
  Pen, A : LongInt;
  Found : Boolean;
BEGIN
  L := Lines^[I];
  EP := LineEndPos(I);
  if L.Img >= 0 then
  begin
    if X > TXT_X0 + TXT_W DIV 2 then PosAtX := EP else PosAtX := L.Start;
    Exit;
  end;
  Pen := LongInt(TXT_X0 + L.X) * 64;
  Q := L.Start;  Found := False;
  while (Q < EP) and not Found do
  begin
    A := Adv64(SetOfAttr(Att^[Q]), Txt^[Q]);
    if Txt^[Q] = ' ' then A := A + L.Jx;
    if Txt^[Q] = CH_TAB then
      A := TabNext(Pen - LongInt(TXT_X0 + L.X) * 64, L.Tw) -
           (Pen - LongInt(TXT_X0 + L.X) * 64);
    if (Pen + A DIV 2) DIV 64 >= X then Found := True
    else
    begin
      Pen := Pen + A;
      Inc(Q);
    end;
  end;
  PosAtX := Q;
END;

FUNCTION HasSel : Boolean;
BEGIN
  HasSel := (SelA >= 0) and (SelA <> Cur);
END;

PROCEDURE SelRange(VAR A, B : Word);
BEGIN
  if SelA < Cur then
  begin
    A := SelA;  B := Cur;
  end
  else
  begin
    A := Cur;  B := SelA;
  end;
END;

PROCEDURE UpdateTypeAttr;
BEGIN
  if (Cur > 0) and (Txt^[Cur - 1] >= ' ') then CurAttr := Att^[Cur - 1]
  else if (Cur < TLen) and (Txt^[Cur] <> CH_IMG) then CurAttr := Att^[Cur]
  else if (Cur > 0) and (Txt^[Cur - 1] = CH_PARA) then CurAttr := Att^[Cur - 1];
END;

{ ===============================================================
  Spelling: the words of the text
  =============================================================== }
FUNCTION IsWC(C : Char) : Boolean;           { part of a word }
BEGIN
  IsWC := ((C >= 'a') and (C <= 'z')) or ((C >= 'A') and (C <= 'Z')) or
          ((C >= '0') and (C <= '9')) or (C = '''') or
          ((C >= #$C0) and (C <> #$D7) and (C <> #$F7));   { Latin-1 letters }
END;

{ the word A..B-1 (no word character on either side): one to mark?
  Apostrophes around it are dropped (A, B move in).  Not checked, as
  in most word processors: words with a digit, words in capitals
  (NASA, EMS), parts of file names and addresses (a dot, @, /, \ or _
  between it and a letter) and mono text. }
FUNCTION BadWord(VAR A, B : Word) : Boolean;
CONST
  JOIN : SET OF Char = ['.', '@', '/', '\', '_'];
VAR
  S : STRING;
  P : Word;
  Low : Boolean;
BEGIN
  BadWord := False;
  while (A < B) and (Txt^[A] = '''') do Inc(A);
  while (B > A) and (Txt^[B - 1] = '''') do Dec(B);
  if (B <= A) or (B - A > 40) then Exit;
  if (Att^[A] AND A_CLS) = A_CLS then Exit;
  Low := False;
  for P := A to B - 1 do
  begin
    if (Txt^[P] >= '0') and (Txt^[P] <= '9') then Exit;
    if (Txt^[P] >= 'a') and (Txt^[P] <= 'z') then Low := True;
  end;
  if not Low and (B - A > 1) then Exit;
  if (A > 1) and (Txt^[A - 1] IN JOIN) and IsWC(Txt^[A - 2]) then Exit;
  if (B + 1 < TLen) and (Txt^[B] IN JOIN) and IsWC(Txt^[B + 1]) then Exit;
  S[0] := Chr(B - A);
  Move(Txt^[A], S[1], B - A);
  BadWord := not SpKnown(S);
END;

{ the words of a line to mark, into BadA/BadB; not the word the
  cursor is in or at the end of: that one is still being typed }
PROCEDURE FindBad(VAR L : TLine);
VAR P, E, A, B : Word;
BEGIN
  NBad := 0;
  if not SpellOn or (L.Len = 0) or (L.Img >= 0) then Exit;
  P := L.Start;  E := L.Start + L.Len;
  while (P > 0) and IsWC(Txt^[P]) and IsWC(Txt^[P - 1]) do Dec(P);
  while P < E do
    if IsWC(Txt^[P]) then
    begin
      A := P;
      while (P < TLen) and IsWC(Txt^[P]) do Inc(P);
      B := P;
      if ((Cur < A) or (Cur > B)) and (NBad < MAX_BAD) then
        if BadWord(A, B) then
        begin
          BadA[NBad] := A;  BadB[NBad] := B;  Inc(NBad);
        end;
    end
    else
      Inc(P);
END;

PROCEDURE Beep;
BEGIN
  Inc(BeepN);
  {$IFDEF HARDWARE}
  if not ScriptOn then
  begin
    Sound(880);
    BeepT := GetTicks;  Beeping := True;
  end;
  {$ENDIF}
END;

{ a word was ended by typing (a space, punctuation, Enter) after
  position E: beep if it is not known, as 1st Word Plus did }
PROCEDURE CheckTyped(E : Word);
VAR A : Word;
    S : STRING;
BEGIN
  if not SpellOn then Exit;
  A := E;
  while (A > 0) and IsWC(Txt^[A - 1]) do Dec(A);
  if (A < E) and BadWord(A, E) then
  begin
    Beep;
    S[0] := Chr(E - A);
    Move(Txt^[A], S[1], E - A);
    Msg := 'Not in the dictionary: ' + S + '   F10 suggests';
  end;
END;

{ ===============================================================
  Drawing lines
  =============================================================== }
{ row Y of image S: in EMS mapped at physical page 3 (rows never cross
  a page), else in the heap }
FUNCTION ImgRow(S, Y : Integer) : Pointer;
BEGIN
  if Img[S].EH <> 0 then
  begin
    if EmsMap(Img[S].EH, 3, Word(Y) DIV Img[S].RPP) then;
    ImgRow := EmsPtr(3, (Word(Y) MOD Img[S].RPP) * Img[S].W);
  end
  else
    ImgRow := @Img[S].Enc^[LongInt(Y) * Img[S].W];
END;

PROCEDURE RenderImageLine(I, Y, Rows : Integer);
VAR
  L : TLine;
  R, IR, X0, W, CX : Integer;
  Sel : Boolean;
  SA, SB : Word;
BEGIN
  L := Lines^[I];
  Sel := False;
  if HasSel then
  begin
    SelRange(SA, SB);
    Sel := (L.Start >= SA) and (L.Start < SB);
  end;
  W := 0;  X0 := TXT_X0;
  if (L.Img < MAX_IMG) and Img[L.Img].Used then
  begin
    W := Img[L.Img].W;
    X0 := TXT_X0 + (TXT_W - W) DIV 2;
  end;
  CX := -1;
  if I = CurLineIdx then
    if Cur = L.Start then CX := X0 - 6 else CX := X0 + W + 5;
  for R := 0 to Rows - 1 do
  if (Y + R >= ClipLo) and (Y + R <= ClipHi) then
  begin
    Move(PageBg, RowBuf, SCR_W);
    IR := R - IMG_PAD;
    if W > 0 then
    begin
      if Sel and (IR >= -3) and (IR < Img[L.Img].H + 3) then
        FillChar(RowBuf[X0 - 3], W + 6, SEL_C);
      if (IR >= 0) and (IR < Img[L.Img].H) then
        Move(ImgRow(L.Img, IR)^, RowBuf[X0], W);
      if (CX >= 0) and (IR >= 0) and (IR < Img[L.Img].H) then
        RowBuf[CX] := C_BLACK;
    end
    else if (R >= 2) and (R < L.H - L.Gap - 2) then
    begin
      FillChar(RowBuf[TXT_X0], TXT_W, C_LGRAY);
      if CX >= 0 then RowBuf[TXT_X0 + 2] := C_BLACK;
    end;
    PutRow(Y + R, RowBuf);
  end;
END;

{ ===============================================================
  Paragraph decorations: bullets, numbers, quote bars, rules
  =============================================================== }
{ a character of the whole document from the window or the segments
  before it (one segment is kept in a buffer) }
VAR
  DcSeg : Integer;                 { the segment in DcT/DcA, or -1 }
  DcAt0 : LongInt;                 { its first position }
  DcLen : Word;
  DcT : PTextBuf;
  DcA : PAttBuf;
  { the last item numbered: its place in the document, format and
    number (forgotten when the text changes) }
  ItmPos : LongInt;
  ItmFmt : Byte;
  ItmNum : Integer;

FUNCTION DocCh(X : LongInt; VAR A : Byte) : Char;
VAR
  J : Integer;
  S0, Off : LongInt;
BEGIN
  if X >= HeadLen then
  begin
    A := Att^[X - HeadLen];  DocCh := Txt^[X - HeadLen];  Exit;
  end;
  if (DcSeg < 0) or (X < DcAt0) or (X >= DcAt0 + DcLen) then
  begin
    { find the segment holding X: positions and store offsets }
    S0 := 0;  Off := 0;  J := 0;
    while (J < NHead - 1) and (S0 + HeadS^[J].Len <= X) do
    begin
      S0 := S0 + HeadS^[J].Len;
      Off := Off + SegBytes(HeadS^[J]);
      Inc(J);
    end;
    if DcT = NIL then
    begin
      { out of heap: as a failed read }
      if HeapFree >= SEG_BYTES * 2 then GetMem(DcT, SEG_BYTES * 2);
      if (DcT <> NIL) and (HeapFree < SEG_BYTES * 2) then
      begin
        FreeMem(DcT, SEG_BYTES * 2);  DcT := NIL;
      end;
      if DcT = NIL then
      begin
        A := 0;  DocCh := CH_PARA;  Exit;
      end;
      GetMem(DcA, SEG_BYTES * 2);
    end;
    DcLen := HeadS^[J].Len;
    if DcLen > SEG_BYTES * 2 then DcLen := SEG_BYTES * 2;
    if not (StRead(0, Off, DcT^, DcLen) and
            StRead(0, Off + HeadS^[J].Len, DcA^, DcLen)) then
    begin
      A := 0;  DocCh := CH_PARA;  Exit;
    end;
    DcSeg := J;  DcAt0 := S0;
  end;
  A := DcA^[X - DcAt0];
  DocCh := DcT^[X - DcAt0];
END;

{ the number of the numbered item whose paragraph starts at window
  position PS: one more than the items of its level before it, back
  to anything that is not a deeper item }
FUNCTION ItemNum(PS : Word) : Integer;
VAR
  X, Q : LongInt;
  F, G, A : Byte;
  N : Integer;
  Done : Boolean;
BEGIN
  F := Att^[PS];
  N := 1;  X := HeadLen + PS;  Done := False;
  DcSeg := -1;
  while not Done do
  begin
    { the paragraph before X }
    if (X = 0) or (DocCh(X - 1, A) <> CH_PARA) then Done := True
    else
    begin
      Q := X - 1;
      while (Q > 0) and (DocCh(Q - 1, A) <> CH_PARA) and
            (DocCh(Q - 1, A) <> CH_IMG) do Dec(Q);
      if DocCh(Q, G) <> CH_FMT then Done := True
      else if not ((G AND F_KIND = F_BULLET) or (G AND F_KIND = F_NUM)) then
        Done := True
      else if (G AND F_LVL) > (F AND F_LVL) then X := Q     { deeper }
      else if ((G AND F_LVL) = (F AND F_LVL)) and (G AND F_KIND = F_NUM) then
      begin
        if (Q = ItmPos) and (G = ItmFmt) then
        begin
          N := N + ItmNum;  Done := True;
        end
        else
        begin
          Inc(N);  X := Q;
        end;
      end
      else
        Done := True;
    end;
  end;
  ItmPos := HeadLen + PS;  ItmFmt := F;  ItmNum := N;
  ItemNum := N;
END;

{ coverage C at row R, column X of the band }
{ the colour and the decoration (ST_U, ST_S) of attribute A }
FUNCTION StyCol(A : Byte) : Byte;
BEGIN
  StyCol := MdSty[A AND 15] AND 15;
END;

FUNCTION StyDec(A : Byte) : Byte;
BEGIN
  if MdSty[A AND 15] = ST_FREE then StyDec := 0
  else StyDec := MdSty[A AND 15] AND (ST_U OR ST_S);
END;

{ the highlight of attribute A: 0 none, 1 yellow, 2 green (HL_COL) }
FUNCTION StyHl(A : Byte) : Byte;
BEGIN
  if MdSty[A AND 15] = ST_FREE then StyHl := 0
  else StyHl := MdSty[A AND 15] SHR ST_HLSH;
END;

{ underline (K = 0) or strikethrough (1) of a font of Pp px: its top
  from the baseline and its height, in 1/8 px }
PROCEDURE DecoPos(Pp, K : Integer; VAR T, H : Integer);
BEGIN
  H := (Pp * 8 + 9) DIV 18;
  if H < 6 then H := 6;
  if K = 0 then T := Pp * 8 DIV 10
  else T := -(Pp * 24 DIV 10) - H DIV 2;
END;

{ the end of line L's text without the spaces at its end }
FUNCTION LastVis(VAR L : TLine) : Word;
VAR P : Word;
BEGIN
  P := L.Start + L.Len;
  while (P > L.Start) and (Txt^[P - 1] <= ' ') do Dec(P);
  LastVis := P;
END;

{ attribute A's underline and strikethrough from X0 to X1-1 into the
  band's coverage }
PROCEDURE DecoCov(A : Byte; X0, X1, Base, Rows : Integer);
VAR
  D : Byte;
  K, T, H, R, C, X, Y0, Y1 : Integer;
BEGIN
  D := StyDec(A);
  if D = 0 then Exit;
  if X0 < PAGE_X0 then X0 := PAGE_X0;
  if X1 > PAGE_X1 + 1 then X1 := PAGE_X1 + 1;
  if X1 <= X0 then Exit;
  for K := 0 to 1 do
    if D AND (ST_U SHL K) <> 0 then
    begin
      DecoPos(Hdr[SetIdx[A SHR 4]].Ppem, K, T, H);
      T := Base * 8 + T;
      if T >= 0 then
        for R := T DIV 8 to (T + H - 1) DIV 8 do
          if R < Rows then
          begin
            Y0 := R * 8;  Y1 := R * 8 + 8;
            if Y0 < T then Y0 := T;
            if Y1 > T + H then Y1 := T + H;
            C := (Y1 - Y0) * 4;
            for X := X0 to X1 - 1 do
              if BCov^[R][X] + C > 32 then BCov^[R][X] := 32
              else BCov^[R][X] := BCov^[R][X] + C;
            CoverSpan(R, X0, X1 - 1);
          end;
    end;
END;

PROCEDURE CovPix(R, X, C : Integer; Rows : Integer);
BEGIN
  if (R < 0) or (R >= Rows) or (X < PAGE_X0) or (X > PAGE_X1) then Exit;
  if BCov^[R][X] + C > 32 then BCov^[R][X] := 32
  else BCov^[R][X] := BCov^[R][X] + C;
  CoverSpan(R, X, X);
END;

{ a disc, centre and radius in 1/8 px, 16 samples a pixel }
PROCEDURE CovDisc(CX, CY, RD, Rows : Integer);
VAR
  PX, PY, SX, SY, N : Integer;
  DX, DY : LongInt;
BEGIN
  for PY := (CY - RD) DIV 8 - 1 to (CY + RD) DIV 8 + 1 do
    for PX := (CX - RD) DIV 8 - 1 to (CX + RD) DIV 8 + 1 do
    begin
      N := 0;
      for SY := 0 to 3 do
        for SX := 0 to 3 do
        begin
          DX := PX * 8 + 2 * SX + 1 - CX;
          DY := PY * 8 + 2 * SY + 1 - CY;
          if DX * DX + DY * DY <= LongInt(RD) * RD then Inc(N);
        end;
      if N > 0 then CovPix(PY, PX, 2 * N, Rows);
    end;
END;

{ the set and colour of a line's text (its first character that is
  not a code) }
FUNCTION LineAttr(VAR L : TLine) : Byte;
VAR P : Word;
BEGIN
  P := L.Start;
  while (P < L.Start + L.Len) and (Txt^[P] = CH_FMT) do Inc(P);
  if P < TLen then LineAttr := Att^[P] else LineAttr := CurAttr;
END;

{ the decoration of line I into the band (BCov): a bullet or a number
  before an item's first line, a bar beside a quote, a rule }
{ L is the last line of a table's first row (its header) }
FUNCTION TableHead(VAR L : TLine) : Boolean;
VAR
  X, Q : LongInt;
  A, G : Byte;
  PS : Word;
  H : Boolean;
BEGIN
  H := False;
  if (L.Len > 0) and (Txt^[L.Start + L.Len - 1] = CH_PARA) then
  begin
    PS := ParaHead(L.Start);
    X := HeadLen + PS;
    DcSeg := -1;
    if (X = 0) or (DocCh(X - 1, A) <> CH_PARA) then H := True
    else
    begin
      Q := X - 1;
      while (Q > 0) and (DocCh(Q - 1, A) <> CH_PARA) and
            (DocCh(Q - 1, A) <> CH_IMG) do Dec(Q);
      H := not ((DocCh(Q, G) = CH_FMT) and (G AND F_KIND = F_TABLE));
    end;
  end;
  TableHead := H;
END;

PROCEDURE PutDeco(I, Rows : Integer; Screen : Boolean);
VAR
  L : TLine;
  PS, Q : Word;
  F, A : Byte;
  SI, X, R, X0 : Integer;
  S : STRING[8];
  D : PSetData;
  G : PGlyph;
  Pen : LongInt;
BEGIN
  L := Lines^[I];
  if (L.Img >= 0) or (L.Start >= TLen) then Exit;
  PS := ParaHead(L.Start);
  F := FmtAt(PS);
  if F = 0 then Exit;
  A := LineAttr(L);
  SI := SetOfAttr(A);
  X0 := TXT_X0 + L.X;
  case F AND F_KIND of
    F_BULLET:
      if L.Start = PS then
        CovDisc((X0 - 12) * 8, (L.Base - (Hdr[SI].Asc * 3) DIV 10) * 8,
                (Hdr[SI].Ppem * 8) DIV 5, Rows);
    F_NUM:
      if L.Start = PS then
      begin
        S := IntStr(ItemNum(PS)) + '.';
        D := SD(SI);
        Pen := 0;
        for R := 1 to Length(S) do Pen := Pen + Adv64(SI, S[R]);
        Pen := LongInt(X0 - 6) * 64 - Pen;
        for R := 1 to Length(S) do
        begin
          G := @PGlyphs(D)^[GlyOf[S[R]]];
          PutGlyph(D, G, Integer((Pen + 32) DIV 64), L.Base, Rows);
          Pen := Pen + G^.Adv;
        end;
      end;
    F_QUOTE:
      { a grey bar: on the screen in the grey (its columns hold no
        text), in the preview as a part coverage }
      for X := X0 - 15 to X0 - 13 do
      begin
        if Screen then FgCol[X] := C_LGRAY;
        for R := 0 to Rows - 1 do
          if Screen then CovPix(R, X, 32, Rows) else CovPix(R, X, 12, Rows);
      end;
    F_RULE:
      if L.Start = PS then
      begin
        if L.H - L.Gap = 20 then R := 10 else R := RULE_H DIV 2 - 1;
        for X := TXT_X0 to TXT_X0 + TXT_W - 1 do
          if Screen and (L.H - L.Gap = 20) then
          begin
            FgCol[X] := C_DGRAY;  CovPix(R, X, 32, Rows);
          end
          else
            CovPix(R, X, 20, Rows);
      end;
    F_TABLE:
      begin
        { lines between the columns and under the header row: in the
          text's colour, part covered (a change of colour along them
          would cost the CEG a pixel) }
        Pen := L.Tw;
        while Pen + L.Tw DIV 2 < LongInt(TXT_W - L.X) * 64 do
        begin
          X := X0 + Integer(Pen DIV 64) - 6;
          for R := 0 to Rows - 1 do CovPix(R, X, 12, Rows);
          Pen := Pen + L.Tw;
        end;
        if TableHead(L) then
        begin
          R := L.H - L.Gap - 2;
          for X := X0 to TXT_X0 + TXT_W - 1 do CovPix(R, X, 18, Rows);
        end;
      end;
  end;
END;

{ highlight H under columns X0..X1-1; where it starts on the page's
  background, 3 px before them as well: the CEG's set-up pixels for
  the first letter (BG, FG, a code, left of its ink) then fall on the
  highlight, not as a stub of it on the page }
PROCEDURE HlFill(X0, X1 : Integer; H : Byte);
VAR X : Integer;
BEGIN
  if (X0 > 0) and (BgCol[X0 - 1] <> HL_COL[H]) then
  begin
    X := X0 - 1;
    while (X >= X0 - 3) and (X >= PAGE_X0) and (BgCol[X] = PageBg[X]) do
    begin
      BgCol[X] := HL_COL[H];
      Dec(X);
    end;
  end;
  FillChar(BgCol[X0], X1 - X0, HL_COL[H]);
END;

PROCEDURE RenderLine(I, Y, Avail : Integer);
VAR
  L : TLine;
  Rows, CurX, X0, X1, R : Integer;
  P, SA, SB : Word;
  Pen : Word;                      { 1/64 pixel }
  D : PSetData;
  G : PGlyph;
  Sel : Boolean;
  C : Char;
  A : Byte;
  BI : Integer;
  Adv : Word;
  LV : Word;
BEGIN
  L := Lines^[I];
  if L.Gap > 0 then
  begin
    { a page break: the desk between the two sheets }
    FillChar(RowBuf, SCR_W, DESK_C);
    for R := 0 to L.Gap - 1 do
      if (R < Avail) and (Y + R >= ClipLo) and (Y + R <= ClipHi) then
        PutRow(Y + R, RowBuf);
    Y := Y + L.Gap;  Avail := Avail - L.Gap;
    L.H := L.H - L.Gap;
  end;
  Rows := L.H;
  if Rows > Avail then Rows := Avail;
  if Rows <= 0 then Exit;
  if L.Img >= 0 then
  begin
    RenderImageLine(I, Y, Rows);
    Exit;
  end;
  if Rows > BAND_MAX then Rows := BAND_MAX;
  Move(PageBg, BgCol, SCR_W);
  if L.Len > 0 then A := LineAttr(L) else A := CurAttr;
  FillChar(FgCol, SCR_W, StyCol(A));
  PutDeco(I, Rows, True);
  Sel := HasSel;
  if Sel then SelRange(SA, SB);

  FindBad(L);
  BI := 0;  UlN := 0;
  UlRow := L.Base + L.Desc;
  Pen := (TXT_X0 + L.X) * 64;
  CurX := -1;
  LV := LastVis(L);
  if L.Len > 0 then
  for P := L.Start to L.Start + L.Len - 1 do
  begin
    if (P = Cur) and (I = CurLineIdx) then CurX := (Pen + 32) SHR 6;
    C := Txt^[P];
    A := Att^[P];
    X0 := (Pen + 32) SHR 6;
    if (GlyOf[C] <> 255) then
    begin
      D := SD(SetIdx[A SHR 4]);
      G := @PGlyphs(D)^[GlyOf[C]];
      Adv := G^.Adv;
      if C = ' ' then Adv := Adv + L.Jx;
      X1 := (Pen + Adv + 32) SHR 6;
      if X1 > PAGE_X1 then X1 := PAGE_X1;
      if X1 > X0 then
      begin
        if Sel and (P >= SA) and (P < SB) then
          FillChar(BgCol[X0], X1 - X0, SEL_C)
        else if StyHl(A) <> 0 then
          HlFill(X0, X1, StyHl(A));
        FillChar(FgCol[X0], X1 - X0, StyCol(A));
        if P < LV then DecoCov(A, X0, X1, L.Base, Rows);
        while (BI < NBad) and (P >= BadB[BI]) do Inc(BI);
        if (BI < NBad) and (P >= BadA[BI]) then
          if (UlN > 0) and (UlB[UlN - 1] >= X0 - 1) then UlB[UlN - 1] := X1 - 1
          else if UlN < MAX_BAD then
          begin
            UlA[UlN] := X0;  UlB[UlN] := X1 - 1;  Inc(UlN);
          end;
      end;
      if C <> ' ' then PutGlyph(D, G, X0, L.Base, Rows);
      Pen := Pen + Adv;
    end
    else if C = CH_TAB then
    begin
      Adv := Word(TabNext(LongInt(Pen) - LongInt(TXT_X0 + L.X) * 64, L.Tw) -
                  (LongInt(Pen) - LongInt(TXT_X0 + L.X) * 64));
      X1 := (Pen + Adv + 32) SHR 6;
      if X1 > PAGE_X1 then X1 := PAGE_X1;
      if Sel and (P >= SA) and (P < SB) and (X1 > X0) then
        FillChar(BgCol[X0], X1 - X0, SEL_C)
      else if (StyHl(A) <> 0) and (X1 > X0) then
        HlFill(X0, X1, StyHl(A));
      Pen := Pen + Adv;
    end
    else if (C = CH_PARA) and Sel and (P >= SA) and (P < SB) and
            (X0 + 5 < PAGE_X1) then
      FillChar(BgCol[X0], 5, SEL_C);
  end;
  if (I = CurLineIdx) and (CurX < 0) then CurX := (Pen + 32) SHR 6;
  if (L.Img = -2) and (L.Len > 0) then
  begin
    { hyphenated: the hyphen in the style of the letter before it }
    A := Att^[L.Start + L.Len - 1];
    D := SD(SetIdx[A SHR 4]);
    G := @PGlyphs(D)^[GlyOf['-']];
    X0 := (Pen + 32) SHR 6;
    X1 := (Pen + G^.Adv + 32) SHR 6;
    if X1 > PAGE_X1 then X1 := PAGE_X1;
    if X1 > X0 then FillChar(FgCol[X0], X1 - X0, StyCol(A));
    PutGlyph(D, G, X0, L.Base, Rows);
  end;
  if (I = CurLineIdx) and (CurX >= PAGE_X0) and (CurX <= PAGE_X1) then
  begin
    for R := 1 to L.Base + L.Desc - 1 do
      if R < Rows then
      begin
        BCov^[R][CurX] := 32;
        CoverSpan(R, CurX, CurX);
      end;
    FgCol[CurX] := StyCol(CurAttr);
  end;
  EmitBand(Y, Rows);
  UlN := 0;
END;

{ a key name in the status bar }
FUNCTION KeyTag(S : STRING) : STRING;
BEGIN
  KeyTag := '~e^' + S + '^~f';
END;

{ The only bar: where the cursor is on the left; on the right a
  message, or the style being typed and the keys that fit the
  situation, as many as there is room for, and always F1 for help. }
{ The only bar, laid out like WordPerfect's: on the left the file
  name, F1 for help, then a message or the keys that fit the
  situation, as many as there is room for; on the right the style
  being typed and the position.  The numbers sit in fields sized for
  their widest value (digits are all one width), so nothing moves
  while typing. }
PROCEDURE DrawStatus;
CONST
  MAXH = 7;
  NF = 5;                          { Col, Ln, Pg, sel, ms }
  FixW : ARRAY[0..NF - 1] OF Integer = (-1, -1, -1, -1, -1);
VAR
  L, R, H, C : STRING;
  Hint : ARRAY[0..MAXH - 1] OF STRING[60];
  I, NH, X, XR, Dummy : Integer;
  ShowMs : Boolean;
  F : ARRAY[0..NF - 1] OF STRING[20];
  FX, FW : ARRAY[0..NF - 1] OF Integer;
  K : STRING;
  M : Integer;
  Same : Boolean;
  FK : Byte;
BEGIN
  if DocName = '' then L := '^(new)^' else L := '^' + DocName + '^';
  if Modified then L := L + '*';
  L := L + '   ' + KeyTag('F1') + ' help';
  R := CLS_NAME[CurAttr SHR 6];
  FK := FmtAt(ParaHead(Lines^[CurLineIdx].Start));
  case FK AND F_KIND of
    F_BULLET: R := 'Bullet';
    F_NUM: R := 'Numbered';
    F_QUOTE: R := 'Quote';
    F_RULE: R := 'Rule';
    F_H3..F_H6: R := 'Heading ' + IntStr((FK AND F_KIND) - F_H3 + 3);
    F_TABLE: R := 'Table';
  end;
  if FK AND F_LVL <> 0 then R := R + ' 2';
  if CurAttr AND A_BOLD <> 0 then R := R + ' Bold';
  if CurAttr AND A_ITAL <> 0 then R := R + ' Italic';
  if StyDec(CurAttr) AND ST_U <> 0 then R := R + ' Underline';
  if StyDec(CurAttr) AND ST_S <> 0 then R := R + ' Strike';
  R := R + ' ' + COL_NAME[StyCol(CurAttr)];
  if StyHl(CurAttr) <> 0 then
    R := R + ' on ' + COL_NAME[HL_COL[StyHl(CurAttr)]];
  ShowMs := False;
  {$IFDEF HARDWARE}
  ShowMs := not CegDumpOn and not ScriptOn;   { scripts compare bars }
  {$ENDIF}
  { what decides the bar apart from the fields: when it is as last
    drawn, the hints need not be measured again }
  if Msg <> '' then M := 1
  else if MarkMode then M := 2
  else if HasSel then M := 3
  else if Lines^[CurLineIdx].Img >= 0 then M := 4
  else M := 5;
  K := L + #0 + R + #0 + Chr(M) + Chr(Ord(ShowMs)) + Msg;
  Same := StatOk and (K = StatK);
  NH := 0;
  if Same then
  else if Msg <> '' then
  begin
    Hint[0] := '~e' + Msg;
    NH := 1;
  end
  else if MarkMode then
  begin
    Hint[0] := KeyTag('Arrows') + ' select';
    Hint[1] := KeyTag('Alt+M') + ' stop';
    Hint[2] := KeyTag('Ctrl+X C') + ' cut copy';
    NH := 3;
  end
  else if HasSel then
  begin
    Hint[0] := KeyTag('Ctrl+X C') + ' cut copy';
    Hint[1] := KeyTag('Alt+B I C') + ' bold italic colour';
    Hint[2] := KeyTag('F5-F8') + ' style';
    Hint[3] := KeyTag('Del') + ' delete';
    NH := 4;
  end
  else if Lines^[CurLineIdx].Img >= 0 then
  begin
    Hint[0] := KeyTag('Del Bksp') + ' remove image';
    Hint[1] := KeyTag('Enter') + ' new line';
    Hint[2] := KeyTag('Alt+G') + ' gamma';
    NH := 3;
  end
  else
  begin
    Hint[0] := KeyTag('F2') + ' save';
    Hint[1] := KeyTag('F3') + ' open';
    Hint[2] := KeyTag('Shift+F7') + ' print';
    Hint[3] := KeyTag('F10') + ' spelling';
    Hint[4] := KeyTag('F4') + ' image';
    Hint[5] := KeyTag('F5-F8') + ' style';
    Hint[6] := KeyTag('Alt+B I C') + ' bold italic colour';
    NH := 7;
  end;
  { positions: the fields from the right edge, the style left of
    them, the hints from after the name }
  if FixW[0] < 0 then
  begin
    FixW[0] := UiWidth('Col 000');  FixW[1] := UiWidth('Ln 0000/0000');
    FixW[2] := UiWidth('Pg 000');  FixW[3] := UiWidth('mark');
    FixW[4] := UiWidth('0000 ms');
  end;
  for I := 0 to NF - 1 do FW[I] := FixW[I];
  FX[0] := SCR_W - 8 - FW[0];
  for I := 1 to NF - 1 do FX[I] := FX[I - 1] - 10 - FW[I];
  if ShowMs then XR := FX[4] else XR := FX[3];
  H := '';  I := 0;  X := 0;
  if not Same then
  begin
    XR := XR - 14 - UiWidth(R);
    X := 16 + UiWidth(L) + 20;
    { a long message: without the style, else shortened }
    if (Msg <> '') and (X + UiWidth(Hint[0]) + 16 > XR) then
    begin
      XR := XR + 14 + UiWidth(R);
      R := '';
      while (Length(Hint[0]) > 4) and (X + UiWidth(Hint[0]) + 16 > XR) do
        Hint[0] := Copy(Hint[0], 1, Length(Hint[0]) - 4) + '...';
    end;
  end;
  while I < NH do
  begin
    if H = '' then C := Hint[I] else C := H + '   ' + Hint[I];
    if X + UiWidth(C) + 16 <= XR then
    begin
      H := C;  Inc(I);
    end
    else
      I := NH;
  end;
  F[0] := 'Col ' + IntStr(LongInt(Cur) - Lines^[CurLineIdx].Start + 1);
  F[1] := 'Ln ' + IntStr(HeadLines + CurLineIdx + 1) + '/' +
          IntStr(HeadLines + RealLines + TailLines);
  F[2] := 'Pg ' + IntStr(Lines^[CurLineIdx].Pg + 1);
  if HasSel then F[3] := 'sel'
  else if MarkMode then F[3] := 'mark'
  else F[3] := '';
  if LastMs > 9999 then F[4] := '9999 ms' else F[4] := IntStr(LastMs) + ' ms';
  if not ShowMs then F[4] := '';
  FillChar(BgCol, SCR_W, BAR_C);
  FillChar(FgCol, SCR_W, C_WHITE);
  if Same then
  begin
    { only fields changed: encode just their slots into the bar as it
      was (fields are 10 px apart, so runs never cross them) }
    EmitClrN := 0;
    for I := 0 to NF - 1 do
      if F[I] <> StatS[I] then
      begin
        if F[I] <> '' then Dummy := BandText(FX[I], 13, BAR_H, C_WHITE, F[I]);
        EmitClrA[EmitClrN] := FX[I] - 4;
        EmitClrB[EmitClrN] := FX[I] + FW[I] + GAP + 1;
        if EmitClrB[EmitClrN] > SCR_W - 1 then EmitClrB[EmitClrN] := SCR_W - 1;
        Inc(EmitClrN);
        StatS[I] := F[I];
      end;
    if EmitClrN > 0 then
    begin
      EmitSlots(STAT_Y, BAR_H, StatRows);
      EmitClrN := 0;
    end;
  end
  else
  begin
    for I := 0 to NF - 1 do
    begin
      if F[I] <> '' then Dummy := BandText(FX[I], 13, BAR_H, C_WHITE, F[I]);
      StatS[I] := F[I];
    end;
    Dummy := BandText(XR, 13, BAR_H, C_WHITE, R);
    Dummy := BandText(8, 13, BAR_H, C_WHITE, L);
    if H <> '' then Dummy := BandText(X, 13, BAR_H, C_WHITE, H);
    for I := 0 to BAR_H - 1 do StatInk[I] := RowMax[I] >= 0;
    EmitTo := StatRows;
    EmitBand(STAT_Y, BAR_H);
    EmitTo := NIL;
    StatK := K;
    StatOk := True;
  end;
END;

{ the row of the top line: the page's top margin shows above line 0 }
FUNCTION FirstY : Integer;
BEGIN
  if (TopLine = 0) and (NHead = 0) then FirstY := DOC_Y0 + TOP_GAP
  else FirstY := DOC_Y0;
END;

{ ---------------------------------------------------------------
  Reveal Codes (Alt+F3): the cursor's paragraph with its codes in a
  pane below the view, as WordPerfect shows them
  --------------------------------------------------------------- }
CONST
  RV_ROWS = 7;                     { text rows in the pane }
  RV_LH   = 18;
  RV_SEP  = 8;                     { the bar above it: the ruler }
  RV_X0   = PAGE_X0 + 10;
  RV_X1   = PAGE_X1 - 10;
  FMT_NAME : ARRAY[1..9] OF STRING[8] =
    ('Bullet', 'Num', 'Quote', 'Rule', 'H3', 'H4', 'H5', 'H6', 'Table');

{ the ruler, rows Y..Y+RV_SEP-1: the margins, and for the cursor's
  line its indent and tab stops (a table's columns) }
PROCEDURE Ruler(Y : Integer);
VAR
  L : TLine;
  R, X, X0, X1 : Integer;
  Pen : LongInt;

  PROCEDURE Mark(X, R0, R1 : Integer; C : Byte);
  BEGIN
    if (R >= R0) and (R <= R1) and (X >= 0) and (X < SCR_W) then RowBuf[X] := C;
  END;

BEGIN
  L := Lines^[CurLineIdx];
  X0 := TXT_X0 + L.X;  X1 := TXT_X0 + TXT_W;
  for R := 0 to RV_SEP - 1 do
  begin
    FillChar(RowBuf, SCR_W, BAR_C);
    if (R >= 3) and (R <= 4) then
      for X := TXT_X0 to X1 - 1 do RowBuf[X] := C_DGRAY;
    Mark(TXT_X0 - 1, 0, 7, C_WHITE);  Mark(TXT_X0, 0, 7, C_WHITE);
    Mark(X1 - 1, 0, 7, C_WHITE);  Mark(X1, 0, 7, C_WHITE);
    if L.X > 0 then
    begin
      Mark(X0 - 1, 1, 6, C_YELLOW);  Mark(X0, 1, 6, C_YELLOW);
    end;
    if L.Img < 0 then
    begin
      Pen := L.Tw;
      while Pen + 32 < LongInt(X1 - X0) * 64 do
      begin
        X := X0 + Integer(Pen DIV 64);
        if FmtAt(ParaHead(L.Start)) AND F_KIND = F_TABLE then
        begin
          Mark(X - 1, 1, 6, C_YELLOW);  Mark(X, 1, 6, C_YELLOW);
        end
        else
          Mark(X, 2, 5, C_WHITE);
        if L.Tw < 64 then Pen := LongInt(X1 - X0) * 64
        else Pen := Pen + L.Tw;
      end;
    end;
    PutRow(Y + R, RowBuf);
  end;
END;

PROCEDURE DrawReveal;
VAR
  PS, PE, P, NextLS : Word;
  LI, Row, CurRow, Want, R0, Y, R : Integer;
  Pen : LongInt;
  Draw : Boolean;
  A, B0, Bit : Byte;
  Col0 : Byte;
  S : STRING[40];

  FUNCTION Wid(S : STRING; Code : Boolean) : LongInt;
  VAR
    I : Integer;
    W : LongInt;
    D : PSetData;
  BEGIN
    if Code then D := SD(UiBold) else D := SD(UiSet);
    W := 0;
    for I := 1 to Length(S) do
      if (GlyOf[S[I]] <> 255) then
        W := W + PGlyphs(D)^[GlyOf[S[I]]].Adv;
    Wid := W;
  END;

  { room for W more on this row, else the next }
  PROCEDURE Room(W : LongInt);
  BEGIN
    if (Pen + W > LongInt(RV_X1) * 64) and (Pen > LongInt(RV_X0) * 64) then
    begin
      Inc(Row);
      Pen := LongInt(RV_X0) * 64;
    end;
  END;

  { a piece: text (one character) or a code; IsCur: the cursor's }
  PROCEDURE Emit(S : STRING; Code, IsCur : Boolean);
  VAR
    W : LongInt;
    I, X0, X1 : Integer;
    D : PSetData;
    G : PGlyph;
  BEGIN
    W := Wid(S, Code);
    Room(W);
    if IsCur then CurRow := Row;
    if Draw and (Row = Want) then
    begin
      X0 := (Pen + 32) SHR 6;  X1 := (Pen + W + 32) SHR 6;
      if X1 > X0 then
      begin
        if IsCur then FillChar(BgCol[X0], X1 - X0, SEL_C);
        if Code then FillChar(FgCol[X0], X1 - X0, C_BLUE)
        else FillChar(FgCol[X0], X1 - X0, C_BLACK);
      end;
      if Code then D := SD(UiBold) else D := SD(UiSet);
      W := 0;
      for I := 1 to Length(S) do
        if (S[I] > ' ') and (GlyOf[S[I]] <> 255) then
        begin
          G := @PGlyphs(D)^[GlyOf[S[I]]];
          PutGlyph(D, G, Integer((Pen + W + 32) SHR 6), 13, RV_LH);
          W := W + G^.Adv;
        end
        else if S[I] = ' ' then W := W + PGlyphs(D)^[0].Adv;
    end;
    Pen := Pen + Wid(S, Code);
  END;

  { the codes between the style B0 and attribute A }
  PROCEDURE Codes(A : Byte);
  VAR
    D0, D1 : Byte;
    C0, C1 : Byte;
  BEGIN
    D0 := 0;  D1 := 0;
    if B0 AND A_BOLD <> 0 then D0 := D0 OR 1;
    if B0 AND A_ITAL <> 0 then D0 := D0 OR 2;
    if StyDec(B0) AND ST_U <> 0 then D0 := D0 OR 4;
    if StyDec(B0) AND ST_S <> 0 then D0 := D0 OR 8;
    if A AND A_BOLD <> 0 then D1 := D1 OR 1;
    if A AND A_ITAL <> 0 then D1 := D1 OR 2;
    if StyDec(A) AND ST_U <> 0 then D1 := D1 OR 4;
    if StyDec(A) AND ST_S <> 0 then D1 := D1 OR 8;
    { offs first, then ons }
    if (D0 AND 8 <> 0) and (D1 AND 8 = 0) then Emit('[strk]', True, False);
    if (D0 AND 4 <> 0) and (D1 AND 4 = 0) then Emit('[und]', True, False);
    if (D0 AND 2 <> 0) and (D1 AND 2 = 0) then Emit('[ital]', True, False);
    if (D0 AND 1 <> 0) and (D1 AND 1 = 0) then Emit('[bold]', True, False);
    if (StyHl(B0) <> 0) and (StyHl(A) <> StyHl(B0)) then
      Emit('[mark]', True, False);
    C0 := StyCol(B0);  C1 := StyCol(A);
    if C1 <> C0 then Emit('[' + COL_NAME[C1] + ']', True, False);
    if (StyHl(A) <> 0) and (StyHl(A) <> StyHl(B0)) then
      if StyHl(A) = 1 then Emit('[Mark]', True, False)
      else Emit('[Mark ' + COL_NAME[HL_COL[StyHl(A)]] + ']', True, False);
    if (D0 AND 1 = 0) and (D1 AND 1 <> 0) then Emit('[Bold]', True, False);
    if (D0 AND 2 = 0) and (D1 AND 2 <> 0) then Emit('[Ital]', True, False);
    if (D0 AND 4 = 0) and (D1 AND 4 <> 0) then Emit('[Und]', True, False);
    if (D0 AND 8 = 0) and (D1 AND 8 <> 0) then Emit('[Strk]', True, False);
    B0 := A;
  END;

  { the paragraph's pieces, all of them }
  PROCEDURE Walk;
  VAR
    Q : Word;
    W : LongInt;
    Mask : Byte;
  BEGIN
    Row := 0;  Pen := LongInt(RV_X0) * 64;
    P := PS;
    LI := LineOf(PS) + 1;
    if LI < NLines then NextLS := Lines^[LI].Start else NextLS := $FFFF;
    { the paragraph's style: headings are bold anyway }
    A := 0;
    if (P < PE) and (Txt^[P] = CH_FMT) then
    begin
      Bit := Att^[P];
      if (Bit AND F_KIND >= 1) and (Bit AND F_KIND <= 9) then
      begin
        S := FMT_NAME[Bit AND F_KIND];
        if Bit AND F_LVL <> 0 then S := S + ' 2';
        Emit('[' + S + ']', True, False);
      end;
      Inc(P);
    end;
    if P < PE then A := Att^[P];
    case A SHR 6 of
      1: Emit('[H1]', True, False);
      2: Emit('[H2]', True, False);
      3: Emit('[Mono]', True, False);
    end;
    B0 := A AND A_CLS;                { a style from black, plain }
    Mask := $FF;
    if (A SHR 6 = 1) or (A SHR 6 = 2) then Mask := $FF XOR A_BOLD;
    B0 := B0 OR (A AND NOT Mask);
    while P < PE do
    begin
      while P >= NextLS do
      begin
        if (P > PS) and (Txt^[P - 1] <> CH_PARA) and (Txt^[P - 1] <> CH_IMG) then
          Emit('[SRt]', True, False);
        Inc(LI);
        if LI < NLines then NextLS := Lines^[LI].Start else NextLS := $FFFF;
      end;
      if Txt^[P] = CH_IMG then
        Emit('[Image ' + Img[Att^[P] AND 7].Name + ']', True, P = Cur)
      else if Txt^[P] = CH_TAB then
        Emit('[Tab]', True, P = Cur)
      else if Txt^[P] = CH_PARA then
      begin
        Codes(B0 AND A_CLS);
        Emit('[HRt]', True, P = Cur);
      end
      else if Txt^[P] <> CH_FMT then
      begin
        Codes(Att^[P] OR (B0 AND NOT Mask AND A_BOLD));
        { a word goes to the next row whole, if it fits there }
        if (Txt^[P] <> ' ') and ((P = PS) or (Txt^[P - 1] = ' ')) then
        begin
          Q := P;  W := 0;
          while (Q < PE) and (Txt^[Q] > ' ') do
          begin
            W := W + Wid(Txt^[Q], False);
            Inc(Q);
          end;
          if W < LongInt(RV_X1 - RV_X0) * 64 then Room(W);
        end;
        Emit(Txt^[P], False, P = Cur);
      end;
      Inc(P);
    end;
    if (Cur = PE) and ((PE = 0) or (Txt^[PE - 1] <> CH_PARA)) then
      Emit(' ', False, True);
  END;

BEGIN
  PS := ParaStart(Cur);
  PE := ParaEnd(Cur);
  if Cur >= PE then PE := Cur;
  { first the rows, to find the cursor's }
  Draw := False;  CurRow := 0;
  Walk;
  R0 := CurRow - RV_ROWS DIV 2;
  if R0 > Row - RV_ROWS + 1 then R0 := Row - RV_ROWS + 1;
  if R0 < 0 then R0 := 0;
  Y := ViewY1 + 1;
  Ruler(Y);
  Y := Y + RV_SEP;
  Draw := True;
  for R := 0 to RV_ROWS - 1 do
  begin
    Move(PageBg, BgCol, SCR_W);
    FillChar(FgCol, SCR_W, C_BLACK);
    Want := R0 + R;
    if Want <= Row then Walk;
    EmitBand(Y, RV_LH);
    Y := Y + RV_LH;
  end;
END;

{ Alt+F3: the pane on or off }
PROCEDURE ToggleReveal;
BEGIN
  RevealOn := not RevealOn;
  if RevealOn then ViewY1 := DOC_Y1 - RV_SEP - RV_ROWS * RV_LH
  else ViewY1 := DOC_Y1;
  FullRedraw := True;
  EnsureVisible;
END;

{ how many rows the document moves up when the top line goes from A
  to B (negative: down); stops counting at DOC_H }
FUNCTION ViewDelta(A, B : Integer) : LongInt;
VAR
  I, Lo, Hi : Integer;
  D : LongInt;
BEGIN
  if A < B then
  begin
    Lo := A;  Hi := B;
  end
  else
  begin
    Lo := B;  Hi := A;
  end;
  D := 0;
  if (Lo = 0) and (NHead = 0) then D := TOP_GAP;
  I := Lo;
  while (I < Hi) and (D < DOC_H) do
  begin
    D := D + Lines^[I].H;
    Inc(I);
  end;
  if A > B then D := -D;
  ViewDelta := D;
END;

{ Draw what changed.  A new top line scrolls in hardware when the lines
  between the old and the new top line kept their layout: the window
  start moves by their height, the rows that come into view (E0..E1)
  are drawn beyond the old window, and ShowBase shows them at once.
  When the window would leave VRAM it starts again (a rebase: a full
  redraw), with room to go on in the same direction. }
PROCEDURE Redraw;
VAR
  I, E0, E1, Y0, Lo : Integer;
  Y, T0, D : LongInt;
  Reshow : Boolean;
BEGIN
  T0 := GetTicks;
  E0 := 1;  E1 := 0;
  if RevealOn and (TopLine <> DrawnTop) then FullRedraw := True;
  { the pointer is in the rows: off while they move, on again after }
  Reshow := PtrOn and (TopLine <> DrawnTop) and not FullRedraw;
  if Reshow then PtrHide;
  if (TopLine <> DrawnTop) and not FullRedraw then
  begin
    if ((LayoutMin < 0) or ((LayoutMin >= TopLine) and
        (LayoutMin >= DrawnTop))) and
       (TopLine < NLines) and (DrawnTop < NLines) then
      D := ViewDelta(DrawnTop, TopLine)
    else
      D := DOC_H;
    if Abs(D) >= DOC_H then FullRedraw := True
    else if (VBase + D < VB_MIN) or (VBase + D > VbMax) then
    begin
      if D > 0 then VBase := VB_MIN + VB_ROOM
      else VBase := VbMax - VB_ROOM;
      ForgetDoc;
      ShowBase;                    { then draw it in view }
      Inc(Rebases);
      FullRedraw := True;
    end
    else
    begin
      VBase := VBase + Integer(D);
      if D > 0 then
      begin
        E0 := DOC_H - Integer(D);  E1 := DOC_Y1;
      end
      else
      begin
        E0 := 0;  E1 := -Integer(D) - 1;
      end;
      for I := E0 to E1 do RowKnown[Slot(I)] := False;
    end;
  end;
  if FullRedraw then
  begin
    E0 := DOC_Y0;  E1 := ViewY1;
  end;
  Y0 := FirstY;
  if (E0 <= E1) and (E0 < Y0) then
    if E1 < Y0 - 1 then FillBg(E0, E1) else FillBg(E0, Y0 - 1);
  Y := Y0;
  I := TopLine;
  while (I < NLines) and (Y <= ViewY1) do
  begin
    if (DirtyA >= 0) and (I >= DirtyA) and (DirtyEnd or (I <= DirtyB)) then
      RenderLine(I, Integer(Y), ViewY1 - Integer(Y) + 1)
    else if (Y <= E1) and (Y + Lines^[I].H - 1 >= E0) then
    begin
      { only scrolled into view: emit just the rows that came in }
      ClipLo := E0;  ClipHi := E1;
      RenderLine(I, Integer(Y), ViewY1 - Integer(Y) + 1);
      ClipLo := 0;  ClipHi := SCR_H - 1;
    end;
    Y := Y + Lines^[I].H;
    Inc(I);
  end;
  if Y <= ViewY1 then
    if DirtyEnd or FullRedraw then FillBg(Integer(Y), ViewY1)
    else if E0 <= E1 then
    begin
      if Y > E0 then Lo := Integer(Y) else Lo := E0;
      if Lo <= E1 then FillBg(Lo, E1);
    end;
  if RevealOn then DrawReveal;
  ShowBase;
  if Reshow then
  begin
    PtrOn := True;
    RedrawRows(PtrY, PtrY + PTR_H - 1);
  end;
  DrawnTop := TopLine;  LayoutMin := -1;
  DirtyA := -1;  DirtyB := -1;  DirtyEnd := False;  FullRedraw := False;
  LastMs := (GetTicks - T0) * 55;
  DrawStatus;
END;

{ ---------------------------------------------------------------
  The mouse pointer over the editor
  --------------------------------------------------------------- }
{ draw screen rows Y0..Y1 again as they are: document, pane, bar }
PROCEDURE RedrawRows(Y0, Y1 : Integer);
VAR
  I, Hi, Lo : Integer;
  Y : LongInt;
BEGIN
  if Y0 < 0 then Y0 := 0;
  if Y1 > SCR_H - 1 then Y1 := SCR_H - 1;
  if Y0 > Y1 then Exit;
  if Y0 <= ViewY1 then
  begin
    Hi := Y1;
    if Hi > ViewY1 then Hi := ViewY1;
    ClipLo := Y0;  ClipHi := Hi;
    Y := FirstY;
    if Y > Y0 then
      if Y - 1 < Hi then FillBg(Y0, Integer(Y) - 1) else FillBg(Y0, Hi);
    I := TopLine;
    while (I < NLines) and (Y <= Hi) do
    begin
      if Y + Lines^[I].H - 1 >= Y0 then
        RenderLine(I, Integer(Y), ViewY1 - Integer(Y) + 1);
      Y := Y + Lines^[I].H;
      Inc(I);
    end;
    if Y <= Hi then
    begin
      if Y > Y0 then Lo := Integer(Y) else Lo := Y0;
      FillBg(Lo, Hi);
    end;
    ClipLo := 0;  ClipHi := SCR_H - 1;
  end;
  if RevealOn and (Y1 > ViewY1) and (Y0 <= DOC_Y1) then DrawReveal;
  if Y1 >= STAT_Y then
  begin
    StatOk := False;               { all of it, not just what changed }
    DrawStatus;
  end;
END;

{ the pointer to X, Y: rows it leaves get their own pixels back, rows
  it stays in are poked again, rows it comes to are drawn }
PROCEDURE MovePointer(X, Y : Integer);
VAR
  R, OY, A, B : Integer;
BEGIN
  if PtrOn and (X = PtrX) and (Y = PtrY) then Exit;
  if not PtrOn then
  begin
    PtrX := X;  PtrY := Y;  PtrOn := True;
    RedrawRows(Y, Y + PTR_H - 1);
    Exit;
  end;
  OY := PtrY;
  Move(PtrSave^, PtrOld^, SizeOf(TPtrRows));
  PtrX := X;  PtrY := Y;
  for R := 0 to PTR_H - 1 do
    if OY + R < SCR_H then PutRow(OY + R, PtrOld^[R]);
  { rows of the new place the old one did not hold }
  A := Y;  B := Y + PTR_H - 1;
  if (A >= OY) and (A < OY + PTR_H) then A := OY + PTR_H;
  if (B >= OY) and (B < OY + PTR_H) then B := OY - 1;
  if A <= B then RedrawRows(A, B);
END;

{ the line at screen row Y; above or below the view the one beyond
  it (dragging there scrolls) }
FUNCTION LineAtY(Y : Integer) : Integer;
VAR
  I : Integer;
  YL : LongInt;
BEGIN
  YL := FirstY;
  I := TopLine;
  if Y < YL then
  begin
    if I > 0 then Dec(I);
  end
  else
  begin
    while (I < NLines - 1) and (YL + Lines^[I].H <= Y) and (YL <= ViewY1) do
    begin
      YL := YL + Lines^[I].H;
      Inc(I);
    end;
  end;
  LineAtY := I;
END;

{ the highest top line that still fills the document area }
FUNCTION MaxTop : Integer;
VAR
  I : Integer;
  H : LongInt;
BEGIN
  I := NLines;  H := 0;
  while (I > 0) and (H + Lines^[I - 1].H <= ViewY1 - DOC_Y0 - TOP_GAP + 1) do
  begin
    Dec(I);
    H := H + Lines^[I].H;
  end;
  MaxTop := I;
END;

PROCEDURE EnsureVisible;
VAR Y : LongInt;
    I : Integer;
BEGIN
  CurLineIdx := LineOf(Cur);
  if TopLine > NLines - 1 then
  begin
    TopLine := NLines - 1;
  end;
  if CurLineIdx < TopLine then
  begin
    TopLine := CurLineIdx;
  end
  else
  begin
    Y := FirstY;
    for I := TopLine to CurLineIdx do Y := Y + Lines^[I].H;
    while (Y > ViewY1 + 1) and (TopLine < CurLineIdx) do
    begin
      Y := Y - Lines^[TopLine].H;
      if (TopLine = 0) and (NHead = 0) then Y := Y - TOP_GAP;
      Inc(TopLine);
    end;
  end;
END;


{ make position A of the whole document part of the window, with its
  margins as far as the document has them, and put the cursor there }
PROCEDURE WinSeek(A : LongInt);
VAR
  Done : Boolean;
  Iter : Integer;
BEGIN
  if A < 0 then A := 0;
  if A > DocLen then A := DocLen;
  SelA := -1;  MarkMode := False;
  Done := not WinOk;  Iter := 0;
  while not Done do
  begin
    Inc(Iter);
    if (NHead > 0) and (A < HeadLen) then
    begin
      Cur := 0;  TopLine := 0;
      if not RoomFor(HeadS^[NHead - 1]) then
        if PushTail(WIN_MARGIN) then;
      Done := not PullHead;
    end
    else if (NTail > 0) and (A >= HeadLen + TLen) then
    begin
      Cur := TLen;  TopLine := RealLines - 1;
      if not RoomFor(TailS^[NTail - 1]) then
        if PushHead(RealLines - 1 - WIN_MARGIN) then;
      Done := not PullTail;
    end
    else
      Done := True;
    if Iter > 4000 then Done := True;
  end;
  if A < HeadLen then Cur := 0
  else if A - HeadLen > TLen then Cur := TLen
  else Cur := Word(A - HeadLen);
  EnsureVisible;
  WinBalance;
  EnsureVisible;
END;

{ where segment J of stack S lies on it }
FUNCTION SegAt(S, J : Integer) : LongInt;
VAR
  I : Integer;
  A : LongInt;
BEGIN
  A := 0;
  for I := 0 to J - 1 do
    if S = 0 then A := A + SegBytes(HeadS^[I])
    else A := A + SegBytes(TailS^[I]);
  SegAt := A;
END;

FUNCTION MaxSegLen : Word;
VAR
  I : Integer;
  M : Word;
BEGIN
  M := 1;
  for I := 0 to NHead - 1 do if HeadS^[I].Len > M then M := HeadS^[I].Len;
  for I := 0 to NTail - 1 do if TailS^[I].Len > M then M := TailS^[I].Len;
  MaxSegLen := M;
END;

{ the two buffers DocPart copies a stored part into (none while the
  document is all in the window); False, and none, when the heap is
  short even after letting the glyph sets go }
FUNCTION PartBufs(VAR TB : PTextBuf; VAR AB : PAttBuf; VAR ML : Word) : Boolean;
BEGIN
  TB := NIL;  AB := NIL;  ML := 0;
  PartBufs := True;
  if NHead + NTail = 0 then Exit;
  ML := MaxSegLen;
  if HeapFor(ML) then GetMem(TB, ML);
  if TB <> NIL then
    if HeapFor(ML) then GetMem(AB, ML)
    else
    begin
      FreeMem(TB, ML);  TB := NIL;
    end;
  if AB = NIL then
  begin
    ML := 0;  PartBufs := False;
  end;
END;

FUNCTION DocParts : Integer;
BEGIN
  DocParts := NHead + 1 + NTail;
END;

{ part K of the whole document, in order: the segments before the
  window, the window, the segments after it; a part from the store is
  read into T and A (MaxSegLen bytes each) }
PROCEDURE DocPart(K : Integer; T : PTextBuf; A : PAttBuf;
                  VAR PT : PTextBuf; VAR PA : PAttBuf; VAR N : Word);
VAR
  J, S : Integer;
  G : TSeg;
  At : LongInt;
BEGIN
  if K = NHead then
  begin
    PT := Txt;  PA := Att;  N := TLen;
  end
  else
  begin
    if K < NHead then
    begin
      S := 0;  J := K;  G := HeadS^[J];
    end
    else
    begin
      S := 1;  J := NTail - 1 - (K - NHead - 1);  G := TailS^[J];
    end;
    At := SegAt(S, J);
    N := G.Len;
    if not (StRead(S, At, T^, N) and StRead(S, At + N, A^, N)) then N := 0;
    PT := T;  PA := A;
  end;
END;

{ ===============================================================
  Editing
  =============================================================== }

{ ===============================================================
  The page: paper and margins (Shift+F8)
  =============================================================== }
{ the geometry from Paper and MarginT (75 dpi: 1/10 mm * 75 / 254);
  the screen's white page stays A4 wide }
PROCEDURE SetPage;
VAR
  ML, MR, MT, MB, PW : Integer;
BEGIN
  if Paper = 1 then
  begin
    PAGE_H := 825;  PW := 638;  PCL_X0 := 75;      { 8.5 x 11 in }
  end
  else
  begin
    PAGE_H := 877;  PW := 620;  PCL_X0 := 71;      { 210 x 297 mm }
  end;
  ML := Round(MarginT[0] * 75.0 / 254);  MR := Round(MarginT[1] * 75.0 / 254);
  MT := Round(MarginT[2] * 75.0 / 254);  MB := Round(MarginT[3] * 75.0 / 254);
  TXT_X0 := PAGE_X0 + ML;
  TXT_W := PW - ML - MR;
  if TXT_X0 + TXT_W > PAGE_X1 + 1 then TXT_W := PAGE_X1 + 1 - TXT_X0;
  if TXT_W < 120 then TXT_W := 120;
  PG_TOP := MT;  PG_BOT := MB;
  TabW64 := Word(Round(TabMm * 75.0 * 64 / 254));
  BODY_H := PAGE_H - MT - MB;
  if BODY_H < 200 then BODY_H := 200;
END;

{ the whole document laid out again (new margins): the window, then
  every segment, moving the window to the end and back, so that the
  segments keep the new heights and page places }
PROCEDURE Reflow;
VAR Pos : LongInt;
BEGIN
  Pos := HeadLen + Cur;
  LayoutAll;
  if WinOk and (NHead + NTail > 0) then
  begin
    WinSeek(0);
    WinSeek(DocLen);
    WinSeek(Pos);
  end
  else
    Cur := Word(Pos);
  ItmPos := -1;
  FullRedraw := True;
END;

{ ===============================================================
  Undo
  Every change of the text goes through InsertAt, DeleteAt and
  SetAttrs, and they record it in the log of the current action;
  positions are those of the whole document, so the window may move
  in between.  The first change of a key starts a new log; typing on
  goes into the same one (HandleKey).
  =============================================================== }
PROCEDURE UndoClear;
BEGIN
  UndoL[0]^.NS := 0;  UndoL[0]^.Ok := False;
  UndoL[1]^.NS := 0;  UndoL[1]^.Ok := False;
  UndoOpen := False;
END;

PROCEDURE UndoStart;
BEGIN
  if UndoOpen then Exit;
  with UndoL[UndoCur]^ do
  begin
    NS := 0;  Used := 0;  Ok := True;
  end;
  UndoOpen := True;
END;

{ a new step with Bytes of data, or False (then the action cannot be
  undone) }
FUNCTION UndoAdd(Kind : Byte; P : Word; N, Bytes : Word) : Boolean;
BEGIN
  UndoStart;
  UndoAdd := False;
  with UndoL[UndoCur]^ do
  begin
    if not Ok then Exit;
    if (NS >= UNDO_STEPS) or (LongInt(Used) + Bytes > UNDO_BYTES) then
    begin
      Ok := False;  Exit;
    end;
    S[NS].Kind := Kind;  S[NS].Pos := HeadLen + P;
    S[NS].N := N;  S[NS].Ofs := Used;
    Inc(NS);
    Used := Used + Bytes;
  end;
  UndoAdd := True;
END;

PROCEDURE UndoIns(P, N : Word);
BEGIN
  UndoStart;
  with UndoL[UndoCur]^ do
    if Ok and (NS > 0) and (S[NS - 1].Kind = U_INS) and
       (S[NS - 1].Pos + S[NS - 1].N = HeadLen + P) then
      S[NS - 1].N := S[NS - 1].N + N           { typing on }
    else if UndoAdd(U_INS, P, N, 0) then;
END;

PROCEDURE UndoDel(P, N : Word);
BEGIN
  if UndoAdd(U_DEL, P, N, 2 * N) then
    with UndoL[UndoCur]^ do
    begin
      Move(Txt^[P], B[S[NS - 1].Ofs], N);
      Move(Att^[P], B[S[NS - 1].Ofs + N], N);
    end;
END;

PROCEDURE UndoAtt(P, N : Word);
BEGIN
  if UndoAdd(U_ATT, P, N, N) then
    with UndoL[UndoCur]^ do
      Move(Att^[P], B[S[NS - 1].Ofs], N);
END;

{ the undo logs keep image slot Slot in use }
FUNCTION UndoUsesImg(Slot : Integer) : Boolean;
VAR
  L, I : Integer;
  P : Word;
  U : Boolean;
BEGIN
  U := False;
  for L := 0 to 1 do
    with UndoL[L]^ do
      if Ok then
        for I := 0 to NS - 1 do
          if (S[I].Kind = U_DEL) and (S[I].N > 0) then
            for P := 0 to S[I].N - 1 do
              if (Chr(B[S[I].Ofs + P]) = CH_IMG) and
                 (B[S[I].Ofs + S[I].N + P] = Slot) then U := True;
  UndoUsesImg := U;
END;

{ A..B-1 holds a format code or a paragraph mark: item numbers after
  it may change }
FUNCTION HasCode(A, B : Word) : Boolean;
VAR H : Boolean;
BEGIN
  H := False;
  while (A < B) and not H do
  begin
    if (Txt^[A] = CH_FMT) or (Txt^[A] = CH_PARA) then H := True;
    Inc(A);
  end;
  HasCode := H;
END;

FUNCTION InsertAt(P : Word; VAR S; VAR A; N : Word) : Boolean;
BEGIN
  InsertAt := False;
  if N = 0 then Exit;
  if LongInt(TLen) + N > MAX_TEXT then
  begin
    Msg := 'The document is full';
    Exit;
  end;
  if NLines > MAX_LINES - 50 then
  begin
    Msg := 'Too many lines';
    Exit;
  end;
  UndoIns(P, N);
  Move(Txt^[P], Txt^[P + N], TLen - P);
  Move(Att^[P], Att^[P + N], TLen - P);
  Move(S, Txt^[P], N);
  Move(A, Att^[P], N);
  TLen := TLen + N;
  ItmPos := -1;
  Relayout(P, P, N);
  if HasCode(P, P + N) then MarkDirtyToEnd(LineOf(P));
  Modified := True;
  InsertAt := True;
END;

PROCEDURE DeleteAt(P, N : Word);
VAR Code : Boolean;
BEGIN
  if N = 0 then Exit;
  if P + N > TLen then N := TLen - P;
  if N = 0 then Exit;
  UndoDel(P, N);
  Code := HasCode(P, P + N);
  ItmPos := -1;
  Move(Txt^[P + N], Txt^[P], TLen - P - N);
  Move(Att^[P + N], Att^[P], TLen - P - N);
  TLen := TLen - N;
  Relayout(P, P + N, -Integer(N));
  if Code then MarkDirtyToEnd(LineOf(P));
  Modified := True;
END;

PROCEDURE DeleteSel;
VAR A, B : Word;
BEGIN
  if not HasSel then Exit;
  SelRange(A, B);
  DeleteAt(A, B - A);
  Cur := A;
  SelA := -1;
END;

PROCEDURE TypeChar(C : Char; A : Byte);
BEGIN
  DeleteSel;
  if InsertAt(Cur, C, A, 1) then Inc(Cur);
END;

{ set Mask bits of the attributes in A..B-1 to Value (images keep
  their slot number) }
PROCEDURE SetAttrs(A, B : Word; Mask, Value : Byte);
VAR P : Word;
BEGIN
  if B <= A then Exit;
  UndoAtt(A, B - A);
  for P := A to B - 1 do
    if (Txt^[P] <> CH_IMG) and (Txt^[P] <> CH_FMT) then
      Att^[P] := (Att^[P] AND NOT Mask) OR (Value AND Mask);
  Relayout(A, B, 0);
  Modified := True;
END;

FUNCTION ParaStart(P : Word) : Word;
BEGIN
  while (P > 0) and (Txt^[P - 1] <> CH_PARA) and (Txt^[P - 1] <> CH_IMG) do
    Dec(P);
  ParaStart := P;
END;

FUNCTION ParaEnd(P : Word) : Word;
BEGIN
  while (P < TLen) and (Txt^[P] <> CH_PARA) and (Txt^[P] <> CH_IMG) do Inc(P);
  if (P < TLen) and (Txt^[P] = CH_PARA) then Inc(P);
  ParaEnd := P;
END;

PROCEDURE SetStyle(Cls : Byte);
VAR
  A, B : Word;
  V : Byte;
BEGIN
  V := Cls SHL 6;
  if (Cls = 1) or (Cls = 2) then V := V OR A_BOLD;
  if HasSel then SelRange(A, B) else begin A := Cur; B := Cur; end;
  A := ParaStart(A);
  if B > A then B := ParaEnd(B - 1) else B := ParaEnd(B);
  SetAttrs(A, B, A_CLS OR A_BOLD, V);
  CurAttr := (CurAttr AND NOT (A_CLS OR A_BOLD)) OR V;
END;

{ ---------------------------------------------------------------
  Style slots: colour, underline, strikethrough (MdSty)
  --------------------------------------------------------------- }
VAR
  StyKeep : Word;                  { slots just taken, not in the text yet }

{ every slot that nothing uses any more is made free: the window, the
  segments, the clipboard, the undo logs and the typing style keep
  theirs, and those in Keep }
PROCEDURE StyReclaim(Keep : Word);
VAR
  U, P : Word;
  I, L : Integer;

  PROCEDURE M(A : Byte);
  BEGIN
    U := U OR (Word(1) SHL (A AND 15));
  END;

BEGIN
  U := Keep OR 1;
  M(CurAttr);
  if TLen > 0 then
    for P := 0 to TLen - 1 do
      if (Txt^[P] <> CH_IMG) and (Txt^[P] <> CH_FMT) then M(Att^[P]);
  for I := 0 to NHead - 1 do U := U OR HeadS^[I].Cols;
  for I := 0 to NTail - 1 do U := U OR TailS^[I].Cols;
  if ClipN > 0 then
    for P := 0 to ClipN - 1 do
      if (ClipT^[P] <> CH_IMG) and (ClipT^[P] <> CH_FMT) then M(ClipA^[P]);
  for L := 0 to 1 do
    with UndoL[L]^ do
      if Ok then
        for I := 0 to NS - 1 do
          if S[I].N > 0 then
            if S[I].Kind = U_DEL then
            begin
              for P := 0 to S[I].N - 1 do
                if (Chr(B[S[I].Ofs + P]) <> CH_IMG) and
                   (Chr(B[S[I].Ofs + P]) <> CH_FMT) then
                  M(B[S[I].Ofs + S[I].N + P]);
            end
            else if S[I].Kind = U_ATT then
              for P := 0 to S[I].N - 1 do M(B[S[I].Ofs + P]);
  for I := 1 to 15 do
    if U AND (Word(1) SHL I) = 0 then MdSty[I] := ST_FREE;
END;

{ the slot for colour Col with decoration Dec: one there, a free one,
  or one freed; -1 if all sixteen are in use }
FUNCTION StyFor(Col, Dec : Byte) : Integer;
VAR S : Integer;
BEGIN
  S := MdSlot(Col, Dec);
  if S < 0 then
  begin
    StyReclaim(StyKeep);
    S := MdSlot(Col, Dec);
  end;
  if S >= 0 then StyKeep := StyKeep OR (Word(1) SHL S);
  StyFor := S;
END;

{ slot S changed: Op 0 to colour V, 1 decoration V on, 2 off, 3 to
  highlight V }
FUNCTION StyChanged(S : Integer; Op, V : Byte) : Integer;
VAR C, D : Byte;
BEGIN
  C := StyCol(S);  D := StyDec(S) OR (StyHl(S) SHL ST_HLSH);
  case Op of
    0: C := V;
    1: D := D OR V;
    2: D := D AND NOT V;
    3: D := (D AND NOT ST_HL) OR (V SHL ST_HLSH);
  end;
  StyChanged := StyFor(C, D);
END;

{ the same for the text A..B-1, or the typing style if A = B }
PROCEDURE StyApply(A, B : Word; Op, V : Byte);
VAR
  Map : ARRAY[0..15] OF Integer;
  Need : Word;
  P : Word;
  I : Integer;
  Ok : Boolean;
BEGIN
  StyKeep := 0;  Ok := True;
  if A = B then
  begin
    I := StyChanged(CurAttr AND 15, Op, V);
    if I < 0 then Ok := False
    else CurAttr := (CurAttr AND $F0) OR I;
  end
  else
  begin
    Need := 0;
    for P := A to B - 1 do
      if (Txt^[P] <> CH_IMG) and (Txt^[P] <> CH_FMT) then
        Need := Need OR (Word(1) SHL (Att^[P] AND 15));
    for I := 0 to 15 do
    begin
      Map[I] := I;
      if Need AND (Word(1) SHL I) <> 0 then
      begin
        Map[I] := StyChanged(I, Op, V);
        if Map[I] < 0 then Ok := False;
      end;
    end;
    if Ok then
    begin
      UndoAtt(A, B - A);
      for P := A to B - 1 do
        if (Txt^[P] <> CH_IMG) and (Txt^[P] <> CH_FMT) then
          Att^[P] := (Att^[P] AND $F0) OR Map[Att^[P] AND 15];
      Relayout(A, B, 0);
      Modified := True;
    end;
  end;
  if not Ok then Msg := 'All 16 colour styles are in use';
END;

{ Alt+U / Alt+K: underline or strikethrough on or off, for the
  selection (as its first character has it) or the typing style }
PROCEDURE ToggleDeco(Bit : Byte);
VAR
  A, B, P : Word;
  On : Boolean;
BEGIN
  if HasSel then
  begin
    SelRange(A, B);
    P := A;
    while (P < B - 1) and (Txt^[P] <= ' ') do Inc(P);
    On := StyDec(Att^[P]) AND Bit = 0;
  end
  else
  begin
    A := 0;  B := 0;
    On := StyDec(CurAttr) AND Bit = 0;
  end;
  if On then StyApply(A, B, 1, Bit) else StyApply(A, B, 2, Bit);
  if Msg = '' then
  begin
    if Bit = ST_U then Msg := 'Underline' else Msg := 'Strikethrough';
    if On then Msg := Msg + ' on' else Msg := Msg + ' off';
  end;
END;

PROCEDURE ToggleBits(Bit : Byte);
VAR A, B : Word;
BEGIN
  if HasSel then
  begin
    SelRange(A, B);
    if Att^[A] AND Bit <> 0 then SetAttrs(A, B, Bit, 0)
    else SetAttrs(A, B, Bit, Bit);
  end
  else
    CurAttr := CurAttr XOR Bit;
END;

PROCEDURE NextColour;
VAR
  A, B : Word;
  C : Byte;
BEGIN
  if HasSel then
  begin
    SelRange(A, B);
    C := (StyCol(Att^[A]) + 1) MOD 15;
    StyApply(A, B, 0, C);
  end
  else
  begin
    C := (StyCol(CurAttr) + 1) MOD 15;
    StyApply(0, 0, 0, C);
  end;
  if Msg = '' then Msg := COL_NAME[C];
END;

{ Alt+P: the highlighter, none -> yellow -> green -> none, for the
  selection (as its first letter has it) or the typing style }
PROCEDURE NextMark;
VAR
  A, B, P : Word;
  H : Byte;
BEGIN
  if HasSel then
  begin
    SelRange(A, B);
    P := A;
    while (P < B - 1) and (Txt^[P] <= ' ') do Inc(P);
    H := (StyHl(Att^[P]) + 1) MOD (HL_N + 1);
  end
  else
  begin
    A := 0;  B := 0;
    H := (StyHl(CurAttr) + 1) MOD (HL_N + 1);
  end;
  StyApply(A, B, 3, H);
  if Msg = '' then
    if H = 0 then Msg := 'Highlight off'
    else Msg := 'Highlight ' + COL_NAME[HL_COL[H]] + '  (Alt+P: next)';
END;

PROCEDURE CopySel;
VAR A, B : Word;
BEGIN
  if not HasSel then Exit;
  SelRange(A, B);
  if B - A > MAX_CLIP then
  begin
    Msg := 'Selection too long to copy';
    Exit;
  end;
  ClipN := B - A;
  Move(Txt^[A], ClipT^, ClipN);
  Move(Att^[A], ClipA^, ClipN);
  Msg := IntStr(ClipN) + ' characters copied';
END;

PROCEDURE Paste;
BEGIN
  if ClipN = 0 then Exit;
  DeleteSel;
  if InsertAt(Cur, ClipT^, ClipA^, ClipN) then Cur := Cur + ClipN;
END;


{ ===============================================================
  Paragraph formats
  =============================================================== }
{ a format code that is not first in its paragraph (after a join or
  a paste) goes; positions A..B are checked }
PROCEDURE CleanCodes(A, B : Word);
VAR X : Word;
BEGIN
  if TLen = 0 then Exit;
  if B >= TLen then B := TLen - 1;
  if A > B then Exit;
  X := B + 1;
  while X > A do
  begin
    Dec(X);
    if (Txt^[X] = CH_FMT) and (X > 0) and (Txt^[X - 1] <> CH_PARA) and
       (Txt^[X - 1] <> CH_IMG) then
    begin
      DeleteAt(X, 1);
      if Cur > X then Dec(Cur);
      if SelA > X then Dec(SelA);
    end;
  end;
END;

{ the attribute of the code at P }
PROCEDURE SetCodeAttr(P : Word; V : Byte);
BEGIN
  UndoAtt(P, 1);
  ItmPos := -1;
  Att^[P] := V;
  Relayout(P, P + 1, 0);
  Modified := True;
END;

{ the paragraph at PS gets format F (0: none) }
PROCEDURE SetParaFmt(PS : Word; F : Byte);
VAR
  C : Char;
  A : Byte;
BEGIN
  if FmtAt(PS) <> 0 then
  begin
    if F = 0 then
    begin
      DeleteAt(PS, 1);
      if Cur > PS then Dec(Cur);
      if SelA > PS then Dec(SelA);
    end
    else
      SetCodeAttr(PS, F);
  end
  else if F <> 0 then
  begin
    C := CH_FMT;  A := F;
    if InsertAt(PS, C, A, 1) then
    begin
      if Cur >= PS then Inc(Cur);
      if SelA >= PS then Inc(SelA);
    end;
  end;
  { the numbers of the items after it may change }
  MarkDirtyToEnd(LineOf(PS));
END;

{ the paragraphs of the selection, or the cursor's: their starts, the
  last first (formats change positions after them only) }
FUNCTION ParaRange(VAR A, B : Word) : Boolean;
BEGIN
  if HasSel then SelRange(A, B) else
  begin
    A := Cur;  B := Cur;
  end;
  if B > A then Dec(B);
  A := ParaHead(A);
  ParaRange := True;
END;

{ Alt+L: no list -> bullets -> numbers -> no list; Alt+Q: quote on and
  off (for the paragraph, or every one in the selection) }
PROCEDURE CycleFmt(Quote : Boolean);
VAR
  A, B, PS : Word;
  F0, F, K : Byte;
  Done : Boolean;
BEGIN
  if not ParaRange(A, B) then Exit;
  F0 := FmtAt(A);  K := F0 AND F_KIND;
  if Quote then
  begin
    if K = F_QUOTE then F := 0 else F := F_QUOTE;
  end
  else if K = F_BULLET then F := F_NUM OR (F0 AND F_LVL)
  else if K = F_NUM then F := 0
  else F := F_BULLET;
  PS := ParaHead(B);  Done := False;
  repeat
    K := FmtAt(PS) AND F_KIND;
    if ((PS >= TLen) or (Txt^[PS] <> CH_IMG)) and (K <> F_RULE) and
       (K < F_H3) then
    begin
      if (F <> 0) and (K <> 0) and (FmtAt(PS) AND F_LVL <> 0) and
         (F AND F_KIND <> F_QUOTE) then
        SetParaFmt(PS, F OR F_LVL)               { keeps its level }
      else
        SetParaFmt(PS, F);
    end;
    if PS <= A then Done := True
    else PS := ParaHead(PS - 1);
  until Done;
  case F AND F_KIND of
    F_BULLET: Msg := 'Bullets  (Alt+L: numbers)';
    F_NUM: Msg := 'Numbers  (Alt+L: no list)';
    F_QUOTE: Msg := 'Quote  (Alt+Q: off)';
  else
    Msg := 'No list';
  end;
END;

{ Tab / Shift+Tab at the start of an item: one level in / out }
FUNCTION ItemLevel(Deeper : Boolean) : Boolean;
VAR
  PS : Word;
  F : Byte;
BEGIN
  ItemLevel := False;
  if HasSel or (Cur = 0) then Exit;
  PS := ParaHead(Cur);
  F := FmtAt(PS);
  if (F = 0) or (Cur <> PS + 1) or
     not (F AND F_KIND in [F_BULLET, F_NUM, F_QUOTE]) then Exit;
  if Deeper then F := F OR F_LVL else F := F AND NOT F_LVL;
  SetParaFmt(PS, F);
  ItemLevel := True;
END;

{ Alt+H: a rule before the paragraph }
PROCEDURE InsertRule;
VAR
  PS : Word;
  T : ARRAY[0..1] OF Char;
  A : ARRAY[0..1] OF Byte;
BEGIN
  SelA := -1;
  PS := ParaHead(Cur);
  T[0] := CH_FMT;  A[0] := F_RULE;
  T[1] := CH_PARA;  A[1] := 0;
  if InsertAt(PS, T, A, 2) then Cur := Cur + 2;
  MarkDirtyToEnd(LineOf(PS));
END;

{ the heading level of the paragraph at PS: 1..6, or 0 }
FUNCTION HeadLevel(PS : Word) : Integer;
VAR
  K : Byte;
  P : Word;
BEGIN
  K := FmtAt(PS) AND F_KIND;
  P := PS;
  if K <> 0 then Inc(P);
  if K in [F_H3..F_H6] then HeadLevel := K - F_H3 + 3
  else if K <> 0 then HeadLevel := 0
  else if (P < TLen) and (Att^[P] SHR 6 = 1) then HeadLevel := 1
  else if (P < TLen) and (Att^[P] SHR 6 = 2) then HeadLevel := 2
  else HeadLevel := 0;
END;

{ the paragraphs become heading Level (0: normal text, as F5): level
  1 and 2 are styles; 3 is heading 2's size, 4..6 bold body text,
  marked by a code so Markdown keeps the level }
PROCEDURE SetHeading(Level : Integer);
VAR
  A, B, PS, E : Word;
  K : Byte;
  Done : Boolean;
  Cls : Byte;
BEGIN
  if not ParaRange(A, B) then Exit;
  PS := ParaHead(B);  Done := False;
  repeat
    K := FmtAt(PS) AND F_KIND;
    if (K = 0) or (K in [F_H3..F_H6]) then
    begin
      if Level >= 3 then SetParaFmt(PS, F_H3 + Level - 3)
      else if K <> 0 then SetParaFmt(PS, 0);
    end;
    if PS <= A then Done := True
    else PS := ParaHead(PS - 1);
  until Done;
  case Level of
    1: Cls := 1;
    2, 3: Cls := 2;
  else
    Cls := 0;
  end;
  { the style of the text: SetStyle does it for the paragraphs }
  SetStyle(Cls);
  if Level >= 4 then
  begin
    if not ParaRange(A, B) then Exit;
    E := ParaEnd(B);
    SetAttrs(A, E, A_BOLD, A_BOLD);
    CurAttr := CurAttr OR A_BOLD;
  end;
  if Level >= 3 then
    Msg := 'Heading ' + IntStr(Level) + '  (F7: next level)';
END;

{ F5..F8: F7 on a heading 2..5 makes it one level lower, on a heading
  6 heading 2 again }
PROCEDURE StyleKey(Cls : Integer);
VAR H : Integer;
BEGIN
  if Cls = 2 then
  begin
    H := HeadLevel(ParaHead(Cur));
    if (H >= 2) and (H <= 5) then SetHeading(H + 1)
    else SetHeading(2);
  end
  else if Cls = 1 then SetHeading(1)
  else
  begin
    SetHeading(0);
    if Cls = 3 then SetStyle(3);
  end;
END;

{ Ctrl+Z: the last action backwards, recorded in the other log, so
  that Ctrl+Z again redoes it }
PROCEDURE UndoLast;
VAR
  Src : PUndo;
  I : Integer;
  G : TUStep;
  P, E : Word;
  Ok : Boolean;
BEGIN
  Src := UndoL[UndoCur];
  if (Src^.NS = 0) or not Src^.Ok then
  begin
    if Src^.NS = 0 then Msg := 'Nothing to undo'
    else Msg := 'The last action was too large to undo';
    Exit;
  end;
  UndoCur := 1 - UndoCur;
  UndoOpen := False;
  UndoStart;
  SelA := -1;  MarkMode := False;
  Ok := True;  I := Src^.NS - 1;
  while Ok and (I >= 0) do
  begin
    G := Src^.S[I];
    if G.Kind = U_DEL then E := 0 else E := G.N;
    if (G.Pos < HeadLen) or (G.Pos + E > HeadLen + TLen) then WinSeek(G.Pos);
    if (G.Pos < HeadLen) or (G.Pos + E > HeadLen + TLen) then Ok := False
    else
    begin
      P := Word(G.Pos - HeadLen);
      case G.Kind of
        U_INS: begin
                 DeleteAt(P, G.N);
                 Cur := P;
               end;
        U_DEL: if InsertAt(P, Src^.B[G.Ofs], Src^.B[G.Ofs + G.N], G.N) then
                 Cur := P + G.N
               else
                 Ok := False;
        U_ATT: begin
                 UndoAtt(P, G.N);
                 Move(Src^.B[G.Ofs], Att^[P], G.N);
                 ItmPos := -1;
                 Relayout(P, P + G.N, 0);
                 Modified := True;
                 Cur := P;
               end;
      end;
    end;
    Dec(I);
  end;
  Src^.NS := 0;
  if Ok then Msg := 'Undone  (Ctrl+Z again: redo)'
  else Msg := 'Undo stopped: the text does not fit';
END;

{ ===============================================================
  Images
  =============================================================== }
FUNCTION ImgInUse(S : Integer) : Boolean;
VAR P : Word;
    U : Boolean;
    I : Integer;
BEGIN
  U := False;
  if TLen > 0 then
  for P := 0 to TLen - 1 do
    if (Txt^[P] = CH_IMG) and (Att^[P] = S) then U := True;
  if ClipN > 0 then
    for P := 0 to ClipN - 1 do
      if (ClipT^[P] = CH_IMG) and (ClipA^[P] = S) then U := True;
  for I := 0 to NHead - 1 do
    if HeadS^[I].Imgs AND (1 SHL S) <> 0 then U := True;
  for I := 0 to NTail - 1 do
    if TailS^[I].Imgs AND (1 SHL S) <> 0 then U := True;
  if UndoUsesImg(S) then U := True;
  ImgInUse := U;
END;

PROCEDURE FreeImg(S : Integer);
BEGIN
  if Img[S].Used then
    if Img[S].EH <> 0 then EmsFree(Img[S].EH)
    else FreeMem(Img[S].Enc, LongInt(Img[S].W) * Img[S].H);
  Img[S].Used := False;
  Img[S].EH := 0;
  Img[S].Name := '';
END;


{ read a GIF (CEGGIF) or a binary PGM, shrink it to the text width
  and IMG_MAXH (each pixel the mean of the source pixels it covers),
  encode every row once (grey ramp in entries 16..190) }
FUNCTION LoadImage(Name : STRING; S : Integer) : Boolean;
TYPE
  TSums = ARRAY[0..1023] OF LongInt;   { the text width at most }
  TEnds = ARRAY[0..1023] OF Word;
VAR
  F : FILE;
  W, H, MaxV, OW, OH, X, Y, SY, OX, Got, EH, RPP : Word;
  SEnd, N : LongInt;
  Buf : PSetData;
  Sums : ^TSums;
  Ends : ^TEnds;
  Tok : STRING;
  Row : TCegRow;
  Ch : Char;
  Gif, Ok : Boolean;

  FUNCTION NextTok : STRING;
  VAR T : STRING;
  BEGIN
    T := '';
    repeat
      BlockRead(F, Ch, 1, Got);
      if Ch = '#' then
        while (Got = 1) and (Ch <> #10) do BlockRead(F, Ch, 1, Got);
    until (Got = 0) or (Ch > ' ');
    while (Got = 1) and (Ch > ' ') do
    begin
      T := T + Ch;
      BlockRead(F, Ch, 1, Got);
    end;
    NextTok := T;
  END;

  FUNCTION Num(T : STRING) : Word;
  VAR V : Word;
      E : Integer;
  BEGIN
    Val(T, V, E);
    if E <> 0 then V := 0;
    Num := V;
  END;

  PROCEDURE Quit(E : STRING);
  BEGIN
    if Gif then GifClose else Close(F);
    Msg := E;
  END;

BEGIN
  LoadImage := False;
  Assign(F, Name);
  {$I-}
  Reset(F, 1);
  {$I+}
  if IOResult <> 0 then
  begin
    Msg := 'Cannot open ' + Name;
    Exit;
  end;
  Tok := NextTok;
  Gif := Copy(Tok, 1, 3) = 'GIF';
  if Gif then
  begin
    Close(F);
    if not GifOpen(Name, W, H) then
    begin
      Msg := GifErr;
      Exit;
    end;
    MaxV := 255;
  end
  else
  begin
    W := Num(NextTok);  H := Num(NextTok);  MaxV := Num(NextTok);
    if (Tok <> 'P5') or (W = 0) or (H = 0) or (MaxV = 0) or (MaxV > 255) or
       (W > 65520) then
    begin
      Quit(Name + ' is neither a GIF nor an 8-bit binary PGM');
      Exit;
    end;
  end;
  { in EMS up to the text width x IMG_MAXH, in the heap up to
    IMG_MAXPIX pixels }
  FreeImg(S);
  EH := 0;
  OW := W;  OH := H;
  if OW > TXT_W then
  begin
    OW := TXT_W;
    OH := LongInt(H) * OW DIV W;
  end;
  if OH > IMG_MAXH then
  begin
    OH := IMG_MAXH;
    OW := LongInt(W) * OH DIV H;
  end;
  if OW = 0 then OW := 1;
  if OH = 0 then OH := 1;
  RPP := EMS_PAGE DIV OW;
  if UseEms and EmsOk then
    if not EmsAlloc((OH + RPP - 1) DIV RPP, EH) then EH := 0;
  if EH = 0 then
    while LongInt(OW) * OH > IMG_MAXPIX do
    begin
      Dec(OW);
      OH := LongInt(H) * OW DIV W;
      if OH = 0 then OH := 1;
    end;
  N := LongInt(W) + 6 * OW;
  if EH = 0 then Ok := HeapForAll(N + LongInt(OW) * OH, LongInt(OW) * OH)
  else Ok := HeapForAll(N, W);
  if not Ok then
  begin
    if EH <> 0 then EmsFree(EH);
    Quit(Name + ': too large for memory');
    Exit;
  end;
  GetMem(Buf, W);
  GetMem(Sums, OW * 4);
  GetMem(Ends, OW * 2);
  { output column X takes source columns up to Ends^[X] - 1 }
  for X := 0 to OW - 1 do
    Ends^[X] := (LongInt(X + 1) * W + OW - 1) DIV OW;
  Img[S].EH := EH;  Img[S].RPP := RPP;  Img[S].W := OW;
  if EH = 0 then GetMem(Img[S].Enc, LongInt(OW) * OH);
  SY := 0;
  for Y := 0 to OH - 1 do
  begin
    FillChar(Sums^, OW * 4, 0);
    SEnd := (LongInt(Y + 1) * H + OH - 1) DIV OH;
    N := SEnd - SY;
    while SY < SEnd do
    begin
      if Gif then GifRow(Buf^)
      else BlockRead(F, Buf^, W, Got);
      OX := 0;
      for X := 0 to W - 1 do
      begin
        if X = Ends^[OX] then Inc(OX);
        Inc(Sums^[OX], Buf^[X]);
      end;
      Inc(SY);
    end;
    SY := SEnd;
    X := 0;
    for OX := 0 to OW - 1 do
    begin
      PosRow^[OX] := (Sums^[OX] / (N * (Ends^[OX] - X))) * 255.0 / MaxV *
                     CEG_RAMP_LAST / 255.0;
      X := Ends^[OX];
    end;
    CegEncodeRange(PosRow^, Row, 0, OW - 1);
    Move(Row, ImgRow(S, Y)^, OW);
    Progress('Reading ' + Name, Y + 1, OH);
  end;
  FreeMem(Ends, OW * 2);
  FreeMem(Sums, OW * 4);
  FreeMem(Buf, W);
  if Gif then GifClose else Close(F);
  Img[S].Used := True;
  Img[S].W := OW;  Img[S].H := OH;
  Img[S].Name := Name;
  LoadImage := True;
END;

{ the slot that already holds this file, or -1: an image used twice
  is read, encoded, kept and saved only once }
FUNCTION SlotOf(Name : STRING) : Integer;
VAR S, R : Integer;
BEGIN
  R := -1;
  Name := UpStr(Name);
  for S := MAX_IMG - 1 downto 0 do
    if Img[S].Used and (UpStr(Img[S].Name) = Name) then R := S;
  SlotOf := R;
END;

FUNCTION FreeSlot : Integer;
VAR S, R : Integer;
BEGIN
  R := -1;
  for S := MAX_IMG - 1 downto 0 do
    if not Img[S].Used then R := S;
  if R < 0 then
    for S := MAX_IMG - 1 downto 0 do
      if not ImgInUse(S) then
      begin
        FreeImg(S);
        R := S;
      end;
  FreeSlot := R;
END;

PROCEDURE InsertImage(Name : STRING);
VAR
  S : Integer;
  T : ARRAY[0..2] OF Char;
  A : ARRAY[0..2] OF Byte;
  N : Word;
BEGIN
  S := SlotOf(Name);
  if S < 0 then
  begin
    S := FreeSlot;
    if S < 0 then
    begin
      Msg := 'All ' + IntStr(MAX_IMG) + ' image slots are in use';
      Exit;
    end;
    if not LoadImage(Name, S) then Exit;
  end;
  DeleteSel;
  N := 0;
  if (Cur > 0) and (Txt^[Cur - 1] <> CH_PARA) then
  begin
    T[N] := CH_PARA;  A[N] := CurAttr;  Inc(N);
  end;
  T[N] := CH_IMG;  A[N] := S;  Inc(N);
  T[N] := CH_PARA;  A[N] := CurAttr;  Inc(N);
  if InsertAt(Cur, T, A, N) then Cur := Cur + N;
  Msg := Name + ': ' + IntStr(Img[S].W) + ' x ' + IntStr(Img[S].H);
END;

{ ===============================================================
  Files
  =============================================================== }
FUNCTION IsCGW(Name : STRING) : Boolean;
BEGIN
  IsCGW := Pos('.CGW', UpStr(Name)) > 0;
END;

{ for CEGMD: a slot's file name; load a file into an unused slot }
{$F+}
FUNCTION MdImageName(S : Integer) : STRING;
BEGIN
  MdImageName := Img[S].Name;
END;

FUNCTION MdLoadImage(Name : STRING) : Integer;
VAR S, R : Integer;
BEGIN
  R := SlotOf(Name);
  if R < 0 then
  begin
    for S := MAX_IMG - 1 downto 0 do
      if not Img[S].Used then R := S;
    if R >= 0 then
      if not LoadImage(Name, R) then R := -1;
  end;
  MdLoadImage := R;
END;

VAR LoadName : STRING[79];         { the file LoadDoc reads }

PROCEDURE MdProg(Done, Total : LongInt);
BEGIN
  Progress('Opening ' + LoadName, Done, Total);
END;
{$F-}

PROCEDURE NewDoc;
VAR S : Integer;
BEGIN
  for S := 0 to MAX_IMG - 1 do FreeImg(S);
  TLen := 0;  Cur := 0;  SelA := -1;  TopLine := 0;
  CurAttr := 0;  Modified := False;  ClipN := 0;
  WinReset;
  UndoClear;
  ItmPos := -1;
  Justify := False;  Hyphen := False;  PrnGrey := False;
  MdStyReset;
  Paper := 0;  NumPos := 0;  HeaderS := '';
  Move(MARGIN0, MarginT, SizeOf(MarginT));
  TabMm := 127;
  SetPage;
END;

FUNCTION SaveDoc(Name : STRING) : Boolean;
VAR
  F : FILE;
  Magic : ARRAY[0..3] OF Char;
  S, K : Integer;
  N : STRING[79];
  P, ML, NP : Word;
  B : Byte;
  TB, PT : PTextBuf;
  AB, PA : PAttBuf;
  DL : LongInt;
  W : Word;
  Row : TCegRow;
BEGIN
  SaveDoc := False;
  { the parts in the store come out through two buffers: get them
    before the old file is overwritten }
  if not PartBufs(TB, AB, ML) then
  begin
    Msg := 'Not enough memory to save ' + Name;
    Exit;
  end;
  Assign(F, Name);
  {$I-}
  Rewrite(F, 1);
  {$I+}
  if IOResult <> 0 then
  begin
    Msg := 'Cannot write ' + Name;
    if ML > 0 then
    begin
      FreeMem(TB, ML);  FreeMem(AB, ML);
    end;
    Exit;
  end;
  if IsCGW(Name) then
  begin
    { CGW3: the length, all the text, all the attributes, the image
      names, the style slots, the page settings, then every image
      encoded (width, height, rows), so opening needs no PGM }
    Magic := 'CGW3';
    BlockWrite(F, Magic, 4);
    DL := DocLen;
    BlockWrite(F, DL, 4);
    for S := 0 to 1 do
      for K := 0 to DocParts - 1 do
      begin
        DocPart(K, TB, AB, PT, PA, NP);
        if NP > 0 then
          if S = 0 then BlockWrite(F, PT^, NP) else BlockWrite(F, PA^, NP);
      end;
    for S := 0 to MAX_IMG - 1 do
    begin
      FillChar(N, SizeOf(N), 0);
      if Img[S].Used and ImgInUse(S) then N := Img[S].Name;
      BlockWrite(F, N, 80);
    end;
    BlockWrite(F, MdSty, 16);
    MdSettingsOut;
    W := Ord(MdJustify) OR (Ord(MdHyph) SHL 1) OR (Ord(MdGrey) SHL 2);
    BlockWrite(F, W, 2);
    W := Word(MdNumPos);  BlockWrite(F, W, 2);
    W := Word(MdPaper);  BlockWrite(F, W, 2);
    W := Word(MdTabs);  BlockWrite(F, W, 2);
    for S := 0 to 3 do
    begin
      W := Word(MdMargin[S]);  BlockWrite(F, W, 2);
    end;
    N := MdHeader;
    BlockWrite(F, N, 80);
    for S := 0 to MAX_IMG - 1 do
      if Img[S].Used and ImgInUse(S) then
      begin
        BlockWrite(F, Img[S].W, 2);  BlockWrite(F, Img[S].H, 2);
        for K := 0 to Img[S].H - 1 do
        begin
          Move(ImgRow(S, K)^, Row, Img[S].W);
          BlockWrite(F, Row, Img[S].W);
        end;
      end
      else
      begin
        W := 0;  BlockWrite(F, W, 2);  BlockWrite(F, W, 2);
      end;
  end
  else
  begin
    { the document part by part (only the window, if it is all) }
    for K := 0 to DocParts - 1 do
    begin
      DocPart(K, TB, AB, PT, PA, NP);
      MdSettingsOut;
      if IsMd(Name) then
        MdWritePart(F, PMdText(PT), PMdAttr(PA), NP, MdImageName,
                    K = 0, K = DocParts - 1)
      else
        { plain text: paragraphs as CR LF, images left out }
        if NP > 0 then
        for P := 0 to NP - 1 do
          if PT^[P] = CH_PARA then
          begin
            B := 13;  BlockWrite(F, B, 1);
            B := 10;  BlockWrite(F, B, 1);
          end
          else if PT^[P] = CH_FMT then
          begin
            { lists, quotes and rules as in a plain mail }
            case PA^[P] AND F_KIND of
              F_BULLET, F_NUM: N := '- ';
              F_QUOTE: N := '> ';
              F_RULE: N := '----------';
            else
              N := '';
            end;
            if PA^[P] AND F_LVL <> 0 then N := '  ' + N;
            if N <> '' then BlockWrite(F, N[1], Length(N));
          end
          else if PT^[P] >= #128 then
          begin
            B := Ord(L1ToDos[PT^[P]]);     { the DOS code page }
            if B = 0 then B := Ord('?');
            BlockWrite(F, B, 1);
          end
          else if PT^[P] <> CH_IMG then
            BlockWrite(F, PT^[P], 1);
    end;
  end;
  if ML > 0 then
  begin
    FreeMem(TB, ML);  FreeMem(AB, ML);
  end;
  Close(F);
  DocName := Name;
  Modified := False;
  Msg := 'Saved ' + Name;
  SaveDoc := True;
END;

{ an image stored in a CGW3 file: W x H encoded rows into slot S,
  in EMS or the heap as LoadImage would put them; False (and the rows
  skipped) when there is no room or the file is cut short }
FUNCTION ImgFromFile(VAR F : FILE; S : Integer; W, H : Word;
                     Name : STRING) : Boolean;
VAR
  EH, RPP, Y, Got : Word;
  Ok : Boolean;
  Row : TCegRow;
BEGIN
  ImgFromFile := False;
  FreeImg(S);
  Ok := (W <= TXT_W) and (H <= IMG_MAXH);
  EH := 0;  RPP := 1;
  if Ok then
  begin
    RPP := EMS_PAGE DIV W;
    if UseEms and EmsOk then
      if not EmsAlloc((H + RPP - 1) DIV RPP, EH) then EH := 0;
    if EH = 0 then
      Ok := (LongInt(W) * H <= IMG_MAXPIX) and
            (HeapFree > LongInt(W) * H + 1024);
  end;
  if not Ok then
  begin
    Seek(F, FilePos(F) + LongInt(W) * H);
    Exit;
  end;
  Img[S].EH := EH;  Img[S].RPP := RPP;  Img[S].W := W;
  if EH = 0 then GetMem(Img[S].Enc, LongInt(W) * H);
  Img[S].Used := True;  Img[S].H := H;  Img[S].Name := Name;
  Y := 0;  Got := W;
  while (Y < H) and (Got = W) do
  begin
    BlockRead(F, Row, W, Got);
    Move(Row, ImgRow(S, Y)^, W);
    Inc(Y);
  end;
  if Got <> W then FreeImg(S) else ImgFromFile := True;
END;

{ the rest of a CGW2/CGW3 file (after its magic): first the end of
  the file (images, style slots, page settings: a spill needs the
  image heights and the page), then the text into the window,
  spilling to the store as it grows.  CGW2 names the images (read
  from their PGM files), CGW3 also holds them encoded. }
PROCEDURE LoadCgw2(VAR F : FILE; V3 : Boolean);
VAR
  DL, Pos, Tail : LongInt;
  N : STRING[79];
  Names : ARRAY[0..MAX_IMG - 1] OF STRING[79];
  S : Integer;
  W, H, Got, K : Word;
  Bad : Boolean;
BEGIN
  BlockRead(F, DL, 4, Got);
  if (Got <> 4) or (DL < 0) then
  begin
    Msg := 'Not a CEGWRITE document';
    Exit;
  end;
  Tail := 8 + 2 * DL;
  {$I-}
  Seek(F, Tail);
  {$I+}
  if IOResult <> 0 then
  begin
    Msg := 'The file is cut short';
    Exit;
  end;
  Bad := False;
  for S := 0 to MAX_IMG - 1 do
  begin
    BlockRead(F, Names[S], 80, Got);
    if Got <> 80 then Names[S] := '';
  end;
  BlockRead(F, MdSty, 16, Got);
  BlockRead(F, W, 2, Got);
  MdJustify := W AND 1 <> 0;  MdHyph := W AND 2 <> 0;
  MdGrey := W AND 4 <> 0;
  BlockRead(F, W, 2, Got);  MdNumPos := Integer(W);
  BlockRead(F, W, 2, Got);  MdPaper := Integer(W);
  BlockRead(F, W, 2, Got);  MdTabs := Integer(W);
  for S := 0 to 3 do
  begin
    BlockRead(F, W, 2, Got);  MdMargin[S] := Integer(W);
  end;
  BlockRead(F, N, 80, Got);  MdHeader := N;
  for S := 0 to MAX_IMG - 1 do
  begin
    W := 0;  H := 0;
    if V3 then
    begin
      BlockRead(F, W, 2, Got);
      if Got = 2 then BlockRead(F, H, 2, Got);
      if Got <> 2 then
      begin
        W := 0;  H := 0;
      end;
    end;
    { an image that does not fit as it is: read its PGM again }
    if (W = 0) or (H = 0) or not ImgFromFile(F, S, W, H, Names[S]) then
      if Names[S] <> '' then
        if not LoadImage(Names[S], S) then Bad := True;
  end;
  Msg := '';                       { a missing image does not stop the text }
  MdSettingsIn;
  Pos := 0;
  while (Pos < DL) and (Msg = '') do
  begin
    K := 8192;
    if DL - Pos < K then K := Word(DL - Pos);
    if TLen + K > MAX_TEXT - 1 then K := MAX_TEXT - 1 - TLen;
    if K = 0 then Msg := 'Too long for memory: the end is cut off'
    else
    begin
      Seek(F, 8 + Pos);
      BlockRead(F, Txt^[TLen], K, Got);
      Seek(F, 8 + DL + Pos);
      BlockRead(F, Att^[TLen], K, Got);
      TLen := TLen + K;  Pos := Pos + K;
      Progress('Opening ' + LoadName, Pos, DL);
      if WinOk and (TLen > WIN_HIGH) and (Pos < DL) then WinSpill(TLen);
    end;
  end;
  if (Msg = '') and Bad then Msg := 'Some images are missing';
END;

FUNCTION LoadDoc(Name : STRING) : Boolean;
VAR
  F : FILE;
  Magic : ARRAY[0..3] OF Char;
  S : Integer;
  N : STRING[79];
  L, Got, P, BP : Word;
  RB : PSetData;
  Ch : Char;
  Bad : Boolean;
BEGIN
  LoadDoc := False;
  LoadName := Name;
  Assign(F, Name);
  {$I-}
  Reset(F, 1);
  {$I+}
  if IOResult <> 0 then
  begin
    Msg := 'Cannot open ' + Name;
    Exit;
  end;
  NewDoc;
  if HeapFor(32768) then;          { room to read: the glyph sets come back }
  MdSettingsOut;                   { a spill reads the page from these }
  if IsCGW(Name) then
  begin
    BlockRead(F, Magic, 4, Got);
    L := 0;
    if Magic[3] = '1' then BlockRead(F, L, 2, Got);
    if (Magic[0] = 'C') and ((Magic[3] = '2') or (Magic[3] = '3')) then
    begin
      LoadCgw2(F, Magic[3] = '3');
      Close(F);
      if Msg = '' then Msg := 'Opened ' + Name;
    end
    else if (Magic[0] <> 'C') or (Magic[3] <> '1') or (L > MAX_TEXT) then
    begin
      Close(F);
      Msg := Name + ': not a CEGWRITE document';
      LayoutAll;
      Exit;
    end
    else
    begin
      { CGW1: one window of text, three image names, maybe the slots }
      TLen := L;
      if L > 0 then
      begin
        BlockRead(F, Txt^, L, Got);
        BlockRead(F, Att^, L, Got);
      end;
      Bad := False;
      for S := 0 to CGW_IMG - 1 do
      begin
        BlockRead(F, N, 80, Got);
        if (Got = 80) and (N <> '') then
          if not LoadImage(N, S) then Bad := True;
      end;
      BlockRead(F, Magic, 4, Got);
      if (Got = 4) and (Magic[0] = 'S') and (Magic[3] = '1') then
        BlockRead(F, MdSty, 16, Got);
      Close(F);
      if Bad then Msg := 'Some images are missing' else Msg := 'Opened ' + Name;
    end;
  end
  else if IsMd(Name) then
  begin
    Msg := 'Opened ' + Name;
    { a long document goes to the store as it is read }
    if WinOk then
    begin
      MdSpill := WinSpill;  MdSpillAt := WIN_HIGH;
    end;
    MdProgress := MdProg;  MdProgOn := ProgOn;
    MdReadDoc(F, PMdText(Txt), PMdAttr(Att), TLen, MAX_TEXT, MdLoadImage);
    MdProgOn := False;
    MdSettingsIn;
    MdSpillAt := 0;
    Close(F);
    if MdNoMem then Msg := 'Not enough memory to read ' + Name
    else if MdFull then Msg := Name + ': too long, the end is cut off'
    else if MdMissing > 0 then
      Msg := IntStr(MdMissing) + ' image(s) missing or no free slot';
  end
  else
  begin
    { plain text: CR LF / LF -> paragraph, TAB -> 4 spaces }
    TLen := 0;
    if HeapFree < 2048 + 1024 then Got := 0
    else
    begin
      GetMem(RB, 2048);
      Got := 1;
    end;
    BP := 0;
    if Got > 0 then
    begin
      Got := 0;
      repeat
        if BP >= Got then
        begin
          BlockRead(F, RB^, 2048, Got);
          BP := 0;
        end;
        if BP < Got then
        begin
          Ch := Chr(RB^[BP]);  Inc(BP);
          if Ch = #10 then Ch := CH_PARA
          else if Ch = #13 then Ch := #0
          else if Ch = #9 then Ch := CH_TAB
          else if Ch >= #128 then
          begin
            Ch := DosToL1[Ch];           { the DOS code page }
            if Ch = #0 then Ch := '?';
          end
          else if Ch < ' ' then Ch := '?';
          if (Ch <> #0) and (TLen < MAX_TEXT) then
          begin
            Txt^[TLen] := Ch;  Att^[TLen] := 0;  Inc(TLen);
            if (Ch = CH_PARA) and WinOk and (TLen > WIN_HIGH) then
              WinSpill(TLen);
          end;
        end;
      until Got = 0;
      FreeMem(RB, 2048);
      Msg := 'Opened ' + Name + ' as plain text';
    end
    else Msg := 'Not enough memory to read ' + Name;
    Close(F);
  end;
  DocName := Name;
  LayoutAll;
  if NLines >= MAX_LINES then Msg := 'Too many lines: the end is cut off';
  { read to the end: back to the start }
  if NHead > 0 then
  begin
    WinSeek(0);
    TopLine := 0;
    Msg := Msg + '  (' + IntStr((DocLen + 1023) DIV 1024) + ' KB)';
  end;
  Cur := 0;
  UpdateTypeAttr;
  FullRedraw := True;
  LoadDoc := True;
END;


BEGIN
  DcT := NIL;  DcA := NIL;  DcSeg := -1;  ItmPos := -1;
END.
