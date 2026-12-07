{===================================================================
  COPPER.PAS -- Amiga-style copper sky on a PC, with CEG

  Every scanline ends with a 5-pixel dynamic palette load (DPL):
  191, R, G, B, 224 -- it reloads palette entry 224 with the next
  row's colour, so the "sky" (every pixel of entry 224) gets its own
  24-bit colour on every row, like the Amiga's copper.  The chip
  takes the DPL data as 8-bit values (CEGTESTD, 2026-12-07).

  In front: three shaded balls, encoded with CEGRASTR.INC, whose
  edges are anti-aliased AGAINST entry 224: the blend codes read the
  DAC live, so the edges stay smooth while the sky behind them
  changes -- no pixel of the balls is ever rewritten.

  Animation: three copper bars sweep through the sky.  Per frame the
  program rewrites only the 3 colour bytes of each row's DPL
  (552 bytes) plus entry 224 itself for row 0.

  Row layout (y = 0..183):
    x 0..314   sky (solid 224) and balls
    x 315..319 DPL: 191, R, G, B, 224   (colour of row y+1; the
               5 pixels show the colour of x 314, i.e. the sky)

  Keys:  B bars on/off   V avoid data values 191..223 (if rows
         glitch)   Space pause   Esc quit
  Args:  D  write the encoded rows to COPPER.VRM and quit

  Hardware : 386DX-25 + IIT 3C87, WD90C00 + ADV7146 (Mode 15)
  Build    : tpc COPPER.PAS  /  fpc -Mtp -O2 COPPER.PAS
===================================================================}

PROGRAM COPPER;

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
  SKY     = 224;                 { the copper entry }
  DPL_X   = 315;
  NBALL   = 3;
  BAR_Q   = 36;                  { bar half-width in quarter rows }
  BALL_N  = 58;                  { ramp entries per ball }
  BCX : ARRAY[0..NBALL - 1] OF TFloat = ( 70.0, 165.0, 255.0);
  BCY : ARRAY[0..NBALL - 1] OF TFloat = (100.0,  72.0, 108.0);
  BR  : ARRAY[0..NBALL - 1] OF TFloat = ( 42.0,  36.0,  40.0);
  BCOL : ARRAY[0..NBALL - 1, 0..2] OF Byte =
    ((220, 30, 30), (240, 190, 40), (40, 120, 235));
  BARCOL : ARRAY[0..2, 0..2] OF Byte =
    ((255, 50, 50), (60, 255, 80), (80, 120, 255));

TYPE
  TRGB = ARRAY[0..2] OF Byte;

VAR
  CR, CG, CB : ARRAY[0..CEG_DRAW_H - 1] OF Byte;
  SkyR, SkyG, SkyB : ARRAY[0..CEG_DRAW_H - 1] OF Byte;
  PR, PG, PB : ARRAY[0..CEG_DRAW_H - 1] OF Byte;   { last written }
  AllDirty : Boolean;
  SkyC    : ARRAY[0..CEG_DRAW_H - 1, 0..2] OF Integer;
  BarW    : ARRAY[0..BAR_Q - 1] OF Integer;
  BarV    : ARRAY[0..2, 0..BAR_Q - 1, 0..2] OF Integer;
  Frame   : LongInt;
  BarsOn, SafeData, Paused, DoDump, DoBench : Boolean;
  Ch      : Char;
  Arg     : STRING;
  I       : Integer;
  FpsStr  : STRING[12];
  {$IFDEF HARDWARE}
  Ticks   : LongInt ABSOLUTE $0040:$006C;
  T0      : LongInt;
  F0      : LongInt;
  FontSeg, FontOfs : Word;
  {$ELSE}
  GraphDriver, GraphMode : Integer;
  Rows    : ARRAY[0..CEG_DRAW_H - 1] OF TCegRow;
  {$ENDIF}

{ ===============================================================
  Palette: three ball ramps (dark -> colour -> white), stops at
  0, 28, 57 of each ramp.  8-bit, so CEG must be on.
  =============================================================== }
PROCEDURE LoadPalette;
VAR
  K, J, C : Integer;
  F : TFloat;
  V : ARRAY[0..2] OF Byte;
BEGIN
  for K := 0 to NBALL - 1 do
  begin
    for J := 0 to BALL_N - 1 do
    begin
      for C := 0 to 2 do
        if J <= 28 then
        begin
          F := J / 28.0;
          V[C] := Round(BCOL[K, C] * (0.12 + 0.88 * F));
        end
        else
        begin
          F := (J - 28) / 29.0;
          V[C] := Round(BCOL[K, C] + F * (255 - BCOL[K, C]));
        end;
      CegSetPal8(CEG_FIRST_RAMP + K * BALL_N + J, V[0], V[1], V[2]);
    end;
    CegSetStop(K * BALL_N);
    CegSetStop(K * BALL_N + 28);
    CegSetStop(K * BALL_N + 57);
  end;
  CegBuildStops;
END;

{ ===============================================================
  Ball shading: position on ball K's ramp for pixel (X, Y)
  =============================================================== }
FUNCTION BallPos(K, X, Y : Integer) : TFloat;
CONST
  LX = -0.48;  LY = -0.58;  LZ = 0.66;   { light, normalised }
  HX = -0.26;  HY = -0.31;  HZ = 0.91;   { half vector (L + view) }
VAR
  NX, NY, NZ, D, S, T, P : TFloat;
  I2 : Integer;
BEGIN
  NX := (X + 0.5 - BCX[K]) / BR[K];
  NY := (Y + 0.5 - BCY[K]) / BR[K];
  D := 1.0 - NX * NX - NY * NY;
  if D < 0.0 then D := 0.0;
  NZ := Sqrt(D);
  D := NX * LX + NY * LY + NZ * LZ;
  if D < 0.0 then D := 0.0;
  S := NX * HX + NY * HY + NZ * HZ;
  if S < 0.0 then S := 0.0;
  for I2 := 1 to 5 do S := S * S;         { S^32 }
  T := 0.1 + 0.9 * D;
  P := T * 28.0 + S * 29.0;
  if P > 57.0 then P := 57.0;
  BallPos := K * BALL_N + P;
END;

FUNCTION CodeFor(BShare : TFloat) : Byte;
VAR C : Integer;
BEGIN
  C := 224 - Round(BShare * 32.0);
  if C < 192 then C := 192;
  if C > 223 then C := 223;
  CodeFor := C;
END;

{ ===============================================================
  Build one scanline: sky, anti-aliased balls, DPL at the end
  =============================================================== }
PROCEDURE BuildRow(Y : Integer; VAR Row : TCegRow);
VAR
  K, X, IL, IR, L, R : Integer;
  DY, HW, XL, XR, CL, CR_, Cov : TFloat;
  Pos : TPosRow;
BEGIN
  for X := 0 to CEG_SCR_W - 1 do Row[X] := SKY;
  for K := 0 to NBALL - 1 do
  begin
    DY := Y + 0.5 - BCY[K];
    if Abs(DY) < BR[K] then
    begin
      HW := Sqrt(BR[K] * BR[K] - DY * DY);
      XL := BCX[K] - HW;
      XR := BCX[K] + HW;
      IL := CegCeil(XL);                  { first fully covered pixel }
      IR := Trunc(XR) - 1;                { last fully covered pixel }
      if IR - IL + 1 < 6 then
      begin
        { top / bottom of the ball: coverage-thresholded solids }
        for X := Trunc(XL) to Trunc(XR) do
        begin
          Cov := 1.0;
          if X < XL then Cov := Cov - (XL - X);
          if X + 1 > XR then Cov := Cov - (X + 1 - XR);
          if Cov >= 0.5 then
            Row[X] := CEG_FIRST_RAMP + Round(BallPos(K, X, Y));
        end;
      end
      else
      begin
        for X := IL to IR do Pos[X] := BallPos(K, X, Y);
        CL := IL - XL;                    { coverage of pixel IL-1 }
        R := IR + 1;
        CR_ := XR - R;                    { coverage of pixel IR+1 }
        if CR_ > 0.03 then
        begin
          { interior, then [ball][sky] + edge code (pair ball/sky) }
          CegEncodeRange(Pos, Row, IL, IR - 2);
          Row[IR - 1] := CEG_FIRST_RAMP + Round(Pos[IR - 1]);
          Row[IR] := SKY;
          Row[R] := CodeFor(1.0 - CR_);   { B = sky }
        end
        else
          CegEncodeRange(Pos, Row, IL, IR);
        if CL > 0.03 then
        begin
          { [sky][ball] + edge code; the ball pixel is hidden }
          L := IL - 1;
          Row[L - 1] := CEG_FIRST_RAMP + Round(Pos[IL]);
          Row[L] := CodeFor(CL);          { B = ball }
        end;
      end;
    end;
  end;
  Row[DPL_X] := 191;
  Row[DPL_X + 4] := SKY;
END;

{ ===============================================================
  Copper colours for all rows at frame F
  =============================================================== }
FUNCTION SafeByte(V : Integer) : Byte;
BEGIN
  if V < 0 then V := 0;
  if V > 255 then V := 255;
  if SafeData and (V >= 191) and (V <= 223) then
    if V < 207 then V := 190 else V := 224;
  SafeByte := V;
END;

PROCEDURE BuildTables;
{ sky gradient and bar profiles, once, so a frame needs only integer
  work and 3 Sin calls (the first version did 552 Sin calls and ~10,000
  floating-point operations per frame: 8.6 fps on the 386) }
VAR
  Y, K, C, Q : Integer;
  G, W, D, V : TFloat;
BEGIN
  for Y := 0 to CEG_DRAW_H - 1 do
  begin
    G := Y / (CEG_DRAW_H - 1);
    { night blue -> violet -> sunset orange }
    if G < 0.55 then
    begin
      W := G / 0.55;
      SkyC[Y, 0] := Round(5 + W * 85);
      SkyC[Y, 1] := Round(8 + W * 32);
      SkyC[Y, 2] := Round(45 + W * 105);
    end
    else
    begin
      W := (G - 0.55) / 0.45;
      SkyC[Y, 0] := Round(90 + W * 165);
      SkyC[Y, 1] := Round(40 + W * 100);
      SkyC[Y, 2] := Round(150 - W * 90);
    end;
  end;
  { bar profile by distance in quarter rows (half-width 9 rows) }
  for Q := 0 to BAR_Q - 1 do
  begin
    D := Q / 4.0 / 9.0;
    W := 1.0 - D * D;                      { 1 in the middle, 0 at the rim }
    BarW[Q] := Round(W * 64.0);
    for K := 0 to 2 do
      for C := 0 to 2 do
      begin
        V := BARCOL[K, C] * (0.35 + 0.65 * W) + 255.0 * W * W * W * W * 0.45;
        if V > 255.0 then V := 255.0;
        BarV[K, Q, C] := Round(V);
      end;
  end;
END;

PROCEDURE BuildSkyBytes;
{ the plain sky as bytes, SafeData applied (rebuilt when V toggles) }
VAR
  Y : Integer;
BEGIN
  for Y := 0 to CEG_DRAW_H - 1 do
  begin
    SkyR[Y] := SafeByte(SkyC[Y, 0]);
    SkyG[Y] := SafeByte(SkyC[Y, 1]);
    SkyB[Y] := SafeByte(SkyC[Y, 2]);
  end;
END;

PROCEDURE ComputeColours(F : LongInt);
{ plain sky copied in, then only the ~18 rows each bar covers are
  blended (v2 blended all 184 rows: 10 ms per frame on the 386) }
VAR
  Y, Ya, Yb, K, Q, W, W1 : Integer;
  Cq : Integer;
BEGIN
  Move(SkyR, CR, SizeOf(CR));
  Move(SkyG, CG, SizeOf(CG));
  Move(SkyB, CB, SizeOf(CB));
  if not BarsOn then Exit;
  for K := 0 to 2 do
  begin
    Cq := Round((92.0 + 78.0 * Sin(F / 70.0 * 1.3 + K * 2.094)) * 4.0);
    Ya := (Cq - BAR_Q + 4) DIV 4;
    Yb := (Cq + BAR_Q - 1) DIV 4;
    if Ya < 0 then Ya := 0;
    if Yb > CEG_DRAW_H - 1 then Yb := CEG_DRAW_H - 1;
    for Y := Ya to Yb do
    begin
      Q := Abs(Y * 4 - Cq);
      if Q < BAR_Q then
      begin
        W := BarW[Q];  W1 := 64 - W;
        CR[Y] := SafeByte((CR[Y] * W1 + BarV[K, Q, 0] * W) SHR 6);
        CG[Y] := SafeByte((CG[Y] * W1 + BarV[K, Q, 1] * W) SHR 6);
        CB[Y] := SafeByte((CB[Y] * W1 + BarV[K, Q, 2] * W) SHR 6);
      end;
    end;
  end;
END;

{ ===============================================================
  Output
  =============================================================== }
PROCEDURE PutDplColours;
{ the DPL at the end of row Y carries the colour of row Y+1; the last
  row carries row 0 for the next frame; entry 224 itself is set to
  row 0 during the vertical retrace }
VAR
  Y, N : Integer;
  {$IFDEF HARDWARE}
  O : Word;
  {$ENDIF}
BEGIN
  CegSetPal8(SKY, CR[0], CG[0], CB[0]);
  for Y := 0 to CEG_DRAW_H - 1 do
  begin
    N := Y + 1;
    if N = CEG_DRAW_H then N := 0;
    { only rows whose colour changed (v2 wrote all 552 bytes) }
    if AllDirty or (CR[N] <> PR[N]) or (CG[N] <> PG[N]) or (CB[N] <> PB[N]) then
    begin
    {$IFDEF HARDWARE}
    O := Word(Y) * CEG_SCR_W + DPL_X + 1;
    Mem[$A000 : O]     := CR[N];
    Mem[$A000 : O + 1] := CG[N];
    Mem[$A000 : O + 2] := CB[N];
    {$ELSE}
    Rows[Y][DPL_X + 1] := CR[N];
    Rows[Y][DPL_X + 2] := CG[N];
    Rows[Y][DPL_X + 3] := CB[N];
    {$ENDIF}
    end;
  end;
  Move(CR, PR, SizeOf(CR));
  Move(CG, PG, SizeOf(CG));
  Move(CB, PB, SizeOf(CB));
  AllDirty := False;
  {$IFDEF FRONTLINUX}
  for Y := 0 to CEG_DRAW_H - 1 do CegPutRow(Y, Rows[Y]);
  {$ENDIF}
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

{$IFDEF HARDWARE}
PROCEDURE Bench;
{ 500 frames without waiting for the retrace; ms per frame for the
  colour maths and for the VRAM writes, into COPPER.BEN }
VAR
  F : Text;
  N : Integer;
  T, Tc, Tp : LongInt;
BEGIN
  T := Ticks;  while Ticks = T do ;
  T := Ticks;
  for N := 1 to 500 do ComputeColours(N);
  Tc := Ticks - T;
  T := Ticks;  while Ticks = T do ;
  T := Ticks;
  for N := 1 to 500 do
  begin
    ComputeColours(N);
    PutDplColours;
  end;
  Tp := Ticks - T;
  Assign(F, 'COPPER.BEN');  Rewrite(F);
  WriteLn(F, 'COPPER v4 bench, 500 frames, no retrace wait');
  WriteLn(F, 'colours ms/frame: ', Tc * 54.925 / 500 : 0 : 2);
  WriteLn(F, 'colours + VRAM ms/frame: ', Tp * 54.925 / 500 : 0 : 2);
  WriteLn(F, 'one frame at 70 Hz: 14.29 ms');
  Close(F);
END;
{$ENDIF}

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
  S := 'B=bars V=safe Space Esc';
  if SafeData then S := S + ' [safe]';
  Status('COPPER v4  fps ' + FpsStr + '  552 bytes/frame', S);
END;

{ ===============================================================
  Main
  =============================================================== }
VAR
  Y : Integer;
  Row : TCegRow;
  {$IFDEF HARDWARE}
  Reg : Registers;
  {$ENDIF}
BEGIN
  BarsOn := True;  SafeData := False;  Paused := False;  DoDump := False;  DoBench := False;
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    if UpCase(Arg[1]) = 'D' then DoDump := True;
    if UpCase(Arg[1]) = 'B' then DoBench := True;
  end;

{$IFDEF HARDWARE}
  SetVideoMode($13);
  Reg.AX := $1130;  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;  FontOfs := Reg.BP;
{$ELSE}
  WindowTitle := 'COPPER  CEG Mode 15  DPL copper sky';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('COPPER: VESA 320x200 true-colour mode not available');
    Halt;
  end;
{$ENDIF}

  CegRastInit;
  SetCegMode(CEG_D + EDP_ON);             { Mode 15: DPL on }
  LoadPalette;

  BuildTables;
  BuildSkyBytes;
  AllDirty := True;
  Frame := 0;
  ComputeColours(Frame);
  CegSetPal8(SKY, CR[0], CG[0], CB[0]);
  if DoDump then CegDumpStart('COPPER.VRM');
  for Y := 0 to CEG_DRAW_H - 1 do
  begin
    BuildRow(Y, Row);
    if Y < CEG_DRAW_H - 1 then
    begin
      Row[DPL_X + 1] := CR[Y + 1];  Row[DPL_X + 2] := CG[Y + 1];
      Row[DPL_X + 3] := CB[Y + 1];
    end
    else
    begin
      Row[DPL_X + 1] := CR[0];  Row[DPL_X + 2] := CG[0];
      Row[DPL_X + 3] := CB[0];
    end;
    {$IFDEF FRONTLINUX}
    Rows[Y] := Row;
    {$ENDIF}
    CegPutRow(Y, Row);
  end;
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
  ShowStatus;
  {$IFDEF HARDWARE}
  T0 := Ticks;  F0 := 0;
  {$ENDIF}
  Ch := #0;
  repeat
    if not Paused then
    begin
      Inc(Frame);
      ComputeColours(Frame);
    end;
    WaitRetrace;
    PutDplColours;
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
        'B': BarsOn := not BarsOn;
        'V': begin SafeData := not SafeData; BuildSkyBytes; ShowStatus; end;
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
