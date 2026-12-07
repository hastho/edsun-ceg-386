{===================================================================
  SCROLLT.PAS -- hardware scrolling test for CEG Mode D (Mode 15)

  Question: can a side-scrolling game use CEG?  Redrawing 320x200
  over ISA costs 100+ ms, so the screen must scroll in hardware.

  Setup:
    - Mode X: mode 13h unchained, 4 planes, 128 bytes per plane row
      (a 512-pixel virtual row).  The VGA start address moves the
      window 4 pixels per step, the attribute pel panning register
      supplies the 1..3 pixel remainder.
    - rows 0..183 scroll; rows 184..199 are a split screen (line
      compare) that shows VRAM address 0, so the status text stays.
    - the landscape is WALKER's scene made periodic over 960 px,
      encoded once in three 320-px chunks (176,640 bytes of heap).
    - each frame only the new columns at the right edge are written
      (speed x 184 bytes).  Column c of row y and column c+512 of row
      y-1 share an address; with 512 > 320 + speed that is always
      off screen.

  The open question is the left edge.  A blend run needs its [P][Q]
  pair on its left; once the pair has scrolled off, the scanline
  starts with blend codes.  Key F switches the left-edge fix:
    ON : a per-row tracker of the chip state (A, B) writes the
         run's pair into the first two visible columns when the row
         would start with a code (2 x 184 bytes per frame)
    OFF: the bytes as encoded: what the chip does with a scanline
         that starts mid-run shows on the left edge

  Keys:  F left-edge fix   1 2 4 speed (px/frame)   Space pause
         Esc quit
  Args:  B  benchmark, 500 frames, writes SCROLLT.BEN
         V  scroll 500 frames at 2 px, read the visible window back
            from VRAM into SCROLLT.VRM (the preview writes the same
            file from its model: both must be identical)
         N  start with the left-edge fix off
         R  re-render the landscape (else loaded from SCROLLT.LND,
            written on the first run)

  Hardware : 386DX-25 + IIT 3C87, WD90C00 + ADV7146 (Mode 15)
  Build    : tpc SCROLLT.PAS  /  fpc -Mtp -O2 SCROLLT.PAS
===================================================================}

PROGRAM SCROLLT;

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

TYPE
  TBg = ARRAY[0..ROWS - 1] OF TCegRow;

VAR
  Land    : ARRAY[0..NCH - 1] OF ^TBg;
  MY, HY, MS : ARRAY[0..LW - 1] OF TFloat;
  Cod     : ARRAY[0..255] OF Boolean;
  StA, StB, PrevB : ARRAY[0..ROWS - 1] OF Byte;
  PrevS   : ARRAY[0..ROWS - 1] OF Boolean;
  FixA, FixB : ARRAY[0..ROWS - 1] OF Byte;
  NeedFix : ARRAY[0..ROWS - 1] OF Boolean;
  S, Loaded, Track : LongInt;   { scroll pos, last column in VRAM, tracker }
  Speed   : Integer;
  FixOn, Paused, DoBench, DoVerify, Fresh : Boolean;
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
    HY[X] := HillY(X);
    MS[X] := (MountY(X - 1.0) - MountY(X + 1.0)) * 0.5;
  end;
  for K := 0 to NCH - 1 do
    for Y := 0 to ROWS - 1 do
    begin
      for X := 0 to CEG_SCR_W - 1 do
      begin
        GX := K * CEG_SCR_W + X;
        Ym := MY[GX];  Yh := HY[GX];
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
      CegEncodeRowTo(Pos, Land[K]^[Y]);
    end;
END;

PROCEDURE GetLand(Fresh : Boolean);
{ the encoded landscape is cached in SCROLLT.LND: computing it takes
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
    Assign(F, 'SCROLLT.LND');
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
    Assign(F, 'SCROLLT.LND');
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
VAR T, U : STRING;
BEGIN
  Str(Speed, U);
  if FixOn then T := 'fix ON ' else T := 'fix OFF';
  Status('SCROLLT v4 fps ' + FpsStr + '  speed ' + U + '  ' + T,
         'F=edge fix 1 2 4=speed Space Esc');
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

{$IFDEF FRONTLINUX}
PROCEDURE DrawPreview;
VAR
  Y : Integer;
  Row : TCegRow;
BEGIN
  for Y := 0 to ROWS - 1 do
  begin
    VisibleRow(Y, Row);
    CegPutRow(Y, Row);
  end;
END;
{$ENDIF}

PROCEDURE Advance(Sync : Boolean);
{ one frame: new columns off screen, start address, then in the
  retrace pel panning and the left-edge pair }
BEGIN
  S := S + Speed;
  if S >= RESET_AT then
  begin
    S := S MOD LW;
    FullLoad;
  end;
  StreamTo(S + CEG_SCR_W + 3);
  ComputeFix;
  {$IFDEF HARDWARE}
  if Sync then WaitDisplay;
  SetStart;
  if Sync then WaitRetrace;
  SetPan;
  PutFix;
  {$ELSE}
  if Sync then
  begin
    DrawPreview;
    WaitRetrace;
  end;
  {$ENDIF}
END;

PROCEDURE Verify;
{ arg V: 500 frames at 2 px, then the visible window to SCROLLT.VRM }
VAR
  F : FILE;
  N, Y, X : Integer;
  Row : TCegRow;
BEGIN
  Speed := 2;
  for N := 1 to 500 do Advance(False);
  Assign(F, 'SCROLLT.VRM');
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
    VisibleRow(Y, Row);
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
  T, TL : LongInt;
  Ms : TFloat;
BEGIN
  Assign(F, 'SCROLLT.BEN');
  Rewrite(F);
  WriteLn(F, 'SCROLLT v4 bench, no retrace wait');
  T := Ticks;  while Ticks = T do ;
  T := Ticks;
  for N := 1 to 10 do FullLoad;
  TL := Ticks - T;
  WriteLn(F, 'full window load (', CEG_SCR_W + 4, ' columns) ms: ',
          TL * 54.925 / 10 : 0 : 2);
  for I := 0 to 2 do
  begin
    case I of
      0: Speed := 1;
      1: Speed := 2;
      2: Speed := 4;
    end;
    T := Ticks;  while Ticks = T do ;
    T := Ticks;
    for N := 1 to 500 do Advance(False);
    Ms := (Ticks - T) * 54.925 / 500;
    WriteLn(F, 'speed ', Speed, ' px: ms/frame ', Ms : 0 : 2,
            '  (stream ', Speed * ROWS, ' + fix ', 2 * ROWS, ' bytes)');
  end;
  WriteLn(F, 'one frame at 70 Hz: 14.29 ms');
  Close(F);
  Speed := 2;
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
  Fresh := False;
  Speed := 2;
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    if UpCase(Arg[1]) = 'B' then DoBench := True;
    if UpCase(Arg[1]) = 'V' then DoVerify := True;
    if UpCase(Arg[1]) = 'N' then FixOn := False;
    if UpCase(Arg[1]) = 'R' then Fresh := True;
  end;
  {$IFDEF HARDWARE}
  if MaxAvail < LongInt(SizeOf(TBg)) * NCH + 1024 then
  begin
    WriteLn('SCROLLT: not enough memory (', SizeOf(TBg) * NCH, ' bytes needed)');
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
  WindowTitle := 'SCROLLT  CEG Mode 15  hardware scroll test';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('SCROLLT: VESA 320x200 true-colour mode not available');
    Halt;
  end;
{$ENDIF}

  CegRastInit;
  SetCegMode(CEG_D + EDP_ON);
  LoadPalette;
  FpsStr := '--';
  ShowStatus;
  GetLand(Fresh);

  S := 0;
  FullLoad;
  {$IFDEF HARDWARE}
  SetStart;
  SetPan;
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
  Ch := #0;
  repeat
    if not Paused then Advance(True)
    else WaitRetrace;
    {$IFDEF HARDWARE}
    Inc(F0);
    if Ticks - T0 >= 36 then
    begin
      Str(F0 * 18.2065 / (Ticks - T0) : 0 : 1, FpsStr);
      ShowStatus;
      T0 := Ticks;  F0 := 0;
    end;
    {$ENDIF}
    if KeyPressed then
    begin
      Ch := UpCase(ReadKey);
      case Ch of
        'F': begin
               FixOn := not FixOn;
               ComputeFix;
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
        '1': begin Speed := 1; ShowStatus; end;
        '2': begin Speed := 2; ShowStatus; end;
        '4': begin Speed := 4; ShowStatus; end;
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
