{===================================================================
  CEGTX640.PAS -- hinted anti-aliased text, 16 colours, 640x480x256
                  through the Edsun CEG DAC (Mode D)

  Glyphs: CEGGLYPH.FNT from MKGLYPH.PY -- FreeType renders DejaVu Sans
  and Sans Mono with the fonts' own TrueType hinting (classic v35
  interpreter, x and y), and the 'gasp' table decides per size whether
  they are grid-fitted and grey.  The hints put the stems on whole
  pixels; the blend tones are only where the outline really crosses a
  pixel.  Coverage is stored as 0..32 = the 32 Mode D blend steps.

  Colours: palette 0..15 = the 16 VGA colours (8-bit, written with CEG
  on).  Any of them as text on any of them as background, changing
  from word to word, with 32-step AA between exactly that pair.

  Encoding per scanline (measured Mode D rules, CEGMODE.INC header):
    a solid after a solid sets A := left solid, B := itself
    a solid whose right neighbour is a code shows the previous output
    code C shows B*(224-C)/32 + A*(C-192)/32
  Every run of covered pixels gets two set-up pixels in front of it:
      ... BG  BG  [BG] [FG] (223) code code ... code (223)  BG ...
  [BG] after a solid shows itself, [FG] is followed by a code, so it
  shows the previous output = BG: both look like background.  They
  set A = BG, B = FG, so FG share k/32 is code 224 - k (k = 32: 192,
  pure FG; k = 0 inside a run: 223, 1/32 FG).  Empty pixels are plain
  BG solids.

  Edge pads (223, nearly BG) before and after each run: on the
  hardware the blend output follows a code change only about two
  thirds of the way within one pixel, so a run's first pixel and the
  pixel after it come out half grey.  The pads take that smear on a
  background pixel.  A run continues over gaps of up to 3 empty
  pixels with the same colour pair (no room for pad, set-up and pad);
  a pair change needs 2 empty pixels (set-up only, pads where they
  fit).  Text colour or background can change at every word space.

  Code curve: the hardware does not mix linearly.  Captured black on
  white (0..246), by white share s/32 of the code: s=2: 79, 4: 104,
  8: 136, 16: 183, 24: 211, 30: 236 (a straight mix: 16, 32, 64, 128,
  191, 239).  CurveTab picks the code whose measured grey is nearest
  the straight mix, so the screen matches the preview's blend.

  Pages:  1 sizes 8..32 px    2 16 colours    3 zoom 4x
  Keys :  1 2 3 page   H hinting: gasp / unhinted / mono
          G code curve: measured / nominal   P edge pads on / off
          Esc quit
  Command line: CEGTX640 [page] [H0|H1|H2] [G] [P] [X]
          (G and P switch the curve and the pads off)
          X: render every page and variant, then quit and print the
          render times (DOS) or the encoder check (preview).

  The screen mode and the bank switching are FRAC640's (WD90C00 mode
  $5F, CegVramOfs in CEGRASTR.INC).  The FPC preview simulates the
  chip per scanline from the encoded bytes (CegSimRow) and compares
  every pixel with the intended blend.

  Build: FPC:  make CEGTX640          (Linux preview, VESA 640x480)
         TPC:  tpc CEGTX640.PAS       (real DOS; needs CEGGLYPH.FNT)
  Hardware: ECS 386A / 386DX-25 / IIT 3C87 / WD90C00 / ADV7146KN50
===================================================================}

PROGRAM CEGTX640;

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
  ptcgraph;
  {$ELSE}
  Crt,
  Dos;
  {$ENDIF}

{$I CEGMODE.INC}
{$I CEGRASTR.INC}

CONST
  SCR_W    = CEG_SCR_W;            { 640 }
  SCR_H    = CEG_SCR_H;            { 480 }
  DRAW_H   = CEG_DRAW_H;           { 464; status bar below }
  BAND_MAX = 44;                   { tallest text band in rows }
  FNT_NAME = 'CEGGLYPH.FNT';
  MAX_SETS = 64;

  F_SANS = 0;
  F_MONO = 1;

  V_GASP  = 0;
  V_PLAIN = 1;
  V_MONO  = 2;

  { VGA colour numbers }
  C_BLACK = 0;  C_BLUE = 1;  C_GREEN = 2;  C_CYAN = 3;  C_RED = 4;
  C_MAGENTA = 5;  C_BROWN = 6;  C_LGRAY = 7;  C_DGRAY = 8;
  C_LBLUE = 9;  C_LGREEN = 10;  C_LCYAN = 11;  C_LRED = 12;
  C_LMAGENTA = 13;  C_YELLOW = 14;  C_WHITE = 15;

  COL_NAME : ARRAY[0..15] OF STRING[12] = (
    'Black', 'Blue', 'Green', 'Cyan', 'Red', 'Magenta', 'Brown',
    'LightGray', 'DarkGray', 'LightBlue', 'LightGreen', 'LightCyan',
    'LightRed', 'LightMagenta', 'Yellow', 'White');

  VAR_NAME : ARRAY[0..2] OF STRING[14] = (
    'hinted (gasp)', 'unhinted', 'mono hinted');

  PANGRAM = 'The quick brown fox jumps over the lazy dog 0123456789';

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
  TGlyphs  = ARRAY[0..94] OF TGlyph;
  PGlyphs  = ^TGlyphs;
  TSetData = ARRAY[0..65519] OF Byte;
  PSetData = ^TSetData;

  TBRow  = ARRAY[0..SCR_W - 1] OF Byte;
  TBand  = ARRAY[0..BAND_MAX - 1] OF TBRow;
  PBand  = ^TBand;

VAR
  FntF    : FILE;
  NSets   : Word;
  Hdr     : ARRAY[0..MAX_SETS - 1] OF TSetHdr;
  SetData : ARRAY[0..MAX_SETS - 1] OF PSetData;

  BCov, BFg, BBg : PBand;          { current text band }
  BandH   : Integer;

  CurveTab : ARRAY[0..32] OF Byte;
  CurveOn  : Boolean;
  PadOn    : Boolean;
  CurVar  : Integer;
  Page    : Integer;
  Ticks   : LongInt;
  StatRuns, StatClash : LongInt;
  {$IFDEF FRONTLINUX}
  ErrN, ErrBig : LongInt;
  ErrSum : Double;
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

PROCEDURE Fail(S : STRING);
BEGIN
  SetCegMode(NO_CEG);
  {$IFDEF HARDWARE}
  SetVideoMode($03);
  {$ELSE}
  CloseGraph;
  {$ENDIF}
  WriteLn('CEGTX640: ', S);
  Halt(1);
END;

{ ===============================================================
  Glyph sets: loaded from CEGGLYPH.FNT when first used.  If the
  heap runs short, every loaded set is dropped and reloaded later.
  =============================================================== }
PROCEDURE OpenFont;
VAR
  Magic : ARRAY[0..3] OF Char;
BEGIN
  Assign(FntF, FNT_NAME);
  {$I-}
  Reset(FntF, 1);
  {$I+}
  if IOResult <> 0 then Fail(FNT_NAME + ' not found (make it with MKGLYPH.PY)');
  BlockRead(FntF, Magic, 4);
  BlockRead(FntF, NSets, 2);
  if (Magic[0] <> 'C') or (Magic[3] <> '1') or (NSets > MAX_SETS) then
    Fail(FNT_NAME + ': not a CGF1 file');
  BlockRead(FntF, Hdr, NSets * SizeOf(TSetHdr));
END;

PROCEDURE DropSets;
VAR I : Integer;
BEGIN
  for I := 0 to NSets - 1 do
    if SetData[I] <> NIL then
    begin
      FreeMem(SetData[I], Hdr[I].Size);
      SetData[I] := NIL;
    end;
END;

FUNCTION GetSet(Face, Ppem, Variant : Integer) : Integer;
VAR I, Found : Integer;
BEGIN
  Found := -1;
  for I := 0 to NSets - 1 do
    if (Hdr[I].Face = Face) and (Hdr[I].Ppem = Ppem) and
       (Hdr[I].Variant = Variant) then Found := I;
  if Found < 0 then Fail('no glyph set ' + IntStr(Face) + '/' +
                         IntStr(Ppem) + 'px/' + IntStr(Variant));
  if SetData[Found] = NIL then
  begin
    {$IFDEF HARDWARE}
    if MaxAvail < Hdr[Found].Size + 4096 then DropSets;
    {$ENDIF}
    GetMem(SetData[Found], Hdr[Found].Size);
    Seek(FntF, Hdr[Found].Ofs);
    BlockRead(FntF, SetData[Found]^, Hdr[Found].Size);
  end;
  GetSet := Found;
END;

{ ===============================================================
  Code curve: wanted FG share k/32 -> code FG share, from the grey
  the hardware shows for each code (captured, black on white; white
  share s = 0, 2, .. 32, s = 32 is the background itself).  The same
  shares are used for every colour pair.
  =============================================================== }
CONST
  HW_GREY : ARRAY[0..16] OF Byte =
    (3, 79, 104, 123, 136, 151, 162, 172, 183, 189, 200, 209, 211,
     222, 228, 236, 246);

PROCEDURE BuildCurve;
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
  for S := 0 to 32 do                { 0 = FG, 1 = BG }
    H[S] := (H[S] - HW_GREY[0]) / (HW_GREY[16] - HW_GREY[0]);
  for K := 0 to 32 do
  begin
    Want := (32 - K) / 32.0;         { BG share on screen }
    Best := 0;  BestD := 9.0;
    for S := 0 to 32 do
    begin
      D := Abs(H[S] - Want);
      if D < BestD then begin BestD := D; Best := S; end;
    end;
    CurveTab[K] := 32 - Best;
  end;
END;

{ ===============================================================
  Text band: coverage, text colour and background per pixel
  =============================================================== }
PROCEDURE BandStart(H : Integer; Bg : Byte);
VAR Y : Integer;
BEGIN
  if H > BAND_MAX then H := BAND_MAX;
  BandH := H;
  for Y := 0 to H - 1 do
  begin
    FillChar(BCov^[Y], SCR_W, 0);
    FillChar(BFg^[Y], SCR_W, 0);
    FillChar(BBg^[Y], SCR_W, Bg);
  end;
END;

PROCEDURE BandBox(X0, X1, Y0, Y1 : Integer; Bg : Byte);
VAR Y : Integer;
BEGIN
  if X0 < 0 then X0 := 0;
  if X1 > SCR_W - 1 then X1 := SCR_W - 1;
  if Y0 < 0 then Y0 := 0;
  if Y1 > BandH - 1 then Y1 := BandH - 1;
  if X1 < X0 then Exit;
  for Y := Y0 to Y1 do
    FillChar(BBg^[Y][X0], X1 - X0 + 1, Bg);
END;

{ Draw S with its baseline at band row Base, pen at X (pixels).
  Coverage of touching glyphs adds up (clamped).  Glyphs that would
  cross the right edge are left out.  Returns the new pen X. }
FUNCTION DrawStr(Face, Ppem, Variant, X, Base : Integer; Fg : Byte;
                 S : STRING) : Integer;
VAR
  SI, I, GX, GY, R, C, V, Src : Integer;
  Pen : LongInt;
  G  : PGlyphs;
  D  : PSetData;
  Gl : TGlyph;
BEGIN
  SI := GetSet(Face, Ppem, Variant);
  D  := SetData[SI];
  G  := PGlyphs(D);
  Pen := LongInt(X) * 64;
  for I := 1 to Length(S) do
  begin
    C := Ord(S[I]);
    if (C < 32) or (C > 126) then C := Ord('?');
    Gl := G^[C - 32];
    GX := Integer((Pen + 32) DIV 64) + Gl.Left;
    GY := Base - Gl.Top;
    if GX + Gl.W <= SCR_W - 2 then
      for R := 0 to Gl.H - 1 do
        if (GY + R >= 0) and (GY + R < BandH) then
        begin
          Src := Gl.Bm + R * Gl.W;
          for C := 0 to Gl.W - 1 do
          begin
            V := D^[Src + C];
            if (V > 0) and (GX + C >= 0) then
            begin
              V := V + BCov^[GY + R][GX + C];
              if V > 32 then V := 32;
              BCov^[GY + R][GX + C] := V;
              BFg^[GY + R][GX + C] := Fg;
            end;
          end;
        end;
    Pen := Pen + Gl.Adv;
  end;
  DrawStr := Integer((Pen + 32) DIV 64);
END;

FUNCTION StrWidth(Face, Ppem, Variant : Integer; S : STRING) : Integer;
VAR
  I, C : Integer;
  Pen : LongInt;
  G : PGlyphs;
BEGIN
  G := PGlyphs(SetData[GetSet(Face, Ppem, Variant)]);
  Pen := 0;
  for I := 1 to Length(S) do
  begin
    C := Ord(S[I]);
    if (C < 32) or (C > 126) then C := Ord('?');
    Pen := Pen + G^[C - 32].Adv;
  end;
  StrWidth := Integer((Pen + 32) DIV 64);
END;

{ ===============================================================
  Scanline encoder (see header)
  =============================================================== }
FUNCTION CodeFor(F, B, K : Integer) : Byte;
BEGIN
  if CurveOn then K := CurveTab[K];
  if K <= 0 then CodeFor := 223 else CodeFor := 224 - K;
END;

{ Next covered pixel in X+1 .. X+Lim, or -1 }
FUNCTION NextCov(VAR Cv : TBRow; X, Lim : Integer) : Integer;
VAR N : Integer;
BEGIN
  NextCov := -1;
  N := X + 1;
  while (N <= X + Lim) and (N < SCR_W) do
  begin
    if Cv[N] > 0 then begin NextCov := N; Exit; end;
    Inc(N);
  end;
END;

PROCEDURE EncodeRow(VAR Cv, Fg, Bg : TBRow; VAR Row : TCegRow);
VAR
  X, E, N, F, B, Last, Gap : Integer;
  Go : Boolean;
BEGIN
  if PadOn then Gap := 4 else Gap := 2;
  Last := -1;                        { last pixel used by a run }
  X := 0;
  while X < SCR_W do
  begin
    if Cv[X] = 0 then
    begin
      if X > Last then Row[X] := Bg[X];
      Inc(X);
    end
    else if X - 2 <= Last then
    begin
      { no room for the set-up pair: nearest solid }
      if Cv[X] >= 16 then Row[X] := Fg[X] else Row[X] := Bg[X];
      Last := X;
      Inc(X);
    end
    else
    begin
      F := Fg[X];  B := Bg[X];
      if PadOn and (X - 3 > Last) then
      begin
        Row[X - 3] := B;             { shows itself: background }
        Row[X - 2] := F;             { hidden, shows B: background }
        Row[X - 1] := 223;           { pad: 31/32 BG }
      end
      else
      begin
        Row[X - 2] := B;
        Row[X - 1] := F;
      end;
      Inc(StatRuns);
      E := X;
      Go := True;
      while Go do
      begin
        if (Cv[E] > 0) and ((Fg[E] <> F) or (Bg[E] <> B)) then
          Inc(StatClash);            { other pair, no room to switch }
        Row[E] := CodeFor(F, B, Cv[E]);
        { go on over a gap too small for pad + set-up + pad (same
          pair) or for a set-up (other pair) }
        N := NextCov(Cv, E, Gap);
        Go := False;
        if N >= 0 then
          if (Fg[N] = F) and (Bg[N] = B) then Go := True
          else Go := N - E <= 2;
        if Go then E := E + 1;
      end;
      Last := E;
      { trailing pad, if the next run's set-up leaves room for it }
      if PadOn and (E + 1 < SCR_W) then
      begin
        N := NextCov(Cv, E, 3);
        if (N < 0) or (N - E >= 4) then
        begin
          Row[E + 1] := 223;
          Last := E + 1;
        end;
      end;
      X := E + 1;
    end;
  end;
END;

{$IFDEF FRONTLINUX}
{ preview: simulate the chip and compare with the intended colour }
PROCEDURE CheckRow(VAR Cv, Fg, Bg : TBRow; VAR Row : TCegRow);
VAR
  X, K, F, B : Integer;
  OR_, OG, OB : TCegRow;
  IR, IG, IB, Er : Double;
BEGIN
  CegSimRow(Row, OR_, OG, OB);
  for X := 0 to SCR_W - 1 do
  begin
    F := Fg[X];  B := Bg[X];  K := Cv[X];
    if K = 0 then F := B;
    if CurveOn then K := CurveTab[K];
    IR := CegR8[B] + (CegR8[F] - CegR8[B]) * K / 32.0;
    IG := CegG8[B] + (CegG8[F] - CegG8[B]) * K / 32.0;
    IB := CegB8[B] + (CegB8[F] - CegB8[B]) * K / 32.0;
    Er := (Abs(OR_[X] - IR) + Abs(OG[X] - IG) + Abs(OB[X] - IB)) / 3.0;
    ErrSum := ErrSum + Er;
    Inc(ErrN);
    if Er > 9.0 then Inc(ErrBig);
  end;
END;
{$ENDIF}

{ Write the band to screen rows Y0.. ; Zoom > 1 enlarges band columns
  ZX0 .. ZX0+ZW-1 (pixel replication, before encoding); the columns
  right of them follow at 1:1 }
PROCEDURE BandEmit(Y0, Zoom, ZX0, ZW : Integer);
VAR
  Y, Z, X, SX : Integer;
  Cv, Fg, Bg : TBRow;
  Row : TCegRow;
BEGIN
  for Y := 0 to BandH - 1 do
    for Z := 0 to Zoom - 1 do
      if Y0 + Y * Zoom + Z < SCR_H then
      begin
        if Zoom = 1 then
        begin
          Cv := BCov^[Y];  Fg := BFg^[Y];  Bg := BBg^[Y];
        end
        else
          for X := 0 to SCR_W - 1 do
          begin
            if X < ZX0 then SX := X
            else if X < ZX0 + Zoom * ZW then SX := ZX0 + (X - ZX0) DIV Zoom
            else SX := X - (Zoom - 1) * ZW;
            Cv[X] := BCov^[Y][SX];  Fg[X] := BFg^[Y][SX];
            Bg[X] := BBg^[Y][SX];
          end;
        EncodeRow(Cv, Fg, Bg, Row);
        CegPutRow(Y0 + Y * Zoom + Z, Row);
        {$IFDEF FRONTLINUX}
        CheckRow(Cv, Fg, Bg, Row);
        {$ENDIF}
      end;
END;

PROCEDURE FillRows(Y0, Y1 : Integer; C : Byte);
VAR
  Y : Integer;
  Row : TCegRow;
BEGIN
  FillChar(Row, SCR_W, C);
  for Y := Y0 to Y1 do
    if (Y >= 0) and (Y < SCR_H) then CegPutRow(Y, Row);
END;

{ One line of text in one colour pair, as its own band.  Returns the
  next free screen row. }
FUNCTION TextLine(Y0, Face, Ppem, Variant, X : Integer; Fg, Bg : Byte;
                  S : STRING) : Integer;
VAR
  SI, Dummy : Integer;
BEGIN
  SI := GetSet(Face, Ppem, Variant);
  BandStart(Hdr[SI].Hgt, Bg);
  Dummy := DrawStr(Face, Ppem, Variant, X, Hdr[SI].Asc, Fg, S);
  BandEmit(Y0, 1, 0, 0);
  TextLine := Y0 + Hdr[SI].Hgt;
END;

{ ===============================================================
  Pages
  =============================================================== }
PROCEDURE PageSizes;
CONST
  NSZ = 12;
  SIZES : ARRAY[0..NSZ - 1] OF Integer =
    (8, 9, 10, 11, 12, 13, 14, 16, 18, 20, 24, 32);
  NPAR = 11;
  PAR : ARRAY[0..NPAR - 1] OF STRING[90] = (
    'In 1991 the Edsun CEG/DAC promised anti-aliased graphics on',
    'plain VGA cards: the RAMDAC itself blends two palette colours',
    'whenever it meets one of 32 blend codes in the pixel stream.',
    'This page is 640x480 in 256 colours on a WD90C00 with 512 KB.',
    'The glyphs are hinted by the font''s own TrueType instructions;',
    'the hints put every stem on whole pixels, so the blend tones',
    'appear only where an outline really crosses a pixel.  Press H',
    'to compare with unhinted outlines and with black-and-white',
    'hinting, G for the nominal code curve, P without edge pads.',
    'This demo uses the 16 VGA colours; the mode has 223 solid',
    'colours, and the blends take no palette entries at all.');
VAR
  I, Y : Integer;
BEGIN
  Y := 0;
  FillRows(0, 3, C_WHITE);
  Y := 4;
  for I := 0 to NSZ - 1 do
  begin
    Y := TextLine(Y, F_SANS, SIZES[I], CurVar, 6, C_BLACK, C_WHITE,
                  IntStr(SIZES[I]) + 'px ' + PANGRAM);
    FillRows(Y, Y + 1, C_WHITE);
    Y := Y + 2;
  end;
  FillRows(Y, Y + 5, C_WHITE);
  Y := Y + 6;
  for I := 0 to NPAR - 1 do
    Y := TextLine(Y, F_SANS, 12, CurVar, 6, C_BLACK, C_WHITE, PAR[I]);
  FillRows(Y, DRAW_H - 1, C_WHITE);
END;

PROCEDURE PageColours;
CONST
  NBG = 4;
  BGS : ARRAY[0..NBG - 1] OF Byte = (C_WHITE, C_BLACK, C_BLUE, C_LGRAY);
  NCODE = 12;
  { listing lines: ~ followed by a hex digit switches the colour }
  CODE : ARRAY[0..NCODE - 1] OF STRING[70] = (
    '~b{ one run per word: [BG] [FG] blend codes }',
    '~fPROCEDURE ~eEncodeRow~f(~fVAR ~eRow ~f: ~eTCegRow~f);',
    '~fVAR ~eX ~f: ~eInteger~f;',
    '~fBEGIN',
    '  ~eX ~f:= ~a0~f;',
    '  ~fwhile ~eX ~f< ~eSCR_W ~fdo',
    '    ~fif ~eCov~f[~eX~f] = ~a0 ~fthen',
    '      ~eRow~f[~eX~f] := ~eBg~f[~eX~f]  ~b{ plain solid }',
    '    ~felse',
    '      ~eX ~f:= ~eEmitRun~f(~eX~f, ~eRow~f); ~b{ set-up + codes }',
    '~fEND~f;',
    '~7  4 colours on blue, 2 palette entries per word');
VAR
  B, C, Y, X, I, SI, P : Integer;
  Fg : Byte;
  S, T : STRING;
BEGIN
  Y := 0;
  FillRows(0, 3, C_DGRAY);
  Y := 4;
  { every text colour on four backgrounds, two lines each }
  for B := 0 to NBG - 1 do
  begin
    FillRows(Y, Y + 2, BGS[B]);
    Y := Y + 3;
    for I := 0 to 1 do
    begin
      SI := GetSet(F_SANS, 12, CurVar);
      BandStart(Hdr[SI].Hgt, BGS[B]);
      X := 8;
      for C := I * 8 to I * 8 + 7 do
        if C <> BGS[B] then
          X := DrawStr(F_SANS, 12, CurVar, X, Hdr[SI].Asc, C,
                       COL_NAME[C]) + 10
        else
          X := X + StrWidth(F_SANS, 12, CurVar, COL_NAME[C]) + 10;
      BandEmit(Y, 1, 0, 0);
      Y := Y + Hdr[SI].Hgt;
    end;
    FillRows(Y, Y + 2, BGS[B]);
    Y := Y + 3;
  end;
  FillRows(Y, Y + 5, C_DGRAY);
  Y := Y + 6;

  { a syntax-coloured listing in DejaVu Sans Mono }
  FillRows(Y, Y + 3, C_BLUE);
  Y := Y + 4;
  SI := GetSet(F_MONO, 14, CurVar);
  for I := 0 to NCODE - 1 do
  begin
    BandStart(Hdr[SI].Hgt, C_BLUE);
    S := CODE[I];
    X := 10;
    Fg := C_WHITE;
    T := '';
    P := 1;
    while P <= Length(S) + 1 do
    begin
      if (P > Length(S)) or (S[P] = '~') then
      begin
        if T <> '' then
          X := DrawStr(F_MONO, 14, CurVar, X, Hdr[SI].Asc, Fg, T);
        T := '';
        if P < Length(S) then
        begin
          if S[P + 1] <= '9' then Fg := Ord(S[P + 1]) - Ord('0')
                             else Fg := Ord(S[P + 1]) - Ord('a') + 10;
        end;
        P := P + 2;
      end
      else
      begin
        T := T + S[P];
        Inc(P);
      end;
    end;
    BandEmit(Y, 1, 0, 0);
    Y := Y + Hdr[SI].Hgt;
  end;
  FillRows(Y, Y + 3, C_BLUE);
  Y := Y + 4;
  FillRows(Y, Y + 5, C_DGRAY);
  Y := Y + 6;

  { highlight boxes: the background changes under single words }
  SI := GetSet(F_SANS, 14, CurVar);
  FillRows(Y, Y + 3, C_WHITE);
  Y := Y + 4;
  BandStart(Hdr[SI].Hgt + 2, C_WHITE);
  X := DrawStr(F_SANS, 14, CurVar, 8, Hdr[SI].Asc + 1, C_BLACK,
               'Boxes under words:') + 8;
  I := StrWidth(F_SANS, 14, CurVar, 'selected');
  BandBox(X - 4, X + I + 3, 0, BandH - 1, C_BLUE);
  X := DrawStr(F_SANS, 14, CurVar, X, Hdr[SI].Asc + 1, C_WHITE, 'selected') + 10;
  I := StrWidth(F_SANS, 14, CurVar, 'found');
  BandBox(X - 4, X + I + 3, 0, BandH - 1, C_YELLOW);
  X := DrawStr(F_SANS, 14, CurVar, X, Hdr[SI].Asc + 1, C_BLACK, 'found') + 10;
  I := StrWidth(F_SANS, 14, CurVar, 'error');
  BandBox(X - 4, X + I + 3, 0, BandH - 1, C_RED);
  X := DrawStr(F_SANS, 14, CurVar, X, Hdr[SI].Asc + 1, C_WHITE, 'error') + 10;
  X := DrawStr(F_SANS, 14, CurVar, X, Hdr[SI].Asc + 1, C_GREEN, 'and') + 6;
  X := DrawStr(F_SANS, 14, CurVar, X, Hdr[SI].Asc + 1, C_MAGENTA, 'any') + 6;
  X := DrawStr(F_SANS, 14, CurVar, X, Hdr[SI].Asc + 1, C_BROWN, 'colour') + 6;
  X := DrawStr(F_SANS, 14, CurVar, X, Hdr[SI].Asc + 1, C_LBLUE, 'per') + 6;
  X := DrawStr(F_SANS, 14, CurVar, X, Hdr[SI].Asc + 1, C_DGRAY, 'word');
  BandEmit(Y, 1, 0, 0);
  Y := Y + BandH;
  FillRows(Y, DRAW_H - 1, C_WHITE);
END;

{ label, the word 4x, the word 1:1 -- for one face/size/variant }
FUNCTION ZoomBlock(Y, Face, Ppem, V : Integer; Lbl, W : STRING) : Integer;
VAR
  SI, X, ZW : Integer;
BEGIN
  Y := TextLine(Y, F_SANS, 10, V_GASP, 6, C_DGRAY, C_WHITE, Lbl);
  FillRows(Y, Y + 1, C_WHITE);
  Y := Y + 2;
  SI := GetSet(Face, Ppem, V);
  ZW := StrWidth(Face, Ppem, V, W) + 2;
  BandStart(Hdr[SI].Hgt, C_WHITE);
  X := DrawStr(Face, Ppem, V, 6, Hdr[SI].Asc, C_BLACK, W);
  BandEmit(Y, 4, 6, ZW);
  Y := Y + 4 * Hdr[SI].Hgt;
  Y := TextLine(Y, Face, Ppem, V, 6, C_BLACK, C_WHITE, W + '   (1:1)');
  FillRows(Y, Y + 3, C_WHITE);
  ZoomBlock := Y + 4;
END;

PROCEDURE PageZoom;
VAR
  V, Y : Integer;
BEGIN
  FillRows(0, 3, C_WHITE);
  Y := 4;
  for V := V_GASP to V_MONO do
    Y := ZoomBlock(Y, F_SANS, 11, V, 'DejaVu Sans 11 px, ' + VAR_NAME[V] + ', 4x:',
                   'Hamburgefonstiv 17');
  FillRows(Y, DRAW_H - 1, C_WHITE);
END;

PROCEDURE StatusBar;
CONST
  PNAME : ARRAY[1..3] OF STRING[10] = ('Sizes', '16 colours', 'Zoom 4x');
VAR
  T : STRING;
  Y : Integer;
BEGIN
  T := IntStr(Page) + ' ' + PNAME[Page] + '  ' + VAR_NAME[CurVar];
  if CurveOn then T := T + '  curve' else T := T + '  nominal';
  if PadOn then T := T + ' pads' else T := T + ' no pads';
  {$IFDEF HARDWARE}
  T := T + '  ' + IntStr(Ticks * 55) + ' ms';
  {$ENDIF}
  T := T + '   1 2 3 H G P Esc';
  FillRows(DRAW_H, DRAW_H, C_DGRAY);
  Y := TextLine(DRAW_H + 1, F_SANS, 11, V_GASP, 6, C_WHITE, C_DGRAY, T);
  FillRows(Y, SCR_H - 1, C_DGRAY);
END;

PROCEDURE Render;
BEGIN
  Ticks := GetTicks;
  StatRuns := 0;  StatClash := 0;
  case Page of
    1: PageSizes;
    2: PageColours;
    3: PageZoom;
  end;
  Ticks := GetTicks - Ticks;
  StatusBar;
END;

{ ===============================================================
  Main
  =============================================================== }
VAR
  Ch : Char;
  I : Integer;
  A : STRING;
  Check : Boolean;
  Log : ARRAY[0..11] OF STRING[80];
  {$IFDEF HARDWARE}
  Reg : Registers;
  {$ENDIF}
BEGIN
  New(BCov);  New(BFg);  New(BBg);
  Page := 1;  CurVar := V_GASP;  CurveOn := True;  PadOn := True;  Check := False;
  for I := 1 to ParamCount do
  begin
    A := ParamStr(I);
    case UpCase(A[1]) of
      '1'..'3': Page := Ord(A[1]) - Ord('0');
      'H': if Length(A) > 1 then CurVar := (Ord(A[2]) - Ord('0')) MOD 3;
      'G': CurveOn := False;
      'P': PadOn := False;
      'X': Check := True;
    end;
  end;

{$IFDEF HARDWARE}
  SetVideoMode(CEG_VMODE);           { $5F: 640x480x256 }
  Reg.AH := $0F;
  Intr($10, Reg);
  if Reg.AL AND $7F <> CEG_VMODE then
  begin
    SetVideoMode($03);
    WriteLn('CEGTX640: the video BIOS did not set mode 5Fh');
    Halt(1);
  end;
{$ELSE}
  WindowTitle := 'CEGTX640  hinted AA text  640x480  CEG Mode 15';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('CEGTX640: VESA 640x480x32 init failed');
    Halt(1);
  end;
  ErrN := 0;  ErrBig := 0;  ErrSum := 0.0;
{$ENDIF}

  for I := 0 to MAX_SETS - 1 do SetData[I] := NIL;
  OpenFont;
  CegRastInit;
  SetCegMode(CEG_D + EDP_ON);        { Mode 15, as FRACTAL }
  for I := 0 to 15 do                { 8-bit VGA colours, CEG on }
    CegSetPal8(I, VGA_PAL_R[I], VGA_PAL_G[I], VGA_PAL_B[I]);
  BuildCurve;

  if Check then
  begin
    for I := 0 to 11 do
    begin
      Page := 1 + I MOD 3;
      CurVar := (I DIV 3) MOD 3;
      if I >= 9 then CurVar := V_GASP;
      CurveOn := I < 9;
      PadOn := I < 9;
      Render;
      Log[I] := 'page ' + IntStr(Page) + ' ' + VAR_NAME[CurVar];
      if I >= 9 then Log[I] := Log[I] + ' nominal, no pads';
      Log[I] := Log[I] + ': runs ' + IntStr(StatRuns) + ', pair clashes ' +
                IntStr(StatClash);
      {$IFDEF HARDWARE}
      Log[I] := Log[I] + ', ' + IntStr(Ticks * 55) + ' ms';
      {$ENDIF}
    end;
    SetCegMode(NO_CEG);
    {$IFDEF HARDWARE}
    SetVideoMode($03);
    Assign(Output, '');              { DOS standard output: > works }
    Rewrite(Output);
    {$ELSE}
    CloseGraph;
    {$ENDIF}
    for I := 0 to 11 do WriteLn(Log[I]);
    {$IFDEF FRONTLINUX}
    WriteLn('CEGTX640 check: mean error ', ErrSum / ErrN : 0 : 2,
            ' (8-bit units), pixels off by more than 9: ', ErrBig,
            ' of ', ErrN);
    {$ENDIF}
    Halt;
  end;

  Render;
  Ch := #0;
  while Ch <> #27 do
  begin
    Ch := ReadKey;
    case UpCase(Ch) of
      '1': begin Page := 1; Render; end;
      '2': begin Page := 2; Render; end;
      '3': begin Page := 3; Render; end;
      'H': begin CurVar := (CurVar + 1) MOD 3; Render; end;
      'G': begin CurveOn := not CurveOn; Render; end;
      'P': begin PadOn := not PadOn; Render; end;
    end;
  end;

  SetCegMode(NO_CEG);
  DropSets;
  Close(FntF);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
