{===================================================================
  CEGRASTR.INC -- CEG Mode D row encoder, v3 (measured model)

  Shared by FRACTAL.PAS and RAYDEMO.PAS.  Include after CEGMODE.INC.

  Input per scanline: an array of fractional positions along a dense
  175-entry palette ramp (entries 16..190), or < 0 for black.  The
  ramp is piecewise linear between "stops" (entries the caller marks
  with CegSetStop); between two neighbouring stops every entry lies
  on one straight line in RGB.

  Chip rules this encoder relies on (CEGTESTD, ADV7146, 2026-12-07,
  see the CEGMODE.INC header):
    - per scanline the blend pair (A, B) starts as (0, 0);
      a solid after a solid sets A := left neighbour, B := itself;
      a solid after a code sets only B; codes change nothing
    - code C shows (B*(224-C) + A*(C-192) + 16) / 32, voltage-linear
    - a solid whose right neighbour is a code shows the previous
      pixel's output; any other solid shows itself
    - with CEG on, $3C8/$3C9 palette writes take 8-bit values

  Encoding: the row is cut into runs whose positions all lie between
  two entries P and Q of the same linear segment, at most
  CegMaxSpan entries apart.  A run is written as
      [P] [Q] code code code ...
  P shows itself, Q is hidden (shows P), the codes blend P..Q in 32
  steps.  P is the end nearer to the run's first pixels, so the two
  set-up pixels are close to correct.  Runs shorter than 3 pixels,
  or with all positions on whole entries, are written as solids.
  No dynamic palette load (DPL) is needed any more: the earlier
  encoder reloaded one entry per run (5 + 1..2 wrong pixels per
  run, and with 6-bit data that the chip reads as 8-bit).

  Palette: CegSetPal8 writes 8-bit values and must be called AFTER
  SetCegMode, so the ramp gets full 8-bit precision.

  FPC preview: CegPutRow simulates the rules above exactly, so the
  preview shows what the chip should show.  The preview also sums
  the error against the ideal colour (CegErrReport).

  Screen size: 320x200 mode 13h by default.  Defining CEG_SVGA
  selects 640x480x256, WD90C00 BIOS mode $5F (307,200 bytes, needs
  the card's 512 KB).  800x600x256 does not work on this card: its
  BIOS has no such mode, and a hand-built one (SVGA800.INC) shows
  doubled pixels at a fixed place on every line, at 36 and at
  28 MHz, also in 640x480; only 25 MHz is clean (SVGADIAG, HW
  2026-12-09).  That framebuffer is
  larger than the 64 KB window at A000h, so on the hardware every
  VRAM access goes through CegVramOfs, which sets the WD90C00 bank
  register PR0A.  PR0A moves the window in 4 KB steps, so one call
  per row is enough: the row starts within the first 4 KB of the
  window and its 640 bytes never reach the window's end.
===================================================================}

{ CEG_INTF: only the declarations and the headings (a unit's
  interface, see CEGVID.PAS); CEG_IMPL: only the code (its
  implementation); neither: everything, as a plain include }
{$IFNDEF CEG_IMPL}
{ ---------------------------------------------------------------
  Screen constants: 320x200 mode 13h, or 640x480 mode $5F
  --------------------------------------------------------------- }
CONST
  {$IFDEF CEG_SVGA}
  CEG_SCR_W  = 640;
  CEG_SCR_H  = 480;
  CEG_VMODE  = $5F;                      { WD90C00 640x480x256 }
  {$ELSE}
  CEG_SCR_W  = 320;
  CEG_SCR_H  = 200;
  CEG_VMODE  = $13;
  {$ENDIF}
  CEG_STAT_H =  16;
  CEG_DRAW_H = CEG_SCR_H - CEG_STAT_H;   { 184 / 464 renderable rows }

  {$IFDEF FRONTLINUX}
  {$IFDEF CEG_SVGA}
  CEG_M_VESA_32BPP = $112;               { VESA 640x480 32bpp }
  {$ELSE}
  CEG_M_VESA_32BPP = $10F;               { VESA 320x200 32bpp }
  {$ENDIF}
  {$ENDIF}

  { Palette layout: 0-15 standard VGA (UI), 16-190 dense ramp }
  CEG_FIRST_RAMP = 16;
  CEG_RAMP_N     = 175;
  CEG_RAMP_LAST  = CEG_RAMP_N - 1;       { 174 }

  { Default 7-stop ramp (FRACTAL): stops every 29 entries }
  CEG_N_STOPS = 7;
  CEG_STOP_STEP = 29;
  CEG_STOPS_R : ARRAY[0..CEG_N_STOPS - 1] OF Byte =
    (  0,   0,   0, 140, 240, 230, 255 );
  CEG_STOPS_G : ARRAY[0..CEG_N_STOPS - 1] OF Byte =
    (  0,  70, 160, 220, 190,  80, 240 );
  CEG_STOPS_B : ARRAY[0..CEG_N_STOPS - 1] OF Byte =
    ( 90, 170, 220,  60,  40,  30, 210 );

  {$IFDEF FRONTLINUX}
  CEG_COL_UI_BG    = $000000;
  CEG_COL_UI_SEP   = $545454;
  CEG_COL_UI_WHITE = $FFFFFF;
  CEG_COL_UI_LGRAY = $A8A8A8;
  {$ELSE}
  CEG_COL_UI_BG    = 0;
  CEG_COL_UI_SEP   = 8;
  CEG_COL_UI_WHITE = 15;
  CEG_COL_UI_LGRAY = 7;
  {$ENDIF}

TYPE
  TFloat  = Double;
  TPosRow = ARRAY[0..CEG_SCR_W - 1] OF TFloat;
  TCegRow = ARRAY[0..CEG_SCR_W - 1] OF Byte;

VAR
  CegMaxSpan  : Integer;                  { max P..Q distance, entries }
  CegNextStop : ARRAY[0..CEG_RAMP_N - 1] OF Integer;
  CegIsStop   : ARRAY[0..CEG_RAMP_N - 1] OF Boolean;
  { 8-bit copy of the DAC (both builds; the preview reads it) }
  CegR8, CegG8, CegB8 : ARRAY[0..255] OF Byte;
  { per-frame statistics (FRACTAL's audit) }
  CegStatRuns, CegStatBlend, CegStatSolid : LongInt;
  { optional dump of the encoded rows (both builds write the same
    bytes, so DOS and Linux output can be compared) }
  CegDumpOn   : Boolean;
  CegDumpF    : FILE;
  { True: CegSetPal8 only keeps the colour in CegR8/G8/B8 and leaves
    the DAC alone (a program can compute a palette, then show it
    faded) }
  CegPalHold  : Boolean;
  { HW only: every palette value goes through CegGam on its way to the
    DAC.  The 386's card shows a value d about as bright as
    1.22 * 255 * (d/255)^(1/2.2) (captures and CRT alike), much paler
    than the preview; CegSetGamma picks a correction (0 = none). }
  CegGam      : ARRAY[0..255] OF Byte;
  CegGamMode  : Integer;
  CegPalSet   : ARRAY[0..255] OF Boolean;  { written since CegRastInit }
  {$IFDEF CEG_SVGA}
  CegBank     : Integer;                  { HW: current PR0A, -1 unknown }
  {$ENDIF}
  {$IFDEF FRONTLINUX}
  CegErrSum   : Double;                   { sum of |error|, 8-bit units }
  CegErrN     : LongInt;                  { pixels compared }
  CegErrBig   : LongInt;                  { pixels off by > 8 }
  CegErrSol   : Double;                   { same sum for plain solids }
  {$ENDIF}

{$ENDIF}
{$IFDEF CEG_INTF}
PROCEDURE CegRastInit;
PROCEDURE CegSetStop(E : Integer);
PROCEDURE CegBuildStops;
PROCEDURE CegSetPal8(I, R, G, B : Byte);
PROCEDURE CegSetGamma(Mode : Integer);
PROCEDURE CegStopColor(Pos : TFloat; VAR R, G, B : Byte);
PROCEDURE CegLoadRampPalette;
{$IFDEF HARDWARE}
FUNCTION CegVramOfs(L : LongInt) : Word;
{$ENDIF}
{$IFDEF FRONTLINUX}
PROCEDURE CegSimRow(VAR Row : TCegRow; VAR OR_, OG, OB : TCegRow);
{$ENDIF}
PROCEDURE CegPutRow(Y : Integer; VAR Row : TCegRow);
PROCEDURE CegPutSpan(Y : Integer; VAR Row : TCegRow; X0, X1 : Integer);
FUNCTION CegIsCode(V : Byte) : Boolean;
FUNCTION CegCeil(V : TFloat) : Integer;
PROCEDURE CegEncodeRange(VAR Pos : TPosRow; VAR Row : TCegRow; X0, X1 : Integer);
PROCEDURE CegEncodeRowTo(VAR Pos : TPosRow; VAR Row : TCegRow);
PROCEDURE CegEncodeRow(PY : Integer; VAR Pos : TPosRow);
PROCEDURE CegDumpStart(Name : STRING);
PROCEDURE CegDumpStop;
{$IFDEF FRONTLINUX}
PROCEDURE CegErrReport(Name : STRING);
{$ENDIF}
{$ELSE}
{ ---------------------------------------------------------------
  Setup
  --------------------------------------------------------------- }
PROCEDURE CegRastInit;
VAR I : Integer;
BEGIN
  CegMaxSpan := 2;   { best in the FRACTAL/RAYDEMO previews }
  for I := 0 to 255 do
  begin
    CegR8[I] := 0;  CegG8[I] := 0;  CegB8[I] := 0;
  end;
  for I := 0 to CEG_RAMP_N - 1 do CegIsStop[I] := False;
  CegIsStop[0] := True;
  CegIsStop[CEG_RAMP_LAST] := True;
  CegStatRuns := 0;  CegStatBlend := 0;  CegStatSolid := 0;
  CegDumpOn := False;
  CegPalHold := False;
  for I := 0 to 255 do
  begin
    CegGam[I] := I;  CegPalSet[I] := False;
  end;
  CegGamMode := 0;
  {$IFDEF CEG_SVGA}
  CegBank := -1;
  {$ENDIF}
  {$IFDEF FRONTLINUX}
  CegErrSum := 0.0;  CegErrN := 0;  CegErrBig := 0;  CegErrSol := 0.0;
  {$ENDIF}
END;

PROCEDURE CegSetStop(E : Integer);
BEGIN
  if (E >= 0) and (E < CEG_RAMP_N) then CegIsStop[E] := True;
END;

PROCEDURE CegBuildStops;
{ CegNextStop[e] = first stop > e (the last entry maps to itself) }
VAR
  E, N : Integer;
BEGIN
  N := CEG_RAMP_LAST;
  for E := CEG_RAMP_LAST downto 0 do
  begin
    CegNextStop[E] := N;
    if CegIsStop[E] then N := E;
  end;
END;

PROCEDURE CegSetPal8(I, R, G, B : Byte);
{ 8-bit palette write.  HW: CEG must already be on (with CEG off the
  DAC takes 6-bit values).  Never use 191 or 223: $3C8 := $DF is
  part of the CEG disable sequence. }
BEGIN
  {$IFDEF HARDWARE}
  if not CegPalHold then
  begin
    Port[$03C8] := I;
    Port[$03C9] := CegGam[R];
    Port[$03C9] := CegGam[G];
    Port[$03C9] := CegGam[B];
  end;
  {$ENDIF}
  CegR8[I] := R;  CegG8[I] := G;  CegB8[I] := B;
  CegPalSet[I] := True;
END;

PROCEDURE CegSetGamma(Mode : Integer);
{ 0 = values as they are, 1 = mild (d/1.1)^1.6, 2 = full (d/1.22)^2.2,
  the inverse of the measured output; then every palette entry written
  so far is shown again through the new table }
VAR
  I : Integer;
  E, K, V : TFloat;
BEGIN
  CegGamMode := Mode;
  E := 1.0;  K := 1.0;
  if Mode = 1 then
  begin
    E := 1.6;  K := 1.1;
  end
  else if Mode = 2 then
  begin
    E := 2.2;  K := 1.22;
  end;
  CegGam[0] := 0;
  for I := 1 to 255 do
  begin
    V := 255.0 * Exp(E * Ln(I / (255.0 * K)));
    if V > 255.0 then V := 255.0;
    CegGam[I] := Round(V);
  end;
  for I := 0 to 255 do
    if CegPalSet[I] and (I <> 191) and (I <> 223) then
      CegSetPal8(I, CegR8[I], CegG8[I], CegB8[I]);
END;

PROCEDURE CegStopColor(Pos : TFloat; VAR R, G, B : Byte);
{ default 7-stop ramp, Pos in 0..174 }
VAR
  S : Integer;
  F : TFloat;
BEGIN
  S := Trunc(Pos) DIV CEG_STOP_STEP;
  if S > CEG_N_STOPS - 2 then S := CEG_N_STOPS - 2;
  F := (Pos - S * CEG_STOP_STEP) / CEG_STOP_STEP;
  R := Round(CEG_STOPS_R[S] + F * (CEG_STOPS_R[S + 1] - CEG_STOPS_R[S]));
  G := Round(CEG_STOPS_G[S] + F * (CEG_STOPS_G[S + 1] - CEG_STOPS_G[S]));
  B := Round(CEG_STOPS_B[S] + F * (CEG_STOPS_B[S + 1] - CEG_STOPS_B[S]));
END;

PROCEDURE CegLoadRampPalette;
{ default 7-stop ramp into entries 16..190, stops every 29 entries.
  Call after SetCegMode. }
VAR
  I : Integer;
  R, G, B : Byte;
BEGIN
  for I := 0 to CEG_RAMP_N - 1 do
  begin
    CegStopColor(I, R, G, B);
    CegSetPal8(CEG_FIRST_RAMP + I, R, G, B);
    if I MOD CEG_STOP_STEP = 0 then CegSetStop(I);
  end;
  CegBuildStops;
END;

{ ---------------------------------------------------------------
  CegVramOfs -- HW: make linear VRAM address L reachable at A000h
  and return its offset there.  The next 60 KB after L stay mapped,
  so a whole row can follow.  Mode 13h: L itself.

  WD90C00 (Paradise PVGA1A register set): PR5 (GC index $0F) := $05
  unlocks PR0..PR4; PR0A (GC index $09) holds address bits 18..12
  of the window start.  The offsets used stay below $1400, which is
  in the PR0A half of the window even if the BIOS turned on the
  second bank register PR0B.
  --------------------------------------------------------------- }
{$IFDEF HARDWARE}
FUNCTION CegVramOfs(L : LongInt) : Word;
{$IFDEF CEG_SVGA}
VAR
  B : Integer;
{$ENDIF}
BEGIN
  {$IFDEF CEG_SVGA}
  B := Integer(L SHR 12);
  if B <> CegBank then
  begin
    if CegBank < 0 then
    begin
      Port[$03CE] := $0F;  Port[$03CF] := $05;   { unlock PR0..PR4 }
    end;
    Port[$03CE] := $09;  Port[$03CF] := B;
    CegBank := B;
  end;
  CegVramOfs := Word(L AND $0FFF);
  {$ELSE}
  CegVramOfs := Word(L);
  {$ENDIF}
END;
{$ENDIF}

{ ---------------------------------------------------------------
  Row output.  HW: one Move into VRAM.  FPC: exact
  simulation of the measured Mode D rules.
  --------------------------------------------------------------- }
{$IFDEF FRONTLINUX}
PROCEDURE CegSimRow(VAR Row : TCegRow; VAR OR_, OG, OB : TCegRow);
{ measured Mode 15 rules; a DPL sequence (191, R, G, B, index) loads
  8-bit values into CegR8/G8/B8 (it persists, as in the DAC) and its
  5 pixels show the previous output }
VAR
  X, V, A, B, PrevR, PrevG, PrevB, Dpl, DR, DG, DB : Integer;
  PrevSolid : Boolean;
BEGIN
  A := 0;  B := 0;  PrevSolid := False;  Dpl := 0;
  DR := 0;  DG := 0;  DB := 0;
  PrevR := 0;  PrevG := 0;  PrevB := 0;
  for X := 0 to CEG_SCR_W - 1 do
  begin
    V := Row[X];
    if (Dpl > 0) or (V = 191) then
    begin
      case Dpl of
        0: Dpl := 5;
        4: DR := V;
        3: DG := V;
        2: DB := V;
        1: begin
             CegR8[V] := DR;  CegG8[V] := DG;  CegB8[V] := DB;
           end;
      end;
      Dec(Dpl);
      OR_[X] := PrevR;  OG[X] := PrevG;  OB[X] := PrevB;
    end
    else if (V >= 192) and (V <= 223) then
    begin
      OR_[X] := (CegR8[B] * (224 - V) + CegR8[A] * (V - 192) + 16) DIV 32;
      OG[X]  := (CegG8[B] * (224 - V) + CegG8[A] * (V - 192) + 16) DIV 32;
      OB[X]  := (CegB8[B] * (224 - V) + CegB8[A] * (V - 192) + 16) DIV 32;
      PrevSolid := False;
    end
    else
    begin
      if PrevSolid then A := Row[X - 1];
      B := V;
      PrevSolid := True;
      if (X < CEG_SCR_W - 1) and (Row[X + 1] >= 192) and
         (Row[X + 1] <= 223) then
      begin
        OR_[X] := PrevR;  OG[X] := PrevG;  OB[X] := PrevB;   { hidden }
      end
      else
      begin
        OR_[X] := CegR8[V];  OG[X] := CegG8[V];  OB[X] := CegB8[V];
      end;
    end;
    PrevR := OR_[X];  PrevG := OG[X];  PrevB := OB[X];
  end;
END;
{$ENDIF}

PROCEDURE CegPutRow(Y : Integer; VAR Row : TCegRow);
{$IFDEF FRONTLINUX}
VAR
  X : Integer;
  OR_, OG, OB : TCegRow;
{$ENDIF}
BEGIN
  if CegDumpOn then BlockWrite(CegDumpF, Row, CEG_SCR_W);
  {$IFDEF HARDWARE}
  Move(Row, Mem[$A000 : CegVramOfs(LongInt(Y) * CEG_SCR_W)], CEG_SCR_W);
  {$ELSE}
  CegSimRow(Row, OR_, OG, OB);
  for X := 0 to CEG_SCR_W - 1 do
    PutPixel(X, Y, CegPackColor(OR_[X], OG[X], OB[X]));
  {$ENDIF}
END;

PROCEDURE CegPutSpan(Y : Integer; VAR Row : TCegRow; X0, X1 : Integer);
{ write Row[X0..X1] only.  The preview still simulates the whole row
  (each pixel depends on everything to its left). }
{$IFDEF FRONTLINUX}
VAR
  X : Integer;
  OR_, OG, OB : TCegRow;
{$ENDIF}
BEGIN
  if X0 < 0 then X0 := 0;
  if X1 > CEG_SCR_W - 1 then X1 := CEG_SCR_W - 1;
  if X1 < X0 then Exit;
  {$IFDEF HARDWARE}
  Move(Row[X0], Mem[$A000 : CegVramOfs(LongInt(Y) * CEG_SCR_W + X0)],
       X1 - X0 + 1);
  {$ELSE}
  CegSimRow(Row, OR_, OG, OB);
  for X := X0 to X1 do
    PutPixel(X, Y, CegPackColor(OR_[X], OG[X], OB[X]));
  {$ENDIF}
END;

FUNCTION CegIsCode(V : Byte) : Boolean;
BEGIN
  CegIsCode := (V >= 192) and (V <= 223);
END;

{ ---------------------------------------------------------------
  CegEncodeRow -- encode one scanline and write it.
  Requires SetCegMode(CEG_D + EDP_ON) (Mode 15, as measured) or
  CEG_D; byte 191 is never written.
  --------------------------------------------------------------- }
FUNCTION CegCeil(V : TFloat) : Integer;
VAR T : Integer;
BEGIN
  T := Trunc(V);
  if V > T then Inc(T);
  CegCeil := T;
END;

PROCEDURE CegEncodeRange(VAR Pos : TPosRow; VAR Row : TCegRow;
                         X0, X1 : Integer);
{ encode Pos[X0..X1] into Row[X0..X1]; runs never cross X1 }
VAR
  X, S, E, Lo, Hi, NLo, NHi, P, Q, Code : Integer;
  Mn, Mx, NMn, NMx, D0, Span, F : TFloat;
  Ok : Boolean;
BEGIN
  for X := X0 to X1 do
    if Pos[X] > CEG_RAMP_LAST then Pos[X] := CEG_RAMP_LAST;

  X := X0;
  while X <= X1 do
  begin
    if Pos[X] < 0.0 then
    begin
      Row[X] := 0;
      Inc(CegStatSolid);
      Inc(X);
    end
    else
    begin
      { grow a run while all positions fit between two entries of
        one linear segment, at most CegMaxSpan apart }
      S := X;  E := X;
      Mn := Pos[X];  Mx := Pos[X];
      Lo := Trunc(Mn);  Hi := CegCeil(Mx);
      Ok := True;
      while Ok and (E + 1 <= X1) do
      begin
        if Pos[E + 1] < 0.0 then
          Ok := False
        else
        begin
          NMn := Mn;  NMx := Mx;
          if Pos[E + 1] < NMn then NMn := Pos[E + 1];
          if Pos[E + 1] > NMx then NMx := Pos[E + 1];
          NLo := Trunc(NMn);  NHi := CegCeil(NMx);
          if (NHi - NLo <= CegMaxSpan) and (NHi <= CegNextStop[NLo]) then
          begin
            Inc(E);
            Mn := NMn;  Mx := NMx;  Lo := NLo;  Hi := NHi;
          end
          else
            Ok := False;
        end;
      end;

      if (E - S + 1 >= 3) and (Hi > Lo) then
      begin
        { blend run: [P][Q] codes }
        D0 := (Pos[S] + Pos[S + 1]) * 0.5;
        if D0 - Lo <= Hi - D0 then
        begin
          P := Lo;  Q := Hi;
        end
        else
        begin
          P := Hi;  Q := Lo;
        end;
        Row[S]     := CEG_FIRST_RAMP + P;
        Row[S + 1] := CEG_FIRST_RAMP + Q;
        Span := Hi - Lo;
        for X := S + 2 to E do
        begin
          F := Abs(Pos[X] - P) / Span;           { share of Q (= B) }
          Code := 224 - Round(F * 32.0);
          if Code < 192 then Code := 192;
          if Code > 223 then Code := 223;
          Row[X] := Code;
        end;
        Inc(CegStatRuns);
        Inc(CegStatSolid, 2);
        Inc(CegStatBlend, E - S - 1);
      end
      else
      begin
        for X := S to E do
          Row[X] := CEG_FIRST_RAMP + Round(Pos[X]);
        Inc(CegStatSolid, E - S + 1);
      end;
      X := E + 1;
    end;
  end;
END;

PROCEDURE CegEncodeRowTo(VAR Pos : TPosRow; VAR Row : TCegRow);
BEGIN
  CegEncodeRange(Pos, Row, 0, CEG_SCR_W - 1);
END;

PROCEDURE CegEncodeRow(PY : Integer; VAR Pos : TPosRow);
VAR
  Row : TCegRow;
  {$IFDEF FRONTLINUX}
  OR_, OG, OB : TCegRow;
  K, L0, NE : Integer;
  Fr, IR, IG, IB, Er : TFloat;
  {$ENDIF}
BEGIN
  CegEncodeRange(Pos, Row, 0, CEG_SCR_W - 1);
  CegPutRow(PY, Row);

  {$IFDEF FRONTLINUX}
  { error against the ideal colour (linear interpolation of the
    8-bit ramp at the exact position) }
  CegSimRow(Row, OR_, OG, OB);
  for K := 0 to CEG_SCR_W - 1 do
    if Pos[K] >= 0.0 then
    begin
      L0 := Trunc(Pos[K]);
      if L0 >= CEG_RAMP_LAST then L0 := CEG_RAMP_LAST - 1;
      Fr := Pos[K] - L0;
      IR := CegR8[CEG_FIRST_RAMP + L0] * (1 - Fr) + CegR8[CEG_FIRST_RAMP + L0 + 1] * Fr;
      IG := CegG8[CEG_FIRST_RAMP + L0] * (1 - Fr) + CegG8[CEG_FIRST_RAMP + L0 + 1] * Fr;
      IB := CegB8[CEG_FIRST_RAMP + L0] * (1 - Fr) + CegB8[CEG_FIRST_RAMP + L0 + 1] * Fr;
      Er := (Abs(OR_[K] - IR) + Abs(OG[K] - IG) + Abs(OB[K] - IB)) / 3.0;
      CegErrSum := CegErrSum + Er;
      Inc(CegErrN);
      if Er > 8.0 then Inc(CegErrBig);
      { baseline: nearest ramp entry as a plain solid (no CEG) }
      NE := CEG_FIRST_RAMP + Round(Pos[K]);
      CegErrSol := CegErrSol + (Abs(CegR8[NE] - IR) + Abs(CegG8[NE] - IG) +
                                Abs(CegB8[NE] - IB)) / 3.0;
    end;
  {$ENDIF}
END;

PROCEDURE CegDumpStart(Name : STRING);
BEGIN
  Assign(CegDumpF, Name);
  Rewrite(CegDumpF, 1);
  CegDumpOn := True;
END;

PROCEDURE CegDumpStop;
BEGIN
  if CegDumpOn then Close(CegDumpF);
  CegDumpOn := False;
END;

{$IFDEF FRONTLINUX}
PROCEDURE CegErrReport(Name : STRING);
BEGIN
  if CegErrN > 0 then
    WriteLn(Name, ': mean error ', CegErrSum / CegErrN : 0 : 2,
            ' (8-bit units), pixels off by more than 8: ', CegErrBig,
            ' of ', CegErrN, ', runs ', CegStatRuns,
            '; nearest-entry solids without CEG: ',
            CegErrSol / CegErrN : 0 : 2);
END;
{$ENDIF}
{$ENDIF}
