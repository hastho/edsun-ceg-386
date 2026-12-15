{===================================================================
  CEGWBASE.PAS -- CEGWRITE's declarations, glyph sets and drawing

  The constants, types and variables of the whole program, the glyph
  sets, the code curve, the inner loops (Pascal and assembly) and the
  band drawing that turns coverage into encoded CEG rows.  CEGWRITE is
  split into units because Turbo Pascal allows 64 KB of code per unit:
  CEGWBASE, CEGWDOC, then the program itself.
===================================================================}
UNIT CEGWBASE;

{$I CEGWDEF.INC}

INTERFACE

USES
  {$IFDEF FRONTLINUX}
  ptccrt, ptcgraph,
  {$ELSE}
  Crt, Dos,
  {$ENDIF}
  CEGVID, CEGMD, CEGEMS, CEGPRN, CEGSPELL, CEGSTORE;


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
  PB_H     = 8;                    { a page break in the edit view }
  BAND_MAX = 48;
  MAX_TEXT = 30000;
  MAX_LINES = 2500;
  TMP_LINES = 200;                 { a relayout longer than this goes on in Lines }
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
  CH_FMT  = #2;                    { a paragraph format code, first in
                                     its paragraph; the attribute byte
                                     holds the format: F_ kind + F_LVL }
  CH_PARA = #13;
  F_BULLET = 1;  F_NUM = 2;  F_QUOTE = 3;  F_RULE = 4;
  F_H3 = 5;  F_H4 = 6;  F_H5 = 7;  F_H6 = 8;
  F_TABLE = 9;                     { a table row: its tabs make columns }
  CH_TAB = #9;
  F_KIND = $0F;  F_LVL = $10;      { nesting level (lists, quotes) }
  IND_STEP = 24;                   { indent per level, px }
  RULE_H   = 14;                   { rows a rule takes above text }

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
  { the document window (see "The document window") }
  MAX_SEGS  = 600;                 { segments before and after it }
  SEG_BYTES = 8192;                { about this much text a segment }
  SEG_LINES = 600;
  WIN_HIGH  = MAX_TEXT - 6000;     { more text than this: spill }
  WIN_ROOM  = MAX_LINES - 300;     { more lines than this: spill }
  WIN_MARGIN = 80;                 { lines kept beyond the view }
  { image gamma: the card shows mid greys brighter than the preview
    (CEGMODE notes: about 1.22 x the gamma-encoded value), so on DOS
    the grey ramp is bent by an exponent; black and white stay }
  NGAMMA = 4;
  GAMMA10 : ARRAY[0..NGAMMA - 1] OF Integer = (10, 13, 16, 20);
  K_ALTB = 256 + 48;  K_ALTI = 256 + 23;  K_ALTC = 256 + 46;
  K_ALTM = 256 + 50;
  K_ALTL = 256 + 38;  K_ALTQ = 256 + 16;  K_ALTH = 256 + 35;
  K_STAB = 256 + 15;               { Shift+Tab }
  K_ALTJ = 256 + 36;
  K_SF8  = 256 + 91;               { Shift+F8: format }
  K_ALTU = 256 + 22;  K_ALTK = 256 + 37;   { underline, strikethrough }
  K_ALTP = 256 + 25;               { Alt+P: highlight }
  K_AF3  = 256 + 106;              { Alt+F3: Reveal Codes }
  K_AF1  = 256 + 104;              { Alt+F1: thesaurus }
  K_ALTT = 256 + 20;               { Alt+T: table row }
  { the page as set (Shift+F8): paper, margins in 1/10 mm; the
    geometry below follows from them (SetPage) }
  PAGE_H : Integer = 877;          { A4 }
  PG_TOP : Integer = 59;           { top and bottom margins, 20 mm }
  PG_BOT : Integer = 59;
  BODY_H : Integer = 759;
  TXT_X0 : Integer = 64;           { text column }
  TXT_W  : Integer = 512;
  PCL_X0 : Integer = 71;           { see PrintDoc }
  MARGIN0 : ARRAY[0..3] OF Integer = (183, 183, 200, 200);
  K_SHON = 1000;  K_SHOFF = 1001;  K_QUIT = 1002;  K_NONE = 1003;
  K_VERIFY = 1004;  K_SHOT = 1005;  K_RT = 1006;
  K_MMOVE = 1010;  K_MDOWN = 1011;  K_MDRAG = 1012;  K_MUP = 1013;
  PTR_W = 11;  PTR_H = 17;         { the mouse pointer }
  { Ctrl keys }
  K_CF = 6;  K_CG = 7;  K_CR = 18;  K_CW = 23;  K_CZ = 26;
  { undo: the steps of the last action }
  UNDO_STEPS = 200;
  UNDO_BYTES = 8192;
  U_INS = 1;  U_DEL = 2;  U_ATT = 3;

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
  TGlyphs  = ARRAY[0..NGLY - 1] OF TGlyph;
  PGlyphs  = ^TGlyphs;
  TAdvTab  = ARRAY[0..NGLY - 1] OF Word;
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

  TPtrRows = ARRAY[0..PTR_H - 1] OF TCegRow;
  TLine = RECORD
    Start, Len, H : Word;          { H: rows on screen, Gap included }
    Base, Desc : Byte;             { baseline row, descent }
    Img : ShortInt;                { image slot or -1 }
    Gap : Byte;                    { page break rows above the line }
    Pg  : Word;                    { page, from 0 }
    X   : Byte;                    { indent of the text, px }
    Jx  : Word;                    { justified: 1/64 px more a space }
    Tw  : Word;                    { tab stops (table: columns), 1/64 px }
  END;
  TLines = ARRAY[0..MAX_LINES - 1] OF TLine;
  PLines = ^TLines;
  TTmpLines = ARRAY[0..TMP_LINES - 1] OF TLine;
  PTmpLines = ^TTmpLines;

  { a part of the document outside the window: Len characters, NL
    lines; for one before the window the page and row its first line
    starts at; the styles that have glyphs in it (attribute SHR 4) and
    the image slots it uses }
  TSeg = RECORD
    Len, NL, Pg, Y, Sets : Word;
    Cols : Word;                   { the style slots it uses (Att AND 15) }
    Imgs : Byte;
  END;
  TSegs = ARRAY[0..MAX_SEGS - 1] OF TSeg;
  PSegs = ^TSegs;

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
  { an undo step: U_INS N characters went in at Pos (of the whole
    document); U_DEL N went out (text and attributes at Ofs); U_ATT
    the attributes of N characters changed (the old ones at Ofs) }
  TUStep = RECORD
    Kind : Byte;
    Pos  : LongInt;
    N, Ofs : Word;
  END;
  TUndo = RECORD
    NS   : Integer;
    Used : Word;
    Ok   : Boolean;                { all of the action is recorded }
    S    : ARRAY[0..UNDO_STEPS - 1] OF TUStep;
    B    : ARRAY[0..UNDO_BYTES - 1] OF Byte;
  END;
  PUndo = ^TUndo;
  TClipT = ARRAY[0..MAX_CLIP - 1] OF Char;
  TClipA = ARRAY[0..MAX_CLIP - 1] OF Byte;

VAR
  ProgOn : Boolean;                { Progress draws (the start) }
  ProgPct : Integer;
  ProgWhat : STRING[60];
VAR
  { fonts }
  FntF    : FILE;
  NSets   : Word;
  Hdr     : ARRAY[0..MAX_SETS - 1] OF TSetHdr;
  SetData : ARRAY[0..MAX_SETS - 1] OF PSetData;
  { glyph sets in EMS: all packed under one handle, none crossing more
    than one page boundary, mapped at physical pages 0..1 }
  UseEms  : Boolean;               { not switched off with E }
  BodySerif : Boolean;             { SERIF: body text in DejaVu Serif }
  UseSwap : Boolean;               { W: the document store on disk }
  UsePS   : Boolean;               { PostScript (the default; PCL: off) }
  UseDot  : Boolean;               { 9, 9H, 9D: Epson 9-pin to LPT1 }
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
  Lines : PLines;
  Tmp   : PTmpLines;               { a relayout's new lines }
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
  PtrOn   : Boolean;               { the pointer is on the screen }
  PtrX, PtrY : Integer;
  PtrSave : ^TPtrRows;             { its rows without it }
  PtrRow  : ^TCegRow;
  PtrOld  : ^TPtrRows;
  MouseOk, MouseWanted : Boolean;
  MseX, MseY, MseB : Integer;      { the mouse: position, left button }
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
  { the document window: segments before it (HeadS, in document order)
    and after it (TailS, the nearest last) in the store }
  WinOk    : Boolean;              { there is a store }
  HeadS, TailS : PSegs;
  NHead, NTail : Integer;
  HeadLen, TailLen, HeadLines, TailLines : LongInt;
  WinPg0, WinY0 : Word;            { page and row of line 0 }
  WinMoves : LongInt;
  GammaIdx : Integer;              { into GAMMA10; 0 in the preview }
  { undo: two logs; an undo is recorded in the other one, so the next
    Ctrl+Z redoes.  UndoOpen: an action is being recorded }
  UndoL    : ARRAY[0..1] OF PUndo;
  UndoCur  : Integer;
  UndoOpen : Boolean;
  WasTyping : Boolean;             { the last key typed a character }
  FindS, ReplS : STRING[60];       { Ctrl+F / Ctrl+R }
  Justify  : Boolean;              { full justification (Alt+J) }
  Hyphen   : Boolean;              { hyphenation (Shift+F8 Y) }
  PrnGrey  : Boolean;              { colours printed as grey (Shift+F8 G) }
  HyFile   : STRING[79];           { its .HYP file }
  HyEms    : Boolean;
  HyLines  : LongInt;              { lines hyphenated (statistics) }
  ThFile   : STRING[79];           { the thesaurus, .THS }
  RevealOn : Boolean;              { the Reveal Codes pane (Alt+F3) }
  ViewY1   : Integer;              { the document's last row: DOC_Y1, or
                                     above the pane }
  Paper    : Integer;              { 0 A4, 1 Letter }
  MarginT  : ARRAY[0..3] OF Integer;   { left right top bottom, 1/10 mm }
  NumPos   : Integer;              { page numbers: 0 none, 1 bottom
                                     centre, 2 bottom right, 3 top right }
  HeaderS  : STRING[60];           { a header on every page }
  TabMm    : Integer;              { tab stops every TabMm/10 mm }
  TabW64   : Word;                 { the same in 1/64 px }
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
FUNCTION IntStr(V : LongInt) : STRING;
FUNCTION GetTicks : LongInt;
FUNCTION HeapFree : LongInt;
FUNCTION HeapFor(N : LongInt) : Boolean;
FUNCTION HeapForAll(Total, Big : LongInt) : Boolean;
FUNCTION UpStr(S : STRING) : STRING;
PROCEDURE LeaveGraphics;
PROCEDURE SetRamp;
PROCEDURE Fail(S : STRING);
PROCEDURE OpenFont;
FUNCTION GetSet(Face, Ppem : Integer) : Integer;
FUNCTION SDLoad(SI : Integer) : PSetData;
FUNCTION SD(SI : Integer) : PSetData;
FUNCTION FaceOf(Cls : Integer; Bold, Ital : Boolean) : Integer;
PROCEDURE GlyphEms;
PROCEDURE LoadSets;
FUNCTION Adv64(SI : Integer; C : Char) : Word;
FUNCTION SetOfAttr(A : Byte) : Integer;
CONST
  HW_GREY : ARRAY[0..16] OF Byte =
    (3, 79, 104, 123, 136, 151, 162, 172, 183, 189, 200, 209, 211,
     222, 228, 236, 246);
PROCEDURE BuildCodeTab;
PROCEDURE BlitGlyphP(Src, Dst : Pointer; W, H : Word);
FUNCTION FirstDiffP(VAR Arr : TBRow; A, N : Integer) : Integer;
PROCEDURE EncodeSegP(CvP : Pointer; S0, S1 : Integer; FgC, BgC : Byte; VAR Last : Integer);
{$IFDEF HARDWARE}
PROCEDURE BlitGlyphA(Src, Dst : Pointer; W, H : Word);
{$ENDIF}
{$IFDEF HARDWARE}
FUNCTION FirstDiffA(VAR Arr : TBRow; A, N : Integer) : Integer;
{$ENDIF}
{$IFDEF HARDWARE}
PROCEDURE EncodeSegA(CvP : Pointer; S0, S1 : Integer; FgC, BgC : Byte; VAR Last : Integer);
{$ENDIF}
PROCEDURE BlitGlyph(Src, Dst : Pointer; W, H : Word);
FUNCTION FirstDiff(VAR Arr : TBRow; A, N : Integer) : Integer;
PROCEDURE EncodeSeg(CvP : Pointer; S0, S1 : Integer; FgC, BgC : Byte; VAR Last : Integer);
PROCEDURE ChunkSumsP(VAR Row : TCegRow; VAR H : TRowSums; C0, N : Word);
{$IFDEF HARDWARE}
PROCEDURE ChunkSumsA(VAR Row : TCegRow; VAR H : TRowSums; C0, N : Word);
{$ENDIF}
FUNCTION VramRow(Y : Integer) : Integer;
FUNCTION Slot(Y : Integer) : Integer;
{$IFDEF FRONTLINUX}
PROCEDURE ScreenRow(Y : Integer; VAR Row : TCegRow);
{$ENDIF}
PROCEDURE ShowBase;
PROCEDURE PutRow(Y : Integer; VAR Row : TCegRow);
PROCEDURE ForgetScreen;
PROCEDURE ForgetDoc;
PROCEDURE BuildSegs;
PROCEDURE UlPoke(R : Integer; On : Boolean);
PROCEDURE EmitBand(Y, Rows : Integer);
PROCEDURE EmitSlots(Y, Rows : Integer; Dst : PBarRows);
PROCEDURE CoverSpan(R, X0, X1 : Integer);
PROCEDURE PutGlyph(D : PSetData; G : PGlyph; GX, Base, Rows : Integer);
FUNCTION BandText(X, Base, Rows : Integer; Col : Byte; S : STRING) : Integer;
FUNCTION UiWidth(S : STRING) : Integer;
PROCEDURE DrawBar(Y : Integer; Left, Right : STRING);
PROCEDURE Progress(What : STRING; Done, Total : LongInt);
PROCEDURE FillBg(Y0, Y1 : Integer);
PROCEDURE PtrHide;
{$IFDEF HARDWARE}
PROCEDURE MouseInit;
FUNCTION MousePoll : Word;
{$ENDIF}


IMPLEMENTATION

VAR
  SetUse  : ARRAY[0..MAX_SETS - 1] OF LongInt;   { SetTick at last use }
  SetTick : LongInt;

FUNCTION SetDrop(Keep : Integer) : Boolean; FORWARD;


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

FUNCTION HeapTotal : LongInt;      { all free heap }
BEGIN
  {$IFDEF FRONTLINUX}
  HeapTotal := 100000000;
  {$ELSE}
  HeapTotal := MemAvail;
  {$ENDIF}
END;

{ Total bytes free, Big of them in one block?  When short, the glyph
  sets kept in the heap (no EMS) are let go first: they are read
  again when drawn.  The normal and the bar styles stay.  Never call
  it while a glyph set is in use (only between keys). }
FUNCTION HeapForAll(Total, Big : LongInt) : Boolean;
BEGIN
  if not GEms then
    while ((HeapFree < Big + 64) or (HeapTotal < Total + 64)) and
          SetDrop(-1) do;
  HeapForAll := (HeapFree >= Big + 64) and (HeapTotal >= Total + 64);
END;

FUNCTION HeapFor(N : LongInt) : Boolean;     { N bytes in one block }
BEGIN
  HeapFor := HeapForAll(N, N);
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
  if (Magic[0] <> 'C') or (Magic[3] <> '2') or (NSets > MAX_SETS) then
    Fail(FNT_NAME + ': not a CGF2 file (make it with MKGLYPH.PY wp)');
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

FUNCTION SD(SI : Integer) : PSetData;
VAR
  D : PSetData;
  C : Integer;
BEGIN
  D := SDLoad(SI);
  if AdvT[SI] = NIL then
    if (HeapFree < SizeOf(AdvT[SI]^)) and (AdvT[SetIdx[0]] <> NIL) then
      AdvT[SI] := AdvT[SetIdx[0]]     { out of heap: the normal style's }
    else
    begin
      New(AdvT[SI]);
      for C := 0 to NGLY - 1 do AdvT[SI]^[C] := PGlyphs(D)^[C].Adv;
    end;
  SD := D;
END;

{ let the heap set used longest ago go (not Keep, the normal or the
  bar styles); False when there is none }
FUNCTION SetDrop(Keep : Integer) : Boolean;
VAR I, Old : Integer;
BEGIN
  Old := -1;
  for I := 0 to NSets - 1 do
    if (SetData[I] <> NIL) and (I <> Keep) and (I <> SetIdx[0]) and
       (I <> UiSet) and (I <> UiBold) then
      if (Old < 0) or (SetUse[I] < SetUse[Old]) then Old := I;
  if Old >= 0 then
  begin
    FreeMem(SetData[Old], Hdr[Old].Size);
    SetData[Old] := NIL;
  end;
  SetDrop := Old >= 0;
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
  Inc(SetTick);  SetUse[SI] := SetTick;
  if SetData[SI] = NIL then
  begin
    { short of heap: the sets used longest ago go (every caller draws
      with a set before it asks for the next, so none is in use) }
    while (HeapFree < Hdr[SI].Size + 2048) and SetDrop(SI) do;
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
    { SERIF: the body text in faces 8..11 (Serif, Bold, Italic, Bold
      Italic); the headings stay Sans, like the bar and the dialogs }
    if BodySerif and (Cls = 0) then
    begin
      FaceOf := 8;
      if Bold then FaceOf := 9;
      if Ital then FaceOf := 10;
      if Bold and Ital then FaceOf := 11;
    end;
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
  if GlyOf[C] = 255 then Adv64 := 0
  else
  begin
    if AdvT[SI] = NIL then
      if SD(SI) = NIL then;
    Adv64 := AdvT[SI]^[GlyOf[C]];
  end;
END;

FUNCTION SetOfAttr(A : Byte) : Integer;
BEGIN
  SetOfAttr := SetIdx[A SHR 4];
END;

{ ===============================================================
  Code curve (measured, see CEGTX640): FG share k/32 -> code
  =============================================================== }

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

PROCEDURE PutRow0(Y : Integer; VAR Row : TCegRow);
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
{ ===============================================================
  The mouse pointer.  It goes into a row as PutRow writes it: solid
  pixels in the encoded row.  A blend code takes its two colours from
  the solid pixels before it, so after each run of the pointer's
  pixels the next two get the colours the codes after them expect
  (the row's own latches there); the rest of the row shows as it was.
  The rows under the pointer are kept as they came, to put back.
  =============================================================== }
CONST
  PTR_SHAPE : ARRAY[0..PTR_H - 1] OF STRING[PTR_W] = (
    'B',
    'BB',
    'BWB',
    'BWWB',
    'BWWWB',
    'BWWWWB',
    'BWWWWWB',
    'BWWWWWWB',
    'BWWWWWWWB',
    'BWWWWWWWWB',
    'BWWWWWBBBBB',
    'BWWBWWB',
    'BWB.BWWB',
    'BB..BWWB',
    'B....BWWB',
    '.....BWWB',
    '......BB');

PROCEDURE PtrPoke(VAR Row : TCegRow; R : Integer);
VAR
  S : STRING[PTR_W];
  X, K, E, Hi : Integer;
  A, B, V : Byte;
  Prev, Ok : Boolean;
  LA, LB : ARRAY[0..PTR_W + 2] OF Byte;   { latches after each pixel }
BEGIN
  S := PTR_SHAPE[R];
  Hi := PtrX + Length(S) + 1;
  if Hi > SCR_W - 1 then Hi := SCR_W - 1;
  { the row's latches up to the pointer's end; not over a palette load }
  A := 0;  B := 0;  Prev := False;  Ok := True;
  X := 0;
  while X <= Hi do
  begin
    V := Row[X];
    if V = 191 then
    begin
      if X + 5 >= PtrX - 1 then Ok := False;
      X := X + 5;
    end
    else if (V >= 192) and (V <= 223) then Prev := False
    else
    begin
      if Prev then A := Row[X - 1];
      B := V;  Prev := True;
    end;
    if (X >= PtrX) and (X <= Hi) then
    begin
      LA[X - PtrX] := A;  LB[X - PtrX] := B;
    end;
    Inc(X);
  end;
  if not Ok then Exit;
  K := 1;
  while K <= Length(S) do
    if S[K] = '.' then Inc(K)
    else
    begin
      while (K <= Length(S)) and (S[K] <> '.') do
      begin
        X := PtrX + K - 1;
        if X < SCR_W then
          if S[K] = 'B' then Row[X] := C_BLACK else Row[X] := C_WHITE;
        Inc(K);
      end;
      { after the run: the latches as the row had them two on }
      E := K - 1;                  { pixels PtrX+E, PtrX+E+1 }
      if PtrX + E + 1 <= Hi then
      begin
        Row[PtrX + E] := LA[E + 1];
        Row[PtrX + E + 1] := LB[E + 1];
      end;
    end;
END;

PROCEDURE PutRow(Y : Integer; VAR Row : TCegRow);
BEGIN
  if PtrOn and (Y >= PtrY) and (Y < PtrY + PTR_H) then
  begin
    Move(Row, PtrSave^[Y - PtrY], SCR_W);
    Move(Row, PtrRow^, SCR_W);
    PtrPoke(PtrRow^, Y - PtrY);
    PutRow0(Y, PtrRow^);
  end
  else
    PutRow0(Y, Row);
END;

{ the pointer off: its rows as they were }
PROCEDURE PtrHide;
VAR R : Integer;
BEGIN
  if not PtrOn then Exit;
  PtrOn := False;
  for R := 0 to PTR_H - 1 do
    if PtrY + R < SCR_H then PutRow(PtrY + R, PtrSave^[R]);
END;

{$IFDEF HARDWARE}
{ INT 33h: a driver there (reset before the graphics mode: the driver
  may touch the video hardware) }
PROCEDURE MouseInit;
VAR
  R : Registers;
  P : Pointer;
BEGIN
  MouseOk := False;
  GetIntVec($33, P);
  if P = NIL then Exit;
  R.AX := 0;
  Intr($33, R);
  MouseOk := R.AX = $FFFF;
  MseX := SCR_W DIV 2;  MseY := SCR_H DIV 2;  MseB := 0;
END;

{ a mouse event as a key, or K_NONE: motion in mickeys, taken as
  pixels (the driver's own positions are in text cells here) }
FUNCTION MousePoll : Word;
VAR
  R : Registers;
  NX, NY, NB : Integer;
BEGIN
  MousePoll := K_NONE;
  R.AX := $0B;
  Intr($33, R);
  NX := MseX + Integer(R.CX);  NY := MseY + Integer(R.DX);
  R.AX := 3;
  Intr($33, R);
  NB := R.BX AND 1;
  if NX < 0 then NX := 0;
  if NX > SCR_W - 1 then NX := SCR_W - 1;
  if NY < 0 then NY := 0;
  if NY > SCR_H - 1 then NY := SCR_H - 1;
  if (NX = MseX) and (NY = MseY) and (NB = MseB) then Exit;
  MseX := NX;  MseY := NY;
  if NB <> MseB then
  begin
    MseB := NB;
    if NB = 1 then MousePoll := K_MDOWN else MousePoll := K_MUP;
  end
  else if NB = 1 then MousePoll := K_MDRAG
  else MousePoll := K_MMOVE;
END;
{$ENDIF}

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
      if (GlyOf[C] <> 255) then
      begin
        if Bold then D := SD(UiBold) else D := SD(UiSet);
        G := @PGlyphs(D)^[GlyOf[C]];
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
  { the right side gives way to a long left side }
  if 8 + UiWidth(Left) + 16 > SCR_W - 8 - UiWidth(Right) then Right := '';
  Dummy := BandText(8, 13, BAR_H, C_WHITE, Left);
  if Right <> '' then
    Dummy := BandText(SCR_W - 8 - UiWidth(Right), 13, BAR_H, C_WHITE, Right);
  EmitBand(Y, BAR_H);
END;

{ while the start opens a file: What and how far, in 5% steps, in the
  status bar (ProgOn: only then) }
PROCEDURE Progress(What : STRING; Done, Total : LongInt);
VAR P : Integer;
BEGIN
  if not ProgOn or (Total <= 0) then Exit;
  P := Integer(Done * 20 DIV Total) * 5;
  if (P = ProgPct) and (What = ProgWhat) then Exit;
  ProgPct := P;  ProgWhat := What;
  DrawBar(STAT_Y, '~e^' + What + '^~f  ' + IntStr(P) + '%', '');
END;

PROCEDURE FillBg(Y0, Y1 : Integer);
VAR Y : Integer;
BEGIN
  Move(PageBg, RowBuf, SCR_W);
  for Y := Y0 to Y1 do
    if (Y >= 0) and (Y < SCR_H) then PutRow(Y, RowBuf);
END;

BEGIN
  SetTick := 0;
  FillChar(SetUse, SizeOf(SetUse), 0);
END.
