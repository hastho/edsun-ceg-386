{===================================================================
  CEGWRITE.PAS -- a word processor with hardware anti-aliased text
                  and greyscale images on the Edsun CEG/DAC

  640x480 in 256 colours (WD90C00 mode $5F, bank switched as in
  FRAC640), CEG Mode 15 (Advanced-8 + DPL).  Text is DejaVu Sans and
  Sans Mono, pre-rendered with the fonts' TrueType hinting into
  CEGWRITE.FNT (MKGLYPH.PY wp); the RAMDAC blends every glyph edge.
  Images are 8-bit greyscale PGM files.

  Keys:  arrows, Home/End, PgUp/PgDn, Ctrl+Home/End   move
         Shift + a move key (or Alt+M, then move)      select
         Ctrl+A select all, Ctrl+X/C/V cut/copy/paste
         Enter, Backspace, Del, Tab (4 spaces)
         F1 help  F2 save  F3 open  F4 insert image
         F5 normal  F6 heading 1  F7 heading 2  F8 mono  (paragraph)
         Alt+B bold  Alt+I italic  Alt+C colour  (selection, or
         what you type next)
         Shift+F7 print preview, F10 spelling, Alt+S spelling on/off
         Esc quit
  Command line:  CEGWRITE [file] [K=script] [S=dictionary] [B] [R] [D]
         file   .CGW document, or any other name as plain text
         K=     play keys from a file: text as typed, [name] for a
                key: [L] [R] [U] [D] [HOME] [END] [PGUP] [PGDN] [DEL]
                [BS] [ENTER] [TAB] [ESC] [F1]..[F10] [^A] [^C] [^X]
                [^V] [AB] [AI] [AC] [AM] [AS] [SF7] [S+] [S-] (shift), [Q] quit
         S=     OpenSpellGEOS dictionary (default EN_GB.DCT; S= none)
         B      benchmark: full redraws and line redraws, then quit
                and print the times
         R      reference: Pascal glyph blit and encoder (the DOS
                build uses assembly), for comparison
         D      write every encoded row to CEGWRITE.VRM

  Text encoding (as CEGTX640, measured on the hardware 2026-12-09):
  every run of covered pixels gets [BG] [FG] 223 in front and 223
  after it; coverage goes through the measured code curve.  Text
  colour and background are per column within a line, so the row
  splits into segments of one colour pair (page, selection, colour
  changes); runs never cross a segment boundary.  A run that starts
  too close to the previous one overwrites its last pixels with the
  set-up pair.

  Speed: only lines that changed are drawn again; glyph coverage is
  added and rows are encoded in assembly (BlitGlyph, EncodeSeg,
  FirstDiff; the
  Pascal versions are the reference); each image is encoded once
  when it is loaded, and lines show the cached rows.

  Images: entries 16..190 hold a grey ramp, and CegEncodeRange
  (CEGRASTR.INC) writes each row as runs of two neighbouring ramp
  entries plus blend codes, so gradients have sub-entry steps.  An
  image is at most 512 x 400 pixels and 64000 bytes; larger files are
  reduced by whole factors as they load.

  Document file (.CGW): 'CGW1', length (u16), text bytes, attribute
  bytes, then 3 image file names (80 bytes each, Pascal strings).
  Text: ASCII 32..126, #13 ends a paragraph, #1 is an image (its
  attribute byte is the image slot).  Attribute: bits 0-3 colour,
  bit 4 bold, bit 5 italic, bits 6-7 style (normal, heading 1,
  heading 2, mono).

  Build: FPC:  make CEGWRITE        (Linux preview, VESA 640x480)
         TPC:  tpc CEGWRITE.PAS     (real DOS; needs CEGWRITE.FNT)
  Hardware: ECS 386A / 386DX-25 / IIT 3C87 / WD90C00 / ADV7146KN50
===================================================================}

PROGRAM CEGWRITE;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
  {$M 16384, 0, 655360}
{$ENDIF}

{$DEFINE CEG_SVGA}

USES
  {$IFDEF FRONTLINUX}
  cthreads,
  ptccrt,
  ptcgraph,
  {$ELSE}
  Crt,
  Dos,
  {$ENDIF}
  CEGMD, CEGEMS, CEGPRN, CEGSPELL;

{$I CEGMODE.INC}
{$I CEGRASTR.INC}

CONST
  SCR_W    = CEG_SCR_W;            { 640 }
  SCR_H    = CEG_SCR_H;            { 480 }
  BAR_H    = 18;
  { The document area (rows 0..461) scrolls in hardware: the CRTC start
    address moves a 462-row window through VRAM.  The status bar below
    it is a split screen (line compare): VRAM rows 0..17, which never
    move. }
  DOC_Y0   = 0;
  DOC_H    = SCR_H - BAR_H;        { 462 }
  DOC_Y1   = DOC_H - 1;
  STAT_Y   = SCR_H - BAR_H;        { status bar }
  VRAM_ROWS = 819;                 { 512 KB / 640 }
  VB_MIN   = BAR_H;                { first VRAM row of the window }
  VB_MAX   = VRAM_ROWS - DOC_H;    { 357 }
  VB_ROOM  = 64;                   { rows kept behind after a rebase }
  TOP_GAP  = 8;
  { the page: A4 at 75 dpi, so a pixel is 4 dots of a 300 dpi
    printer; 620 x 877 px, the text column 54 px (18.3 mm) in }
  PAGE_X0  = 10;                   { white page }
  PAGE_X1  = 629;
  PAGE_H   = 877;
  PG_TOP   = 59;                   { top and bottom margins, 20 mm }
  PG_BOT   = 59;
  BODY_H   = PAGE_H - PG_TOP - PG_BOT;
  PB_H     = 8;                    { a page break in the edit view }
  TXT_X0   = 64;                   { text column }
  TXT_W    = 512;
  BAND_MAX = 48;
  MAX_TEXT = 30000;
  MAX_LINES = 2500;
  MAX_CLIP = 4096;
  MAX_IMG  = 8;                    { image slots }
  CGW_IMG  = 3;                    { image names in an old .CGW file }
  IMG_MAXH = 400;
  IMG_MAXPIX = 64000;
  IMG_PAD  = 6;
  GAP      = 4;                    { run bridges up to GAP-1 empty px }
  LEAD     = 3;
  PARA_GAP = 4;
  MAX_SEG  = 64;
  CHUNK    = 32;                   { VRAM write unit for PutRow }
  NCHUNK   = SCR_W DIV CHUNK;
  FNT_NAME = 'CEGWRITE.FNT';
  MAX_SETS = 24;

  C_BLACK = 0;  C_BLUE = 1;  C_LGRAY = 7;  C_DGRAY = 8;
  C_LCYAN = 11;  C_YELLOW = 14;  C_WHITE = 15;
  DESK_C  = C_DGRAY;
  PAGE_C  = C_WHITE;
  BAR_C   = C_BLUE;
  SEL_C   = C_LCYAN;

  A_BOLD = $10;
  A_ITAL = $20;
  A_CLS  = $C0;
  CLS_PPEM : ARRAY[0..3] OF Byte = (13, 24, 17, 13);
  CLS_NAME : ARRAY[0..3] OF STRING[9] = ('Normal', 'Heading 1',
                                         'Heading 2', 'Mono');
  COL_NAME : ARRAY[0..15] OF STRING[12] = (
    'Black', 'Blue', 'Green', 'Cyan', 'Red', 'Magenta', 'Brown',
    'LightGray', 'DarkGray', 'LightBlue', 'LightGreen', 'LightCyan',
    'LightRed', 'LightMagenta', 'Yellow', 'White');

  CH_IMG  = #1;
  CH_PARA = #13;

  { key codes: characters as they are, extended keys 256 + scan }
  K_LEFT = 256 + 75;  K_RIGHT = 256 + 77;  K_UP = 256 + 72;
  K_DOWN = 256 + 80;  K_HOME = 256 + 71;   K_END = 256 + 79;
  K_PGUP = 256 + 73;  K_PGDN = 256 + 81;   K_DEL = 256 + 83;
  K_CHOME = 256 + 119;  K_CEND = 256 + 117;
  K_F1 = 256 + 59;  K_F2 = 256 + 60;  K_F3 = 256 + 61;  K_F4 = 256 + 62;
  K_F5 = 256 + 63;  K_F6 = 256 + 64;  K_F7 = 256 + 65;  K_F8 = 256 + 66;
  K_F9 = 256 + 67;  K_F10 = 256 + 68;
  K_ALTG = 256 + 34;
  K_SF7  = 256 + 90;               { Shift+F7: print preview }
  K_ALTS = 256 + 31;               { Alt+S: spelling on/off }
  { spelling }
  DIC_NAME = 'EN_GB.DCT';          { OpenSpellGEOS dictionary }
  DIC_USER = 'CEGWRITE.DIC';       { the user's own words }
  UL_C     = 12;                   { the wave under unknown words }
  MAX_BAD  = 32;                   { marked words in one line }
  { image gamma: the card shows mid greys brighter than the preview
    (CEGMODE notes: about 1.22 x the gamma-encoded value), so on DOS
    the grey ramp is bent by an exponent; black and white stay }
  NGAMMA = 4;
  GAMMA10 : ARRAY[0..NGAMMA - 1] OF Integer = (10, 13, 16, 20);
  K_ALTB = 256 + 48;  K_ALTI = 256 + 23;  K_ALTC = 256 + 46;
  K_ALTM = 256 + 50;
  K_SHON = 1000;  K_SHOFF = 1001;  K_QUIT = 1002;  K_NONE = 1003;
  K_VERIFY = 1004;  K_SHOT = 1005;  K_RT = 1006;

TYPE
  TSetHdr = PACKED RECORD
    Face, Ppem, Variant, Pad : Byte;
    Asc, Desc, Hgt : Integer;
    Pad2 : Word;
    Ofs, Size : LongInt;
  END;
  TGlyph = PACKED RECORD
    Bm   : Word;
    W, H : Byte;
    Left, Top : ShortInt;
    Adv  : Word;                   { 1/64 pixel }
  END;
  PGlyph   = ^TGlyph;
  TGlyphs  = ARRAY[0..94] OF TGlyph;
  PGlyphs  = ^TGlyphs;
  TAdvTab  = ARRAY[0..94] OF Word;
  PAdvTab  = ^TAdvTab;
  TSetData = ARRAY[0..65519] OF Byte;
  PSetData = ^TSetData;

  TBRow  = ARRAY[0..SCR_W - 1] OF Byte;
  PBRow  = ^TBRow;
  TBand  = ARRAY[0..BAND_MAX - 1] OF TBRow;
  PBand  = ^TBand;

  TTextBuf = ARRAY[0..MAX_TEXT - 1] OF Char;
  TAttBuf  = ARRAY[0..MAX_TEXT - 1] OF Byte;
  PTextBuf = ^TTextBuf;
  PAttBuf  = ^TAttBuf;

  TLine = RECORD
    Start, Len, H : Word;          { H: rows on screen, Gap included }
    Base, Desc : Byte;             { baseline row, descent }
    Img : ShortInt;                { image slot or -1 }
    Gap : Byte;                    { page break rows above the line }
    Pg  : Word;                    { page, from 0 }
  END;
  TLines = ARRAY[0..MAX_LINES - 1] OF TLine;
  PLines = ^TLines;

  TImg = RECORD
    Used : Boolean;
    W, H : Word;
    Enc  : PSetData;               { encoded rows, W * H bytes }
    EH   : Word;                   { EMS handle (then no Enc), or 0 }
    RPP  : Word;                   { EMS: rows per 16 KB page }
    Name : STRING[79];
  END;

  PPosRow = ^TPosRow;
  {$IFDEF FRONTLINUX}
  TVram = ARRAY[0..VRAM_ROWS - 1] OF TCegRow;
  {$ENDIF}
  TRowSums = ARRAY[0..NCHUNK - 1] OF LongInt;
  TBarRows = ARRAY[0..BAR_H - 1] OF TCegRow;
  PBarRows = ^TBarRows;
  TSums = ARRAY[0..SCR_H - 1] OF TRowSums;
  TClipT = ARRAY[0..MAX_CLIP - 1] OF Char;
  TClipA = ARRAY[0..MAX_CLIP - 1] OF Byte;

VAR
  { fonts }
  FntF    : FILE;
  NSets   : Word;
  Hdr     : ARRAY[0..MAX_SETS - 1] OF TSetHdr;
  SetData : ARRAY[0..MAX_SETS - 1] OF PSetData;
  { glyph sets in EMS: all packed under one handle, none crossing more
    than one page boundary, mapped at physical pages 0..1 }
  UseEms  : Boolean;               { not switched off with E }
  GEms    : Boolean;
  GHandle : Word;
  GPages  : Word;
  GOfs    : ARRAY[0..MAX_SETS - 1] OF LongInt;
  GLoaded : ARRAY[0..MAX_SETS - 1] OF Boolean;
  GMapped : Integer;
  { each loaded set's advances, in the heap: measuring never maps EMS }
  AdvT    : ARRAY[0..MAX_SETS - 1] OF PAdvTab;
  SetIdx  : ARRAY[0..15] OF Integer;     { attr SHR 4 -> set }
  UiSet, UiBold : Integer;

  { document }
  Txt     : PTextBuf;
  Att     : PAttBuf;
  TLen    : Word;
  Lines, Tmp : PLines;
  NLines  : Integer;
  Img     : ARRAY[0..MAX_IMG - 1] OF TImg;
  ClipT   : ^TClipT;
  ClipA   : ^TClipA;
  ClipN   : Word;
  DocName : STRING[79];
  Modified : Boolean;

  { editing state }
  Cur     : Word;
  SelA    : LongInt;               { anchor, -1 = none }
  CurAttr : Byte;
  GoalX   : Integer;
  TopLine : Integer;
  CurLineIdx : Integer;
  MarkMode, ScriptShift : Boolean;
  Msg     : STRING;
  Quit    : Boolean;

  { drawing }
  BCov    : PBand;
  FgCol, BgCol, PageBg : TBRow;
  RowBuf  : TCegRow;
  CodeTab : ARRAY[0..255] OF Byte;      { coverage (sums clamp) -> code }
  RowMin, RowMax : ARRAY[0..BAND_MAX - 1] OF Integer;   { covered span }
  SegS0, SegS1 : ARRAY[0..MAX_SEG - 1] OF Integer;
  SegF, SegB : ARRAY[0..MAX_SEG - 1] OF Byte;
  NSeg    : Integer;
  DirtyA, DirtyB : Integer;
  DirtyEnd, FullRedraw : Boolean;
  VerifyN, VerifyBad, VerifyFirst : Integer;
  RtN, RtBad, RtFirst : Integer;
  RtPos : Word;
  LayoutTouched : Boolean;
  Sums    : ^TSums;                { checksums of what each row shows }
  RowKnown : ARRAY[0..SCR_H - 1] OF Boolean;
  PutBytes, SkipRows : LongInt;
  PutC0, PutC1 : Integer;          { chunks PutRow has to look at }
  VBase    : Integer;              { VRAM row shown at screen row 0 }
  DispBase : Integer;              { what the CRTC has been given }
  VbMax    : Integer;
  RowUnits : Word;                 { CRTC start address units per row }
  DrawnTop : Integer;              { TopLine of the screen as drawn }
  LayoutMin : Integer;             { first line laid out since, or -1 }
  Rebases  : LongInt;
  { EmitBand options: emit only screen rows ClipLo..ClipHi; copy the
    encoded rows to EmitTo.  EmitSlots: the column ranges to redo }
  ClipLo, ClipHi : Integer;
  EmitTo : PBarRows;
  EmitClrN : Integer;
  EmitClrA, EmitClrB : ARRAY[0..7] OF Integer;
  { the status bar as last drawn: its encoded rows and its texts }
  StatRows : PBarRows;
  StatOk   : Boolean;
  InPreview : Boolean;             { the print preview is up }
  StatK    : STRING;                { name, style, hint mode, message }
  StatInk  : ARRAY[0..BAR_H - 1] OF Boolean;  { rows text ever reached }
  StatS    : ARRAY[0..4] OF STRING[20];
  { spelling: words to mark in the line being drawn (BadA..BadB-1),
    the wave's spans and its first row; the beep }
  SpellOn  : Boolean;
  DicName  : STRING[79];
  NBad, UlN, UlRow : Integer;
  BadA, BadB : ARRAY[0..MAX_BAD - 1] OF Word;
  UlA, UlB : ARRAY[0..MAX_BAD - 1] OF Integer;
  BeepN, BeepT : LongInt;
  Beeping  : Boolean;
  GammaIdx : Integer;              { into GAMMA10; 0 in the preview }
  {$IFDEF FRONTLINUX}
  Vram : ^TVram;                   { preview: the card's memory }
  {$ENDIF}
  LastMs  : LongInt;
  UsePascal : Boolean;
  PosRow  : PPosRow;

  { script }
  ScrBuf  : PSetData;
  ScrLen, ScrPos : Word;
  ScriptOn : Boolean;

  {$IFDEF FRONTLINUX}
  GraphDriver, GraphMode : Integer;
  {$ENDIF}

{ ===============================================================
  Helpers
  =============================================================== }
FUNCTION IntStr(V : LongInt) : STRING;
VAR S : STRING;
BEGIN
  Str(V, S);
  IntStr := S;
END;

FUNCTION GetTicks : LongInt;
BEGIN
  {$IFDEF HARDWARE}
  GetTicks := MemL[$0040 : $006C];   { 18.2 Hz BIOS tick counter }
  {$ELSE}
  GetTicks := 0;
  {$ENDIF}
END;

FUNCTION HeapFree : LongInt;       { largest free heap block }
BEGIN
  {$IFDEF FRONTLINUX}
  HeapFree := 100000000;
  {$ELSE}
  HeapFree := MaxAvail;
  {$ENDIF}
END;

FUNCTION UpStr(S : STRING) : STRING;
VAR I : Integer;
BEGIN
  for I := 1 to Length(S) do S[I] := UpCase(S[I]);
  UpStr := S;
END;

PROCEDURE LeaveGraphics;
BEGIN
  SetCegMode(NO_CEG);
  {$IFDEF HARDWARE}
  SetVideoMode($03);
  {$ELSE}
  CloseGraph;
  {$ENDIF}
END;

{ the image grey ramp, palette entries 16..190, through the image gamma }
PROCEDURE SetRamp;
VAR
  I, E : Integer;
  G, X : Double;
BEGIN
  G := GAMMA10[GammaIdx] / 10.0;
  for I := 0 to CEG_RAMP_N - 1 do
  begin
    X := I / CEG_RAMP_LAST;
    if I = 0 then E := 0
    else E := Round(255.0 * Exp(G * Ln(X)));
    CegSetPal8(CEG_FIRST_RAMP + I, E, E, E);
  end;
END;

PROCEDURE Fail(S : STRING);
BEGIN
  LeaveGraphics;
  WriteLn('CEGWRITE: ', S);
  Halt(1);
END;

{ ===============================================================
  Glyph sets (CEGWRITE.FNT, variant 0 only)
  =============================================================== }
PROCEDURE OpenFont;
VAR
  Magic : ARRAY[0..3] OF Char;
BEGIN
  Assign(FntF, FNT_NAME);
  {$I-}
  Reset(FntF, 1);
  {$I+}
  if IOResult <> 0 then Fail(FNT_NAME + ' not found (make it with MKGLYPH.PY wp)');
  BlockRead(FntF, Magic, 4);
  BlockRead(FntF, NSets, 2);
  if (Magic[0] <> 'C') or (Magic[3] <> '1') or (NSets > MAX_SETS) then
    Fail(FNT_NAME + ': not a CGF1 file');
  BlockRead(FntF, Hdr, NSets * SizeOf(TSetHdr));
END;

FUNCTION GetSet(Face, Ppem : Integer) : Integer;
VAR I, Found : Integer;
BEGIN
  Found := -1;
  for I := 0 to NSets - 1 do
    if (Hdr[I].Face = Face) and (Hdr[I].Ppem = Ppem) and
       (Hdr[I].Variant = 0) then Found := I;
  if Found < 0 then
    Fail('no glyph set for face ' + IntStr(Face) + ', ' + IntStr(Ppem) + ' px');
  GetSet := Found;
END;

{ a set's glyph data, read from the file when it is first needed; if
  the heap is short, the normal style stands in }
FUNCTION SDLoad(SI : Integer) : PSetData; FORWARD;

FUNCTION SD(SI : Integer) : PSetData;
VAR
  D : PSetData;
  C : Integer;
BEGIN
  D := SDLoad(SI);
  if AdvT[SI] = NIL then
  begin
    New(AdvT[SI]);
    for C := 0 to 94 do AdvT[SI]^[C] := PGlyphs(D)^[C].Adv;
  end;
  SD := D;
END;

FUNCTION SDLoad(SI : Integer) : PSetData;
VAR
  L : Word;
  O : Word;
BEGIN
  if GEms then
  begin
    { physical pages 0..2 show logical pages GMapped..GMapped+2: sets
      that lie in that 48 KB window need no mapping at all }
    L := Word(GOfs[SI] DIV EMS_PAGE);
    if (GMapped < 0) or (L < Word(GMapped)) or
       (GOfs[SI] + Hdr[SI].Size > (LongInt(GMapped) + 3) * EMS_PAGE) then
    begin
      { a new window from this set's page; a set spans at most two
        pages, the third is for its neighbours }
      if L + 3 > GPages then
        if GPages >= 3 then L := GPages - 3 else L := 0;
      for O := 0 to 2 do
        if L + O < GPages then
          if EmsMap(GHandle, O, L + O) then;
      GMapped := L;
    end;
    O := Word(GOfs[SI] - LongInt(GMapped) * EMS_PAGE);
    if not GLoaded[SI] then
    begin
      Seek(FntF, Hdr[SI].Ofs);
      BlockRead(FntF, PSetData(EmsPtr(0, O))^, Hdr[SI].Size);
      GLoaded[SI] := True;
    end;
    SDLoad := EmsPtr(0, O);
    Exit;
  end;
  if SetData[SI] = NIL then
  begin
    if HeapFree < Hdr[SI].Size + 2048 then
    begin
      Msg := 'Out of memory for this font style';
      SI := SetIdx[0];
    end
    else
    begin
      GetMem(SetData[SI], Hdr[SI].Size);
      Seek(FntF, Hdr[SI].Ofs);
      BlockRead(FntF, SetData[SI]^, Hdr[SI].Size);
    end;
  end;
  SDLoad := SetData[SI];
END;

FUNCTION FaceOf(Cls : Integer; Bold, Ital : Boolean) : Integer;
BEGIN
  if Cls = 3 then
  begin
    if Bold and Ital then FaceOf := 7
    else if Bold then FaceOf := 5
    else if Ital then FaceOf := 6
    else FaceOf := 1;
  end
  else
  begin
    if Bold and Ital then FaceOf := 4
    else if Bold then FaceOf := 2
    else if Ital then FaceOf := 3
    else FaceOf := 0;
  end;
END;

{ room for every glyph set in EMS, if there is a driver and enough
  free pages; the sets are read into it when first used }
PROCEDURE GlyphEms;
VAR
  I, K, A, B, N : Integer;
  O : LongInt;
  Order : ARRAY[0..MAX_SETS - 1] OF Integer;
BEGIN
  GEms := False;  GMapped := -1;
  if not (UseEms and EmsInit) then Exit;
  { the bar's two sets first, next to each other (key names are bold),
    then the body text, so typing plain text maps no pages }
  A := GetSet(0, 11);  B := GetSet(2, 11);
  N := GetSet(FaceOf(0, False, False), CLS_PPEM[0]);   { body text }
  Order[0] := A;  Order[1] := B;  K := 2;
  if (N <> A) and (N <> B) then
  begin
    Order[2] := N;  K := 3;
  end;
  for I := 0 to NSets - 1 do
    if (I <> A) and (I <> B) and (I <> N) then
    begin
      Order[K] := I;  Inc(K);
    end;
  O := 0;
  for K := 0 to NSets - 1 do
  begin
    I := Order[K];
    if (O MOD EMS_PAGE) + Hdr[I].Size > 2 * EMS_PAGE then
      O := (O DIV EMS_PAGE + 1) * EMS_PAGE;
    GOfs[I] := O;
    GLoaded[I] := False;
    O := O + Hdr[I].Size;
  end;
  GPages := Word((O + EMS_PAGE - 1) DIV EMS_PAGE);
  if EmsFreePages >= GPages then
    GEms := EmsAlloc(GPages, GHandle);
END;

PROCEDURE LoadSets;
VAR I, Cls : Integer;
BEGIN
  for I := 0 to 15 do
  begin
    Cls := I SHR 2;
    SetIdx[I] := GetSet(FaceOf(Cls, (I AND 1) <> 0, (I AND 2) <> 0),
                        CLS_PPEM[Cls]);
  end;
  UiSet := GetSet(0, 11);
  UiBold := GetSet(2, 11);
  if SD(SetIdx[0]) = NIL then;      { the normal style: always there }
END;

FUNCTION Adv64(SI : Integer; C : Char) : Word;
BEGIN
  if (C < ' ') or (C > '~') then Adv64 := 0
  else
  begin
    if AdvT[SI] = NIL then
      if SD(SI) = NIL then;
    Adv64 := AdvT[SI]^[Ord(C) - 32];
  end;
END;

FUNCTION SetOfAttr(A : Byte) : Integer;
BEGIN
  SetOfAttr := SetIdx[A SHR 4];
END;

{ ===============================================================
  Code curve (measured, see CEGTX640): FG share k/32 -> code
  =============================================================== }
CONST
  HW_GREY : ARRAY[0..16] OF Byte =
    (3, 79, 104, 123, 136, 151, 162, 172, 183, 189, 200, 209, 211,
     222, 228, 236, 246);

PROCEDURE BuildCodeTab;
VAR
  K, S, Best : Integer;
  H : ARRAY[0..32] OF Double;
  Want, D, BestD : Double;
BEGIN
  for S := 0 to 32 do
    if Odd(S) then
      H[S] := (HW_GREY[S DIV 2] + HW_GREY[S DIV 2 + 1]) / 2.0
    else
      H[S] := HW_GREY[S DIV 2];
  for S := 0 to 32 do
    H[S] := (H[S] - HW_GREY[0]) / (HW_GREY[16] - HW_GREY[0]);
  for K := 0 to 32 do
  begin
    Want := (32 - K) / 32.0;
    Best := 0;  BestD := 9.0;
    for S := 0 to 32 do
    begin
      D := Abs(H[S] - Want);
      if D < BestD then begin BestD := D; Best := S; end;
    end;
    { FG share 32 - Best -> code 224 - share; share 0 -> 223 }
    if Best >= 32 then CodeTab[K] := 223 else CodeTab[K] := 192 + Best;
  end;
  CodeTab[0] := 223;
  for K := 33 to 255 do CodeTab[K] := CodeTab[32];
END;

{ ===============================================================
  Inner loops: Pascal reference and assembly (DOS)
  =============================================================== }

{ add a glyph's coverage (W x H bytes at Src) into the band at Dst,
  rows SCR_W apart.  No clamping: overlapping glyphs may sum above 32,
  CodeTab maps every byte value. }
PROCEDURE BlitGlyphP(Src, Dst : Pointer; W, H : Word);
VAR
  S, D : PSetData;
  R, C : Word;
BEGIN
  S := PSetData(Src);  D := PSetData(Dst);
  for R := 0 to H - 1 do
    for C := 0 to W - 1 do
      D^[R * SCR_W + C] := D^[R * SCR_W + C] + S^[R * W + C];
END;

{ first X in A..N-1 with Arr[X] <> Arr[X - 1], or N }
FUNCTION FirstDiffP(VAR Arr : TBRow; A, N : Integer) : Integer;
BEGIN
  while (A < N) and (Arr[A] = Arr[A - 1]) do Inc(A);
  FirstDiffP := A;
END;

{ encode coverage CvP^[S0..S1] into RowBuf, one colour pair; Last is
  the last pixel used by a run so far (in and out) }
PROCEDURE EncodeSegP(CvP : Pointer; S0, S1 : Integer; FgC, BgC : Byte;
                     VAR Last : Integer);
VAR
  Cv : PBRow;
  X, E, P, Z, K : Integer;
  Run : Boolean;
BEGIN
  Cv := PBRow(CvP);
  X := S0;
  while X <= S1 do
  begin
    while (X <= S1) and (Cv^[X] = 0) do Inc(X);
    if X <= S1 then
    begin
      Run := True;
      if X - 3 > Last then
      begin
        RowBuf[X - 3] := BgC;  RowBuf[X - 2] := FgC;  RowBuf[X - 1] := 223;
      end
      else if X >= 2 then
      begin
        RowBuf[X - 2] := BgC;  RowBuf[X - 1] := FgC;
      end
      else
      begin
        if Cv^[X] >= 16 then RowBuf[X] := FgC else RowBuf[X] := BgC;
        Last := X;
        Inc(X);
        Run := False;
      end;
      if Run then
      begin
        Z := 0;  P := X;
        repeat
          K := Cv^[P];
          if K = 0 then
          begin
            RowBuf[P] := 223;  Inc(Z);
          end
          else
          begin
            RowBuf[P] := CodeTab[K];  Z := 0;
          end;
          Inc(P);
        until (Z >= GAP) or (P > S1);
        Dec(P);                      { last pixel looked at }
        E := P - Z;                  { last covered pixel }
        if E + 1 <= S1 then
        begin
          Last := E + 1;             { pad: 223 stays }
          for K := E + 2 to P do RowBuf[K] := BgC;
        end
        else
          Last := E;
        X := Last + 1;
      end;
    end;
  end;
END;

{$IFDEF HARDWARE}
PROCEDURE BlitGlyphA(Src, Dst : Pointer; W, H : Word); assembler;
asm
  push ds
  mov dx, H
  or dx, dx
  jz @done
  mov bx, W
  or bx, bx
  jz @done
  lds si, Src
  les di, Dst
@row:
  mov cx, bx
  shr cx, 1
  jz @odd
@wd:
  lodsw
  add es:[di], ax
  inc di
  inc di
  dec cx
  jnz @wd
@odd:
  test bl, 1
  jz @next
  lodsb
  add es:[di], al
  inc di
@next:
  add di, SCR_W
  sub di, bx
  dec dx
  jnz @row
@done:
  pop ds
end;

FUNCTION FirstDiffA(VAR Arr : TBRow; A, N : Integer) : Integer; assembler;
asm
  push ds
  mov cx, N
  sub cx, A
  jle @none
  les di, Arr
  add di, A
  push es
  pop ds
  mov si, di
  dec si
  cld
  repe cmpsb
  je @none
  dec di
  sub di, word ptr Arr
  mov ax, di
  jmp @out
@none:
  mov ax, N
@out:
  pop ds
end;

PROCEDURE EncodeSegA(CvP : Pointer; S0, S1 : Integer; FgC, BgC : Byte;
                     VAR Last : Integer); assembler;
VAR
  LastV, X : Integer;
asm
  cld
  les di, Last
  mov ax, es:[di]
  mov LastV, ax
  mov ax, S0
  mov X, ax
@next:
  { skip empty pixels: ES:DI = Cv + X, CX = S1 - X + 1 }
  mov cx, S1
  sub cx, X
  inc cx
  jle @fin
  les di, CvP
  add di, X
  xor al, al
  repe scasb
  je @fin
  dec di
  sub di, word ptr CvP
  mov X, di
  { set-up pixels }
  mov ax, di
  sub ax, 3
  cmp ax, LastV
  jle @short
  mov bx, OFFSET RowBuf
  add bx, di
  mov al, BgC
  mov [bx-3], al
  mov al, FgC
  mov [bx-2], al
  mov byte ptr [bx-1], 223
  jmp @run
@short:
  cmp di, 2
  jl @solid
  mov bx, OFFSET RowBuf
  add bx, di
  mov al, BgC
  mov [bx-2], al
  mov al, FgC
  mov [bx-1], al
  jmp @run
@solid:
  les si, CvP
  add si, di
  mov al, es:[si]
  mov ah, BgC
  cmp al, 16
  jb @s2
  mov ah, FgC
@s2:
  mov bx, OFFSET RowBuf
  add bx, di
  mov [bx], ah
  mov LastV, di
  inc di
  mov X, di
  jmp @next
@run:
  { DS:SI = Cv + X, ES:DI = RowBuf + X, ES:BX = CodeTab,
    CX = S1 - X + 1, DX = zeros in a row }
  push ds
  mov ax, ds
  mov es, ax
  mov di, OFFSET RowBuf
  add di, X
  mov bx, OFFSET CodeTab
  mov cx, S1
  sub cx, X
  inc cx
  lds si, CvP
  add si, X
  xor dx, dx
@rl:
  lodsb
  or al, al
  jz @z
  seges
  xlat
  stosb
  dec cx
  jnz @rl
  jmp @rend0
@z:
  mov al, 223
  stosb
  inc dx
  cmp dx, GAP
  jae @rend0
  dec cx
  jz @rend0
@zl:
  lodsb
  or al, al
  jnz @nz
  mov al, 223
  stosb
  inc dx
  cmp dx, GAP
  jae @rend0
  dec cx
  jnz @zl
  jmp @rend0
@nz:
  xor dx, dx
  seges
  xlat
  stosb
  dec cx
  jnz @rl
@rend0:
  pop ds
@rend:
  { P = DI - RowBuf - 1, E = P - DX }
  mov ax, di
  sub ax, OFFSET RowBuf
  dec ax
  sub ax, dx
  mov cx, ax
  inc cx
  cmp cx, S1
  jg @nopad
  mov LastV, cx
  mov cx, dx
  dec cx
  jle @adv
  mov di, OFFSET RowBuf
  add di, ax
  add di, 2
  push es
  push ds
  pop es
  mov al, BgC
  rep stosb
  pop es
@adv:
  mov ax, LastV
  inc ax
  mov X, ax
  jmp @next
@nopad:
  mov LastV, ax
  inc ax
  mov X, ax
  jmp @next
@fin:
  les di, Last
  mov ax, LastV
  mov es:[di], ax
end;
{$ENDIF}

PROCEDURE BlitGlyph(Src, Dst : Pointer; W, H : Word);
BEGIN
  {$IFDEF HARDWARE}
  if not UsePascal then BlitGlyphA(Src, Dst, W, H) else
  {$ENDIF}
  BlitGlyphP(Src, Dst, W, H);
END;

FUNCTION FirstDiff(VAR Arr : TBRow; A, N : Integer) : Integer;
BEGIN
  {$IFDEF HARDWARE}
  if not UsePascal then FirstDiff := FirstDiffA(Arr, A, N) else
  {$ENDIF}
  FirstDiff := FirstDiffP(Arr, A, N);
END;

PROCEDURE EncodeSeg(CvP : Pointer; S0, S1 : Integer; FgC, BgC : Byte;
                    VAR Last : Integer);
BEGIN
  {$IFDEF HARDWARE}
  if not UsePascal then EncodeSegA(CvP, S0, S1, FgC, BgC, Last) else
  {$ENDIF}
  EncodeSegP(CvP, S0, S1, FgC, BgC, Last);
END;

{ ===============================================================
  Band drawing: coverage rows in BCov, colours per column
  =============================================================== }
{ every row goes to the screen through PutRow; the preview keeps a
  copy, so that rows can be moved as on the hardware }
{ Fletcher-style checksums of the 20 chunks of 32 bytes of a row
  (CHUNK = 32 is built into the unrolled assembly loop) }
PROCEDURE ChunkSumsP(VAR Row : TCegRow; VAR H : TRowSums; C0, N : Word);
VAR
  C, I : Integer;
  A, B, W : Word;
BEGIN
  for C := C0 to C0 + N - 1 do
  begin
    A := 0;  B := 0;
    for I := 0 to CHUNK DIV 2 - 1 do
    begin
      W := Row[C * CHUNK + 2 * I] OR (Word(Row[C * CHUNK + 2 * I + 1]) SHL 8);
      A := A + W;
      B := B + A;
    end;
    H[C] := (LongInt(B) SHL 16) OR A;
  end;
END;

{$IFDEF HARDWARE}
PROCEDURE ChunkSumsA(VAR Row : TCegRow; VAR H : TRowSums;
                     C0, N : Word); assembler;
asm
  push ds
  mov bx, C0
  mov ax, bx
  mov cl, 5
  shl ax, cl                       { C0 * 32 }
  lds si, Row
  add si, ax
  les di, H
  shl bx, 1
  shl bx, 1                        { C0 * 4 }
  add di, bx
  cld
  mov bx, N
@ch:
  { 16 words, unrolled: A := A + w, B := B + A }
  xor ax, ax
  xor dx, dx
  mov cx, [si+0]
  add ax, cx
  add dx, ax
  mov cx, [si+2]
  add ax, cx
  add dx, ax
  mov cx, [si+4]
  add ax, cx
  add dx, ax
  mov cx, [si+6]
  add ax, cx
  add dx, ax
  mov cx, [si+8]
  add ax, cx
  add dx, ax
  mov cx, [si+10]
  add ax, cx
  add dx, ax
  mov cx, [si+12]
  add ax, cx
  add dx, ax
  mov cx, [si+14]
  add ax, cx
  add dx, ax
  mov cx, [si+16]
  add ax, cx
  add dx, ax
  mov cx, [si+18]
  add ax, cx
  add dx, ax
  mov cx, [si+20]
  add ax, cx
  add dx, ax
  mov cx, [si+22]
  add ax, cx
  add dx, ax
  mov cx, [si+24]
  add ax, cx
  add dx, ax
  mov cx, [si+26]
  add ax, cx
  add dx, ax
  mov cx, [si+28]
  add ax, cx
  add dx, ax
  mov cx, [si+30]
  add ax, cx
  add dx, ax
  add si, CHUNK
  stosw
  mov ax, dx
  stosw
  dec bx
  jnz @ch
  pop ds
end;
{$ENDIF}

{ Every row goes to the screen through PutRow.  Only the chunks whose
  checksum differs from what this row last showed are written: VRAM
  costs 0.85 ms per 640-byte row on the 386 (BENCH.TXT, 2026-12-10).
  The preview keeps a copy of the screen and redraws only those rows
  too, so a wrong skip would show there as well. }
{ the VRAM row behind screen row Y }
FUNCTION VramRow(Y : Integer) : Integer;
BEGIN
  if Y >= DOC_H then VramRow := Y - DOC_H
  else VramRow := VBase + Y;
END;

{ the checksum slot of screen row Y: rows of the window are indexed by
  VRAM row MOD DOC_H, so the rows that stay in view during a scroll
  keep their checksums }
FUNCTION Slot(Y : Integer) : Integer;
BEGIN
  if Y >= DOC_H then Slot := Y
  else Slot := (VBase + Y) MOD DOC_H;
END;

{$IFDEF FRONTLINUX}
{ preview: show a row on the window (the dump records only the rows
  written to VRAM, as on DOS) }
PROCEDURE ScreenRow(Y : Integer; VAR Row : TCegRow);
VAR D : Boolean;
BEGIN
  D := CegDumpOn;
  CegDumpOn := False;
  CegPutRow(Y, Row);
  CegDumpOn := D;
END;
{$ENDIF}

{ give the CRTC the window start VBase: during vertical retrace, so
  the rows drawn beyond the old window appear all at once }
PROCEDURE ShowBase;
VAR
  A : Word;
  {$IFNDEF HARDWARE}
  Y : Integer;
  {$ENDIF}
BEGIN
  if DispBase = VBase then Exit;
  DispBase := VBase;
  {$IFDEF HARDWARE}
  A := Word(VBase) * RowUnits;
  while Port[$3DA] AND 8 <> 0 do;    { leave a retrace in progress }
  PortW[$3D4] := (A AND $FF00) OR $0C;
  PortW[$3D4] := ((A AND $FF) SHL 8) OR $0D;
  while Port[$3DA] AND 8 = 0 do;     { latched at the next retrace }
  {$ELSE}
  for Y := 0 to DOC_H - 1 do ScreenRow(Y, Vram^[VBase + Y]);
  {$ENDIF}
END;

PROCEDURE PutRow(Y : Integer; VAR Row : TCegRow);
VAR
  H : TRowSums;
  C, Lo, Hi, S, V : Integer;
BEGIN
  S := Slot(Y);
  V := VramRow(Y);
  { chunks outside PutC0..PutC1 are known not to have changed }
  if RowKnown[S] and ((PutC0 > 0) or (PutC1 < NCHUNK - 1)) then
  begin
    H := Sums^[S];
    C := PutC0;  Lo := PutC1 - PutC0 + 1;
  end
  else
  begin
    C := 0;  Lo := NCHUNK;
  end;
  {$IFDEF HARDWARE}
  if not UsePascal then ChunkSumsA(Row, H, C, Lo) else
  {$ENDIF}
  ChunkSumsP(Row, H, C, Lo);
  if RowKnown[S] then
  begin
    Lo := 0;
    while (Lo < NCHUNK) and (H[Lo] = Sums^[S][Lo]) do Inc(Lo);
    Hi := NCHUNK - 1;
    while (Hi > Lo) and (H[Hi] = Sums^[S][Hi]) do Dec(Hi);
  end
  else
  begin
    Lo := 0;  Hi := NCHUNK - 1;
  end;
  Sums^[S] := H;
  RowKnown[S] := True;
  if Lo >= NCHUNK then
  begin
    if CegDumpOn then BlockWrite(CegDumpF, Row, SCR_W);
    Inc(SkipRows);
    Exit;
  end;
  Inc(PutBytes, (Hi - Lo + 1) * CHUNK);
  {$IFDEF HARDWARE}
  if CegDumpOn then BlockWrite(CegDumpF, Row, SCR_W);
  Move(Row[Lo * CHUNK],
       Mem[$A000 : CegVramOfs(LongInt(V) * SCR_W + Lo * CHUNK)],
       (Hi - Lo + 1) * CHUNK);
  {$ELSE}
  if CegDumpOn then BlockWrite(CegDumpF, Row, SCR_W);
  Vram^[V] := Row;
  if V < VB_MIN then ScreenRow(DOC_H + V, Row)
  else if (V >= DispBase) and (V < DispBase + DOC_H) then
    ScreenRow(V - DispBase, Row);
  {$ENDIF}
END;

{ forget what the screen shows: the next writes go out whole }
PROCEDURE ForgetScreen;
VAR Y : Integer;
BEGIN
  for Y := 0 to SCR_H - 1 do RowKnown[Y] := False;
END;

PROCEDURE ForgetDoc;
VAR Y : Integer;
BEGIN
  for Y := 0 to DOC_H - 1 do RowKnown[Y] := False;
END;

PROCEDURE BuildSegs;
VAR X, S0, NF, NB : Integer;
BEGIN
  NSeg := 0;  S0 := 0;  X := 1;
  while S0 < SCR_W do
  begin
    NF := FirstDiff(FgCol, X, SCR_W);
    NB := FirstDiff(BgCol, X, SCR_W);
    if NB < NF then NF := NB;
    if NSeg < MAX_SEG then
    begin
      SegS0[NSeg] := S0;  SegS1[NSeg] := NF - 1;
      SegF[NSeg] := FgCol[S0];  SegB[NSeg] := BgCol[S0];
      Inc(NSeg);
    end
    else
      SegS1[NSeg - 1] := NF - 1;
    S0 := NF;  X := NF + 1;
  end;
END;

{ Encode and write band rows 0..Rows-1.  The band is all zero outside
  RowMin..RowMax of each row and is left all zero again; RowBuf holds
  BgCol between rows, so only the span a row's runs touched (3 set-up
  pixels to the left, GAP pixels to the right) is restored. }
{ the red wave under unknown words: solid pixels in the two rows
  below the descenders, where the line has no text, so RowBuf holds
  only the background there and no run of the encoder is touched;
  Off puts the background back }
PROCEDURE UlPoke(R : Integer; On : Boolean);
VAR K, X, Lo, Hi : Integer;
BEGIN
  if (UlN = 0) or (R < UlRow) or (R > UlRow + 1) then Exit;
  Lo := SCR_W;  Hi := -1;
  if RowMax[R] >= 0 then
  begin
    Lo := RowMin[R] - 4;  Hi := RowMax[R] + GAP + 1;
  end;
  for K := 0 to UlN - 1 do
    for X := UlA[K] to UlB[K] do
      if ((X < Lo) or (X > Hi)) and (((X AND 2) = 0) = (R = UlRow)) then
        if On then RowBuf[X] := UL_C else RowBuf[X] := BgCol[X];
END;

PROCEDURE EmitBand(Y, Rows : Integer);
VAR
  R, S, Last, A, B, Lo, Hi : Integer;
  Show : Boolean;
BEGIN
  BuildSegs;
  Move(BgCol, RowBuf, SCR_W);
  for R := 0 to Rows - 1 do
  begin
    Show := (Y + R >= ClipLo) and (Y + R <= ClipHi);
    if RowMax[R] < 0 then
    begin
      UlPoke(R, True);
      if EmitTo <> NIL then Move(RowBuf, EmitTo^[R], SCR_W);
      if Show then PutRow(Y + R, RowBuf);
      UlPoke(R, False);
    end
    else
    begin
      Lo := RowMin[R];  Hi := RowMax[R] + GAP;
      if Hi > SCR_W - 1 then Hi := SCR_W - 1;
      if Show or (EmitTo <> NIL) then
      begin
        Last := -1;
        for S := 0 to NSeg - 1 do
          if (SegS1[S] >= Lo) and (SegS0[S] <= Hi) then
          begin
            A := SegS0[S];  B := SegS1[S];
            if A < Lo then A := Lo;
            if B > Hi then B := Hi;
            EncodeSeg(@BCov^[R], A, B, SegF[S], SegB[S], Last);
          end;
        UlPoke(R, True);
        if EmitTo <> NIL then Move(RowBuf, EmitTo^[R], SCR_W);
        if Show then PutRow(Y + R, RowBuf);
      end;
      A := Lo - 3;
      if A < 0 then A := 0;
      Move(BgCol[A], RowBuf[A], Hi - A + 1);
      FillChar(BCov^[R][RowMin[R]], RowMax[R] - RowMin[R] + 1, 0);
      RowMin[R] := SCR_W;  RowMax[R] := -1;
      UlPoke(R, False);
    end;
  end;
END;

{ Encode only the slots EmitClrA..B (their coverage is in the band)
  into the stored rows Rows^ and write those rows.  The encoder works
  in RowBuf, so the span from the first slot to the last is copied in
  and out; PutRow then checks only that span's chunks and writes what
  changed.  A slot must start 4 px left of its text and end GAP + 1
  right of it, with nothing but background around it: then the
  encoder, which keeps no state over 4 empty pixels, gives the same
  bytes as when the whole row is encoded.  Rows no text of the bar has
  reached (StatInk) are background in every slot and are skipped. }
PROCEDURE EmitSlots(Y, Rows : Integer; Dst : PBarRows);
VAR
  R, S, K, Last, A, B, Lo, Hi, SA, SB : Integer;
BEGIN
  BuildSegs;
  SA := SCR_W;  SB := 0;
  for K := 0 to EmitClrN - 1 do
  begin
    if EmitClrA[K] < SA then SA := EmitClrA[K];
    if EmitClrB[K] > SB then SB := EmitClrB[K];
  end;
  if SA > SB then Exit;
  PutC0 := SA DIV CHUNK;  PutC1 := SB DIV CHUNK;
  for R := 0 to Rows - 1 do
  if StatInk[R] or (RowMax[R] >= 0) then   { else all background, as before }
  begin
    StatInk[R] := True;
    Move(Dst^[R][SA], RowBuf[SA], SB - SA + 1);
    for K := 0 to EmitClrN - 1 do
      FillChar(RowBuf[EmitClrA[K]], EmitClrB[K] - EmitClrA[K] + 1,
               BgCol[EmitClrA[K]]);
    if RowMax[R] >= 0 then
    begin
      Lo := RowMin[R];  Hi := RowMax[R] + GAP;
      if Hi > SB then Hi := SB;
      Last := -1;
      for S := 0 to NSeg - 1 do
        if (SegS1[S] >= Lo) and (SegS0[S] <= Hi) then
        begin
          A := SegS0[S];  B := SegS1[S];
          if A < Lo then A := Lo;
          if B > Hi then B := Hi;
          EncodeSeg(@BCov^[R], A, B, SegF[S], SegB[S], Last);
        end;
      FillChar(BCov^[R][RowMin[R]], RowMax[R] - RowMin[R] + 1, 0);
      RowMin[R] := SCR_W;  RowMax[R] := -1;
    end;
    Move(RowBuf[SA], Dst^[R][SA], SB - SA + 1);
    Move(BgCol[SA], RowBuf[SA], SB - SA + 1);
    PutRow(Y + R, Dst^[R]);
  end;
  PutC0 := 0;  PutC1 := NCHUNK - 1;
END;

PROCEDURE CoverSpan(R, X0, X1 : Integer);
BEGIN
  if X0 < RowMin[R] then RowMin[R] := X0;
  if X1 > RowMax[R] then RowMax[R] := X1;
END;

{ add glyph G of set data D with its origin at band column GX, row
  Base (clipped to Rows), and widen the rows' covered spans }
PROCEDURE PutGlyph(D : PSetData; G : PGlyph; GX, Base, Rows : Integer);
VAR R0, R1, R, GW, GE : Integer;
BEGIN
  GW := G^.W;
  if (GW = 0) or (G^.H = 0) then Exit;
  GX := GX + G^.Left;
  GE := GX + GW - 1;
  if (GX < 0) or (GE >= SCR_W) then Exit;
  R0 := Base - G^.Top;  R1 := R0 + G^.H - 1;
  if R1 > Rows - 1 then R1 := Rows - 1;
  if R0 < 0 then R := -R0 else R := 0;
  if R0 < 0 then R0 := 0;
  if R1 < R0 then Exit;
  BlitGlyph(@D^[G^.Bm + R * GW], @BCov^[R0][GX], GW, R1 - R0 + 1);
  for R := R0 to R1 do
  begin
    if GX < RowMin[R] then RowMin[R] := GX;
    if GE > RowMax[R] then RowMax[R] := GE;
  end;
END;

{ draw S at pen X (pixels), colour codes: ~ + hex digit = colour,
  ^ = bold on/off; returns the new pen }
FUNCTION BandText(X, Base, Rows : Integer; Col : Byte; S : STRING) : Integer;
VAR
  I, X0, X1 : Integer;
  Pen : Word;                      { 1/64 pixel }
  Bold : Boolean;
  C : Char;
  D : PSetData;
  G : PGlyph;
BEGIN
  Pen := X * 64;  Bold := False;
  I := 1;
  while I <= Length(S) do
  begin
    C := S[I];
    if (C = '~') and (I < Length(S)) then
    begin
      C := UpCase(S[I + 1]);
      if C <= '9' then Col := Ord(C) - Ord('0') else Col := Ord(C) - Ord('A') + 10;
      Inc(I);
    end
    else if C = '^' then
      Bold := not Bold
    else
    begin
      if (C >= ' ') and (C <= '~') then
      begin
        if Bold then D := SD(UiBold) else D := SD(UiSet);
        G := @PGlyphs(D)^[Ord(C) - 32];
        X0 := (Pen + 32) SHR 6;
        X1 := (Pen + G^.Adv + 32) SHR 6;
        if (X1 > X0) and (X1 <= SCR_W) then FillChar(FgCol[X0], X1 - X0, Col);
        if C <> ' ' then PutGlyph(D, G, X0, Base, Rows);
        Pen := Pen + G^.Adv;
      end;
    end;
    Inc(I);
  end;
  BandText := (Pen + 32) SHR 6;
END;

FUNCTION UiWidth(S : STRING) : Integer;
VAR
  I : Integer;
  Pen : LongInt;
  Bold : Boolean;
BEGIN
  Pen := 0;  Bold := False;  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '~') and (I < Length(S)) then Inc(I)
    else if S[I] = '^' then Bold := not Bold
    else if Bold then Pen := Pen + Adv64(UiBold, S[I])
    else Pen := Pen + Adv64(UiSet, S[I]);
    Inc(I);
  end;
  UiWidth := Integer((Pen + 32) DIV 64);
END;

{ a bar: Left from the left edge, Right flush right }
PROCEDURE DrawBar(Y : Integer; Left, Right : STRING);
VAR Dummy : Integer;
BEGIN
  StatOk := False;                   { a prompt over the status bar }
  FillChar(BgCol, SCR_W, BAR_C);
  FillChar(FgCol, SCR_W, C_WHITE);
  Dummy := BandText(8, 13, BAR_H, C_WHITE, Left);
  if Right <> '' then
    Dummy := BandText(SCR_W - 8 - UiWidth(Right), 13, BAR_H, C_WHITE, Right);
  EmitBand(Y, BAR_H);
END;

PROCEDURE FillBg(Y0, Y1 : Integer);
VAR Y : Integer;
BEGIN
  Move(PageBg, RowBuf, SCR_W);
  for Y := Y0 to Y1 do
    if (Y >= 0) and (Y < SCR_H) then PutRow(Y, RowBuf);
END;

{ ===============================================================
  Layout
  =============================================================== }
FUNCTION LayoutLine(P : Word; VAR L : TLine) : Boolean;
VAR
  I, E, Brk : Word;
  Pen, A : LongInt;
  C : Char;
  MA, MD, SI : Integer;
  EndPara, Fin, Done : Boolean;
BEGIN
  L.Start := P;  L.Img := -1;  EndPara := False;  Fin := False;
  L.Gap := 0;  L.Pg := 0;
  if P >= TLen then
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
          A := Adv64(SetOfAttr(Att^[I]), C);
          if (C <> ' ') and (Pen + A > LongInt(TXT_W) * 64) and (I > P) then
          begin
            if Brk <> $FFFF then E := Brk + 1 else E := I;
            Done := True;
          end
          else
          begin
            if C = ' ' then Brk := I;
            Pen := Pen + A;
            Inc(I);
          end;
        end;
      end;
    end;
    L.Len := E - P;
    MA := 0;  MD := 0;
    for I := P to E - 1 do
    begin
      SI := SetOfAttr(Att^[I]);
      if Hdr[SI].Asc > MA then MA := Hdr[SI].Asc;
      if -Hdr[SI].Desc > MD then MD := -Hdr[SI].Desc;
    end;
    L.H := MA + MD + LEAD;
    if EndPara then L.H := L.H + PARA_GAP;
    L.Base := MA + 1;  L.Desc := MD;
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
    A := 0;  P := 0;
  end
  else
  begin
    P := Lines^[A - 1].Pg;
    A := A - 1;
    while (A > 0) and (Lines^[A - 1].Pg = P) do Dec(A);
  end;
  Y := 0;
  I := A;
  while I < NLines do
  begin
    CH := Lines^[I].H - Lines^[I].Gap;
    if (Y > 0) and (Y + CH > BODY_H) then
    begin
      Inc(P);  Y := 0;
    end;
    if (Y = 0) and (P > 0) then G := PB_H else G := 0;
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
  until Fin or Resync or (I0 + N >= MAX_LINES - 1);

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
    Pen := Pen + Adv64(SetOfAttr(Att^[Q]), Txt^[Q]);
    Inc(Q);
  end;
  PenAt := TXT_X0 + Integer((Pen + 32) DIV 64);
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
  Pen := LongInt(TXT_X0) * 64;
  Q := L.Start;  Found := False;
  while (Q < EP) and not Found do
  begin
    A := Adv64(SetOfAttr(Att^[Q]), Txt^[Q]);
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
          ((C >= '0') and (C <= '9')) or (C = '''');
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
  if L.Len > 0 then A := Att^[L.Start] else A := CurAttr;
  FillChar(FgCol, SCR_W, A AND 15);
  Sel := HasSel;
  if Sel then SelRange(SA, SB);

  FindBad(L);
  BI := 0;  UlN := 0;
  UlRow := L.Base + L.Desc;
  Pen := TXT_X0 * 64;
  CurX := -1;
  if L.Len > 0 then
  for P := L.Start to L.Start + L.Len - 1 do
  begin
    if (P = Cur) and (I = CurLineIdx) then CurX := (Pen + 32) SHR 6;
    C := Txt^[P];
    A := Att^[P];
    X0 := (Pen + 32) SHR 6;
    if (C >= ' ') and (C <= '~') then
    begin
      D := SD(SetIdx[A SHR 4]);
      G := @PGlyphs(D)^[Ord(C) - 32];
      X1 := (Pen + G^.Adv + 32) SHR 6;
      if X1 > PAGE_X1 then X1 := PAGE_X1;
      if X1 > X0 then
      begin
        if Sel and (P >= SA) and (P < SB) then
          FillChar(BgCol[X0], X1 - X0, SEL_C);
        FillChar(FgCol[X0], X1 - X0, A AND 15);
        while (BI < NBad) and (P >= BadB[BI]) do Inc(BI);
        if (BI < NBad) and (P >= BadA[BI]) then
          if (UlN > 0) and (UlB[UlN - 1] >= X0 - 1) then UlB[UlN - 1] := X1 - 1
          else if UlN < MAX_BAD then
          begin
            UlA[UlN] := X0;  UlB[UlN] := X1 - 1;  Inc(UlN);
          end;
      end;
      if C <> ' ' then PutGlyph(D, G, X0, L.Base, Rows);
      Pen := Pen + G^.Adv;
    end
    else if (C = CH_PARA) and Sel and (P >= SA) and (P < SB) and
            (X0 + 5 < PAGE_X1) then
      FillChar(BgCol[X0], 5, SEL_C);
  end;
  if (I = CurLineIdx) and (CurX < 0) then CurX := (Pen + 32) SHR 6;
  if (I = CurLineIdx) and (CurX >= PAGE_X0) and (CurX <= PAGE_X1) then
  begin
    for R := 1 to L.Base + L.Desc - 1 do
      if R < Rows then
      begin
        BCov^[R][CurX] := 32;
        CoverSpan(R, CurX, CurX);
      end;
    FgCol[CurX] := CurAttr AND 15;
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
BEGIN
  if DocName = '' then L := '^(new)^' else L := '^' + DocName + '^';
  if Modified then L := L + '*';
  L := L + '   ' + KeyTag('F1') + ' help';
  R := CLS_NAME[CurAttr SHR 6];
  if CurAttr AND A_BOLD <> 0 then R := R + ' Bold';
  if CurAttr AND A_ITAL <> 0 then R := R + ' Italic';
  R := R + ' ' + COL_NAME[CurAttr AND 15];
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
  F[1] := 'Ln ' + IntStr(CurLineIdx + 1) + '/' + IntStr(NLines);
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
  if TopLine = 0 then FirstY := DOC_Y0 + TOP_GAP else FirstY := DOC_Y0;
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
  if Lo = 0 then D := TOP_GAP;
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
BEGIN
  T0 := GetTicks;
  E0 := 1;  E1 := 0;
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
    E0 := DOC_Y0;  E1 := DOC_Y1;
  end;
  Y0 := FirstY;
  if (E0 <= E1) and (E0 < Y0) then
    if E1 < Y0 - 1 then FillBg(E0, E1) else FillBg(E0, Y0 - 1);
  Y := Y0;
  I := TopLine;
  while (I < NLines) and (Y <= DOC_Y1) do
  begin
    if (DirtyA >= 0) and (I >= DirtyA) and (DirtyEnd or (I <= DirtyB)) then
      RenderLine(I, Integer(Y), DOC_Y1 - Integer(Y) + 1)
    else if (Y <= E1) and (Y + Lines^[I].H - 1 >= E0) then
    begin
      { only scrolled into view: emit just the rows that came in }
      ClipLo := E0;  ClipHi := E1;
      RenderLine(I, Integer(Y), DOC_Y1 - Integer(Y) + 1);
      ClipLo := 0;  ClipHi := SCR_H - 1;
    end;
    Y := Y + Lines^[I].H;
    Inc(I);
  end;
  if Y <= DOC_Y1 then
    if DirtyEnd or FullRedraw then FillBg(Integer(Y), DOC_Y1)
    else if E0 <= E1 then
    begin
      if Y > E0 then Lo := Integer(Y) else Lo := E0;
      if Lo <= E1 then FillBg(Lo, E1);
    end;
  ShowBase;
  DrawnTop := TopLine;  LayoutMin := -1;
  DirtyA := -1;  DirtyB := -1;  DirtyEnd := False;  FullRedraw := False;
  LastMs := (GetTicks - T0) * 55;
  DrawStatus;
END;

{ the highest top line that still fills the document area }
FUNCTION MaxTop : Integer;
VAR
  I : Integer;
  H : LongInt;
BEGIN
  I := NLines;  H := 0;
  while (I > 0) and (H + Lines^[I - 1].H <= DOC_Y1 - DOC_Y0 - TOP_GAP + 1) do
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
    while (Y > DOC_Y1 + 1) and (TopLine < CurLineIdx) do
    begin
      Y := Y - Lines^[TopLine].H;
      if TopLine = 0 then Y := Y - TOP_GAP;
      Inc(TopLine);
    end;
  end;
END;

{ ===============================================================
  Editing
  =============================================================== }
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
  Move(Txt^[P], Txt^[P + N], TLen - P);
  Move(Att^[P], Att^[P + N], TLen - P);
  Move(S, Txt^[P], N);
  Move(A, Att^[P], N);
  TLen := TLen + N;
  Relayout(P, P, N);
  Modified := True;
  InsertAt := True;
END;

PROCEDURE DeleteAt(P, N : Word);
BEGIN
  if N = 0 then Exit;
  if P + N > TLen then N := TLen - P;
  Move(Txt^[P + N], Txt^[P], TLen - P - N);
  Move(Att^[P + N], Att^[P], TLen - P - N);
  TLen := TLen - N;
  Relayout(P, P + N, -Integer(N));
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
  for P := A to B - 1 do
    if Txt^[P] <> CH_IMG then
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
    C := ((Att^[A] AND 15) + 1) MOD 15;
    SetAttrs(A, B, $0F, C);
    Msg := COL_NAME[C];
  end
  else
  begin
    CurAttr := (CurAttr AND $F0) OR (((CurAttr AND 15) + 1) MOD 15);
    Msg := COL_NAME[CurAttr AND 15];
  end;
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
  Images
  =============================================================== }
FUNCTION ImgInUse(S : Integer) : Boolean;
VAR P : Word;
    U : Boolean;
BEGIN
  U := False;
  if TLen > 0 then
  for P := 0 to TLen - 1 do
    if (Txt^[P] = CH_IMG) and (Att^[P] = S) then U := True;
  if ClipN > 0 then
    for P := 0 to ClipN - 1 do
      if (ClipT^[P] = CH_IMG) and (ClipA^[P] = S) then U := True;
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


{ read a binary PGM, shrink it by a whole factor if needed, encode
  every row once (grey ramp in entries 16..190) }
FUNCTION LoadPGM(Name : STRING; S : Integer) : Boolean;
VAR
  F : FILE;
  W, H, MaxV, Fct, OW, OH, X, Y, I, J : Word;
  Sum : LongInt;
  Buf : PSetData;
  Tok : STRING;
  Row : TCegRow;
  Ch : Char;
  Got, EH, RPP : Word;
  Ok : Boolean;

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

BEGIN
  LoadPGM := False;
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
  W := Num(NextTok);  H := Num(NextTok);  MaxV := Num(NextTok);
  if (Tok <> 'P5') or (W = 0) or (H = 0) or (MaxV = 0) or (MaxV > 255) then
  begin
    Close(F);
    Msg := Name + ' is not an 8-bit binary PGM';
    Exit;
  end;
  { in EMS up to 512 x 400, in the heap up to 64,000 pixels }
  FreeImg(S);
  EH := 0;
  Fct := 1;
  while (W DIV Fct > TXT_W) or (H DIV Fct > IMG_MAXH) do Inc(Fct);
  OW := W DIV Fct;  OH := H DIV Fct;
  RPP := EMS_PAGE DIV OW;
  if UseEms and EmsOk then
    if not EmsAlloc((OH + RPP - 1) DIV RPP, EH) then EH := 0;
  if EH = 0 then
    while LongInt(W DIV Fct) * (H DIV Fct) > IMG_MAXPIX do Inc(Fct);
  OW := W DIV Fct;  OH := H DIV Fct;
  Ok := LongInt(W) * Fct <= 65520;
  if Ok then
    if EH = 0 then
      Ok := HeapFree > LongInt(W) * Fct + LongInt(OW) * OH + 1024
    else
      Ok := HeapFree > LongInt(W) * Fct + 1024;
  if not Ok then
  begin
    if EH <> 0 then EmsFree(EH);
    Close(F);
    Msg := Name + ': too large for memory';
    Exit;
  end;
  GetMem(Buf, W * Fct);
  Img[S].EH := EH;  Img[S].RPP := RPP;  Img[S].W := OW;
  if EH = 0 then GetMem(Img[S].Enc, LongInt(OW) * OH);
  for Y := 0 to OH - 1 do
  begin
    BlockRead(F, Buf^, W * Fct, Got);
    for X := 0 to OW - 1 do
    begin
      Sum := 0;
      for J := 0 to Fct - 1 do
        for I := 0 to Fct - 1 do
          Sum := Sum + Buf^[J * W + X * Fct + I];
      PosRow^[X] := (Sum / (Fct * Fct)) * 255.0 / MaxV * CEG_RAMP_LAST / 255.0;
    end;
    CegEncodeRange(PosRow^, Row, 0, OW - 1);
    Move(Row, ImgRow(S, Y)^, OW);
  end;
  FreeMem(Buf, W * Fct);
  Close(F);
  Img[S].Used := True;
  Img[S].W := OW;  Img[S].H := OH;
  Img[S].Name := Name;
  LoadPGM := True;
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
  S := FreeSlot;
  if S < 0 then
  begin
    Msg := 'All ' + IntStr(MAX_IMG) + ' image slots are in use';
    Exit;
  end;
  if not LoadPGM(Name, S) then Exit;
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
  R := -1;
  for S := MAX_IMG - 1 downto 0 do
    if not Img[S].Used then R := S;
  if R >= 0 then
    if not LoadPGM(Name, R) then R := -1;
  MdLoadImage := R;
END;
{$F-}

PROCEDURE NewDoc;
VAR S : Integer;
BEGIN
  for S := 0 to MAX_IMG - 1 do FreeImg(S);
  TLen := 0;  Cur := 0;  SelA := -1;  TopLine := 0;
  CurAttr := 0;  Modified := False;  ClipN := 0;
END;

FUNCTION SaveDoc(Name : STRING) : Boolean;
VAR
  F : FILE;
  Magic : ARRAY[0..3] OF Char;
  S : Integer;
  N : STRING[79];
  P : Word;
  B : Byte;
BEGIN
  SaveDoc := False;
  Assign(F, Name);
  {$I-}
  Rewrite(F, 1);
  {$I+}
  if IOResult <> 0 then
  begin
    Msg := 'Cannot write ' + Name;
    Exit;
  end;
  if IsCGW(Name) then
  begin
    Magic := 'CGW1';
    BlockWrite(F, Magic, 4);
    BlockWrite(F, TLen, 2);
    if TLen > 0 then
    begin
      BlockWrite(F, Txt^, TLen);
      BlockWrite(F, Att^, TLen);
    end;
    for S := 0 to CGW_IMG - 1 do
    begin
      FillChar(N, SizeOf(N), 0);
      if Img[S].Used and ImgInUse(S) then N := Img[S].Name;
      BlockWrite(F, N, 80);
    end;
  end
  else if IsMd(Name) then
    MdWriteDoc(F, PMdText(Txt), PMdAttr(Att), TLen, MdImageName)
  else
    { plain text: paragraphs as CR LF, images left out }
    if TLen > 0 then
    for P := 0 to TLen - 1 do
      if Txt^[P] = CH_PARA then
      begin
        B := 13;  BlockWrite(F, B, 1);
        B := 10;  BlockWrite(F, B, 1);
      end
      else if Txt^[P] <> CH_IMG then
        BlockWrite(F, Txt^[P], 1);
  Close(F);
  DocName := Name;
  Modified := False;
  Msg := 'Saved ' + Name;
  SaveDoc := True;
END;

FUNCTION LoadDoc(Name : STRING) : Boolean;
VAR
  F : FILE;
  Magic : ARRAY[0..3] OF Char;
  S : Integer;
  N : STRING[79];
  L, Got, P : Word;
  Ch : Char;
  Bad : Boolean;
BEGIN
  LoadDoc := False;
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
  if IsCGW(Name) then
  begin
    BlockRead(F, Magic, 4, Got);
    BlockRead(F, L, 2, Got);
    if (Magic[0] <> 'C') or (Magic[3] <> '1') or (L > MAX_TEXT) then
    begin
      Close(F);
      Msg := Name + ': not a CEGWRITE document';
      LayoutAll;
      Exit;
    end;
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
        if not LoadPGM(N, S) then Bad := True;
    end;
    Close(F);
    if Bad then Msg := 'Some images are missing' else Msg := 'Opened ' + Name;
  end
  else if IsMd(Name) then
  begin
    Msg := 'Opened ' + Name;
    MdReadDoc(F, PMdText(Txt), PMdAttr(Att), TLen, MAX_TEXT, MdLoadImage);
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
    repeat
      BlockRead(F, Ch, 1, Got);
      if Got = 1 then
      begin
        if Ch = #10 then Ch := CH_PARA
        else if Ch = #13 then Ch := #0
        else if Ch = #9 then Ch := ' '
        else if (Ch < ' ') or (Ch > '~') then Ch := '?';
        if (Ch <> #0) and (TLen < MAX_TEXT) then
        begin
          Txt^[TLen] := Ch;  Att^[TLen] := 0;  Inc(TLen);
        end;
      end;
    until Got = 0;
    Close(F);
    Msg := 'Opened ' + Name + ' as plain text';
  end;
  DocName := Name;
  LayoutAll;
  if NLines >= MAX_LINES then Msg := 'Too many lines: the end is cut off';
  Cur := 0;
  UpdateTypeAttr;
  FullRedraw := True;
  LoadDoc := True;
END;

{ ===============================================================
  The welcome document
  =============================================================== }
PROCEDURE Add(S : STRING; A : Byte);
VAR I : Integer;
BEGIN
  for I := 1 to Length(S) do
    if TLen < MAX_TEXT then
    begin
      Txt^[TLen] := S[I];
      Att^[TLen] := A;
      Inc(TLen);
    end;
END;

PROCEDURE Welcome;
CONST
  N = $00;  H1 = $40 OR A_BOLD;  H2 = $80 OR A_BOLD;  M = $C0;
BEGIN
  NewDoc;
  Add('CEGWRITE' + CH_PARA, H1 OR 1);
  Add('Every glyph on this page is anti-aliased by the RAMDAC. The Edsun ' +
      'CEG/DAC of 1991 blends two palette colours whenever it meets one of ' +
      '32 blend codes in the pixel stream, ', N);
  Add('so text keeps 16 palette entries for its colours and still gets 32 ' +
      'grey steps on every edge, in any colour on any background.' +
      CH_PARA, N);
  Add('Writing' + CH_PARA, H2);
  Add('Type as usual. Select with Shift and the arrow keys (or Alt+M), ' +
      'then cut, copy and paste with Ctrl+X, Ctrl+C and Ctrl+V. ', N);
  Add('Text can be ', N);
  Add('bold', N OR A_BOLD);
  Add(', ', N);
  Add('italic', N OR A_ITAL);
  Add(', ', N);
  Add('both', N OR A_BOLD OR A_ITAL);
  Add(', and in ', N);
  Add('red', N OR 4);
  Add(', ', N);
  Add('green', N OR 2);
  Add(', ', N);
  Add('blue', N OR 1);
  Add(' or any other of the 16 VGA colours (Alt+C). F5 to F8 set the ' +
      'style of a paragraph:' + CH_PARA, N);
  Add('F8: DejaVu Sans Mono for listings, 13 px' + CH_PARA, M);
  Add('Greyscale images' + CH_PARA, H2);
  Add('F4 inserts an 8-bit greyscale PGM file. Each image row is encoded ' +
      'once, when the image loads: ', N);
  Add('runs of two neighbouring entries of a grey ramp plus blend codes, ' +
      'so gradients get steps finer than the palette has.' + CH_PARA, N);
END;

PROCEDURE WelcomeImage;
VAR
  T : ARRAY[0..1] OF Char;
  A : ARRAY[0..1] OF Byte;
BEGIN
  if LoadPGM('SPHERES.PGM', 0) then
  begin
    T[0] := CH_IMG;  A[0] := 0;
    T[1] := CH_PARA;  A[1] := 0;
    Move(T, Txt^[TLen], 2);
    Move(A, Att^[TLen], 2);
    TLen := TLen + 2;
    Add('SPHERES.PGM, 320 x 200, ray traced by MKIMAGE.PY. The page uses ' +
        'the 16 VGA colours for text and 175 grey ramp entries for images; ',
        A_ITAL OR 8);
    Add('Mode D has 223 solid colours, and the blends need none.' + CH_PARA,
        A_ITAL OR 8);
  end;
  Msg := 'F1 for help';
  Modified := False;
END;

{ ===============================================================
  Keyboard and scripts
  =============================================================== }
PROCEDURE LoadScript(Name : STRING);
VAR
  F : FILE;
  Got : Word;
BEGIN
  Assign(F, Name);
  {$I-}
  Reset(F, 1);
  {$I+}
  if IOResult <> 0 then Fail('cannot open script ' + Name);
  GetMem(ScrBuf, 16384);
  BlockRead(F, ScrBuf^, 16384, Got);
  Close(F);
  ScrLen := Got;  ScrPos := 0;  ScriptOn := True;
END;

FUNCTION ScriptKey : Word;
VAR
  T : STRING;
  C : Char;
  K : Word;
BEGIN
  K := K_NONE;
  while (K = K_NONE) and (ScrPos < ScrLen) do
  begin
    C := Chr(ScrBuf^[ScrPos]);
    Inc(ScrPos);
    if C = '[' then
    begin
      T := '';
      while (ScrPos < ScrLen) and (Chr(ScrBuf^[ScrPos]) <> ']') do
      begin
        T := T + UpCase(Chr(ScrBuf^[ScrPos]));
        Inc(ScrPos);
      end;
      Inc(ScrPos);
      if T = 'L' then K := K_LEFT
      else if T = 'R' then K := K_RIGHT
      else if T = 'U' then K := K_UP
      else if T = 'D' then K := K_DOWN
      else if T = 'HOME' then K := K_HOME
      else if T = 'END' then K := K_END
      else if T = 'PGUP' then K := K_PGUP
      else if T = 'PGDN' then K := K_PGDN
      else if T = 'CHOME' then K := K_CHOME
      else if T = 'CEND' then K := K_CEND
      else if T = 'DEL' then K := K_DEL
      else if T = 'BS' then K := 8
      else if T = 'ENTER' then K := 13
      else if T = 'TAB' then K := 9
      else if T = 'ESC' then K := 27
      else if T = '^A' then K := 1
      else if T = '^C' then K := 3
      else if T = '^V' then K := 22
      else if T = '^X' then K := 24
      else if T = 'AB' then K := K_ALTB
      else if T = 'AI' then K := K_ALTI
      else if T = 'AC' then K := K_ALTC
      else if T = 'AG' then K := K_ALTG
      else if T = 'AM' then K := K_ALTM
      else if T = 'S+' then K := K_SHON
      else if T = 'S-' then K := K_SHOFF
      else if T = 'Q' then K := K_QUIT
      else if T = 'V' then K := K_VERIFY
      else if T = 'P' then K := K_SHOT
      else if T = 'RT' then K := K_RT
      else if T = 'SF7' then K := K_SF7
      else if T = 'AS' then K := K_ALTS
      else if (Length(T) >= 2) and (T[1] = 'F') then
      begin
        if T = 'F10' then K := K_F10
        else K := K_F1 + Ord(T[2]) - Ord('1');
      end;
    end
    else if (C >= ' ') and (C <= '~') then
      K := Ord(C);
  end;
  if K = K_NONE then ScriptOn := False;
  ScriptKey := K;
END;

FUNCTION GetKey : Word;
VAR
  C : Char;
  K : Word;
BEGIN
  {$IFDEF HARDWARE}
  if Beeping then
  begin
    while not KeyPressed and (GetTicks - BeepT < 2) do;
    NoSound;
    Beeping := False;
  end;
  {$ENDIF}
  K := K_NONE;
  if ScriptOn then K := ScriptKey;
  if K = K_NONE then
  begin
    C := ReadKey;
    if C = #0 then K := 256 + Ord(ReadKey) else K := Ord(C);
  end;
  GetKey := K;
END;

FUNCTION ShiftDown : Boolean;
BEGIN
  {$IFDEF HARDWARE}
  ShiftDown := ScriptShift or MarkMode or ((Mem[$0040 : $0017] AND 3) <> 0);
  {$ELSE}
  ShiftDown := ScriptShift or MarkMode;
  {$ENDIF}
END;

{ a line of input in the status bar; '' if Esc }
FUNCTION Prompt(Q, Def : STRING) : STRING;
VAR
  S : STRING;
  K : Word;
  Done : Boolean;
BEGIN
  S := Def;  Done := False;
  repeat
    DrawBar(STAT_Y, '~e^' + Q + '^~f ' + S + '_', 'Enter OK   Esc cancel');
    K := GetKey;
    if K = 13 then Done := True
    else if (K = 27) or (K = K_QUIT) then
    begin
      S := '';  Done := True;
    end
    else if K = 8 then
    begin
      if Length(S) > 0 then Delete(S, Length(S), 1);
    end
    else if (K >= 32) and (K <= 126) and (Length(S) < 60) then
      S := S + Chr(K);
  until Done;
  Prompt := S;
END;

{ ===============================================================
  Help page
  =============================================================== }
PROCEDURE ShowHelp;
CONST
  NH = 22;
  HL : ARRAY[0..NH - 1] OF STRING[80] = (
    '^CEGWRITE keys',
    '',
    '^Arrows, Home, End, PgUp, PgDn^   move; Ctrl+Home/End: start/end',
    '^Shift^ + a move key   select (or ^Alt+M^, then move; again to stop)',
    '^Ctrl+A^ select all    ^Ctrl+X / C / V^ cut, copy, paste',
    '^Enter^ new paragraph  ^Tab^ four spaces  ^Backspace, Del^ delete',
    '',
    '^F2^ save: .MD = Markdown with styles and images, .TXT = plain',
    '^F3^ open a Markdown (.MD), text or old .CGW document',
    '^F4^ insert a greyscale image (8-bit binary PGM)   ^F9^ repaint',
    '^Shift+F7^ print preview: two A4 pages; there ^P^ prints, ^F^ to a file',
    '^F10^ spelling: the next unknown word, with suggestions  ^Alt+S^ on/off',
    '',
    '^F5^ normal   ^F6^ heading 1   ^F7^ heading 2   ^F8^ mono',
    '      (for the whole paragraph, or every paragraph in the selection)',
    '^Alt+B^ bold   ^Alt+I^ italic   ^Alt+C^ next colour   ^Alt+G^ image gamma',
    '      (for the selection, or for what you type next)',
    '',
    '^Esc^ quit (asks to save changes)',
    '',
    'Glyphs: DejaVu Sans and Sans Mono, TrueType hinted (FreeType v35),',
    'anti-aliased by the Edsun CEG/DAC.        Press any key.');
VAR
  I, Y, Dummy : Integer;
BEGIN
  FillBg(DOC_Y0, DOC_Y1);
  Y := DOC_Y0 + 16;
  for I := 0 to NH - 1 do
  begin
    Move(PageBg, BgCol, SCR_W);
    FillChar(FgCol, SCR_W, C_BLACK);
    Dummy := BandText(TXT_X0, 14, 20, C_BLACK, HL[I]);
    EmitBand(Y, 20);
    Y := Y + 20;
  end;
  if GetKey = K_QUIT then Quit := True;
  FullRedraw := True;
END;

{ ===============================================================
  Key handling
  =============================================================== }
{ script [V]: the screen as drawn so far must equal a full redraw.
  Compares a checksum of every document row, read back from VRAM
  (HW) or from the preview's copy; the result is printed at exit. }
FUNCTION RowSum(Y : Integer) : LongInt;
VAR
  T : TCegRow;
  X : Integer;
  H : LongInt;
BEGIN
  {$IFDEF HARDWARE}
  Move(Mem[$A000 : CegVramOfs(LongInt(VramRow(Y)) * SCR_W)], T, SCR_W);
  {$ELSE}
  T := Vram^[VramRow(Y)];
  {$ENDIF}
  H := Y;
  for X := 0 to SCR_W - 1 do
    H := ((H SHL 5) OR ((H SHR 27) AND 31)) XOR T[X];
  RowSum := H;
END;

{ script [P]: the preview saves the screen as CEGWRITE.PPM (what the
  modelled card shows); nothing on DOS }
PROCEDURE SaveShot;
{$IFDEF FRONTLINUX}
VAR
  F : File;
  Y, X : Integer;
  T, R, G, B : TCegRow;
  Line : ARRAY[0..SCR_W * 3 - 1] OF Byte;
  H : STRING;
BEGIN
  if not InPreview then Redraw;
  Assign(F, 'CEGWRITE.PPM');
  Rewrite(F, 1);
  H := 'P6' + #10 + IntStr(SCR_W) + ' ' + IntStr(SCR_H) + #10 + '255' + #10;
  BlockWrite(F, H[1], Length(H));
  for Y := 0 to SCR_H - 1 do
  begin
    T := Vram^[VramRow(Y)];
    CegSimRow(T, R, G, B);
    for X := 0 to SCR_W - 1 do
    begin
      Line[3 * X] := R[X];  Line[3 * X + 1] := G[X];  Line[3 * X + 2] := B[X];
    end;
    BlockWrite(F, Line, SizeOf(Line));
  end;
  Close(F);
END;
{$ELSE}
BEGIN
END;
{$ENDIF}

{ script [RT]: save the document as Markdown (RT.MD), open it again and
  compare: every character, its style (headings are bold anyway;
  spaces and paragraph ends only by paragraph style) and the images
  by name.  A missing paragraph end at the very end may be added. }
PROCEDURE RoundTrip;
VAR
  T0 : PMdText;
  A0 : PMdAttr;
  L0, I : Word;
  Names : ARRAY[0..15] OF STRING[79];
  NN, NM : Integer;
  OldName : STRING;
  OldMod, Bad : Boolean;
  OldCur : Word;
  OldTop : Integer;
  M : Byte;
BEGIN
  L0 := TLen;
  GetMem(T0, L0 + 1);  GetMem(A0, L0 + 1);
  if L0 > 0 then
  begin
    Move(Txt^, T0^, L0);  Move(Att^, A0^, L0);
  end;
  NN := 0;
  for I := 1 to L0 do
    if (T0^[I - 1] = CH_IMG) and (NN < 16) then
    begin
      Names[NN] := Img[A0^[I - 1]].Name;
      Inc(NN);
    end;
  OldName := DocName;  OldMod := Modified;  OldCur := Cur;  OldTop := TopLine;
  Bad := True;
  if SaveDoc('RT.MD') then
    if LoadDoc('RT.MD') then Bad := False;
  if not Bad then
    if not ((TLen = L0) or
            ((TLen = L0 + 1) and (Txt^[L0] = CH_PARA) and
             ((L0 = 0) or (T0^[L0 - 1] <> CH_PARA)))) then Bad := True;
  NM := 0;  I := 0;
  while (not Bad) and (I < L0) do
  begin
    if Txt^[I] <> T0^[I] then Bad := True
    else if T0^[I] = CH_IMG then
    begin
      if (NM >= NN) or (Img[Att^[I]].Name <> Names[NM]) then Bad := True;
      Inc(NM);
    end
    else if (T0^[I] = CH_PARA) or (T0^[I] = ' ') then
    begin
      if Att^[I] AND A_CLS <> A0^[I] AND A_CLS then Bad := True;
    end
    else
    begin
      M := $FF;
      if (A0^[I] SHR 6 = 1) or (A0^[I] SHR 6 = 2) then
        M := $FF XOR A_BOLD;
      if Att^[I] AND M <> A0^[I] AND M then Bad := True;
    end;
    if not Bad then Inc(I);
  end;
  Inc(RtN);
  if Bad then
  begin
    Inc(RtBad);
    if RtFirst = 0 then
    begin
      RtFirst := RtN;  RtPos := I;
    end;
    Msg := 'Markdown round trip: different at ' + IntStr(I);
  end
  else
    Msg := 'Markdown round trip: equal';
  FreeMem(T0, L0 + 1);  FreeMem(A0, L0 + 1);
  DocName := OldName;  Modified := OldMod;
  if OldCur > TLen then OldCur := TLen;
  Cur := OldCur;
  if OldTop > NLines - 1 then OldTop := NLines - 1;
  TopLine := OldTop;
  SelA := -1;
  FullRedraw := True;
END;

PROCEDURE Verify;
VAR
  Sum : ARRAY[DOC_Y0..SCR_H - 1] OF LongInt;
  Y, N : Integer;
  A : Word;
BEGIN
  Redraw;
  for Y := DOC_Y0 to SCR_H - 1 do Sum[Y] := RowSum(Y);
  ForgetScreen;
  StatOk := False;
  FullRedraw := True;
  Redraw;
  N := 0;
  for Y := DOC_Y0 to SCR_H - 1 do
    if RowSum(Y) <> Sum[Y] then Inc(N);
  { and the card shows the window the rows were drawn for }
  if DispBase <> VBase then Inc(N);
  {$IFDEF HARDWARE}
  Port[$3D4] := $0C;  A := Port[$3D5];
  Port[$3D4] := $0D;  A := (A SHL 8) OR Port[$3D5];
  if A <> Word(VBase) * RowUnits then Inc(N);
  {$ENDIF}
  Inc(VerifyN);
  if N > 0 then
  begin
    Inc(VerifyBad);
    if VerifyFirst = 0 then VerifyFirst := VerifyN;
  end;
END;

{ ===============================================================
  Print preview and printing
  =============================================================== }
CONST
  PAGE_W  = PAGE_X1 - PAGE_X0 + 1;  { 620 }
  PV_Y0   = 12;                     { preview: first page row }
  PV_X0A  = 6;                      { left page }
  PV_X0B  = 324;                    { right page }
  PV_H    = PAGE_H DIV 2;           { 438 }
  PV_W    = PAGE_W DIV 2;           { 310 }
  { PCL: x = 0 is the left edge of the logical page, 71 dots (6 mm)
    in from the paper's edge on A4 portrait; y = 0 the paper's top
    (with the top margin set to 0); margin checked on a LaserJet 5MP }
  PCL_X0  = 71;

TYPE
  TGreyRow = ARRAY[0..PAGE_W - 1] OF Byte;
  TGBand   = ARRAY[0..BAND_MAX - 1] OF TGreyRow;
  PGBand   = ^TGBand;
  TPgSrc = RECORD                   { a page, row by row }
    Pg, Line, RIn, Y : Integer;
    Band : PGBand;
  END;

VAR
  LinOf  : ARRAY[0..255] OF Byte;   { gamma encoded grey -> linear }
  RampOf : ARRAY[0..255] OF Byte;   { linear grey -> ramp entry }
  PvTabs : Boolean;

FUNCTION NPages : Integer;
BEGIN
  NPages := Lines^[NLines - 1].Pg + 1;
END;

FUNCTION FirstOfPage(P : Integer) : Integer;
VAR Lo, Hi, Mid : Integer;
BEGIN
  Lo := 0;  Hi := NLines;          { first line with Pg >= P }
  while Lo < Hi do
  begin
    Mid := (Lo + Hi) DIV 2;
    if Lines^[Mid].Pg < P then Lo := Mid + 1 else Hi := Mid;
  end;
  FirstOfPage := Lo;
END;

{ an image row as grey, 0..255 gamma encoded: the encoded row decoded
  in ramp positions (blend codes mix the last two solid entries) }
PROCEDURE ImgGrey(S, IR : Integer; VAR G);
VAR
  Src : PSetData;
  Dst : TGreyRow ABSOLUTE G;
  X, V, A, B, P : Integer;
  PrevSolid : Boolean;
BEGIN
  Src := ImgRow(S, IR);
  A := CEG_FIRST_RAMP;  B := CEG_FIRST_RAMP;  PrevSolid := False;
  for X := 0 to Img[S].W - 1 do
  begin
    V := Src^[X];
    if (V >= 192) and (V <= 223) then
    begin
      P := ((B - CEG_FIRST_RAMP) * (224 - V) +
            (A - CEG_FIRST_RAMP) * (V - 192)) DIV 32;
      PrevSolid := False;
    end
    else
    begin
      if PrevSolid then A := Src^[X - 1];
      B := V;  PrevSolid := True;
      P := V - CEG_FIRST_RAMP;
    end;
    if P < 0 then P := 0;
    if P > CEG_RAMP_LAST then P := CEG_RAMP_LAST;
    Dst[X] := (LongInt(P) * 255 + CEG_RAMP_LAST DIV 2) DIV CEG_RAMP_LAST;
  end;
END;

{ text line I as linear grey rows (black text, the screen glyphs) }
PROCEDURE GreyLine(I : Integer; B : PGBand);
VAR
  L : TLine;
  Rows, R, X, X0, C : Integer;
  P : Word;
  Pen : Word;
  D : PSetData;
  G : PGlyph;
  A : Byte;
BEGIN
  L := Lines^[I];
  Rows := L.H - L.Gap;
  if Rows > BAND_MAX then Rows := BAND_MAX;
  Pen := TXT_X0 * 64;
  if L.Len > 0 then
  for P := L.Start to L.Start + L.Len - 1 do
    if (Txt^[P] >= ' ') and (Txt^[P] <= '~') then
    begin
      A := Att^[P];
      D := SD(SetIdx[A SHR 4]);
      G := @PGlyphs(D)^[Ord(Txt^[P]) - 32];
      X0 := (Pen + 32) SHR 6;
      if Txt^[P] <> ' ' then PutGlyph(D, G, X0, L.Base, Rows);
      Pen := Pen + G^.Adv;
    end;
  for R := 0 to Rows - 1 do
  begin
    FillChar(B^[R], PAGE_W, 255);
    if RowMax[R] >= 0 then
    begin
      for X := RowMin[R] to RowMax[R] do
      begin
        C := BCov^[R][X];
        if C > 32 then C := 32;
        if (X >= PAGE_X0) and (X <= PAGE_X1) then
          B^[R][X - PAGE_X0] := 255 - (C * 255) DIV 32;
      end;
      FillChar(BCov^[R][RowMin[R]], RowMax[R] - RowMin[R] + 1, 0);
      RowMin[R] := SCR_W;  RowMax[R] := -1;
    end;
  end;
END;

PROCEDURE SrcInit(VAR S : TPgSrc; P : Integer);
BEGIN
  S.Pg := P;  S.Line := FirstOfPage(P);  S.RIn := 0;  S.Y := 0;
END;

{ the page's next row, linear grey (255 white) }
PROCEDURE SrcRow(VAR S : TPgSrc; VAR Out : TGreyRow);
VAR
  L : TLine;
  CH, IR, X, X0 : Integer;
BEGIN
  FillChar(Out, PAGE_W, 255);
  if (S.Y >= PG_TOP) and (S.Line < NLines) then
    if Lines^[S.Line].Pg = S.Pg then
    begin
      L := Lines^[S.Line];
      CH := L.H - L.Gap;
      if L.Img >= 0 then
      begin
        IR := S.RIn - IMG_PAD;
        if (L.Img < MAX_IMG) and Img[L.Img].Used then
          if (IR >= 0) and (IR < Img[L.Img].H) then
          begin
            X0 := TXT_X0 - PAGE_X0 + (TXT_W - Img[L.Img].W) DIV 2;
            ImgGrey(L.Img, IR, Out[X0]);
            for X := X0 to X0 + Img[L.Img].W - 1 do Out[X] := LinOf[Out[X]];
          end;
      end
      else
      begin
        if S.RIn = 0 then GreyLine(S.Line, S.Band);
        if S.RIn < BAND_MAX then Move(S.Band^[S.RIn], Out, PAGE_W);
      end;
      Inc(S.RIn);
      if S.RIn >= CH then
      begin
        Inc(S.Line);  S.RIn := 0;
      end;
    end;
  Inc(S.Y);
END;

PROCEDURE PvTables;
VAR
  I : Integer;
  V : Double;
BEGIN
  for I := 0 to 255 do
  begin
    V := I / 255.0;
    if I = 0 then LinOf[I] := 0
    else LinOf[I] := Round(255.0 * Exp(2.2 * Ln(V)));
    if I = 0 then V := 0 else V := Exp(Ln(V) / 2.2);
    RampOf[I] := CEG_FIRST_RAMP + Round(V * CEG_RAMP_LAST);
  end;
  PvTabs := True;
END;

{ pages P and P + 1 at half size, reduced 2:1 in linear light }
PROCEDURE DrawPreview(P : Integer);
VAR
  SA, SB : TPgSrc;
  R0, R1 : ^TGreyRow;
  Row : TCegRow;
  Y, X, K, N : Integer;
  Two : Boolean;
BEGIN
  if not PvTabs then PvTables;
  N := NPages;
  Two := P + 1 < N;
  New(R0);  New(R1);
  New(SA.Band);
  SrcInit(SA, P);
  if Two then
  begin
    New(SB.Band);
    SrcInit(SB, P + 1);
  end;
  FillChar(Row, SCR_W, DESK_C);
  for Y := DOC_Y0 to PV_Y0 - 1 do PutRow(Y, Row);
  for Y := 0 to PV_H - 1 do
  begin
    SrcRow(SA, R0^);  SrcRow(SA, R1^);
    for X := 0 to PV_W - 1 do
    begin
      K := 2 * X;
      Row[PV_X0A + X] := RampOf[(Word(R0^[K]) + R0^[K + 1] +
                                 R1^[K] + R1^[K + 1]) SHR 2];
    end;
    if Two then
    begin
      SrcRow(SB, R0^);  SrcRow(SB, R1^);
      for X := 0 to PV_W - 1 do
      begin
        K := 2 * X;
        Row[PV_X0B + X] := RampOf[(Word(R0^[K]) + R0^[K + 1] +
                                   R1^[K] + R1^[K + 1]) SHR 2];
      end;
    end;
    PutRow(PV_Y0 + Y, Row);
  end;
  FillChar(Row, SCR_W, DESK_C);
  for Y := PV_Y0 + PV_H to DOC_Y1 do PutRow(Y, Row);
  ShowBase;
  Dispose(SA.Band);
  if Two then Dispose(SB.Band);
  Dispose(R0);  Dispose(R1);
END;

{ the whole document as a PCL 5 job: the soft fonts it uses, then
  each page; text black, images error diffused at 150 dpi }
PROCEDURE PrintDoc(Name : STRING);
VAR
  Used : ARRAY[0..MAX_SETS - 1] OF Boolean;
  I, SI, F, CurF, Pg, LI : Integer;
  P : Word;
  Y, XD, YD : LongInt;
  Pen : Word;
  L : TLine;
  T : STRING;
  NeedPos : Boolean;
  G : TPrnGrey;
  C : Char;

  PROCEDURE Out;
  BEGIN
    if T <> '' then PrnStr(T);
    T := '';
  END;

BEGIN
  if not PrnFontsOpen('CEGWRITE.PCF') then
  begin
    Msg := 'CEGWRITE.PCF (the printer fonts) not found';
    Exit;
  end;
  for I := 0 to MAX_SETS - 1 do Used[I] := False;
  if TLen > 0 then
    for P := 0 to TLen - 1 do
      if (Txt^[P] > ' ') and (Txt^[P] <= '~') then
        Used[SetIdx[Att^[P] SHR 4]] := True;
  for I := 0 to NSets - 1 do
    if Used[I] then
      if PrnFontFind(Hdr[I].Face, Hdr[I].Ppem) < 0 then
      begin
        Msg := 'no printer font for ' + IntStr(Hdr[I].Ppem) + ' px';
        Exit;
      end;
  DrawBar(STAT_Y, '~e^Printing^~f to ' + Name + ' ...', '');
  if not PrnOpen(Name) then
  begin
    Msg := 'cannot open ' + Name;
    Exit;
  end;
  PrnStr(#27'%-12345X@PJL ENTER LANGUAGE=PCL'#13#10);
  PrnStr(#27'E');
  PrnNum('&l', 26, 'A');            { A4 }
  PrnNum('&l', 0, 'O');             { portrait }
  PrnNum('&l', 0, 'E');             { no top margin: y = 0 at the top }
  PrnNum('&l', 0, 'L');             { no perforation skip }
  PrnNum('&u', 300, 'D');           { units: dots of 300 dpi }
  for I := 0 to NSets - 1 do
    if Used[I] then
    begin
      if SD(I) = NIL then;          { its advances }
      PrnFontSend(PrnFontFind(Hdr[I].Face, Hdr[I].Ppem), I + 1,
                  TPrnAdv(AdvT[I]^));
    end;
  for Pg := 0 to NPages - 1 do
  begin
    DrawBar(STAT_Y, '~e^Printing^~f page ' + IntStr(Pg + 1) + ' of ' +
            IntStr(NPages) + ' to ' + Name, '');
    LI := FirstOfPage(Pg);
    Y := PG_TOP;
    CurF := -1;  T := '';
    while (LI < NLines) and (Lines^[LI].Pg = Pg) do
    begin
      L := Lines^[LI];
      if L.Img >= 0 then
      begin
        if (L.Img < MAX_IMG) and Img[L.Img].Used then
        begin
          Out;
          XD := LongInt(TXT_X0 - PAGE_X0 + (TXT_W - Img[L.Img].W) DIV 2) * 4
                - PCL_X0;
          PrnRasterBegin(XD, (Y + IMG_PAD) * 4, Img[L.Img].W);
          for I := 0 to Img[L.Img].H - 1 do
          begin
            ImgGrey(L.Img, I, G);
            PrnRasterRow(G);
          end;
          PrnRasterEnd;
        end;
      end
      else if L.Len > 0 then
      begin
        YD := (Y + L.Base) * 4;
        Pen := TXT_X0 * 64;
        NeedPos := True;
        for P := L.Start to L.Start + L.Len - 1 do
        begin
          C := Txt^[P];
          if (C >= ' ') and (C <= '~') then
          begin
            SI := SetIdx[Att^[P] SHR 4];
            if C = ' ' then
              NeedPos := True
            else
            begin
              if SI <> CurF then
              begin
                Out;
                PrnNum('(', SI + 1, 'X');
                CurF := SI;  NeedPos := True;
              end;
              if NeedPos then
              begin
                Out;
                XD := LongInt(Pen DIV 16) - PAGE_X0 * 4 - PCL_X0;
                PrnNum('*p', XD, 'x');
                PrnStr(IntStr(YD) + 'Y');
                NeedPos := False;
              end;
              T := T + C;
              if Length(T) > 200 then Out;
            end;
            Pen := Pen + AdvT[SI]^[Ord(C) - 32];
          end;
        end;
        Out;
      end;
      Y := Y + L.H - L.Gap;
      Inc(LI);
    end;
    PrnStr(#12);
  end;
  PrnStr(#27'E');
  PrnStr(#27'%-12345X');
  PrnClose;
  if PrnOk then
    Msg := 'Printed ' + IntStr(NPages) + ' pages to ' + Name + ', ' +
           IntStr((PrnBytes + 1023) DIV 1024) + ' KB'
  else
    Msg := 'Printing to ' + Name + ' failed';
END;

{ Shift+F7: WordPerfect's View Document, with printing }
PROCEDURE Preview;
VAR
  P, N : Integer;
  K : Word;
  Done : Boolean;
  Nm : STRING;
BEGIN
  N := NPages;
  P := Lines^[CurLineIdx].Pg;
  if Odd(P) then Dec(P);
  Done := False;
  InPreview := True;
  repeat
    DrawPreview(P);
    if P + 1 < N then
      Nm := 'Pages ' + IntStr(P + 1) + '-' + IntStr(P + 2)
    else
      Nm := 'Page ' + IntStr(P + 1);
    if Msg <> '' then Nm := Nm + '   ~e' + Msg;
    Msg := '';
    DrawBar(STAT_Y, '^Print preview^   ' + Nm + ' of ' + IntStr(N),
            KeyTag('PgUp PgDn') + ' pages   ' + KeyTag('P') + ' print   ' +
            KeyTag('F') + ' to file   ' + KeyTag('Esc') + ' back');
    K := GetKey;
    case K of
      K_PGDN: if P + 2 < N then P := P + 2;
      K_PGUP: if P >= 2 then P := P - 2;
      K_HOME: P := 0;
      K_END:  P := ((N - 1) DIV 2) * 2;
      K_SHOT: SaveShot;
      K_QUIT: begin
                Quit := True;  Done := True;
              end;
      Ord('p'), Ord('P'): PrintDoc('LPT1');
      Ord('f'), Ord('F'):
        begin
          Nm := Prompt('Print to file:', 'DOC.PCL');
          if Nm <> '' then PrintDoc(Nm);
        end;
      27, K_SF7: Done := True;
    end;
  until Done;
  InPreview := False;
  ForgetScreen;
  StatOk := False;
  FullRedraw := True;
END;

{ ===============================================================
  Spelling: F10 goes through the unknown words from the cursor on
  =============================================================== }
{ the next word to mark from P on (P not inside a word) }
FUNCTION NextBad(P : Word; VAR A, B : Word) : Boolean;
BEGIN
  NextBad := False;
  while P < TLen do
    if IsWC(Txt^[P]) then
    begin
      A := P;
      while (P < TLen) and IsWC(Txt^[P]) do Inc(P);
      B := P;
      if BadWord(A, B) then
      begin
        NextBad := True;  Exit;
      end;
    end
    else
      Inc(P);
END;

{ the lines the selection or cursor covers need drawing again }
PROCEDURE DirtySel;
BEGIN
  if (SelA >= 0) and (SelA < Cur) then MarkDirty(LineOf(SelA), LineOf(Cur))
  else if SelA >= 0 then MarkDirty(LineOf(Cur), LineOf(SelA))
  else MarkDirty(LineOf(Cur), LineOf(Cur));
END;

{ each unknown word is selected; its suggestions are in the bar:
  1..8 take one, A adds the word to the user's dictionary, I ignores
  it in this session, Space (or any other key) skips it, Esc stops }
PROCEDURE SpellCheck;
VAR
  P, A, B : Word;
  L : TSpList;
  N, I : Integer;
  K : Word;
  S, W : STRING;
  NA : ARRAY[0..SP_MAXW - 1] OF Byte;
  Done, Any : Boolean;
BEGIN
  if not SpOk then
  begin
    Msg := 'No dictionary (' + DicName + ')';  Exit;
  end;
  if not SpellOn then
  begin
    SpellOn := True;  FullRedraw := True;
  end;
  P := Cur;
  while (P > 0) and IsWC(Txt^[P - 1]) do Dec(P);
  Done := False;  Any := False;
  repeat
    if not NextBad(P, A, B) then
    begin
      if Any then Msg := 'Spelling: no more unknown words'
      else Msg := 'Spelling: no unknown words after the cursor';
      Done := True;
    end
    else
    begin
      Any := True;
      DirtySel;
      SelA := A;  Cur := B;  MarkMode := False;
      EnsureVisible;
      DirtySel;
      Redraw;
      W[0] := Chr(B - A);
      Move(Txt^[A], W[1], B - A);
      N := SpSuggest(W, L);
      S := '~e^' + W + '^~f ';
      if N = 0 then S := S + '  no suggestions';
      I := 0;
      while (I < N) and
            (UiWidth(S + '  ' + KeyTag(Chr(Ord('1') + I)) + ' ' + L[I]) < 400) do
      begin
        S := S + '  ' + KeyTag(Chr(Ord('1') + I)) + ' ' + L[I];
        Inc(I);
      end;
      N := I;
      DrawBar(STAT_Y, S, KeyTag('A') + ' add  ' + KeyTag('I') + ' ignore  ' +
              KeyTag('Space') + ' skip  ' + KeyTag('Esc'));
      K := GetKey;
      while K = K_SHOT do              { a script's screenshot of the bar }
      begin
        InPreview := True;  SaveShot;  InPreview := False;
        K := GetKey;
      end;
      DirtySel;
      P := B;
      if (K >= Ord('1')) and (K < Ord('1') + N) then
      begin
        S := L[K - Ord('1')];
        FillChar(NA, SizeOf(NA), Att^[A]);
        SelA := -1;
        DeleteAt(A, B - A);
        if InsertAt(A, S[1], NA, Length(S)) then P := A + Length(S)
        else P := A;
        Cur := P;
      end
      else if (K = Ord('A')) or (K = Ord('a')) then
      begin
        if not SpAdd(W) then Msg := 'Could not add ' + W + ' to ' + DIC_USER;
        FullRedraw := True;
      end
      else if (K = Ord('I')) or (K = Ord('i')) then
      begin
        SpIgnore(W);
        FullRedraw := True;
      end
      else if (K = 27) or (K = K_QUIT) then
      begin
        Done := True;
        if K = K_QUIT then Quit := True;
      end;
    end;
  until Done;
  DirtySel;
  SelA := -1;
END;

PROCEDURE MoveTo(P : Word; Ext : Boolean);
BEGIN
  if Ext then
  begin
    if SelA < 0 then SelA := Cur;
  end
  else
    SelA := -1;
  Cur := P;
END;

FUNCTION AskSave : Boolean;    { False = cancelled }
VAR
  K : Word;
  N : STRING;
BEGIN
  AskSave := True;
  if not Modified then Exit;
  DrawBar(STAT_Y, '~e^Save changes?^~f  Y / N', 'Esc cancel');
  repeat
    K := GetKey;
  until (UpCase(Chr(K AND 255)) in ['Y', 'N']) or (K = 27) or (K = K_QUIT);
  if (K = 27) then AskSave := False
  else if UpCase(Chr(K AND 255)) = 'Y' then
  begin
    N := DocName;
    if N = '' then N := Prompt('Save as:', 'DOC.CGW');
    if N = '' then AskSave := False
    else AskSave := SaveDoc(N);
  end;
END;

PROCEDURE HandleKey(K : Word);
VAR
  OldCur : Word;
  OldSel : LongInt;
  OldLine, OldTop, I, X, N : Integer;
  Ext, KeepGoal, StyleKey : Boolean;
  Lo, Hi : LongInt;
  S : STRING;
  T : ARRAY[0..3] OF Char;
  A : ARRAY[0..3] OF Byte;
BEGIN
  OldCur := Cur;  OldSel := SelA;  OldLine := CurLineIdx;
  OldTop := TopLine;  LayoutTouched := False;
  Ext := ShiftDown;
  KeepGoal := False;
  Msg := '';
  case K of
    K_SHON: ScriptShift := True;
    K_SHOFF: ScriptShift := False;
    K_QUIT: Quit := True;
    K_VERIFY: Verify;
    K_SHOT: SaveShot;
    K_RT: RoundTrip;
    K_ALTM: begin
              MarkMode := not MarkMode;
              if not MarkMode then SelA := -1;
            end;
    K_LEFT: if Cur > 0 then MoveTo(Cur - 1, Ext) else MoveTo(Cur, Ext);
    K_RIGHT: if Cur < TLen then MoveTo(Cur + 1, Ext) else MoveTo(Cur, Ext);
    K_HOME: MoveTo(Lines^[CurLineIdx].Start, Ext);
    K_END: MoveTo(LineEndPos(CurLineIdx), Ext);
    K_CHOME: MoveTo(0, Ext);
    K_CEND: MoveTo(TLen, Ext);
    K_UP, K_DOWN, K_PGUP, K_PGDN:
      begin
        if GoalX < 0 then GoalX := PenAt(CurLineIdx, Cur);
        KeepGoal := True;
        I := CurLineIdx;
        if (K = K_UP) or (K = K_DOWN) then N := 1 else N := 20;
        if (K = K_UP) or (K = K_PGUP) then
        begin
          I := I - N;
          if I < 0 then I := 0;
          if K = K_PGUP then
          begin
            TopLine := TopLine - N;
            if TopLine < 0 then TopLine := 0;
          end;
        end
        else
        begin
          I := I + N;
          if I > NLines - 1 then I := NLines - 1;
          if K = K_PGDN then
          begin
            TopLine := TopLine + N;
            if TopLine > MaxTop then TopLine := MaxTop;
            if TopLine > I then TopLine := I;
          end;
        end;
        MoveTo(PosAtX(I, GoalX), Ext);
      end;
    1: begin                          { Ctrl+A }
         SelA := 0;  Cur := TLen;
       end;
    3: CopySel;
    24: begin CopySel; DeleteSel; end;
    22: Paste;
    8: if HasSel then DeleteSel
       else if Cur > 0 then
       begin
         Dec(Cur);
         DeleteAt(Cur, 1);
       end;
    K_DEL: if HasSel then DeleteSel
           else if Cur < TLen then DeleteAt(Cur, 1);
    13: begin
          N := TLen;
          TypeChar(CH_PARA, CurAttr);
          if TLen > N then CheckTyped(Cur - 1);
        end;
    9: begin
         DeleteSel;
         for I := 0 to 3 do
         begin
           T[I] := ' ';  A[I] := CurAttr;
         end;
         if InsertAt(Cur, T, A, 4) then Cur := Cur + 4;
       end;
    27: if AskSave then Quit := True;
    K_F1: ShowHelp;
    K_F2: begin
            S := DocName;
            if S = '' then S := 'DOC.MD';
            S := Prompt('Save as:', S);
            if S <> '' then
              if SaveDoc(S) then;
          end;
    K_F3: if AskSave then
          begin
            S := Prompt('Open:', '');
            if S <> '' then
              if LoadDoc(S) then
              begin
                TopLine := 0;  SelA := -1;
              end;
          end;
    K_F4: begin
            S := Prompt('Image (PGM):', 'SPHERES.PGM');
            if S <> '' then InsertImage(S);
          end;
    K_F5: SetStyle(0);
    K_F6: SetStyle(1);
    K_F7: SetStyle(2);
    K_F8: SetStyle(3);
    K_SF7: Preview;
    K_F10: SpellCheck;
    K_ALTS: if not SpOk then Msg := 'No dictionary (' + DicName + ')'
            else
            begin
              SpellOn := not SpellOn;
              FullRedraw := True;
              if SpellOn then Msg := 'Spelling on: unknown words marked'
              else Msg := 'Spelling off';
            end;
    K_F9: begin
            ForgetScreen;
            StatOk := False;
            FullRedraw := True;
          end;
    K_ALTB: ToggleBits(A_BOLD);
    K_ALTI: ToggleBits(A_ITAL);
    K_ALTC: NextColour;
    K_ALTG: begin
              GammaIdx := (GammaIdx + 1) MOD NGAMMA;
              SetRamp;
              Msg := 'Image gamma ' + IntStr(GAMMA10[GammaIdx] DIV 10) + '.' +
                     IntStr(GAMMA10[GammaIdx] MOD 10) + '  (Alt+G)';
            end;
  else
    if (K >= 32) and (K <= 126) then
    begin
      N := TLen;
      TypeChar(Chr(K), CurAttr);
      if (TLen > N) and not IsWC(Chr(K)) then CheckTyped(Cur - 1);
    end;
  end;
  if not KeepGoal then GoalX := -1;
  StyleKey := (K = K_ALTB) or (K = K_ALTI) or (K = K_ALTC) or
              ((K >= K_F5) and (K <= K_F8));
  if not StyleKey then
    if (Cur <> OldCur) or (K = 8) or (K = K_DEL) then UpdateTypeAttr;
  if Cur > TLen then Cur := TLen;

  EnsureVisible;
  { a new TopLine scrolls in hardware (Redraw) }
  MarkDirty(OldLine, OldLine);
  MarkDirty(CurLineIdx, CurLineIdx);
  if (OldSel >= 0) or (SelA >= 0) then
  begin
    Lo := OldCur;  Hi := OldCur;
    if Cur < Lo then Lo := Cur;
    if Cur > Hi then Hi := Cur;
    if OldSel >= 0 then
    begin
      if OldSel < Lo then Lo := OldSel;
      if OldSel > Hi then Hi := OldSel;
    end;
    if SelA >= 0 then
    begin
      if SelA < Lo then Lo := SelA;
      if SelA > Hi then Hi := SelA;
    end;
    MarkDirty(LineOf(Lo), LineOf(Hi));
  end;
END;

{ ===============================================================
  Benchmark
  =============================================================== }
PROCEDURE Bench;
CONST
  NFULL = 10;
  NLINE = 50;
VAR
  T0, TF, TL, TT, TS, TW, R0, TypBytes, TypMaps : LongInt;
  NW : Integer;
  PT : ARRAY[0..7] OF LongInt;
  I, NVis : Integer;
  Y : LongInt;
  C : Char;
  A : Byte;
BEGIN
  NVis := 0;  Y := DOC_Y0 + TOP_GAP;
  while (TopLine + NVis < NLines) and (Y <= DOC_Y1) do
  begin
    Y := Y + Lines^[TopLine + NVis].H;
    Inc(NVis);
  end;
  T0 := GetTicks;
  for I := 1 to NFULL do
  begin
    ForgetScreen;                  { every row written, as on a new page }
    FullRedraw := True;
    Redraw;
  end;
  TF := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to NLINE do
  begin
    MarkDirty(CurLineIdx, CurLineIdx);
    Redraw;
  end;
  TL := GetTicks - T0;
  { typing: insert and delete a character in the first line }
  TypBytes := PutBytes;
  TypMaps := EmsCalls;
  T0 := GetTicks;
  for I := 1 to NLINE DIV 2 do
  begin
    C := 'x';  A := CurAttr;
    if InsertAt(Cur, C, A, 1) then;
    EnsureVisible;
    Redraw;
    DeleteAt(Cur, 1);
    EnsureVisible;
    Redraw;
  end;
  TT := GetTicks - T0;
  TypBytes := PutBytes - TypBytes;
  TypMaps := EmsCalls - TypMaps;
  { scroll one line down and up again, 10 times }
  T0 := GetTicks;
  for I := 1 to 10 do
  begin
    Inc(TopLine);  Redraw;
    Dec(TopLine);  Redraw;
  end;
  TS := GetTicks - T0;
  { scroll through the document line by line and back, rebases
    included }
  NW := MaxTop;
  if NW > 60 then NW := 60;
  R0 := Rebases;
  T0 := GetTicks;
  for I := 1 to NW do
  begin
    Inc(TopLine);  Redraw;
  end;
  for I := 1 to NW do
  begin
    Dec(TopLine);  Redraw;
  end;
  TW := GetTicks - T0;
  { parts, 100 times each }
  T0 := GetTicks;
  for I := 1 to 100 do BuildSegs;
  PT[0] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do EmitBand(DOC_Y0, 20);
  PT[1] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do RenderLine(CurLineIdx, DOC_Y0 + TOP_GAP, 400);
  PT[2] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do
  begin
    StatOk := False;
    DrawStatus;
  end;
  PT[3] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 50 do
  begin
    Inc(Cur);  DrawStatus;
    Dec(Cur);  DrawStatus;
  end;
  PT[6] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do DrawStatus;
  PT[7] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do if LayoutLine(Lines^[CurLineIdx].Start, Lines^[NLines]) then;
  PT[4] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do FillBg(DOC_Y0, DOC_Y0 + 19);
  PT[5] := GetTicks - T0;
  Modified := False;
  LeaveGraphics;
  {$IFDEF HARDWARE}
  Assign(Output, '');
  Rewrite(Output);
  {$ENDIF}
  if UsePascal then WriteLn('CEGWRITE benchmark, Pascal inner loops')
  else WriteLn('CEGWRITE benchmark, assembly inner loops');
  WriteLn('full redraw, every row written (', NVis, ' lines + bars): ',
          TF * 55 DIV NFULL, ' ms');
  WriteLn('one unchanged line + status bar (nothing to write): ',
          TL * 55 DIV NLINE, ' ms');
  WriteLn('type or delete a character: ', TT * 55 DIV NLINE, ' ms');
  WriteLn('scroll by one line (hardware): ', TS * 55 DIV 20, ' ms');
  if NW > 0 then
    WriteLn('scroll ', NW, ' lines down and back, line by line: ',
            TW * 55 DIV (2 * NW), ' ms per line, ', Rebases - R0,
            ' rebases (full redraws)');
  WriteLn('VRAM bytes written per typed character: ',
          TypBytes DIV NLINE);
  {$IFDEF HARDWARE}
  WriteLn('free heap: ', MemAvail DIV 1024, ' KB, largest block ',
          MaxAvail DIV 1024, ' KB');
  if GEms then
  begin
    WriteLn('glyph sets in EMS: ', GPages * 16, ' KB reserved; EMS free: ',
            EmsFreePages * 16, ' KB');
    WriteLn('EMS page maps per typed character: ', TypMaps DIV NLINE,
            ', in the whole benchmark: ', EmsCalls);
  end
  else if EmsOk then
    WriteLn('glyph sets in the heap (not enough EMS); EMS free: ',
            EmsFreePages * 16, ' KB')
  else
    WriteLn('no EMS: glyph sets and images in the heap');
  {$ENDIF}
  WriteLn('per call, 1/100 ms: BuildSegs ', PT[0] * 55,
          ', EmitBand 20 empty rows ', PT[1] * 55,
          ', RenderLine ', PT[2] * 55, ', DrawStatus ', PT[3] * 55,
          ', LayoutLine ', PT[4] * 55, ', FillBg 20 rows ', PT[5] * 55,
          ', status bar Col only ', PT[6] * 55,
          ', status bar unchanged ', PT[7] * 55);
  Halt;
END;

{ ===============================================================
  Main
  =============================================================== }
VAR
  I, E : Integer;
  K : Word;
  Arg, FileArg : STRING;
  DoBench, DoDump : Boolean;
  {$IFDEF HARDWARE}
  Reg : Registers;
  V : Byte;
  {$ENDIF}
BEGIN
  DoBench := False;  DoDump := False;  UsePascal := False;
  UseEms := True;
  ScriptOn := False;  FileArg := '';
  DicName := DIC_NAME;  BeepN := 0;  Beeping := False;
  NBad := 0;  UlN := 0;  UlRow := 0;
  {$IFDEF HARDWARE}
  GammaIdx := 2;                     { 1.6 }
  {$ELSE}
  GammaIdx := 0;                     { the preview shows the ramp right }
  {$ENDIF}
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    if UpStr(Arg) = 'B' then DoBench := True
    else if UpStr(Arg) = 'R' then UsePascal := True
    else if UpStr(Arg) = 'D' then DoDump := True
    else if UpStr(Arg) = 'E' then UseEms := False
    else if UpStr(Copy(Arg, 1, 2)) = 'K=' then LoadScript(Copy(Arg, 3, 79))
    else if UpStr(Copy(Arg, 1, 2)) = 'S=' then DicName := Copy(Arg, 3, 79)
    else if (Length(Arg) = 2) and (UpCase(Arg[1]) = 'G') and
            (Arg[2] >= '0') and (Arg[2] < Chr(Ord('0') + NGAMMA)) then
      GammaIdx := Ord(Arg[2]) - Ord('0')
    else FileArg := Arg;
  end;
  {$IFDEF FRONTLINUX}
  UsePascal := True;
  {$ENDIF}

  New(Txt);  New(Att);  New(Lines);  New(Tmp);  New(BCov);
  New(ClipT);  New(ClipA);  New(PosRow);
  FillChar(BCov^, SizeOf(TBand), 0);
  for I := 0 to BAND_MAX - 1 do
  begin
    RowMin[I] := SCR_W;  RowMax[I] := -1;
  end;
  for I := 0 to MAX_SETS - 1 do
  begin
    SetData[I] := NIL;  AdvT[I] := NIL;
  end;
  for I := 0 to MAX_IMG - 1 do
  begin
    Img[I].Used := False;  Img[I].Name := '';  Img[I].EH := 0;
  end;
  OpenFont;
  GlyphEms;
  LoadSets;
  BuildCodeTab;
  { the dictionary: its leaves go to EMS after the glyphs }
  SpellOn := False;
  if DicName <> '' then
    if SpOpen(DicName, UseEms) then
    begin
      SpellOn := True;
      if SpUserOpen(DIC_USER) then;
    end;

{$IFDEF HARDWARE}
  CheckBreak := False;               { Ctrl+C is copy }
  SetVideoMode(CEG_VMODE);           { $5F: 640x480x256 }
  Reg.AH := $0F;
  Intr($10, Reg);
  if Reg.AL AND $7F <> CEG_VMODE then
  begin
    SetVideoMode($03);
    WriteLn('CEGWRITE: the video BIOS did not set mode 5Fh');
    Halt(1);
  end;
  { start address units per row: twice the CRTC offset (160 in mode
    5Fh, doubleword addressing); the window must stay in 16 bits }
  Port[$3D4] := $13;
  RowUnits := 2 * Port[$3D5];
  VbMax := VB_MAX;
  if LongInt(VbMax) * RowUnits > 65535 then
    VbMax := Integer(65535 DIV RowUnits);
  { split screen: line compare DOC_H - 1, so scanlines DOC_H..479 show
    VRAM from address 0 (the status bar); bit 8 in CRTC 07h, bit 9 in
    09h }
  Port[$3D4] := $18;  Port[$3D5] := Lo(DOC_H - 1);
  Port[$3D4] := $07;  V := Port[$3D5];
  Port[$3D5] := (V AND $EF) OR (((DOC_H - 1) SHR 4) AND $10);
  Port[$3D4] := $09;  V := Port[$3D5];
  Port[$3D5] := (V AND $BF) OR (((DOC_H - 1) SHR 3) AND $40);
{$ELSE}
  WindowTitle := 'CEGWRITE  640x480  CEG Mode 15';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('CEGWRITE: VESA 640x480x32 init failed');
    Halt(1);
  end;
{$ENDIF}

  CegRastInit;
  for I := 0 to 15 do
  begin
    MdPalR[I] := VGA_PAL_R[I];  MdPalG[I] := VGA_PAL_G[I];
    MdPalB[I] := VGA_PAL_B[I];
  end;
  CegBuildStops;                     { one straight grey ramp }
  SetCegMode(CEG_D + EDP_ON);
  for I := 0 to 15 do
    CegSetPal8(I, VGA_PAL_R[I], VGA_PAL_G[I], VGA_PAL_B[I]);
  SetRamp;
  if DoDump then CegDumpStart('CEGWRITE.VRM');

  FillChar(PageBg, SCR_W, DESK_C);
  FillChar(PageBg[PAGE_X0], PAGE_X1 - PAGE_X0 + 1, PAGE_C);

  DocName := '';  Msg := '';  MarkMode := False;  ScriptShift := False;
  Quit := False;  GoalX := -1;  LastMs := 0;
  DirtyA := -1;  DirtyB := -1;  DirtyEnd := False;
  LayoutTouched := False;
  LayoutMin := -1;  DrawnTop := 0;  Rebases := 0;
  VBase := VB_MIN;  DispBase := -1;
  New(Sums);
  ForgetScreen;
  New(StatRows);
  PvTabs := False;  InPreview := False;
  PutC0 := 0;  PutC1 := NCHUNK - 1;
  StatOk := False;  ClipLo := 0;  ClipHi := SCR_H - 1;
  EmitTo := NIL;  EmitClrN := 0;
  PutBytes := 0;  SkipRows := 0;
  VerifyN := 0;  VerifyBad := 0;  VerifyFirst := 0;
  RtN := 0;  RtBad := 0;  RtFirst := 0;  RtPos := 0;
  {$IFDEF FRONTLINUX}
  New(Vram);
  FillChar(Vram^, SizeOf(TVram), 0);
  RowUnits := 160;
  VbMax := VB_MAX;
  {$ENDIF}
  ShowBase;
  NewDoc;
  if FileArg <> '' then
  begin
    if not LoadDoc(FileArg) then
    begin
      LayoutAll;
      DocName := FileArg;
    end;
  end
  else
  begin
    Welcome;
    WelcomeImage;
    LayoutAll;
  end;
  CurLineIdx := 0;
  FullRedraw := True;
  EnsureVisible;
  Redraw;
  if DoBench then Bench;

  while not Quit do
  begin
    K := GetKey;
    HandleKey(K);
    { more keys waiting: handle them first, draw once }
    if not Quit then
      if ScriptOn or not KeyPressed then Redraw;
  end;

  CegDumpStop;
  LeaveGraphics;
  {$IFDEF HARDWARE}
  if (VerifyN > 0) or (RtN > 0) then
  begin
    Assign(Output, '');
    Rewrite(Output);
  end;
  {$ENDIF}
  if VerifyN > 0 then
  begin
    Write('CEGWRITE verify: ', VerifyN - VerifyBad, ' of ', VerifyN,
          ' screens equal to a full redraw');
    if VerifyBad > 0 then Write(' (first bad: ', VerifyFirst, ')');
    WriteLn;
    WriteLn('window rebases (full redraws while scrolling): ', Rebases);
    if SpOk then
      WriteLn('spelling: ', SpChecks, ' words checked, ', SpProbes,
              ' lookups, ', SpReads, ' leaves read, ', BeepN, ' beeps');
  end;
  if RtN > 0 then
  begin
    Write('Markdown round trips: ', RtN - RtBad, ' of ', RtN, ' equal');
    if RtBad > 0 then
      Write(' (first bad: ', RtFirst, ' at position ', RtPos, ')');
    WriteLn;
  end;
END.
