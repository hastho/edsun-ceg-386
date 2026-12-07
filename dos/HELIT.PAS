{===================================================================
  HELIT.PAS -- helicopter sprite over CEG hardware scrolling

  Second step towards a heli-rescue port (after SCROLLT): the
  landscape scrolls in hardware (Mode X, start address + pel
  panning, left-edge fix), and a 24 x 12 helicopter flies over it.

  Sprite over CEG: every frame one buffer covers the union of the
  old and the new box.  It holds the background (which erases the
  old helicopter), the new helicopter on top, and two repairs:
    - a clear pixel inside the box takes the nearest solid of what
      the background showed there (a blend code is replaced by A
      or B of its run)
    - right of the box, if the background continues with blend
      codes, the run's [A][B] pair is written again
  The chip state for both is simulated from the start of the
  pixel's 32-px block: the landscape is encoded in 32-px blocks,
  so no run is longer and the lookup stays short.  The buffer is
  composed before the retrace and written after it.

  Keys:  arrows or W A S D fly (autopilot after 5 s without input)
         1 2 4 speed (px/frame, default 1)   F left-edge fix
         Space pause   Esc quit
  Args:  B  benchmark, writes HELIT.BEN
         V  500 frames (autopilot, speed 1), visible window from VRAM
            to HELIT.VRM (the preview writes its model: must match)
         N  left-edge fix off      R  re-render the landscape (else
            loaded from HELIT.LND, written on the first run)

  The helicopter follows heli-rescue's (GPL v2), redrawn for
  320x200.

  Hardware : 386DX-25 + IIT 3C87, WD90C00 + ADV7146 (Mode 15)
  Build    : tpc HELIT.PAS  /  fpc -Mtp -O2 HELIT.PAS
===================================================================}

PROGRAM HELIT;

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
  { ramp layout, positions relative to entry 16 (as WALKER) }
  R_SKY = 0;
  R_MNT = 45;
  R_HIL = 75;
  R_GND = 115;
  R_SUN = 155;

  GROUND_Y = 148;
  ROWS     = CEG_DRAW_H;        { 184 scrolling rows }
  LW       = 960;               { landscape period, px }
  NCH      = 3;                 { chunks of 320 }
  BPR      = 128;               { bytes per plane row }
  SCR_BASE = 2048;              { scrolling area start: 16 rows x 128 }
  OM       = 0.006544984694978736;   { 2 pi / LW, base angular frequency }
  RESET_AT = 150000;            { keep start addresses below 64K }
  BLK      = 32;                { encoder block, px }

  { helicopter, 24 x 12, facing right; . clear  K dark grey
    G grey  O olive  L light olive  D dark green  W window }
  HW_ = 24;  HH_ = 12;
  HELI_A : ARRAY[0..HH_ - 1] OF STRING[HW_] = (
    '..GGGGGGGGGGGGGGGGGGGG..',
    '............KK..........',
    '...........KKKK.........',
    '........OOOOOOOOOO......',
    'D......OOOOOOOOOOOWWW...',
    'DD...OOOOOOOOOOOOOWWWW..',
    'DDOOOOOOOOOOOOOOOOWWWWW.',
    'DDDOOOOOLLLLLLLLOOOOOOOO',
    'D......OOOOOOOOOOOOOOOO.',
    '.........OOOOOOOOOOOO...',
    '..........K.......K.....',
    '.......KKKKKKKKKKKKKKKK.');
  HELI_B : ARRAY[0..1] OF STRING[HW_] = (    { rotor frame 2, rows 0..1 }
    '.......KKKKKKKKKKKK.....',
    '............KK..........');

TYPE
  TBg = ARRAY[0..ROWS - 1] OF TCegRow;

VAR
  Land    : ARRAY[0..NCH - 1] OF ^TBg;
  MY, HiY, MS : ARRAY[0..LW - 1] OF TFloat;
  Cod     : ARRAY[0..255] OF Boolean;
  StA, StB, PrevB : ARRAY[0..ROWS - 1] OF Byte;
  PrevS   : ARRAY[0..ROWS - 1] OF Boolean;
  FixA, FixB : ARRAY[0..ROWS - 1] OF Byte;
  NeedFix : ARRAY[0..ROWS - 1] OF Boolean;
  S, Loaded, Track : LongInt;   { scroll pos, last column in VRAM, tracker }
  Speed   : Integer;
  Spr     : ARRAY[0..3, 0..HH_ - 1, 0..HW_ - 1] OF Byte;   { 0 = clear }
  HX, HY, OHX, OHY : Integer;      { screen position, new and old }
  OBX     : LongInt;               { old box, world column }
  Face, OFace, Rotor : Integer;
  SprOn, HaveOld, Auto : Boolean;
  Tick    : LongInt;
  { union of old and new box, composed before the retrace }
  Buf     : ARRAY[0..31, 0..63] OF Byte;
  U0      : LongInt;
  UW, V0, VH : Integer;
  FixOn, Paused, DoBench, DoVerify, Fresh, DoCheck : Boolean;
  Ch      : Char;
  Arg     : STRING;
  I       : Integer;
  FpsStr  : STRING[12];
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
END;

{ ===============================================================
  Landscape: WALKER's scene, every frequency a multiple of 2 pi/960
  =============================================================== }
FUNCTION Clamp01(V : TFloat) : TFloat;
BEGIN
  if V < 0.0 then V := 0.0;
  if V > 1.0 then V := 1.0;
  Clamp01 := V;
END;

FUNCTION MountY(X : TFloat) : TFloat;
BEGIN
  MountY := 92.0 - 16.0 * Sin(X * 4 * OM + 1.0) - 9.0 * Sin(X * 11 * OM + 0.3)
            - 4.0 * Sin(X * 26 * OM);
END;

FUNCTION HillY(X : TFloat) : TFloat;
BEGIN
  HillY := 128.0 - 10.0 * Sin(X * 3 * OM + 2.0) - 6.0 * Sin(X * 7 * OM + 0.7);
END;

PROCEDURE RenderLand;
VAR
  K, X, GX, Y : Integer;
  Ym, Yh, Sh, D, DX, DY : TFloat;
  Pos : TPosRow;
BEGIN
  for X := 0 to LW - 1 do
  begin
    MY[X] := MountY(X);
    HiY[X] := HillY(X);
    MS[X] := (MountY(X - 1.0) - MountY(X + 1.0)) * 0.5;
  end;
  for K := 0 to NCH - 1 do
    for Y := 0 to ROWS - 1 do
    begin
      for X := 0 to CEG_SCR_W - 1 do
      begin
        GX := K * CEG_SCR_W + X;
        Ym := MY[GX];  Yh := HiY[GX];
        if Y < Ym then
        begin
          DX := GX - 250.0;  DY := Y - 40.0;
          D := Sqrt(DX * DX + DY * DY);
          if D < 16.0 then
            Pos[X] := R_SUN + (1.0 - D / 16.0) * 19.0
          else
            Pos[X] := R_SKY + Clamp01(Y / 100.0) * 44.0;
        end
        else if Y < Yh then
        begin
          Sh := 0.5 + 1.2 * MS[GX] - 0.35 * (Y - Ym) / (Yh - Ym + 1.0);
          Pos[X] := R_MNT + Clamp01(Sh) * 29.0;
        end
        else if Y < GROUND_Y then
        begin
          Sh := 0.95 - (Y - Yh) / 28.0 + 0.04 * Sin(GX * 47 * OM + Y * 0.23);
          if Sh < 0.12 then Sh := 0.12;
          Pos[X] := R_HIL + Clamp01(Sh) * 39.0;
        end
        else
        begin
          Sh := 0.9 - 0.55 * (Y - GROUND_Y) / (ROWS - GROUND_Y)
                + 0.05 * Sin(GX * 14 * OM + Y * 0.5);
          Pos[X] := R_GND + Clamp01(Sh) * 39.0;
        end;
      end;
      { 32-px blocks: no run is longer than 32 px, so the sprite
        repair finds a run's pair within one block }
      for X := 0 to CEG_SCR_W DIV BLK - 1 do
        CegEncodeRange(Pos, Land[K]^[Y], X * BLK, X * BLK + BLK - 1);
    end;
END;

PROCEDURE GetLand(Fresh : Boolean);
{ the encoded landscape is cached in HELIT.LND: computing it takes
  ~43 s on the 386, loading it about a second.  Arg R re-renders. }
VAR
  F : FILE;
  K : Integer;
  Res : Word;
  Ok : Boolean;
BEGIN
  Ok := False;
  if not Fresh then
  begin
    Assign(F, 'HELIT.LND');
    {$I-} Reset(F, 1); {$I+}
    if IOResult = 0 then
    begin
      if FileSize(F) = LongInt(SizeOf(TBg)) * NCH then
      begin
        Ok := True;
        for K := 0 to NCH - 1 do
        begin
          BlockRead(F, Land[K]^, SizeOf(TBg), Res);
          if Res <> SizeOf(TBg) then Ok := False;
        end;
      end;
      Close(F);
    end;
  end;
  if not Ok then
  begin
    RenderLand;
    Assign(F, 'HELIT.LND');
    {$I-} Rewrite(F, 1); {$I+}
    if IOResult = 0 then
    begin
      for K := 0 to NCH - 1 do BlockWrite(F, Land[K]^, SizeOf(TBg));
      Close(F);
    end;
  end;
END;

FUNCTION Byt(Y : Integer; C : LongInt) : Byte;
VAR M : Integer;
BEGIN
  M := C MOD LW;
  Byt := Land[M DIV CEG_SCR_W]^[Y][M MOD CEG_SCR_W];
END;

TYPE
  PByte = ^Byte;

FUNCTION ColPtr(C : LongInt) : PByte;
{ column C, row 0; the next row is CEG_SCR_W bytes further }
VAR M : Integer;
BEGIN
  M := C MOD LW;
  ColPtr := @Land[M DIV CEG_SCR_W]^[0][M MOD CEG_SCR_W];
END;

{ ===============================================================
  Chip-state tracker and left-edge fix
  =============================================================== }
PROCEDURE TrackReset;
VAR Y : Integer;
BEGIN
  for Y := 0 to ROWS - 1 do
  begin
    StA[Y] := 0;  StB[Y] := 0;  PrevB[Y] := 0;  PrevS[Y] := False;
  end;
  Track := S - 1;
END;

PROCEDURE TrackTo(C : LongInt);
{ feed columns Track+1..C through the measured pair rules:
  solid after solid: A := left, B := self; solid after code: B := self }
VAR
  Y : Integer;
  V : Byte;
  P : PByte;
BEGIN
  while Track < C do
  begin
    Inc(Track);
    P := ColPtr(Track);
    for Y := 0 to ROWS - 1 do
    begin
      V := P^;
      {$IFDEF FPC} Inc(P, CEG_SCR_W); {$ELSE} Inc(Word(P), CEG_SCR_W); {$ENDIF}
      if Cod[V] then
        PrevS[Y] := False
      else
      begin
        if PrevS[Y] then StA[Y] := PrevB[Y];
        StB[Y] := V;
        PrevS[Y] := True;
        PrevB[Y] := V;
      end;
    end;
  end;
END;

PROCEDURE ComputeFix;
{ state after S+1 is what the chip would hold had it seen the row
  from its start; a row that starts with a code gets it as [A][B] }
VAR
  Y : Integer;
  P0, P1 : PByte;
BEGIN
  TrackTo(S + 1);
  P0 := ColPtr(S);  P1 := ColPtr(S + 1);
  for Y := 0 to ROWS - 1 do
  begin
    NeedFix[Y] := FixOn and (Cod[P0^] or Cod[P1^]);
    {$IFDEF FPC}
    Inc(P0, CEG_SCR_W);  Inc(P1, CEG_SCR_W);
    {$ELSE}
    Inc(Word(P0), CEG_SCR_W);  Inc(Word(P1), CEG_SCR_W);
    {$ENDIF}
  end;
  Move(StA, FixA, ROWS);
  Move(StB, FixB, ROWS);
END;

PROCEDURE VisibleRow(Y : Integer; VAR Row : TCegRow);
{ the model of what VRAM holds in the visible window }
VAR X : Integer;
BEGIN
  for X := 0 to CEG_SCR_W - 1 do Row[X] := Byt(Y, S + X);
  if NeedFix[Y] then
  begin
    Row[0] := FixA[Y];
    Row[1] := FixB[Y];
  end;
END;

{ ===============================================================
  VGA Mode X
  =============================================================== }
{$IFDEF HARDWARE}
PROCEDURE ModeX;
VAR V : Byte;
BEGIN
  PortW[$3C4] := $0604;              { chain-4 off, odd/even off }
  PortW[$3D4] := $0014;              { underline: dword mode off }
  PortW[$3D4] := $E317;              { mode control: byte mode }
  Port[$3D4] := $11;                 { unprotect CRTC 0..7 }
  V := Port[$3D5];  Port[$3D5] := V AND $7F;
  PortW[$3D4] := (BPR DIV 2) SHL 8 + $13;   { offset }
  { split screen: line compare 367 (scanline 2 x 184 - 1) }
  PortW[$3D4] := $6F18;
  Port[$3D4] := $07;  V := Port[$3D5];  Port[$3D5] := V OR $10;     { bit 8 }
  Port[$3D4] := $09;  V := Port[$3D5];  Port[$3D5] := V AND $BF;    { bit 9 }
  { pel panning applies to the upper part only }
  V := Port[$3DA];  Port[$3C0] := $30;  V := Port[$3C1];
  V := V OR $20;
  I := Port[$3DA];  Port[$3C0] := $30;  Port[$3C0] := V;
  { clear all four planes }
  PortW[$3C4] := $0F02;
  FillChar(Mem[$A000 : 0], $FFFF, 0);
  Mem[$A000 : $FFFF] := 0;
END;

PROCEDURE SetStart;
{ start address takes effect at the next frame: write it during the
  display period; pel panning is written in the retrace }
VAR A : Word;
BEGIN
  A := SCR_BASE + Word(S SHR 2);
  PortW[$3D4] := (A AND $FF00) + $0C;
  PortW[$3D4] := (A SHL 8) + $0D;
END;

PROCEDURE SetPan;
VAR V : Byte;
BEGIN
  V := Port[$3DA];
  Port[$3C0] := $33;
  Port[$3C0] := (S AND 3) * 2;
END;

PROCEDURE CopyCol(Src : PByte; Off : Word); assembler;
{ ROWS bytes, source stride CEG_SCR_W, VRAM stride BPR }
asm
        push    ds
        lds     si, Src
        mov     ax, $A000
        mov     es, ax
        mov     di, Off
        mov     cx, ROWS
@@1:    mov     al, [si]
        mov     es:[di], al
        add     si, CEG_SCR_W
        add     di, BPR
        loop    @@1
        pop     ds
end;

PROCEDURE PutColumn(C : LongInt);
BEGIN
  PortW[$3C4] := (1 SHL (C AND 3)) SHL 8 + $02;
  CopyCol(ColPtr(C), SCR_BASE + Word(C SHR 2));
END;

PROCEDURE PutFix;
VAR
  Y : Integer;
  Off : Word;
BEGIN
  PortW[$3C4] := (1 SHL (S AND 3)) SHL 8 + $02;
  Off := SCR_BASE + Word(S SHR 2);
  for Y := 0 to ROWS - 1 do
  begin
    if NeedFix[Y] then Mem[$A000 : Off] := FixA[Y];
    Inc(Off, BPR);
  end;
  PortW[$3C4] := (1 SHL ((S + 1) AND 3)) SHL 8 + $02;
  Off := SCR_BASE + Word((S + 1) SHR 2);
  for Y := 0 to ROWS - 1 do
  begin
    if NeedFix[Y] then Mem[$A000 : Off] := FixB[Y];
    Inc(Off, BPR);
  end;
END;
{$ENDIF}

PROCEDURE StreamTo(C : LongInt);
BEGIN
  while Loaded < C do
  begin
    Inc(Loaded);
    {$IFDEF HARDWARE}
    PutColumn(Loaded);
    {$ENDIF}
  end;
END;

PROCEDURE FullLoad;
{ at start and at the wrap point: fill the window from scratch }
BEGIN
  Loaded := S - 1;
  StreamTo(S + CEG_SCR_W + 3);
  TrackReset;
  ComputeFix;
  {$IFDEF HARDWARE}
  PutFix;
  {$ENDIF}
END;

{ ===============================================================
  Helicopter sprite
  =============================================================== }
PROCEDURE BuildSprite;
VAR
  F, Y, X, SX : Integer;
  Ch : Char;
  V : Byte;
BEGIN
  CegSetPal8(225,  55,  55,  60);     { K dark grey }
  CegSetPal8(226, 145, 145, 150);     { G grey }
  CegSetPal8(227, 100, 130,  40);     { O olive }
  CegSetPal8(228, 150, 180,  70);     { L light olive }
  CegSetPal8(229,  20, 110,  20);     { D dark green }
  CegSetPal8(230, 120, 195, 255);     { W window }
  for F := 0 to 3 do
    for Y := 0 to HH_ - 1 do
      for X := 0 to HW_ - 1 do
      begin
        if (F AND 1 = 1) and (Y < 2) then Ch := HELI_B[Y][X + 1]
        else Ch := HELI_A[Y][X + 1];
        case Ch of
          'K': V := 225;
          'G': V := 226;
          'O': V := 227;
          'L': V := 228;
          'D': V := 229;
          'W': V := 230;
        else
          V := 0;
        end;
        if F >= 2 then SX := HW_ - 1 - X else SX := X;    { facing left }
        Spr[F, Y, SX] := V;
      end;
END;

FUNCTION LB(Y, M : Integer) : Byte;
{ landscape byte, M in 0..2*LW-1 }
BEGIN
  if M >= LW then Dec(M, LW);
  LB := Land[M DIV CEG_SCR_W]^[Y][M MOD CEG_SCR_W];
END;

TYPE
  TSeg = ARRAY[0..127] OF Byte;

VAR
  RowB : TSeg;      { global: the asm loop addresses it through DS }

{$IFDEF HARDWARE}
PROCEDURE SimRow(SBi, BoxOfs : Word; Pre : Integer); assembler;
{ chip state from RowB[SBi]: Pre bytes before the box (state only),
  HW_ box bytes (a 0 in Buf = clear: write the nearest solid), then
  2 bytes right of the box (rewrite the pair if a code is among
  them).  bl = A, bh = B, dl = previous byte, dh = previous solid }
asm
        cld
        mov     si, OFFSET RowB
        add     si, SBi
        xor     bx, bx
        xor     dx, dx
        mov     cx, Pre
        jcxz    @@p2
@@l1:   lodsb
        mov     ah, al
        sub     ah, 192
        cmp     ah, 32
        jb      @@c1
        or      dh, dh
        jz      @@n1
        mov     bl, dl
@@n1:   mov     bh, al
        mov     dl, al
        mov     dh, 1
        loop    @@l1
        jmp     @@p2
@@c1:   xor     dh, dh
        loop    @@l1
@@p2:   mov     di, BoxOfs
        mov     cx, HW_
@@l2:   lodsb
        mov     ah, al
        sub     ah, 192
        cmp     ah, 32
        jb      @@c2
        or      dh, dh
        jz      @@s2
        mov     bl, dl
@@s2:   mov     bh, al
        mov     dl, al
        mov     dh, 1
        jmp     @@w2
@@c2:   xor     dh, dh
        cmp     ah, 16
        jb      @@b2
        mov     al, bl
        jmp     @@w2
@@b2:   mov     al, bh
@@w2:   cmp     byte ptr [di], 0
        jne     @@k2
        mov     [di], al
@@k2:   inc     di
        loop    @@l2
        xor     cl, cl
        mov     ch, 2
@@l3:   lodsb
        mov     ah, al
        sub     ah, 192
        cmp     ah, 32
        jb      @@c3
        or      dh, dh
        jz      @@s3
        mov     bl, dl
@@s3:   mov     bh, al
        mov     dl, al
        mov     dh, 1
        jmp     @@e3
@@c3:   xor     dh, dh
        mov     cl, 1
@@e3:   dec     ch
        jnz     @@l3
        or      cl, cl
        jz      @@done
        mov     [di], bl
        mov     [di + 1], bh
@@done:
end;
{$ENDIF}

PROCEDURE GetSeg(Y, M, N : Integer; VAR Dst : TSeg);
{ N landscape bytes of row Y from index M (0..LW-1), wrapping }
VAR
  P, L, X : Integer;
BEGIN
  P := 0;
  while N > 0 do
  begin
    X := M MOD CEG_SCR_W;
    L := CEG_SCR_W - X;
    if L > N then L := N;
    Move(Land[M DIV CEG_SCR_W]^[Y][X], Dst[P], L);
    Inc(P, L);  Dec(N, L);  Inc(M, L);
    if M >= LW then M := 0;
  end;
END;

PROCEDURE ComposeSprite;
{ Buf := background over the union of the old and the new box, the
  new sprite on top.  Inside the box a clear pixel gets the nearest
  solid of what the background showed; right of the box the run's
  pair is written again when blend codes follow.  The chip state is
  simulated from the start of the 32-px block.  Each row's bytes are
  copied once into Seg (world columns R0..U1). }
VAR
  NBX, U1, SB, R0 : LongInt;
  V1, R, Y, K, F, SY, Len, M0, Off, BX, SBi, BE : Integer;
  V, A, B, PrevV : Byte;
  PrevS : Boolean;
BEGIN
  NBX := S + HX;
  if HaveOld then
  begin
    if OBX < NBX then U0 := OBX else U0 := NBX;
    if OBX > NBX then U1 := OBX else U1 := NBX;
    if OHY < HY then V0 := OHY else V0 := HY;
    if OHY > HY then V1 := OHY else V1 := HY;
  end
  else
  begin
    U0 := NBX;  U1 := NBX;  V0 := HY;  V1 := HY;
  end;
  U1 := U1 + HW_ + 1;
  V1 := V1 + HH_ - 1;
  UW := U1 - U0 + 1;
  VH := V1 - V0 + 1;
  SB := NBX - (NBX MOD LW) MOD BLK;       { block start of the box }
  if SB < U0 then R0 := SB else R0 := U0;
  Len := U1 - R0 + 1;
  M0 := R0 MOD LW;
  Off := U0 - R0;
  BX := NBX - R0;
  SBi := SB - R0;
  BE := BX + HW_;                         { first column right of the box }
  F := Face * 2 + Rotor;
  for R := 0 to VH - 1 do
  begin
    Y := V0 + R;
    GetSeg(Y, M0, Len, RowB);
    Move(RowB[Off], Buf[R, 0], UW);
    if SprOn and (Y >= HY) and (Y < HY + HH_) then
    begin
      SY := Y - HY;
      { the sprite row over the box: 0 = clear, filled in below }
      Move(Spr[F, SY, 0], Buf[R, BX - Off], HW_);
      {$IFDEF HARDWARE}
      SimRow(SBi, Ofs(Buf[R, BX - Off]), BX - SBi);
      {$ELSE}
      A := 0;  B := 0;  PrevV := 0;  PrevS := False;
      for K := SBi to BE + 1 do
      begin
        V := RowB[K];
        if Cod[V] then
          PrevS := False
        else
        begin
          if PrevS then A := PrevV;
          B := V;
          PrevS := True;
          PrevV := V;
        end;
        if (K >= BX) and (K < BE) and (Buf[R, K - Off] = 0) then
        begin
          if Cod[V] then
          begin
            if V < 208 then Buf[R, K - Off] := B
            else Buf[R, K - Off] := A;
          end
          else
            Buf[R, K - Off] := V;
        end;
      end;
      if Cod[RowB[BE]] or Cod[RowB[BE + 1]] then
      begin
        Buf[R, BE - Off] := A;
        Buf[R, BE + 1 - Off] := B;
      end;
      {$ENDIF}
    end;
  end;
  OBX := NBX;  OHY := HY;
  HaveOld := SprOn;
END;

{$IFDEF HARDWARE}
PROCEDURE BlitBuf;
{ row by row (4 plane switches per row), so the top rows are done
  first while the beam comes down }
VAR
  P, I0, I, R : Integer;
  Off : Word;
BEGIN
  for R := 0 to VH - 1 do
    for P := 0 to 3 do
    begin
      I0 := (P - Integer(U0 AND 3)) AND 3;
      if I0 < UW then
      begin
        PortW[$3C4] := (1 SHL P) SHL 8 + $02;
        Off := SCR_BASE + Word((U0 + I0) SHR 2) + Word(V0 + R) * BPR;
        I := I0;
        while I < UW do
        begin
          Mem[$A000 : Off] := Buf[R, I];
          Inc(Off);
          Inc(I, 4);
        end;
      end;
    end;
END;
{$ENDIF}

PROCEDURE PatchBuf;
{ where the buffer covers the first two visible columns (old box at
  high speed), the left-edge pair wins: it is written before the
  buffer now }
VAR R, Y : Integer;
BEGIN
  for R := 0 to VH - 1 do
  begin
    Y := V0 + R;
    if NeedFix[Y] then
    begin
      if (S >= U0) and (S < U0 + UW) then Buf[R, S - U0] := FixA[Y];
      if (S + 1 >= U0) and (S + 1 < U0 + UW) then Buf[R, S + 1 - U0] := FixB[Y];
    end;
  end;
END;

PROCEDURE ModelRow(Y : Integer; VAR Row : TCegRow);
{ what VRAM holds: background, sprite buffer, then the left fix }
VAR
  I : Integer;
  C : LongInt;
BEGIN
  VisibleRow(Y, Row);
  if (Y >= V0) and (Y < V0 + VH) then
    for I := 0 to UW - 1 do
    begin
      C := U0 + I;
      if (C >= S) and (C < S + CEG_SCR_W) then
        Row[C - S] := Buf[Y - V0, I];
    end;
  if NeedFix[Y] then
  begin
    Row[0] := FixA[Y];
    Row[1] := FixB[Y];
  end;
END;

{ ===============================================================
  Keyboard: key state from INT 9 (no BIOS repeat delay)
  =============================================================== }
CONST
  SC_ESC = $01;  SC_1 = $02;  SC_2 = $03;  SC_4 = $05;
  SC_W = $11;  SC_A = $1E;  SC_S = $1F;  SC_D = $20;  SC_F = $21;
  SC_SPACE = $39;
  SC_UP = $48;  SC_LEFT = $4B;  SC_RIGHT = $4D;  SC_DOWN = $50;

VAR
  KeyDown, WasDown : ARRAY[0..127] OF Boolean;
  IdleT   : Integer;
  {$IFDEF HARDWARE}
  OldInt9, OldExit : Pointer;
  {$ELSE}
  Hold    : ARRAY[0..127] OF Integer;
  {$ENDIF}

{$IFDEF HARDWARE}
{$F+}
PROCEDURE KbdInt; INTERRUPT;
VAR B : Byte;
BEGIN
  B := Port[$60];
  KeyDown[B AND $7F] := (B AND $80) = 0;
  Port[$20] := $20;
END;

PROCEDURE KbdExit;
BEGIN
  SetIntVec($09, OldInt9);
  ExitProc := OldExit;
END;
{$F-}
{$ENDIF}

PROCEDURE KbdInstall;
BEGIN
  FillChar(KeyDown, SizeOf(KeyDown), 0);
  FillChar(WasDown, SizeOf(WasDown), 0);
  {$IFDEF HARDWARE}
  GetIntVec($09, OldInt9);
  OldExit := ExitProc;
  ExitProc := @KbdExit;
  SetIntVec($09, @KbdInt);
  {$ELSE}
  FillChar(Hold, SizeOf(Hold), 0);
  {$ENDIF}
END;

PROCEDURE KbdPoll;
{ preview: key presses hold a key down for a few frames }
{$IFDEF FRONTLINUX}
VAR
  C : Char;
  K : Integer;
{$ENDIF}
BEGIN
  {$IFDEF FRONTLINUX}
  for K := 0 to 127 do
    if Hold[K] > 0 then Dec(Hold[K]);
  while KeyPressed do
  begin
    C := ReadKey;
    K := 0;
    if C = #0 then
    begin
      C := ReadKey;
      case C of
        'H': K := SC_UP;
        'K': K := SC_LEFT;
        'M': K := SC_RIGHT;
        'P': K := SC_DOWN;
      end;
    end
    else
      case UpCase(C) of
        #27: K := SC_ESC;
        '1': K := SC_1;
        '2': K := SC_2;
        '4': K := SC_4;
        'W': K := SC_W;
        'A': K := SC_A;
        'S': K := SC_S;
        'D': K := SC_D;
        'F': K := SC_F;
        ' ': K := SC_SPACE;
      end;
    if K <> 0 then
    begin
      if Hold[K] = 0 then Hold[K] := 2 else Hold[K] := 12;
    end;
  end;
  for K := 0 to 127 do KeyDown[K] := Hold[K] > 0;
  {$ENDIF}
END;

FUNCTION Hit(K : Integer) : Boolean;
BEGIN
  Hit := KeyDown[K] and not WasDown[K];
END;

{ ===============================================================
  Status (split screen, VRAM address 0, planar)
  =============================================================== }
PROCEDURE Status(L1, L2 : STRING);
{$IFDEF HARDWARE}
CONST
  Old1 : STRING = '';
  Old2 : STRING = '';
  PROCEDURE Txt(S : STRING; VAR Old : STRING; Y0 : Integer; Col : Byte);
  VAR
    C, Ry, Bt, Pl : Integer;
    Bits : Byte;
    N, O : Char;
  BEGIN
    for C := 1 to CEG_SCR_W DIV 8 do
    begin
      if C <= Length(S) then N := S[C] else N := ' ';
      if C <= Length(Old) then O := Old[C] else O := ' ';
      if N <> O then
        for Pl := 0 to 3 do
        begin
          PortW[$3C4] := (1 SHL Pl) SHL 8 + $02;
          for Ry := 0 to 7 do
          begin
            Bits := Mem[FontSeg : FontOfs + Ord(N) * 8 + Ry];
            Bt := Pl;
            while Bt < 8 do
            begin
              if (Bits AND ($80 SHR Bt)) <> 0 then
                Mem[$A000 : (Y0 + Ry) * BPR + ((C - 1) * 8 + Bt) SHR 2] := Col
              else
                Mem[$A000 : (Y0 + Ry) * BPR + ((C - 1) * 8 + Bt) SHR 2] := 0;
              Inc(Bt, 4);
            end;
          end;
        end;
    end;
    Old := S;
  END;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  if Length(L1) > 40 then L1[0] := #40;
  if Length(L2) > 40 then L2[0] := #40;
  Txt(L1, Old1, 0, 15);
  Txt(L2, Old2, 8, 7);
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
VAR T, U, M : STRING;
BEGIN
  Str(Speed, U);
  if FixOn then T := 'fix ON ' else T := 'fix OFF';
  if Auto then M := 'auto  ' else M := 'manual';
  Status('HELIT v3 fps ' + FpsStr + ' speed ' + U + ' ' + T + ' ' + M,
         'arrows/WASD fly 1 2 4 speed F fix Esc');
END;

{ ===============================================================
  Frame
  =============================================================== }
PROCEDURE WaitDisplay;
BEGIN
  {$IFDEF HARDWARE}
  while (Port[$03DA] AND 8) <> 0 do ;
  {$ENDIF}
END;

PROCEDURE WaitRetrace;
BEGIN
  {$IFDEF HARDWARE}
  while (Port[$03DA] AND 8) = 0 do ;
  {$ELSE}
  Delay(14);
  {$ENDIF}
END;

PROCEDURE MoveHeli;
{ manual: 2 px per frame (heli-rescue: 5 px at 800x600); without
  input for 5 s the autopilot takes over }
VAR VX, VY : Integer;
BEGIN
  Inc(Tick);
  Rotor := (Tick SHR 1) AND 1;
  VX := 0;  VY := 0;
  if KeyDown[SC_LEFT] or KeyDown[SC_A] then VX := -2;
  if KeyDown[SC_RIGHT] or KeyDown[SC_D] then VX := 2;
  if KeyDown[SC_UP] or KeyDown[SC_W] then VY := -2;
  if KeyDown[SC_DOWN] or KeyDown[SC_S] then VY := 2;
  if (VX <> 0) or (VY <> 0) then
  begin
    Auto := False;
    IdleT := 0;
  end
  else if not Auto then
  begin
    Inc(IdleT);
    if IdleT > 350 then Auto := True;
  end;
  if Auto then
  begin
    VX := 100 + Round(50.0 * Sin(Tick * 0.011)) - HX;
    VY := 60 + Round(28.0 * Sin(Tick * 0.017)) - HY;
    if VX > 2 then VX := 2;
    if VX < -2 then VX := -2;
    if VY > 2 then VY := 2;
    if VY < -2 then VY := -2;
  end;
  HX := HX + VX;
  HY := HY + VY;
  if HX < 4 then HX := 4;
  if HX > CEG_SCR_W - HW_ - 6 then HX := CEG_SCR_W - HW_ - 6;
  if HY < 6 then HY := 6;
  if HY > GROUND_Y - HH_ - 2 then HY := GROUND_Y - HH_ - 2;
  { facing follows the movement over the ground }
  if VX + Speed < 0 then Face := 1
  else if VX + Speed > 0 then Face := 0;
END;

{$IFDEF FRONTLINUX}
PROCEDURE DrawPreview;
VAR
  Y : Integer;
  Row : TCegRow;
BEGIN
  for Y := 0 to ROWS - 1 do
  begin
    ModelRow(Y, Row);
    CegPutRow(Y, Row);
  end;
END;
{$ENDIF}

PROCEDURE Advance(Sync : Boolean);
BEGIN
  MoveHeli;
  S := S + Speed;
  if S >= RESET_AT then
  begin
    S := S MOD LW;
    FullLoad;
    HaveOld := False;
  end;
  StreamTo(S + CEG_SCR_W + 3);
  ComputeFix;
  if SprOn or HaveOld then
  begin
    ComposeSprite;
    PatchBuf;
  end
  else
  begin
    UW := 0;  VH := 0;
  end;
  {$IFDEF HARDWARE}
  { the left-edge pair goes in during the display: the old frame then
    shows two solids with the new pair's colours, which is harmless.
    After it, the retrace holds only pel panning and the helicopter
    (1.8 ms on the 386: longer than the blank, so the fix used to
    reach the top rows too late) }
  if Sync then WaitDisplay;
  SetStart;
  PutFix;
  if Sync then WaitRetrace;
  SetPan;
  if VH > 0 then BlitBuf;
  {$ELSE}
  if Sync then
  begin
    DrawPreview;
    WaitRetrace;
  end;
  {$ENDIF}
END;

{$IFDEF FRONTLINUX}
PROCEDURE RepairCheck;
{ preview arg T: 3000 frames at speeds 1, 2, 4 with both facings;
  every pixel outside the helicopter box must show the colour the
  plain background shows (the pixel left of the box may show its
  hidden Q, counted apart) }
VAR
  N, Y, X, BX0, D, Bad, BadL, BadR, MaxD, MaxO : LongInt;
  Row, Bg, R1, G1, B1, R2, G2, B2 : TCegRow;
BEGIN
  Bad := 0;  BadL := 0;  BadR := 0;  MaxD := 0;  MaxO := 0;
  for N := 1 to 3000 do
  begin
    Speed := 1 + Ord(N > 1000) + 2 * Ord(N > 2000);
    Advance(False);
    if (N DIV 37) AND 1 = 1 then
    begin
      Face := 1;              { exercise the mirrored sprite too }
      HaveOld := True;
      ComposeSprite;
    end;
    BX0 := HX;
    for Y := 0 to ROWS - 1 do
    begin
      ModelRow(Y, Row);
      VisibleRow(Y, Bg);
      CegSimRow(Row, R1, G1, B1);
      CegSimRow(Bg, R2, G2, B2);
      for X := 0 to CEG_SCR_W - 1 do
        if (Y < HY) or (Y >= HY + HH_) or (X < BX0) or (X >= BX0 + HW_) then
        begin
          D := Abs(R1[X] - R2[X]) + Abs(G1[X] - G2[X]) + Abs(B1[X] - B2[X]);
          if D > 0 then
          begin
            if (X = BX0 - 1) and (Y >= HY) and (Y < HY + HH_) then Inc(BadL)
            else if (X >= BX0 + HW_) and (X <= BX0 + HW_ + 1) and
                    (Y >= HY) and (Y < HY + HH_) then Inc(BadR)
            else
            begin
              Inc(Bad);
              if D > MaxO then MaxO := D;
            end;
            if D > MaxD then MaxD := D;
          end;
        end;
    end;
  end;
  WriteLn('HELIT repair check, 3000 frames: changed pixels elsewhere ', Bad,
          ' (max ', MaxO, '), right pair ', BadR, ', left neighbour ', BadL,
          ', max |dR|+|dG|+|dB| ', MaxD);
END;
{$ENDIF}

PROCEDURE Verify;
{ arg V: 500 frames, autopilot, speed 1, then the visible window
  to HELIT.VRM }
VAR
  F : FILE;
  N, Y, X : Integer;
  Row : TCegRow;
BEGIN
  Speed := 1;
  for N := 1 to 500 do Advance(False);
  Assign(F, 'HELIT.VRM');
  Rewrite(F, 1);
  for Y := 0 to ROWS - 1 do
  begin
    {$IFDEF HARDWARE}
    for X := 0 to CEG_SCR_W - 1 do
    begin
      PortW[$3CE] := ((S + X) AND 3) SHL 8 + $04;    { read map }
      Row[X] := Mem[$A000 : SCR_BASE + Word((S + X) SHR 2) + Y * BPR];
    end;
    {$ELSE}
    ModelRow(Y, Row);
    {$ENDIF}
    BlockWrite(F, Row, CEG_SCR_W);
  end;
  Close(F);
END;

{$IFDEF HARDWARE}
PROCEDURE Bench;
VAR
  F : Text;
  N : Integer;
  T : LongInt;

  FUNCTION Ms : TFloat;
  BEGIN
    Ms := (Ticks - T) * 54.925 / 500;
  END;

  PROCEDURE Sync0;
  BEGIN
    T := Ticks;  while Ticks = T do ;
    T := Ticks;
  END;

BEGIN
  Assign(F, 'HELIT.BEN');
  Rewrite(F);
  WriteLn(F, 'HELIT v3 bench, 500 frames, no retrace wait, autopilot');
  Speed := 1;
  SprOn := False;
  Sync0;
  for N := 1 to 500 do Advance(False);
  WriteLn(F, 'scroll only, speed 1    ms/frame: ', Ms : 0 : 2);
  SprOn := True;  HaveOld := False;
  Sync0;
  for N := 1 to 500 do Advance(False);
  WriteLn(F, 'scroll + heli, speed 1  ms/frame: ', Ms : 0 : 2);
  Sync0;
  for N := 1 to 500 do ComposeSprite;
  WriteLn(F, '  compose (before retrace)      : ', Ms : 0 : 2);
  Sync0;
  for N := 1 to 500 do BlitBuf;
  WriteLn(F, '  blit (', UW, ' x ', VH, ' bytes)        : ', Ms : 0 : 2);
  Speed := 2;
  Sync0;
  for N := 1 to 500 do Advance(False);
  WriteLn(F, 'scroll + heli, speed 2  ms/frame: ', Ms : 0 : 2);
  WriteLn(F, 'one frame at 70 Hz: 14.29 ms');
  Close(F);
  Speed := 1;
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
  FixOn := True;  Paused := False;  DoBench := False;  DoVerify := False;
  Fresh := False;  DoCheck := False;
  Speed := 1;
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    if UpCase(Arg[1]) = 'B' then DoBench := True;
    if UpCase(Arg[1]) = 'V' then DoVerify := True;
    if UpCase(Arg[1]) = 'N' then FixOn := False;
    if UpCase(Arg[1]) = 'R' then Fresh := True;
    {$IFDEF FRONTLINUX}
    if UpCase(Arg[1]) = 'T' then DoCheck := True;
    {$ENDIF}
  end;
  {$IFDEF HARDWARE}
  if MaxAvail < LongInt(SizeOf(TBg)) * NCH + 1024 then
  begin
    WriteLn('HELIT: not enough memory (', SizeOf(TBg) * NCH, ' bytes needed)');
    Halt;
  end;
  {$ENDIF}
  for I := 0 to NCH - 1 do New(Land[I]);
  for I := 0 to 255 do Cod[I] := CegIsCode(I);

{$IFDEF HARDWARE}
  SetVideoMode($13);
  Reg.AX := $1130;  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;  FontOfs := Reg.BP;
  ModeX;
{$ELSE}
  WindowTitle := 'HELIT  CEG Mode 15  helicopter over hardware scroll';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('HELIT: VESA 320x200 true-colour mode not available');
    Halt;
  end;
{$ENDIF}

  CegRastInit;
  SetCegMode(CEG_D + EDP_ON);
  LoadPalette;
  BuildSprite;
  FpsStr := '--';
  Auto := True;  IdleT := 0;  Tick := 0;
  HX := 100;  HY := 60;  Face := 0;  Rotor := 0;
  SprOn := True;  HaveOld := False;
  ShowStatus;
  GetLand(Fresh);

  S := 0;
  FullLoad;
  {$IFDEF HARDWARE}
  SetStart;
  SetPan;
  {$ENDIF}
  KbdInstall;

  {$IFDEF FRONTLINUX}
  if DoCheck then
  begin
    RepairCheck;
    CloseGraph;
    Halt;
  end;
  {$ENDIF}
  if DoVerify or DoBench then
  begin
    if DoVerify then Verify;
    {$IFDEF HARDWARE}
    if DoBench then Bench;
    {$ENDIF}
    SetCegMode(NO_CEG);
    {$IFDEF HARDWARE}
    SetVideoMode($03);
    {$ELSE}
    CloseGraph;
    {$ENDIF}
    Halt;
  end;

  {$IFDEF HARDWARE}
  T0 := Ticks;  F0 := 0;
  {$ENDIF}
  repeat
    KbdPoll;
    if Hit(SC_F) then
    begin
      FixOn := not FixOn;
      {$IFDEF HARDWARE}
      { restore the original bytes when switching off }
      if not FixOn then
      begin
        Loaded := S - 1;
        StreamTo(S + 1);
        Loaded := S + CEG_SCR_W + 3;
      end;
      {$ENDIF}
      ShowStatus;
    end;
    if Hit(SC_1) then begin Speed := 1; ShowStatus; end;
    if Hit(SC_2) then begin Speed := 2; ShowStatus; end;
    if Hit(SC_4) then begin Speed := 4; ShowStatus; end;
    if Hit(SC_SPACE) then Paused := not Paused;
    if not Paused then
    begin
      I := Ord(Auto);
      Advance(True);
      if Ord(Auto) <> I then ShowStatus;
    end
    else
      WaitRetrace;
    {$IFDEF HARDWARE}
    Inc(F0);
    if Ticks - T0 >= 36 then
    begin
      Str(F0 * 18.2065 / (Ticks - T0) : 0 : 1, FpsStr);
      ShowStatus;
      T0 := Ticks;  F0 := 0;
    end;
    {$ENDIF}
    WasDown := KeyDown;
  until KeyDown[SC_ESC];

  SetCegMode(NO_CEG);
  {$IFDEF HARDWARE}
  SetVideoMode($03);
  {$ELSE}
  CloseGraph;
  {$ENDIF}
END.
