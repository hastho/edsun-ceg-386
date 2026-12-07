{===================================================================
  CEGTXTC.PAS  --  800x600 mono desktop with anti-aliased text,
                   CEG Mode C (Advanced-4) vs. plain 16 greys

  Prototype for the "GEOS sees black and white" 800x600x16 driver.
  A GEOS-style window (frame, dithered title bar, icons) with
  outline text, rendered three ways from the same ink coverage:

    C  CEG Mode C: solids 0 (black) and 7 (white) plus blend codes,
       placed by a row encoder that follows the HW-measured rules
       (see CEGMODE.INC header / CEGMODEC.INC):
         - exact black/white need solid runs; a solid after a solid
           shows itself but sets A := its left neighbour
         - a solid after a code is hidden and only sets B
         - codes blend A and B in linear light, A share
           (2(C-8)+1)/16, so a black/white pair spans 6..94 %
       Long white/black runs: [code + hidden solid] head, solid body,
       [code + hidden solid of the other colour] tail before an edge,
       so the pair is (black, white) again when the edge codes come.
       Short runs: codes only (94 % white / 6 % black).
    G  CEG off, 16-grey palette (entry k = light k/15): what any
       16-colour VGA can do for mono AA without CEG.
    A  CEG off, 1-bit threshold: plain mono.

  Pages:  1 = document window   2 = 4x zoom
  Run:    CEGTXTC <page> <mode>   e.g. CEGTXTC 1 C
  Capture names: CEGTXTC_<page><mode>.PNG (status line starts with
  the tag).  Any key quits.

  FPC preview: exact model of the measured chip (CEGMODEC.INC); at
  exit it prints the encoder's error in DAC voltage.
  Build: FPC:  fpc -Mtp -O2 CEGTXTC.PAS
         TPC:  tpc CEGTXTC.PAS
===================================================================}

PROGRAM CEGTXTC;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
  {$M 16384, 0, 655360}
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
{$I CEGMODEC.INC}
{$I CEGFONT.INC}

CONST
  OUTL_W    = CMC_W;
  OUTL_HMAX = 64;

{$I CEGOUTL.INC}

CONST
  CK = 0;
  CW = 7;
  M_CEG   = 0;
  M_GREY  = 1;
  M_ALIAS = 2;

  { window geometry }
  WX0 = 16;   WX1 = 783;
  WY0 = 8;    WY1 = 575;
  TB0 = 9;    TB1 = 30;           { title bar rows (dither) }
  TBX0 = 220; TBX1 = 580;         { white title box          }
  STAT_Y = 582;                   { status bar (black)       }

  MAXLINES = 24;

TYPE
  TLine = RECORD
    Y0, H : Integer;              { band rows on screen          }
    X, Size : Single;
    Inv : Boolean;                { white text on black          }
    Zoom : Integer;
    T : STRING[90];
  END;

VAR
  Lines   : ARRAY[1..MAXLINES] OF TLine;
  NLines  : Integer;
  Page, Mode : Integer;
  Ink, Tgt, Row : TRowC;
  Ticks   : LongInt;
  Arg     : STRING;
  Ch      : Char;
  ErrSum  : Double;
  ErrN, ErrBig : LongInt;
  {$IFDEF FRONTLINUX}
  GraphDriver, GraphMode : Integer;
  {$ENDIF}

FUNCTION IStr(V : LongInt) : STRING;
VAR S : STRING;
BEGIN
  Str(V, S);
  IStr := S;
END;

FUNCTION GetTicks : LongInt;
BEGIN
  {$IFDEF HARDWARE}
  GetTicks := MemL[$0040 : $006C];
  {$ELSE}
  GetTicks := 0;
  {$ENDIF}
END;

{ ===============================================================
  Row encoder for Mode C (target = light 0..255 per pixel)
  =============================================================== }
VAR
  EA, EB, ELast : Byte;
  ELastSolid    : Boolean;

FUNCTION Cls(L : Byte) : Integer;      { 0 = black, 1 = white, 2 = edge }
BEGIN
  if L >= 248 then Cls := 1
  else if L <= 7 then Cls := 0
  else Cls := 2;
END;

PROCEDURE ESolid(X : Integer; S : Byte);
BEGIN
  if ELastSolid then EA := ELast;      { visible: A := left neighbour }
  EB := S;
  ELastSolid := True;
  ELast := S;
  Row[X] := S;
END;

FUNCTION EBest(L : Byte) : Byte;
{ code whose white share (in light) is nearest to L/255 }
VAR
  C, Best : Integer;
  W, D, BD : Double;
BEGIN
  Best := 15;
  BD := 9.0;
  for C := 8 to 15 do
  begin
    if EA = EB then
    begin
      if EA = CW then W := 1.0 else W := 0.0;
    end
    else if EA = CW then W := CmcShareA(C)
    else W := 1.0 - CmcShareA(C);
    D := Abs(W - L / 255.0);
    if D < BD then begin BD := D; Best := C; end;
  end;
  EBest := Best;
END;

PROCEDURE ECode(X : Integer; C : Byte);
BEGIN
  Row[X] := C;
  ELastSolid := False;
END;

PROCEDURE EncodeC;
VAR
  X, S, E, N, NT, Ty, I, LastBody : Integer;
  Col, Oth : Byte;
BEGIN
  EA := CK;  EB := CK;  ELast := CK;  ELastSolid := True;   { border }
  X := 0;
  while X < CMC_W do
  begin
    Ty := Cls(Tgt[X]);
    S := X;
    E := X;
    while (E + 1 < CMC_W) and (Cls(Tgt[E + 1]) = Ty) do Inc(E);
    if E + 1 < CMC_W then NT := Cls(Tgt[E + 1]) else NT := -1;
    N := E - S + 1;
    if Ty = 2 then
    begin
      { edge pixels: codes; repair a broken pair with a hidden solid }
      for I := S to E do
        if (EA = EB) and not ELastSolid then
        begin
          if EB = CW then ESolid(I, CK) else ESolid(I, CW);
        end
        else
          ECode(I, EBest(Tgt[I]));
    end
    else
    begin
      if Ty = 1 then begin Col := CW; Oth := CK; end
                else begin Col := CK; Oth := CW; end;
      I := S;
      if N < 6 then
      begin
        { short run: one visible solid if possible, then codes }
        if ELastSolid then
        begin
          ESolid(I, Col);
          Inc(I);
        end;
        while I <= E do
        begin
          ECode(I, EBest(Tgt[I]));
          Inc(I);
        end;
      end
      else
      begin
        { head: code + hidden solid (only after a code) }
        if not ELastSolid then
        begin
          ECode(I, EBest(Tgt[I]));
          Inc(I);
          ESolid(I, Col);
          Inc(I);
        end;
        if NT = 2 then LastBody := E - 2 else LastBody := E;
        while I <= LastBody do
        begin
          ESolid(I, Col);
          Inc(I);
        end;
        if NT = 2 then
        begin
          { tail: pair is (Col,Col), so the code shows Col exactly;
            the hidden Oth solid then makes the pair (Col,Oth) }
          ECode(I, 15);
          Inc(I);
          ESolid(I, Oth);
        end;
      end;
    end;
    X := E + 1;
  end;
END;

PROCEDURE EncodeRow;
VAR X : Integer;
BEGIN
  case Mode of
    M_CEG: EncodeC;
    M_GREY:
      for X := 0 to CMC_W - 1 do Row[X] := (Tgt[X] * 15 + 127) DIV 255;
    M_ALIAS:
      for X := 0 to CMC_W - 1 do
        if Tgt[X] >= 128 then Row[X] := CW else Row[X] := CK;
  end;
END;

{ ===============================================================
  Page description.  Ink 0..255 per pixel (255 = black ink); the
  status bar is white text on black (Inv).
  =============================================================== }
PROCEDURE AddLine(Y0, H : Integer; X, Size : Single; Inv : Boolean;
                  Zoom : Integer; T : STRING);
BEGIN
  if NLines < MAXLINES then
  begin
    Inc(NLines);
    Lines[NLines].Y0 := Y0;   Lines[NLines].H := H;
    Lines[NLines].X := X;     Lines[NLines].Size := Size;
    Lines[NLines].Inv := Inv; Lines[NLines].Zoom := Zoom;
    Lines[NLines].T := T;
  end;
END;

PROCEDURE GuiInk(Y : Integer);
{ window chrome and icons as full ink on top of Ink[] }
VAR
  X, IY : Integer;
BEGIN
  if Y >= STAT_Y then
  begin
    { status bar: black background = ink 255 everywhere not text }
    Exit;
  end;
  if (Y < WY0) or (Y > WY1) then Exit;
  if (Y = WY0) or (Y = WY1) or (Y = TB1 + 1) then
  begin
    for X := WX0 to WX1 do Ink[X] := 255;
    Exit;
  end;
  Ink[WX0] := 255;
  Ink[WX1] := 255;
  if (Y >= TB0) and (Y <= TB1) then
    for X := WX0 + 1 to WX1 - 1 do
      if ((X < TBX0) or (X > TBX1)) and Odd(X + Y) then Ink[X] := 255;
  if Page = 1 then
  begin
    { icons next to text rows: solid square and checkerboard }
    IY := Y - 214;
    if (IY >= 0) and (IY < 16) then
    begin
      for X := 700 to 715 do Ink[X] := 255;
      for X := 730 to 745 do
        if Odd((X DIV 2) + (IY DIV 2)) then Ink[X] := 255;
    end;
  end;
END;

PROCEDURE BuildPage;
CONST
  PANG = 'The quick brown fox jumps over the lazy dog 0123456789';
VAR
  Y : Integer;
BEGIN
  NLines := 0;
  if Page = 1 then
  begin
    AddLine(12, 18, TBX0 + 14, 13, False, 1, 'CEGTXTC  mono 800x600  Mode C');
    Y := 44;
    AddLine(Y, 13, 32,  9, False, 1, '9px  ' + PANG);   Y := Y + 17;
    AddLine(Y, 14, 32, 10, False, 1, '10px ' + PANG);   Y := Y + 18;
    AddLine(Y, 15, 32, 11, False, 1, '11px ' + PANG);   Y := Y + 19;
    AddLine(Y, 16, 32, 12, False, 1, '12px ' + PANG);   Y := Y + 21;
    AddLine(Y, 19, 32, 14, False, 1, '14px ' + PANG);   Y := Y + 24;
    AddLine(Y, 24, 32, 18, False, 1, '18px The quick brown fox jumps over'); Y := Y + 34;
    { paragraph, with icons on the first line (rows 214..229) }
    AddLine(212, 14, 32, 10, False, 1,
      'GEOS sees a plain black and white screen. The video driver turns');
    AddLine(228, 14, 32, 10, False, 1,
      'glyph coverage into CEG blend codes, so text gets grey edges while');
    AddLine(244, 14, 32, 10, False, 1,
      'lines, icons and dither patterns stay exact black and white.');
    AddLine(270, 13, 32,  9, False, 1,
      'illicit filliill 1l|!:;,. ijijij   (thin stems, no full pixel)');
  end
  else
  begin
    AddLine(12, 18, TBX0 + 14, 13, False, 1, 'CEGTXTC  4x zoom');
    AddLine(50, 16, 8, 12, False, 4, 'Hamburg');
    AddLine(130, 13, 8.25, 9, False, 4, 'illicit 17');
  end;
  AddLine(STAT_Y + 2, 14, 8, 11, True, 1, '');      { status text later }
END;

{ ===============================================================
  Rendering: per screen row, the text band covering it (if any)
  supplies ink, the GUI is drawn on top, then the encoder runs.
  =============================================================== }
PROCEDURE ResetErr;
BEGIN
  ErrSum := 0.0;  ErrN := 0;  ErrBig := 0;
END;

PROCEDURE MeasureRow;
{ FPC only: displayed vs target, in DAC voltage }
{$IFDEF FRONTLINUX}
VAR
  X : Integer;
  D : Double;
{$ENDIF}
BEGIN
  {$IFDEF FRONTLINUX}
  for X := 0 to CMC_W - 1 do
  begin
    { error in DAC voltage (closer to what the eye sees on a CRT
      than light): target light -> voltage vs displayed voltage }
    D := Abs(CmcOut[X] - CmcVolt(Tgt[X] / 255.0)) / 255.0;
    ErrSum := ErrSum + D;
    Inc(ErrN);
    if D > 0.125 then Inc(ErrBig);
  end;
  {$ENDIF}
END;

PROCEDURE EmitRow(Y : Integer; Inv : Boolean);
VAR X : Integer;
BEGIN
  GuiInk(Y);
  for X := 0 to CMC_W - 1 do
    if Inv or (Y >= STAT_Y) then Tgt[X] := Ink[X]   { white text on black }
    else Tgt[X] := 255 - Ink[X];
  EncodeRow;
  CmcPutRow(Y, Row);
  MeasureRow;
END;

PROCEDURE RenderLine(VAR L : TLine);
VAR
  Y, Z, X, SY : Integer;
  Dummy : Single;
  Src : TRowC;
BEGIN
  ClearBand(L.H);
  Dummy := DrawText(L.X, Round(L.Size * 0.95), L.Size, L.T);
  for SY := 0 to L.H - 1 do
  begin
    InkRow(SY, Src);
    for Z := 0 to L.Zoom - 1 do
    begin
      Y := L.Y0 + SY * L.Zoom + Z;
      if Y < CMC_H then
      begin
        if L.Zoom = 1 then Ink := Src
        else
          for X := 0 to CMC_W - 1 do Ink[X] := Src[X DIV L.Zoom];
        EmitRow(Y, L.Inv);
      end;
    end;
  end;
END;

PROCEDURE RenderPage;
CONST
  MNAME : ARRAY[0..2] OF STRING[6] = ('CEG', 'Grey16', 'Alias');
  MTAG  : ARRAY[0..2] OF Char = ('C', 'G', 'A');
VAR
  Y, I, Next : Integer;
BEGIN
  ResetErr;
  Ticks := GetTicks;
  Y := 0;
  for I := 1 to NLines - 1 do
  begin
    { blank (GUI-only) rows up to the next band }
    while Y < Lines[I].Y0 do
    begin
      FillChar(Ink, SizeOf(Ink), 0);
      EmitRow(Y, False);
      Inc(Y);
    end;
    RenderLine(Lines[I]);
    Y := Lines[I].Y0 + Lines[I].H * Lines[I].Zoom;
  end;
  while Y < STAT_Y do
  begin
    FillChar(Ink, SizeOf(Ink), 0);
    EmitRow(Y, False);
    Inc(Y);
  end;
  Ticks := GetTicks - Ticks;
  { status bar: white text on black }
  Lines[NLines].T := IStr(Page) + MTAG[Mode] + ' Mono ' + MNAME[Mode];
  {$IFDEF HARDWARE}
  Lines[NLines].T := Lines[NLines].T + '  ' + IStr(Ticks * 55) + ' ms';
  {$ENDIF}
  Lines[NLines].T := Lines[NLines].T + '   CEGTXTC <page 1-2> <C G A>   any key quits';
  while Y < Lines[NLines].Y0 do
  begin
    FillChar(Ink, SizeOf(Ink), 0);
    EmitRow(Y, True);
    Inc(Y);
  end;
  RenderLine(Lines[NLines]);
  Y := Lines[NLines].Y0 + Lines[NLines].H;
  while Y < CMC_H do
  begin
    FillChar(Ink, SizeOf(Ink), 0);
    EmitRow(Y, True);
    Inc(Y);
  end;
END;

PROCEDURE LoadPalette;
VAR
  I : Integer;
  V : Byte;
BEGIN
  CmcIdentityAttr;
  for I := 0 to 15 do
  begin
    if Mode = M_GREY then
      V := CmcVolt(I / 15.0)                { entry k = light k/15 }
    else if I = CW then V := 255
    else if I < 8 then V := CmcVolt(I / 7.0)
    else V := 0;
    CegSetPalette(I, V, V, V);
  end;
END;

BEGIN
  Page := 1;
  Mode := M_CEG;
  if ParamCount > 0 then
  begin
    Arg := ParamStr(1);
    if Arg[1] = '2' then Page := 2;
  end;
  if ParamCount > 1 then
  begin
    Arg := ParamStr(2);
    case UpCase(Arg[1]) of
      'G': Mode := M_GREY;
      'A': Mode := M_ALIAS;
    end;
  end;

  OutlInit;
{$IFDEF HARDWARE}
  SetVideoMode($58);
  CmcGcSetup;
{$ELSE}
  WindowTitle := 'CEGTXTC  mono 800x600  Mode C model';
  GraphDriver := VESA;
  GraphMode   := m800x600x16m;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('CEGTXTC: 800x600 true-colour mode not available');
    Halt;
  end;
{$ENDIF}
  CegEnsurePalInit;
  LoadPalette;
  if Mode = M_CEG then SetCegMode(CEG_C);

  BuildPage;
  RenderPage;

  if ParamCount < 3 then Ch := ReadKey;   { CEGTXTC p m Q: quit at once }
  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
  if ErrN > 0 then
    WriteLn('CEGTXTC page ', Page, ' mode ', Mode, ': mean voltage error ',
            ErrSum / ErrN : 0 : 4, ', pixels off by > 1/8: ', ErrBig);
{$ENDIF}
END.
