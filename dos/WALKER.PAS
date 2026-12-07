{===================================================================
  WALKER.PAS -- a figure walking over a CEG-blended landscape

  The background (sky, sun, mountains, hills, path) is rendered once
  and encoded with CEGRASTR.INC: runs of [P][Q] + blend codes.  The
  encoded rows stay in memory (58,880 bytes).

  The problem every left-context colour mode has (CEG, Amiga HAM):
  a sprite pixel in the middle of a blend run changes the meaning
  of the codes to its right.  The repair here is local, because
  every run carries its own two set-up pixels:
    - pixels inside the sprite box that are transparent are written
      as the solid palette entry nearest to what the background
      showed there
    - right of the sprite, if the background continues with blend
      codes, the run's own [P][Q] pair is written again in front of
      them (2 pixels)
    - left of the sprite, a hidden Q that would now show itself is
      replaced by its P
  So each frame rewrites only the sprite box plus a few pixels per
  row; key F switches the repair off to show what happens without.

  Keys:  F repair on/off   Space pause   Esc quit
  Args:  D  write the encoded background rows to WALKER.VRM, quit

  Hardware : 386DX-25 + IIT 3C87, WD90C00 + ADV7146 (Mode 15)
  Build    : tpc WALKER.PAS  /  fpc -Mtp -O2 WALKER.PAS
===================================================================}

PROGRAM WALKER;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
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
{$I CEGRASTR.INC}

CONST
  { ramp layout, positions relative to entry 16 }
  R_SKY = 0;     { 0..44   stops 0, 22, 44 }
  R_MNT = 45;    { 45..74 }
  R_HIL = 75;    { 75..114 }
  R_GND = 115;   { 115..154 }
  R_SUN = 155;   { 155..174 }

  GROUND_Y = 148;
  FEET_Y   = 176;

  { sprite: 12 x 24, drawn 2x }
  SPW = 12;  SPH = 24;  SCL = 2;
  SW = SPW * SCL;  SH = SPH * SCL;
  TOP: ARRAY[0..15] OF STRING[SPW] = (
    '....KKKK....',
    '...KHHHHK...',
    '..KHHHHHHK..',
    '..KHHSSSSK..',
    '..KHSSSKSK..',
    '..KSSSSSSK..',
    '...KSSSSSK..',
    '....KSSK....',
    '..KKRRRRKK..',
    '.KRRRRRRRRK.',
    'KRRKRRRRKRRK',
    'KRRKRRRRKRRK',
    'KSKKRRRRKKSK',
    '.K.KRRRRK.K.',
    '...KBBBBK...',
    '...KBBBBK...');
  LEGA: ARRAY[0..7] OF STRING[SPW] = (
    '...KBKKBK...',
    '...KBKKBK...',
    '...KBKKBK...',
    '...KBKKBK...',
    '...KBKKBK...',
    '..KDDKKDDK..',
    '..KDDKKDDK..',
    '..KKKKKKKK..');
  LEGB: ARRAY[0..7] OF STRING[SPW] = (
    '...KBBBBK...',
    '..KBBKKBBK..',
    '..KBK..KBK..',
    '.KBK....KBK.',
    '.KBK....KBK.',
    'KDDK....KDDK',
    'KDDK....KDDK',
    'KKKK....KKKK');

TYPE
  TBg = ARRAY[0..CEG_DRAW_H - 1] OF TCegRow;
  TFrm = ARRAY[0..SH - 1] OF TCegRow;

VAR
  Bg, Ap  : ^TBg;
  Spr     : ARRAY[0..3, 0..SH - 1, 0..SW - 1] OF Byte;
  Frm     : ^TFrm;
  FL, FR1, FR2 : ^TFrm;   { edge repair per sprite row and x }
  FX0, FX1 : Integer;
  SprX, OldX, Dir, Step : Integer;
  WalkB, FixOn, Paused, DoDump, First, DoCheck, DoBench, DoSpan : Boolean;
  Ch      : Char;
  Arg     : STRING;
  I       : Integer;
  Bytes   : LongInt;
  FpsStr, BytesStr : STRING[12];
  {$IFDEF HARDWARE}
  Ticks   : LongInt ABSOLUTE $0040:$006C;
  T0, F0  : LongInt;
  FontSeg, FontOfs : Word;
  {$ELSE}
  GraphDriver, GraphMode : Integer;
  {$ENDIF}

{ ===============================================================
  Palette (8-bit, CEG must be on)
  =============================================================== }
PROCEDURE Seg2(A, B : Integer; R0, G0, B0, R1, G1, B1 : Integer);
VAR
  J : Integer;
  F : TFloat;
BEGIN
  for J := A to B do
  begin
    F := (J - A) / (B - A);
    CegSetPal8(CEG_FIRST_RAMP + J, Round(R0 + F * (R1 - R0)),
               Round(G0 + F * (G1 - G0)), Round(B0 + F * (B1 - B0)));
  end;
  CegSetStop(A);
  CegSetStop(B);
END;

PROCEDURE LoadPalette;
BEGIN
  Seg2(R_SKY, 22, 15, 30, 110, 90, 150, 225);
  Seg2(22, 44, 90, 150, 225, 250, 205, 160);
  Seg2(R_MNT, 74, 45, 45, 95, 165, 160, 200);
  Seg2(R_HIL, 114, 20, 60, 25, 120, 200, 75);
  Seg2(R_GND, 154, 75, 48, 25, 215, 175, 115);
  Seg2(R_SUN, 174, 255, 170, 50, 255, 252, 225);
  CegBuildStops;
  { sprite colours: solids 225..230 }
  CegSetPal8(225,  20,  20,  20);     { K outline }
  CegSetPal8(226, 240, 190, 150);     { S skin }
  CegSetPal8(227, 110,  60,  20);     { H hair }
  CegSetPal8(228, 205,  30,  40);     { R shirt }
  CegSetPal8(229,  40,  60, 165);     { B trousers }
  CegSetPal8(230,  70,  45,  30);     { D shoes }
END;

{ ===============================================================
  Background
  =============================================================== }
FUNCTION Clamp01(V : TFloat) : TFloat;
BEGIN
  if V < 0.0 then V := 0.0;
  if V > 1.0 then V := 1.0;
  Clamp01 := V;
END;

FUNCTION MountY(X : TFloat) : TFloat;
BEGIN
  MountY := 92.0 - 16.0 * Sin(X * 0.029 + 1.0) - 9.0 * Sin(X * 0.071 + 0.3)
            - 4.0 * Sin(X * 0.17);
END;

FUNCTION HillY(X : TFloat) : TFloat;
BEGIN
  HillY := 128.0 - 10.0 * Sin(X * 0.018 + 2.0) - 6.0 * Sin(X * 0.047 + 0.7);
END;

PROCEDURE RenderBackground;
VAR
  X, Y : Integer;
  Ym, Yh, Sh, D, DX, DY : TFloat;
  MY, HY, MS : ARRAY[0..CEG_SCR_W - 1] OF TFloat;
  Pos : TPosRow;
BEGIN
  for X := 0 to CEG_SCR_W - 1 do
  begin
    MY[X] := MountY(X);
    HY[X] := HillY(X);
    MS[X] := (MountY(X - 1.0) - MountY(X + 1.0)) * 0.5;   { > 0: faces the sun }
  end;
  for Y := 0 to CEG_DRAW_H - 1 do
  begin
    for X := 0 to CEG_SCR_W - 1 do
    begin
      Ym := MY[X];  Yh := HY[X];
      if Y < Ym then
      begin
        DX := X - 250.0;  DY := Y - 40.0;
        D := Sqrt(DX * DX + DY * DY);
        if D < 16.0 then
          Pos[X] := R_SUN + (1.0 - D / 16.0) * 19.0
        else
          Pos[X] := R_SKY + Clamp01(Y / 100.0) * 44.0;
      end
      else if Y < Yh then
      begin
        Sh := 0.5 + 1.2 * MS[X] - 0.35 * (Y - Ym) / (Yh - Ym + 1.0);
        Pos[X] := R_MNT + Clamp01(Sh) * 29.0;
      end
      else if Y < GROUND_Y then
      begin
        Sh := 0.95 - (Y - Yh) / 28.0 + 0.04 * Sin(X * 0.31 + Y * 0.23);
        if Sh < 0.12 then Sh := 0.12;
        Pos[X] := R_HIL + Clamp01(Sh) * 39.0;
      end
      else
      begin
        Sh := 0.9 - 0.55 * (Y - GROUND_Y) / (CEG_DRAW_H - GROUND_Y)
              + 0.05 * Sin(X * 0.09 + Y * 0.5);
        Pos[X] := R_GND + Clamp01(Sh) * 39.0;
      end;
    end;
    CegEncodeRowTo(Pos, Bg^[Y]);
    CegPutRow(Y, Bg^[Y]);
  end;
END;

{ ===============================================================
  Sprite and repair
  =============================================================== }
FUNCTION SprPix(Sy, Sx : Integer) : Byte;
{ sprite pixel (unscaled row Sy, column Sx) after facing; 0 = clear }
VAR
  C : Char;
BEGIN
  if Dir < 0 then Sx := SPW - 1 - Sx;
  if Sy < 16 then
    C := TOP[Sy][Sx + 1]
  else if WalkB then
    C := LEGB[Sy - 16][Sx + 1]
  else
    C := LEGA[Sy - 16][Sx + 1];
  case C of
    'K': SprPix := 225;
    'S': SprPix := 226;
    'H': SprPix := 227;
    'R': SprPix := 228;
    'B': SprPix := 229;
    'D': SprPix := 230;
  else
    SprPix := 0;
  end;
END;

PROCEDURE FindPair(VAR B : TCegRow; X : Integer; VAR P, Q : Byte);
{ X is a blend code: walk left to the run's [P][Q] }
BEGIN
  while CegIsCode(B[X]) do Dec(X);
  Q := B[X];
  P := B[X - 1];
END;

PROCEDURE BuildTables;
{ Precomputed once, so a frame is plain byte copying (the first
  version called a function per sprite pixel and searched each run
  in floating point: 10 fps on the 386, and the drawing ran into the
  visible scan, which made the sprite flicker).
  Spr: the 4 sprite frames (legs A/B x facing), scaled.
  Ap:  for every background pixel the solid entry nearest to what it
       shows (codes: P + (Q - P) * share; a hidden Q: its P). }
VAR
  F, Y, X, V, S1, S2 : Integer;
  Pp, Qq : Byte;
  SvDir : Integer;
  SvB : Boolean;
BEGIN
  SvDir := Dir;  SvB := WalkB;
  for F := 0 to 3 do
  begin
    WalkB := Odd(F);
    if F >= 2 then Dir := -1 else Dir := 1;
    for Y := 0 to SH - 1 do
      for X := 0 to SW - 1 do
        Spr[F, Y, X] := SprPix(Y DIV SCL, X DIV SCL);
  end;
  Dir := SvDir;  WalkB := SvB;
  for Y := 0 to CEG_DRAW_H - 1 do
  begin
    S1 := 0;  S2 := 0;
    for X := 0 to CEG_SCR_W - 1 do
    begin
      V := Bg^[Y][X];
      if CegIsCode(V) then
        Ap^[Y][X] := (S2 * (V - 192) + S1 * (224 - V) + 16) DIV 32
      else
      begin
        if (X > 0) and (X < CEG_SCR_W - 1) and CegIsCode(Bg^[Y][X + 1]) then
          Ap^[Y][X] := Bg^[Y][X - 1]
        else
          Ap^[Y][X] := V;
        S2 := S1;  S1 := V;
      end;
    end;
  end;
  { edge repair, precomputed for every x on the sprite rows:
    FL[x]  what to write at x = SprX - 1
    FR1[x] what to write at x = SprX + SW, FR2[x] at x + 1
    (the plain background byte where nothing needs repairing) }
  for Y := 0 to SH - 1 do
  begin
    V := FEET_Y - SH + Y;
    FL^[Y] := Bg^[V];  FR1^[Y] := Bg^[V];
    Move(Bg^[V][1], FR2^[Y][0], CEG_SCR_W - 1);
    for X := 1 to CEG_SCR_W - 2 do
    begin
      if (not CegIsCode(Bg^[V][X])) and CegIsCode(Bg^[V][X + 1]) then
        FL^[Y][X] := Bg^[V][X - 1];
      if CegIsCode(Bg^[V][X]) then
      begin
        if CegIsCode(Bg^[V][X + 1]) then
        begin
          FindPair(Bg^[V], X, Pp, Qq);
          FR1^[Y][X] := Pp;
          FR2^[Y][X] := Qq;
        end
        else
          FR1^[Y][X] := Ap^[V][X];
      end
      else if CegIsCode(Bg^[V][X + 1]) then
      begin
        FR1^[Y][X] := Bg^[V][X - 1];
        FR2^[Y][X] := Bg^[V][X];
      end;
    end;
  end;
END;

PROCEDURE ComposeRow(Y : Integer; VAR Row : TCegRow);
VAR
  I, X, Sy, F : Integer;
  C, P, Q : Byte;
BEGIN
  Row := Bg^[Y];
  Sy := Y - (FEET_Y - SH);
  if (Sy < 0) or (Sy >= SH) then Exit;
  F := Ord(WalkB);
  if Dir < 0 then F := F + 2;
  for I := 0 to SW - 1 do
  begin
    X := SprX + I;
    C := Spr[F, Sy, I];
    if C <> 0 then
      Row[X] := C
    else if FixOn then
      Row[X] := Ap^[Y][X];
  end;
  if not FixOn then Exit;
  { left: a hidden Q would now show itself }
  X := SprX - 1;
  if (not CegIsCode(Bg^[Y][X])) and CegIsCode(Bg^[Y][X + 1]) then
    Row[X] := Bg^[Y][X - 1];
  { right: give the codes behind the sprite their pair again }
  X := SprX + SW;
  if CegIsCode(Bg^[Y][X]) then
  begin
    if CegIsCode(Bg^[Y][X + 1]) then
    begin
      FindPair(Bg^[Y], X, P, Q);
      Row[X] := P;
      Row[X + 1] := Q;
    end
    else
      Row[X] := Ap^[Y][X];
  end
  else if CegIsCode(Bg^[Y][X + 1]) then
  begin
    Row[X] := Bg^[Y][X - 1];
    Row[X + 1] := Bg^[Y][X];
  end;
END;

{$IFDEF HARDWARE}
PROCEDURE Overlay(VAR Src; VAR Dst; N : Integer); assembler;
{ copy the opaque (non-zero) sprite bytes over Dst }
asm
        push    ds
        mov     cx, N
        les     di, Dst
        lds     si, Src
        cld
@ov:    lodsb
        or      al, al
        jz      @ovs
        mov     es:[di], al
@ovs:   inc     di
        loop    @ov
        pop     ds
end;

PROCEDURE ComposeSpan(Y, X0, X1 : Integer; VAR Row : TCegRow);
{ only Row[X0..X1] is valid afterwards: background span, repaired
  background under the sprite, opaque sprite bytes (asm), then the
  three precomputed edge bytes }
VAR
  Sy, F : Integer;
BEGIN
  Move(Bg^[Y][X0], Row[X0], X1 - X0 + 1);
  Sy := Y - (FEET_Y - SH);
  if (Sy < 0) or (Sy >= SH) then Exit;
  F := Ord(WalkB);
  if Dir < 0 then F := F + 2;
  if FixOn then Move(Ap^[Y][SprX], Row[SprX], SW);
  Overlay(Spr[F, Sy, 0], Row[SprX], SW);
  if not FixOn then Exit;
  Row[SprX - 1] := FL^[Sy][SprX - 1];
  Row[SprX + SW] := FR1^[Sy][SprX + SW];
  Row[SprX + SW + 1] := FR2^[Sy][SprX + SW];
END;
{$ENDIF}

PROCEDURE PrepSprite;
{ compose all sprite rows into Frm before the retrace; BlitSprite then
  only copies them, so the copy finishes before the beam gets there }
VAR
  Y : Integer;
BEGIN
  FX0 := SprX;  FX1 := SprX;
  if not First then
  begin
    if OldX < FX0 then FX0 := OldX;
    if OldX > FX1 then FX1 := OldX;
  end;
  FX0 := FX0 - 2;
  FX1 := FX1 + SW + 2;
  if FX0 < 0 then FX0 := 0;
  if FX1 > CEG_SCR_W - 1 then FX1 := CEG_SCR_W - 1;
  for Y := 0 to SH - 1 do
  begin
    {$IFDEF HARDWARE}
    ComposeSpan(FEET_Y - SH + Y, FX0, FX1, Frm^[Y]);
    {$ELSE}
    ComposeRow(FEET_Y - SH + Y, Frm^[Y]);
    {$ENDIF}
  end;
  Bytes := LongInt(SH) * (FX1 - FX0 + 1);
  OldX := SprX;
  First := False;
END;

PROCEDURE BlitSprite;
VAR
  Y : Integer;
BEGIN
  for Y := 0 to SH - 1 do
    CegPutSpan(FEET_Y - SH + Y, Frm^[Y], FX0, FX1);
END;

PROCEDURE DrawSprite;
BEGIN
  PrepSprite;
  BlitSprite;
END;

{$IFDEF FRONTLINUX}
{ ===============================================================
  Repair check (preview only, arg T): for every sprite position,
  how far do the pixels outside the sprite box (and the 2 repair
  pixels) drift from the untouched background?
  =============================================================== }
PROCEDURE RepairCheck;
VAR
  Fx, X, Y, Big : Integer;
  Row : TCegRow;
  BR_, BG_, BB_, NR, NG, NB : TCegRow;
  D, Sum : Double;
  N : LongInt;
BEGIN
  for Fx := 0 to 1 do
  begin
    FixOn := Fx = 1;
    Sum := 0.0;  N := 0;  Big := 0;
    SprX := 8;
    while SprX <= CEG_SCR_W - SW - 8 do
    begin
      for Y := FEET_Y - SH to FEET_Y - 1 do
      begin
        ComposeRow(Y, Row);
        CegSimRow(Bg^[Y], BR_, BG_, BB_);
        CegSimRow(Row, NR, NG, NB);
        for X := 0 to CEG_SCR_W - 1 do
          if (X < SprX - 1) or (X > SprX + SW + 1) then
          begin
            D := (Abs(NR[X] - BR_[X]) + Abs(NG[X] - BG_[X]) +
                  Abs(NB[X] - BB_[X])) / 3.0;
            Sum := Sum + D;  Inc(N);
            if D > 8.0 then Inc(Big);
          end;
      end;
      Inc(SprX, 3);
    end;
    WriteLn('repair ', FixOn, ': mean drift ', Sum / N : 0 : 3,
            ', pixels off by more than 8: ', Big, ' of ', N);
  end;
END;
{$ENDIF}

{ ===============================================================
  Status line
  =============================================================== }
PROCEDURE Status(L1, L2 : STRING);
{$IFDEF HARDWARE}
{ redraws only the character cells that changed: a full redraw was
  ~5,000 ISA writes and cost frames every time the fps changed }
CONST
  Old1 : STRING = '';
  Old2 : STRING = '';
  Cleared : Boolean = False;
  PROCEDURE Txt(S : STRING; VAR Old : STRING; Y0 : Integer; Col : Byte);
  VAR
    C, Ry, Bt : Integer;
    Bits : Byte;
    N, O : Char;
    Cell : ARRAY[0..7] OF Byte;
  BEGIN
    for C := 1 to CEG_SCR_W DIV 8 do
    begin
      if C <= Length(S) then N := S[C] else N := ' ';
      if C <= Length(Old) then O := Old[C] else O := ' ';
      if N <> O then
        for Ry := 0 to 7 do
        begin
          Bits := Mem[FontSeg : FontOfs + Ord(N) * 8 + Ry];
          for Bt := 0 to 7 do
            if (Bits AND ($80 SHR Bt)) <> 0 then Cell[Bt] := Col
            else Cell[Bt] := 0;
          Move(Cell, Mem[$A000 : Word(Y0 + Ry) * CEG_SCR_W + (C - 1) * 8], 8);
        end;
    end;
    Old := S;
  END;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  if not Cleared then
  begin
    FillChar(Mem[$A000 : Word(CEG_DRAW_H) * CEG_SCR_W],
             (CEG_SCR_H - CEG_DRAW_H) * CEG_SCR_W, 0);
    Cleared := True;
  end;
  if Length(L1) > 40 then L1[0] := #40;
  if Length(L2) > 40 then L2[0] := #40;
  Txt(L1, Old1, CEG_DRAW_H, 15);
  Txt(L2, Old2, CEG_DRAW_H + 8, 7);
  {$ELSE}
  SetFillStyle(SolidFill, 0);
  Bar(0, CEG_DRAW_H, CEG_SCR_W - 1, CEG_SCR_H - 1);
  SetColor($FFFFFF);
  OutTextXY(0, CEG_DRAW_H, L1);
  SetColor($A8A8A8);
  OutTextXY(0, CEG_DRAW_H + 8, L2);
  {$ENDIF}
END;

PROCEDURE ShowStatus;
VAR S : STRING;
BEGIN
  Str(Bytes, BytesStr);
  if FixOn then S := 'repair ON ' else S := 'repair OFF';
  Status('WALKER v4 fps ' + FpsStr + '  ' + BytesStr + ' bytes/frame',
         S + '  F=repair Space Esc');
END;

PROCEDURE WaitRetrace;
BEGIN
  {$IFDEF HARDWARE}
  while (Port[$03DA] AND 8) <> 0 do ;
  while (Port[$03DA] AND 8) = 0 do ;
  {$ELSE}
  Delay(14);
  {$ENDIF}
END;


PROCEDURE SpanTest;
{ arg S: compose the sprite rows for many positions, both facings,
  both leg frames, repair on and off, and write the spans to
  WALKER.SPN.  HW uses ComposeSpan, the preview ComposeRow: the two
  files must be identical. }
VAR
  Fl : FILE;
  Y, X0, X1, K : Integer;
  Row : TCegRow;
BEGIN
  Assign(Fl, 'WALKER.SPN');  Rewrite(Fl, 1);
  for K := 0 to 7 do
  begin
    FixOn := (K AND 1) = 0;  WalkB := (K AND 2) <> 0;
    if (K AND 4) <> 0 then Dir := -1 else Dir := 1;
    SprX := 8;
    while SprX <= CEG_SCR_W - SW - 8 do
    begin
      X0 := SprX - 2;  X1 := SprX + SW + 2;
      for Y := FEET_Y - SH to FEET_Y - 1 do
      begin
        {$IFDEF HARDWARE}
        ComposeSpan(Y, X0, X1, Row);
        {$ELSE}
        ComposeRow(Y, Row);
        {$ENDIF}
        BlockWrite(Fl, Row[X0], X1 - X0 + 1);
      end;
      Inc(SprX, 7);
    end;
  end;
  Close(Fl);
  FixOn := True;  Dir := 1;  WalkB := False;
END;

{$IFDEF HARDWARE}
PROCEDURE Bench;
{ 500 frames without waiting for the retrace; ms per frame for the
  colour maths and for the VRAM writes, into WALKER.BEN }
VAR
  F : Text;
  N : Integer;
  T, Tc, Tp : LongInt;
BEGIN
  T := Ticks;  while Ticks = T do ;
  T := Ticks;
  for N := 1 to 500 do
  begin
    SprX := 20 + N MOD 200;  WalkB := Odd(N DIV 6);
    PrepSprite;
  end;
  Tc := Ticks - T;
  T := Ticks;  while Ticks = T do ;
  T := Ticks;
  for N := 1 to 500 do
  begin
    SprX := 20 + N MOD 200;  WalkB := Odd(N DIV 6);
    BlitSprite;
  end;
  Tp := Ticks - T;
  Assign(F, 'WALKER.BEN');  Rewrite(F);
  WriteLn(F, 'WALKER v4 bench, 500 frames, no retrace wait');
  WriteLn(F, 'compose ms/frame: ', Tc * 54.925 / 500 : 0 : 2);
  WriteLn(F, 'VRAM    ms/frame: ', Tp * 54.925 / 500 : 0 : 2);
  WriteLn(F, 'one frame at 70 Hz: 14.29 ms');
  Close(F);
END;
{$ENDIF}

{ ===============================================================
  Main
  =============================================================== }
{$IFDEF HARDWARE}
VAR
  Reg : Registers;
{$ENDIF}
BEGIN
  FixOn := True;  Paused := False;  DoDump := False;  DoCheck := False;  DoBench := False;  DoSpan := False;
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    if UpCase(Arg[1]) = 'D' then DoDump := True;
    if UpCase(Arg[1]) = 'T' then DoCheck := True;
    if UpCase(Arg[1]) = 'B' then DoBench := True;
    if UpCase(Arg[1]) = 'S' then DoSpan := True;
  end;
  New(Bg);
  New(Ap);
  New(Frm);
  New(FL);  New(FR1);  New(FR2);

{$IFDEF HARDWARE}
  SetVideoMode($13);
  Reg.AX := $1130;  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;  FontOfs := Reg.BP;
{$ELSE}
  WindowTitle := 'WALKER  CEG Mode 15  sprite over blend runs';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('WALKER: VESA 320x200 true-colour mode not available');
    Halt;
  end;
{$ENDIF}

  CegRastInit;
  SetCegMode(CEG_D + EDP_ON);
  LoadPalette;

  if DoDump then CegDumpStart('WALKER.VRM');
  RenderBackground;
  if DoDump then
  begin
    CegDumpStop;
    SetCegMode(NO_CEG);
    {$IFDEF HARDWARE}
    SetVideoMode($03);
    {$ELSE}
    CloseGraph;
    {$ENDIF}
    Halt;
  end;

  Dir := 1;  WalkB := False;
  BuildTables;
  {$IFDEF FRONTLINUX}
  if DoCheck then
  begin
    Dir := 1;  WalkB := False;
    RepairCheck;
    CloseGraph;
    Halt;
  end;
  {$ENDIF}
  SprX := 20;  OldX := 20;  Dir := 1;  Step := 0;  WalkB := False;
  First := True;
  if DoSpan then
  begin
    SpanTest;
    SetCegMode(NO_CEG);
    {$IFDEF HARDWARE}
    SetVideoMode($03);
    {$ELSE}
    CloseGraph;
    {$ENDIF}
    Halt;
  end;
  {$IFDEF HARDWARE}
  if DoBench then
  begin
    Bench;
    SetCegMode(NO_CEG);
    SetVideoMode($03);
    Halt;
  end;
  {$ENDIF}
  FpsStr := '--';
  DrawSprite;
  ShowStatus;
  {$IFDEF HARDWARE}
  T0 := Ticks;  F0 := 0;
  {$ENDIF}
  Ch := #0;
  repeat
    if not Paused then
    begin
      SprX := SprX + Dir;
      if (SprX > CEG_SCR_W - SW - 8) or (SprX < 8) then
      begin
        Dir := -Dir;
        SprX := SprX + 2 * Dir;
      end;
      Inc(Step);
      if Step >= 6 then
      begin
        Step := 0;
        WalkB := not WalkB;
      end;
    end;
    PrepSprite;
    WaitRetrace;
    BlitSprite;
    {$IFDEF HARDWARE}
    Inc(F0);
    if Ticks - T0 >= 36 then
    begin
      Str(F0 * 18.2 / (Ticks - T0) : 0 : 1, FpsStr);
      T0 := Ticks;  F0 := 0;
      ShowStatus;
    end;
    {$ENDIF}
    if KeyPressed then
    begin
      Ch := ReadKey;
      case UpCase(Ch) of
        'F': begin FixOn := not FixOn; ShowStatus; end;
        ' ': Paused := not Paused;
      end;
    end;
  until Ch = #27;

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
