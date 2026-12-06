{===================================================================
  ACADCEG.PAS  --  AutoCAD R10-style drawing on an Edsun CEG DAC
                   (rewritten from scratch, 2026-12)

  In 1991 Panacea shipped a CEG display-list driver for AutoCAD and
  PC Magazine called the result "stunning".  This demo recreates
  that screen on the real ADV7146 in mode 12h (640x480x16), using
  what the chip was measured to do (see CEGMODE.INC header):

    Mode C (Advanced-4): pixel values 0..7 are solid colours,
    8..15 are blend codes.  A code mixes the scanline's colour pair
    (A,B) in linear light, A share (2(C-8)+1)/16.  The pair is set
    by solid pixels only: a solid after a solid shows itself and
    makes (A,B) = (left neighbour, itself); a solid after a code is
    HIDDEN (shows the previous pixel) and only sets B.

  So a blend pixel depends on everything to its left on the same
  scanline.  Lines cannot simply be drawn pixel by pixel in any
  order (the old version of this demo did that, which is why its
  anti-aliasing never showed).  Instead:

    1. every primitive is drawn into a shadow buffer, one byte per
       pixel = colour (0..7) * 16 + coverage (0..15).  Lines use
       Wu's algorithm, set up in floating point (IIT 3C87: view
       transform, clipping, hatch) with a fixed-point inner loop;
    2. each scanline is encoded left to right into solids and
       codes by a small state machine that plans where the hidden
       pair-setting solids go (EncodeRow);
    3. the row goes to the 4 planes in one pass (CEGMODEC.INC).

  That shadow buffer and encoder are exactly the cost Edsun's
  "write-only, 10-20 % overhead" pitch left out: key B measures it.

  Keys:   A  CEG anti-aliasing on/off      L     thin (default: codes
             picked as if blending were voltage-linear) / light-linear
                                                + -   zoom
          arrows  pan     [ ]  twist (DVIEW TWIST)   Home  reset
          B  benchmark    R  regen         Esc   quit
  Args:   ACADCEG [C|A] [L] [Znnn] [Tnn] [D] [B]
          C/A  start with CEG on / off (default on)
          L    light-linear codes instead of the (default) thin ones
          Znnn zoom in percent, Tnn twist in degrees (may be -nn)
          D    render, dump VRAM to ACADCEG.VRM, quit
          B    run the benchmark, write it to ACADCEG.BEN, quit
  Captures: e.g. ACADCEG C  /  ACADCEG A  /  ACADCEG C Z140 T12

  Build:  FPC:  fpc -Mtp -O2 ACADCEG.PAS   (preview = exact chip model)
          TPC:  tpc ACADCEG.PAS            (needs ~320 KB free heap)
===================================================================}

PROGRAM ACADCEG;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
  {$G+}      { 286+ instructions (shl reg,imm) in the BASM encoder }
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
{$I CEGF8.INC}

CONST
  SW = 640;
  SH = 480;

  { screen zones (AutoCAD R10 layout) }
  VP_X1 = 0;    VP_X2 = 519;    VP_Y1 = 16;   VP_Y2 = 399;
  SM_X1 = 520;  SM_X2 = 639;
  CP_Y1 = 400;
  { clip rectangle for drawing (keeps AA pixels off the frame) }
  CL_X0 = 2;    CL_X1 = 516;    CL_Y0 = 18;   CL_Y1 = 397;
  { view centre on screen }
  DV_CX = 259.5;
  DV_CY = 207.5;

  { solid colours (palette entries 0..7) }
  K_BLACK  = 0;
  K_WHITE  = 1;
  K_CYAN   = 2;
  K_GREEN  = 3;
  K_YELLOW = 4;
  K_GREY   = 5;
  K_DGREY  = 6;
  K_RED    = 7;
  PAL : ARRAY[0..7, 0..2] OF Byte = (
    (0, 0, 0), (255, 255, 255), (0, 255, 255), (0, 255, 0),
    (255, 255, 0), (170, 170, 170), (96, 96, 96), (255, 72, 72));

  { drawing (world units = screen pixels at zoom 1, twist 0) }
  BX1 = 30.0;  BY1 = 40.0;  BX2 = 400.0;  BY2 = 300.0;  BCH = 22.0;
  BORE_X = 215.0;  BORE_Y = 170.0;  BORE_R = 55.0;
  BOLT_R = 95.0;   HOLE_R = 8.0;
  HATCH_STEP = 8.0;

TYPE
  TFbRow = ARRAY[0..SW - 1] OF Byte;
  PFbRow = ^TFbRow;

VAR
  Fb : ARRAY[0..SH - 1] OF PFbRow;
  Row : TRowC;
  Lt : ARRAY[0..7, 0..2] OF Single;     { palette in linear light }
  ShA : ARRAY[8..15] OF Single;         { A share of each code }
  AAOn, DoDump, ThinOn, UseAsm, DoBench : Boolean;
  BenF : Text;
  CovTab : ARRAY[0..255] OF Byte;       { 8-bit fraction -> coverage 0..15 }
  Zoom, Twist, CosT, SinT, VCX, VCY : Single;
  Ch : Char;
  Arg : STRING;
  I, Code : Integer;
  RegenTicks : LongInt;
  BenchTxt : ARRAY[0..3] OF STRING[80];
  HaveBench : Boolean;
  ErrN, ErrBig : LongInt;
  ErrSum, ErrAli : Single;
  {$IFDEF FRONTLINUX}
  GraphDriver, GraphMode : Integer;
  {$ENDIF}

FUNCTION IStr(V : LongInt) : STRING;
VAR S : STRING;
BEGIN
  Str(V, S);
  IStr := S;
END;

FUNCTION FStr(V : Single; D : Integer) : STRING;
VAR S : STRING;
BEGIN
  Str(V : 0 : D, S);
  FStr := S;
END;

FUNCTION Ticks : LongInt;
BEGIN
  {$IFDEF HARDWARE}
  Ticks := MemL[$0040 : $006C];
  {$ELSE}
  Ticks := 0;
  {$ENDIF}
END;

FUNCTION FloorI(V : Single) : Integer;
VAR T : Integer;
BEGIN
  T := Trunc(V);
  if T > V then Dec(T);
  FloorI := T;
END;

FUNCTION RoundI(V : Single) : Integer;
{ half rounds up in both builds (FPC's Round is round-half-even) }
BEGIN
  RoundI := FloorI(V + 0.5);
END;

{ ===============================================================
  Shadow buffer primitives
  =============================================================== }
PROCEDURE FbClear(X0, Y0, X1, Y1 : Integer);
VAR Y : Integer;
BEGIN
  for Y := Y0 to Y1 do FillChar(Fb[Y]^[X0], X1 - X0 + 1, 0);
END;

PROCEDURE FbSet(X, Y : Integer; Col : Byte);           { solid, no clip }
BEGIN
  if (X >= 0) and (X < SW) and (Y >= 0) and (Y < SH) then
    Fb[Y]^[X] := (Col SHL 4) OR 15;
END;

PROCEDURE FbPut(X, Y : Integer; Col, Cov : Byte);      { AA, clipped }
VAR P : PFbRow;
BEGIN
  if (X < CL_X0) or (X > CL_X1) or (Y < CL_Y0) or (Y > CL_Y1) then Exit;
  P := Fb[Y];
  if Cov > (P^[X] AND 15) then P^[X] := (Col SHL 4) OR Cov;
END;

PROCEDURE FbBg(X, Y : Integer; Col : Byte);            { only on empty }
BEGIN
  if (X < CL_X0) or (X > CL_X1) or (Y < CL_Y0) or (Y > CL_Y1) then Exit;
  if (Fb[Y]^[X] AND 15) = 0 then Fb[Y]^[X] := (Col SHL 4) OR 15;
END;

PROCEDURE FbHLine(X0, X1, Y : Integer; Col : Byte);
VAR X : Integer;
BEGIN
  for X := X0 to X1 do FbSet(X, Y, Col);
END;

PROCEDURE FbVLine(X, Y0, Y1 : Integer; Col : Byte);
VAR Y : Integer;
BEGIN
  for Y := Y0 to Y1 do FbSet(X, Y, Col);
END;

PROCEDURE FbBar(X0, Y0, X1, Y1 : Integer; Col : Byte);
VAR Y : Integer;
BEGIN
  for Y := Y0 to Y1 do FbHLine(X0, X1, Y, Col);
END;

PROCEDURE FbText(X, Y : Integer; S : STRING; Col : Byte; Clip : Boolean);
{ 8x8 VGA font; Clip = stay inside the drawing clip rectangle }
VAR
  I, R, B, C, PX, PY : Integer;
  Bits : Byte;
BEGIN
  for I := 1 to Length(S) do
  begin
    C := Ord(S[I]);
    if (C >= 32) and (C <= 126) then
      for R := 0 to 7 do
      begin
        Bits := F8[(C - 32) * 8 + R];
        PY := Y + R;
        for B := 0 to 7 do
          if (Bits AND ($80 SHR B)) <> 0 then
          begin
            PX := X + (I - 1) * 8 + B;
            if not Clip or ((PX >= CL_X0) and (PX <= CL_X1) and
                            (PY >= CL_Y0) and (PY <= CL_Y1)) then
              FbSet(PX, PY, Col);
          end;
      end;
  end;
END;

{ ===============================================================
  Lines: Liang-Barsky clip in floating point, then Wu (CEG on)
  or Bresenham (CEG off)
  =============================================================== }
FUNCTION ClipT(P, Q : Single; VAR T0, T1 : Single) : Boolean;
VAR R : Single;
BEGIN
  ClipT := True;
  if P = 0.0 then
  begin
    if Q < 0.0 then ClipT := False;
  end
  else
  begin
    R := Q / P;
    if P < 0.0 then
    begin
      if R > T1 then ClipT := False
      else if R > T0 then T0 := R;
    end
    else
    begin
      if R < T0 then ClipT := False
      else if R < T1 then T1 := R;
    end;
  end;
END;

PROCEDURE WuLine(X0, Y0, X1, Y1 : Single; Col : Byte);
{ Wu's line: set-up in floating point (3C87), inner loop in 16-bit
  fixed point (integer part + Word fraction, no per-pixel FPU) }
VAR
  Steep : Boolean;
  T, Grad, Y : Single;
  X, XS, XE, YI, GI : Integer;
  YF, GF : LongInt;
  C1, C2 : Byte;
BEGIN
  Steep := Abs(Y1 - Y0) > Abs(X1 - X0);
  if Steep then
  begin
    T := X0; X0 := Y0; Y0 := T;
    T := X1; X1 := Y1; Y1 := T;
  end;
  if X0 > X1 then
  begin
    T := X0; X0 := X1; X1 := T;
    T := Y0; Y0 := Y1; Y1 := T;
  end;
  if X1 - X0 < 0.001 then Grad := 0.0
  else Grad := (Y1 - Y0) / (X1 - X0);
  XS := RoundI(X0);
  XE := RoundI(X1);
  Y := Y0 + Grad * (XS - X0);
  YI := FloorI(Y);
  YF := Round((Y - YI) * 65536.0);
  if YF > 65535 then begin YF := YF - 65536; Inc(YI); end;
  GI := FloorI(Grad);
  GF := Round((Grad - GI) * 65536.0);
  if GF > 65535 then begin GF := GF - 65536; Inc(GI); end;
  for X := XS to XE do
  begin
    C2 := CovTab[Word(YF) SHR 8];
    C1 := 15 - C2;
    if Steep then
    begin
      FbPut(YI, X, Col, C1);
      FbPut(YI + 1, X, Col, C2);
    end
    else
    begin
      FbPut(X, YI, Col, C1);
      FbPut(X, YI + 1, Col, C2);
    end;
    YF := YF + GF;
    YI := YI + GI;
    if YF > 65535 then begin YF := YF - 65536; Inc(YI); end;
  end;
END;

PROCEDURE BresLine(X0, Y0, X1, Y1 : Integer; Col : Byte);
VAR DX, DY, SX, SY, Err, E2 : Integer;
BEGIN
  DX := Abs(X1 - X0);  DY := -Abs(Y1 - Y0);
  if X0 < X1 then SX := 1 else SX := -1;
  if Y0 < Y1 then SY := 1 else SY := -1;
  Err := DX + DY;
  while True do
  begin
    FbPut(X0, Y0, Col, 15);
    if (X0 = X1) and (Y0 = Y1) then Exit;
    E2 := 2 * Err;
    if E2 >= DY then begin Err := Err + DY; X0 := X0 + SX; end;
    if E2 <= DX then begin Err := Err + DX; Y0 := Y0 + SY; end;
  end;
END;

PROCEDURE SLine(X0, Y0, X1, Y1 : Single; Col : Byte);
{ screen-space line, clipped }
VAR T0, T1, DX, DY : Single;
BEGIN
  T0 := 0.0;  T1 := 1.0;
  DX := X1 - X0;  DY := Y1 - Y0;
  if not ClipT(-DX, X0 - (CL_X0 + 0.5), T0, T1) then Exit;
  if not ClipT( DX, (CL_X1 - 0.5) - X0, T0, T1) then Exit;
  if not ClipT(-DY, Y0 - (CL_Y0 + 0.5), T0, T1) then Exit;
  if not ClipT( DY, (CL_Y1 - 0.5) - Y0, T0, T1) then Exit;
  if T1 < 1.0 then begin X1 := X0 + T1 * DX; Y1 := Y0 + T1 * DY; end;
  if T0 > 0.0 then begin X0 := X0 + T0 * DX; Y0 := Y0 + T0 * DY; end;
  if AAOn then WuLine(X0, Y0, X1, Y1, Col)
  else BresLine(RoundI(X0), RoundI(Y0), RoundI(X1), RoundI(Y1), Col);
END;

{ ===============================================================
  View transform (zoom, pan, twist) -- world units -> screen
  =============================================================== }
PROCEDURE SetView;
VAR A : Single;
BEGIN
  A := Twist * Pi / 180.0;
  CosT := Cos(A);
  SinT := Sin(A);
END;

PROCEDURE W2S(WX, WY : Single; VAR SX, SY : Single);
VAR DX, DY : Single;
BEGIN
  DX := WX - VCX;
  DY := WY - VCY;
  SX := DV_CX + (DX * CosT - DY * SinT) * Zoom;
  SY := DV_CY + (DX * SinT + DY * CosT) * Zoom;
END;

PROCEDURE S2W(SX, SY : Single; VAR WX, WY : Single);
VAR RX, RY : Single;
BEGIN
  RX := (SX - DV_CX) / Zoom;
  RY := (SY - DV_CY) / Zoom;
  WX := VCX + RX * CosT + RY * SinT;
  WY := VCY - RX * SinT + RY * CosT;
END;

PROCEDURE WLine(X0, Y0, X1, Y1 : Single; Col : Byte);
VAR A, B, C, D : Single;
BEGIN
  W2S(X0, Y0, A, B);
  W2S(X1, Y1, C, D);
  SLine(A, B, C, D, Col);
END;

PROCEDURE WDash(X0, Y0, X1, Y1 : Single; Col : Byte);
{ AutoCAD CENTER linetype: 24 dash, 4 gap, 6 dash, 4 gap }
CONST
  PAT : ARRAY[0..3] OF Single = (24.0, 4.0, 6.0, 4.0);
VAR
  L, T, Seg, UX, UY : Single;
  K : Integer;
BEGIN
  L := Sqrt(Sqr(X1 - X0) + Sqr(Y1 - Y0));
  if L < 0.01 then Exit;
  UX := (X1 - X0) / L;
  UY := (Y1 - Y0) / L;
  T := 0.0;
  K := 0;
  while T < L do
  begin
    Seg := PAT[K];
    if T + Seg > L then Seg := L - T;
    if not Odd(K) then
      WLine(X0 + UX * T, Y0 + UY * T, X0 + UX * (T + Seg), Y0 + UY * (T + Seg), Col);
    T := T + PAT[K];
    K := (K + 1) AND 3;
  end;
END;

PROCEDURE WCircle(CX, CY, R : Single; Col : Byte; Dashed : Boolean);
VAR
  N, K : Integer;
  A, PX, PY, QX, QY : Single;
BEGIN
  N := 12 + Round(R * Zoom * 0.6);
  if N > 160 then N := 160;
  if Dashed then N := (N + 3) AND $FFFC;
  PX := CX + R;
  PY := CY;
  for K := 1 to N do
  begin
    A := K * 2.0 * Pi / N;
    QX := CX + R * Cos(A);
    QY := CY + R * Sin(A);
    if not Dashed or ((K MOD 4) <> 0) then     { 3 on, 1 off }
      WLine(PX, PY, QX, QY, Col);
    PX := QX;
    PY := QY;
  end;
END;

PROCEDURE WText(WX, WY : Single; S : STRING; Col : Byte);
VAR SX, SY : Single;
BEGIN
  W2S(WX, WY, SX, SY);
  FbText(RoundI(SX), RoundI(SY), S, Col, True);
END;

PROCEDURE WArrow(TX, TY, FX, FY : Single; Col : Byte);
{ arrow head at (TX,TY), pointing away from (FX,FY) }
VAR L, UX, UY : Single;
BEGIN
  L := Sqrt(Sqr(TX - FX) + Sqr(TY - FY));
  if L < 0.01 then Exit;
  UX := (TX - FX) / L;
  UY := (TY - FY) / L;
  WLine(TX, TY, TX - UX * 9.0 - UY * 3.0, TY - UY * 9.0 + UX * 3.0, Col);
  WLine(TX, TY, TX - UX * 9.0 + UY * 3.0, TY - UY * 9.0 - UX * 3.0, Col);
END;

{ ===============================================================
  The drawing: shaft support bracket, section view
  =============================================================== }
PROCEDURE DrawOutline;
BEGIN
  WLine(BX1 + BCH, BY1, BX2 - BCH, BY1, K_WHITE);
  WLine(BX2 - BCH, BY1, BX2, BY1 + BCH, K_WHITE);
  WLine(BX2, BY1 + BCH, BX2, BY2 - BCH, K_WHITE);
  WLine(BX2, BY2 - BCH, BX2 - BCH, BY2, K_WHITE);
  WLine(BX2 - BCH, BY2, BX1 + BCH, BY2, K_WHITE);
  WLine(BX1 + BCH, BY2, BX1, BY2 - BCH, K_WHITE);
  WLine(BX1, BY2 - BCH, BX1, BY1 + BCH, K_WHITE);
  WLine(BX1, BY1 + BCH, BX1 + BCH, BY1, K_WHITE);
  WCircle(BORE_X, BORE_Y, BORE_R, K_WHITE, False);
END;

FUNCTION HoleX(H : Integer) : Single;
BEGIN
  HoleX := BORE_X + BOLT_R * Cos(Pi / 4.0 + H * Pi / 2.0);
END;

FUNCTION HoleY(H : Integer) : Single;
BEGIN
  HoleY := BORE_Y + BOLT_R * Sin(Pi / 4.0 + H * Pi / 2.0);
END;

PROCEDURE DrawHoles;
VAR H : Integer;
BEGIN
  for H := 0 to 3 do
  begin
    WCircle(HoleX(H), HoleY(H), HOLE_R, K_WHITE, False);
    WLine(HoleX(H) - 13.0, HoleY(H), HoleX(H) + 13.0, HoleY(H), K_CYAN);
    WLine(HoleX(H), HoleY(H) - 13.0, HoleX(H), HoleY(H) + 13.0, K_CYAN);
  end;
END;

PROCEDURE DrawCentrelines;
BEGIN
  WDash(BX1 - 14.0, BORE_Y, BX2 + 14.0, BORE_Y, K_CYAN);
  WDash(BORE_X, BY1 - 14.0, BORE_X, BY2 + 14.0, K_CYAN);
  WCircle(BORE_X, BORE_Y, BOLT_R, K_CYAN, True);
END;

PROCEDURE DrawHatch;
{ ANSI31: 45-degree lines x + y = c, clipped to the chamfered
  outline (convex: 8 half-planes) minus the bore and bolt holes }
CONST
  NH = 8;
VAR
  C, T0, T1, A, B, D, Q, Disc, U0, U1 : Single;
  CA, CB, CD : ARRAY[0..NH - 1] OF Single;   { a*x + b*y <= d }
  S0, S1 : ARRAY[0..7] OF Single;            { kept intervals in x }
  NS, K, J, H : Integer;
  Ok : Boolean;
  HX, HY, HR : Single;

  PROCEDURE Cut(L0, L1 : Single);            { remove [L0,L1] }
  VAR M, N2 : Integer;
      R0, R1 : ARRAY[0..7] OF Single;
  BEGIN
    N2 := 0;
    for M := 0 to NS - 1 do
    begin
      if (L1 <= S0[M]) or (L0 >= S1[M]) then
      begin
        R0[N2] := S0[M]; R1[N2] := S1[M]; Inc(N2);
      end
      else
      begin
        if L0 > S0[M] then begin R0[N2] := S0[M]; R1[N2] := L0; Inc(N2); end;
        if (L1 < S1[M]) and (N2 < 8) then
        begin R0[N2] := L1; R1[N2] := S1[M]; Inc(N2); end;
      end;
    end;
    NS := N2;
    for M := 0 to NS - 1 do begin S0[M] := R0[M]; S1[M] := R1[M]; end;
  END;

BEGIN
  CA[0] := -1; CB[0] :=  0; CD[0] := -BX1;
  CA[1] :=  1; CB[1] :=  0; CD[1] :=  BX2;
  CA[2] :=  0; CB[2] := -1; CD[2] := -BY1;
  CA[3] :=  0; CB[3] :=  1; CD[3] :=  BY2;
  CA[4] := -1; CB[4] := -1; CD[4] := -(BX1 + BY1 + BCH);
  CA[5] :=  1; CB[5] := -1; CD[5] :=  BX2 - BY1 - BCH;
  CA[6] :=  1; CB[6] :=  1; CD[6] :=  BX2 + BY2 - BCH;
  CA[7] := -1; CB[7] :=  1; CD[7] :=  BY2 - BX1 - BCH;
  C := BX1 + BY1 + BCH + HATCH_STEP * 0.5;
  while C < BX2 + BY2 - BCH do
  begin
    { line: x = t, y = C - t }
    T0 := -1.0E6;  T1 := 1.0E6;  Ok := True;
    for K := 0 to NH - 1 do
    begin
      A := CA[K] - CB[K];
      D := CD[K] - CB[K] * C;
      if A = 0.0 then
      begin
        if D < 0.0 then Ok := False;
      end
      else if A > 0.0 then
      begin
        if D / A < T1 then T1 := D / A;
      end
      else if D / A > T0 then T0 := D / A;
    end;
    if Ok and (T1 > T0) then
    begin
      NS := 1;  S0[0] := T0;  S1[0] := T1;
      for H := -1 to 3 do
      begin
        if H < 0 then begin HX := BORE_X; HY := BORE_Y; HR := BORE_R; end
        else begin HX := HoleX(H); HY := HoleY(H); HR := HOLE_R; end;
        { (t-HX)^2 + (C-t-HY)^2 = HR^2 }
        B := HX + C - HY;
        Q := Sqr(HX) + Sqr(C - HY) - Sqr(HR);
        Disc := B * B - 2.0 * Q;
        if Disc > 0.0 then
        begin
          U0 := (B - Sqrt(Disc)) / 2.0;
          U1 := (B + Sqrt(Disc)) / 2.0;
          Cut(U0, U1);
        end;
      end;
      for J := 0 to NS - 1 do
        WLine(S0[J], C - S0[J], S1[J], C - S1[J], K_GREEN);
    end;
    C := C + HATCH_STEP;
  end;
END;

PROCEDURE DrawDims;
VAR H0X, H0Y, BX, BY : Single;
BEGIN
  { overall width, below }
  WLine(BX1, BY2 - BCH + 4.0, BX1, 326.0, K_YELLOW);
  WLine(BX2, BY2 - BCH + 4.0, BX2, 326.0, K_YELLOW);
  WLine(BX1, 322.0, BX2, 322.0, K_YELLOW);
  WArrow(BX1, 322.0, BX2, 322.0, K_YELLOW);
  WArrow(BX2, 322.0, BX1, 322.0, K_YELLOW);
  WText(203.0, 311.0, '370', K_YELLOW);
  { overall height, right }
  WLine(BX2 - BCH + 4.0, BY1, 432.0, BY1, K_YELLOW);
  WLine(BX2 - BCH + 4.0, BY2, 432.0, BY2, K_YELLOW);
  WLine(428.0, BY1, 428.0, BY2, K_YELLOW);
  WArrow(428.0, BY1, 428.0, BY2, K_YELLOW);
  WArrow(428.0, BY2, 428.0, BY1, K_YELLOW);
  WText(433.0, 166.0, '260', K_YELLOW);
  { bore diameter: long shallow leader }
  BX := BORE_X + BORE_R * 0.7071;
  BY := BORE_Y - BORE_R * 0.7071;
  WLine(BX, BY, 448.0, 114.0, K_YELLOW);
  WLine(448.0, 114.0, 500.0, 114.0, K_YELLOW);
  WArrow(BX, BY, 448.0, 114.0, K_YELLOW);
  WText(452.0, 103.0, 'O110', K_YELLOW);
  { bolt holes }
  H0X := HoleX(3) + HOLE_R * 0.7071;
  H0Y := HoleY(3) - HOLE_R * 0.7071;
  WLine(H0X, H0Y, 448.0, 72.0, K_YELLOW);
  WLine(448.0, 72.0, 500.0, 72.0, K_YELLOW);
  WArrow(H0X, H0Y, 448.0, 72.0, K_YELLOW);
  WText(452.0, 61.0, '4xM8', K_YELLOW);
END;

PROCEDURE DrawTitle;
BEGIN
  WLine(300.0, 336.0, 513.0, 336.0, K_WHITE);
  WLine(513.0, 336.0, 513.0, 395.0, K_WHITE);
  WLine(513.0, 395.0, 300.0, 395.0, K_WHITE);
  WLine(300.0, 395.0, 300.0, 336.0, K_WHITE);
  WLine(300.0, 352.0, 513.0, 352.0, K_WHITE);
  WLine(300.0, 368.0, 513.0, 368.0, K_WHITE);
  WText(305.0, 340.0, 'SHAFT SUPPORT BRACKET', K_YELLOW);
  WText(305.0, 356.0, 'DWG SHB-042-A  SCALE 1:1', K_GREY);
  WText(305.0, 372.0, 'ST52-3  REV A  1991', K_GREY);
  WText(305.0, 384.0, 'Edsun ADV7146 CEG', K_GREY);
END;

PROCEDURE DrawGrid;
{ dot grid every 20 units, only on empty pixels (behind everything) }
VAR
  WX0, WY0, WX1, WY1, GX, GY, SX, SY : Single;
  K : Integer;
  PX, PY : ARRAY[0..3] OF Single;
BEGIN
  if 20.0 * Zoom < 8.0 then Exit;
  S2W(CL_X0, CL_Y0, PX[0], PY[0]);
  S2W(CL_X1, CL_Y0, PX[1], PY[1]);
  S2W(CL_X0, CL_Y1, PX[2], PY[2]);
  S2W(CL_X1, CL_Y1, PX[3], PY[3]);
  WX0 := PX[0]; WX1 := PX[0]; WY0 := PY[0]; WY1 := PY[0];
  for K := 1 to 3 do
  begin
    if PX[K] < WX0 then WX0 := PX[K];
    if PX[K] > WX1 then WX1 := PX[K];
    if PY[K] < WY0 then WY0 := PY[K];
    if PY[K] > WY1 then WY1 := PY[K];
  end;
  GX := FloorI(WX0 / 20.0) * 20.0;
  while GX <= WX1 do
  begin
    GY := FloorI(WY0 / 20.0) * 20.0;
    while GY <= WY1 do
    begin
      W2S(GX, GY, SX, SY);
      FbBg(RoundI(SX), RoundI(SY), K_DGREY);
      GY := GY + 20.0;
    end;
    GX := GX + 20.0;
  end;
END;

PROCEDURE DrawCrosshair;
{ AutoCAD cursor at the bore centre, behind the entities }
VAR SX, SY : Single;
    X, Y, CX, CY : Integer;
BEGIN
  W2S(BORE_X, BORE_Y, SX, SY);
  CX := RoundI(SX);  CY := RoundI(SY);
  if (CX < CL_X0) or (CX > CL_X1) or (CY < CL_Y0) or (CY > CL_Y1) then Exit;
  for X := CL_X0 to CL_X1 do FbBg(X, CY, K_DGREY);
  for Y := CL_Y0 to CL_Y1 do FbBg(CX, Y, K_DGREY);
  for X := CX - 5 to CX + 5 do
  begin
    FbBg(X, CY - 5, K_DGREY);
    FbBg(X, CY + 5, K_DGREY);
  end;
  for Y := CY - 5 to CY + 5 do
  begin
    FbBg(CX - 5, Y, K_DGREY);
    FbBg(CX + 5, Y, K_DGREY);
  end;
END;

PROCEDURE DrawScene;
BEGIN
  FbClear(VP_X1 + 1, VP_Y1 + 1, VP_X2 - 1, VP_Y2 - 1);
  DrawHatch;
  DrawCentrelines;
  DrawOutline;
  DrawHoles;
  DrawDims;
  DrawTitle;
  DrawCrosshair;
  DrawGrid;
END;

{ ===============================================================
  Screen chrome (solid pixels only)
  =============================================================== }
PROCEDURE DrawMenu;
CONST
  ROOT : ARRAY[0..16] OF STRING[9] = (
    'AutoCAD', '* * * *', ' BLOCKS', ' DIM:', ' DISPLAY', ' DRAW',
    ' EDIT', ' INQUIRY', ' LAYER:', ' MVIEW', ' PLOT', ' SETTINGS',
    ' SURFACES', ' UCS:', ' UTILITY', ' ASHADE', ' SAVE:');
  SUB : ARRAY[0..4] OF STRING[9] = (
    ' LINE:', ' ARC:', ' CIRCLE:', ' HATCH:', ' DIM:');
VAR K : Integer;
BEGIN
  FbVLine(VP_X2, 0, VP_Y2, K_GREY);
  for K := 0 to 16 do
    if K = 0 then FbText(SM_X1 + 32, 4, ROOT[0], K_WHITE, False)
    else if K = 5 then
    begin
      FbBar(SM_X1 + 2, K * 16 + 1, SM_X2 - 2, K * 16 + 14, K_CYAN);
      FbText(SM_X1 + 8, K * 16 + 4, ROOT[K], K_BLACK, False);
    end
    else FbText(SM_X1 + 8, K * 16 + 4, ROOT[K], K_GREY, False);
  FbHLine(SM_X1 + 4, SM_X2 - 4, 17 * 16 + 1, K_CYAN);
  FbText(SM_X1 + 8, 17 * 16 + 6, ' DRAW', K_CYAN, False);
  for K := 0 to 4 do
    FbText(SM_X1 + 8, (18 + K) * 16 + 6, SUB[K], K_GREY, False);
END;

PROCEDURE DrawBadge;
BEGIN
  FbBar(SM_X1 + 1, 366, SM_X2, VP_Y2, K_BLACK);
  FbHLine(SM_X1 + 4, SM_X2 - 4, 367, K_DGREY);
  FbText(SM_X1 + 24, 374, 'EDSUN CEG', K_GREY, False);
  if AAOn then FbText(SM_X1 + 52, 388, 'ON', K_GREEN, False)
  else FbText(SM_X1 + 48, 388, 'OFF', K_RED, False);
END;

PROCEDURE DrawStatus;
BEGIN
  FbBar(0, 0, VP_X2 - 1, VP_Y1 - 1, K_BLACK);
  FbText(4, 4, ' 215.0000,170.0000', K_CYAN, False);
  FbText(208, 4, 'LAYER 0', K_CYAN, False);
  FbText(280, 4, 'ORTHO  SNAP', K_CYAN, False);
  FbText(400, 4, 'Z' + FStr(Zoom, 2) + ' T' + IStr(Round(Twist)), K_CYAN, False);
END;

PROCEDURE DrawCommand;
VAR S : STRING;
BEGIN
  FbBar(0, CP_Y1, SW - 1, SH - 1, K_BLACK);
  if HaveBench then
  begin
    FbText(4, CP_Y1 + 4,  BenchTxt[0], K_WHITE, False);
    FbText(4, CP_Y1 + 20, BenchTxt[1], K_GREY, False);
    FbText(4, CP_Y1 + 36, BenchTxt[2], K_GREY, False);
    FbText(4, CP_Y1 + 52, BenchTxt[3], K_GREY, False);
  end
  else
  begin
    FbText(4, CP_Y1 + 4,  'Command: HATCH  Pattern (? or name/U,style) <ANSI31>:', K_GREY, False);
    FbText(4, CP_Y1 + 20, 'Scale for pattern <1.0000>:   Angle for pattern <0>:', K_GREY, False);
    FbText(4, CP_Y1 + 36, 'Select objects: 1 found', K_GREY, False);
    if not AAOn then S := 'CEG off, plain 16 colours'
    else if ThinOn then S := 'CEG Mode C, thin (voltage-like)'
    else S := 'CEG Mode C, light-linear';
    {$IFDEF HARDWARE}
    S := 'Command: REGEN  ' + FStr(RegenTicks * 0.0549, 2) + ' s   ' + S;
    {$ELSE}
    S := 'Command: REGEN   ' + S;
    {$ENDIF}
    FbText(4, CP_Y1 + 52, S, K_WHITE, False);
  end;
  FbText(4, CP_Y1 + 68,
    '[A]CEG [L]Lin/Thin [+-]Zoom [Arrows]Pan [ ]Twist [Home]Reset [B]Bench [Esc]', K_YELLOW, False);
END;

{ ===============================================================
  Mode C scanline encoder
  =============================================================== }
VAR
  EA, EB, ELast : Byte;
  ELastSolid : Boolean;
  EFaint : Boolean;         { last chosen code shows < 0.35 of its colour }
  CodeTab : ARRAY[0..8191] OF Byte;  { [A,B,F,cov] -> code + 128 * faint }
  BgMax, FullMin : Byte;    { coverage class limits (depend on ThinOn) }
  ClsTab : ARRAY[0..255] OF Byte;    { pixel -> 0 empty, 1 full, 2 edge }
  Fr : PFbRow;

PROCEDURE ESolid(X : Integer; S : Byte);
BEGIN
  if ELastSolid then EA := ELast;        { visible: A := left neighbour }
  EB := S;                               { hidden or not: B := S        }
  ELastSolid := True;
  ELast := S;
  Row[X] := S;
END;

PROCEDURE ECode(X : Integer; C : Byte);
BEGIN
  Row[X] := C;
  ELastSolid := False;
END;

PROCEDURE ESolidsK(X0, X1 : Integer);
{ a run of visible black solids; Row[] is pre-zeroed }
BEGIN
  if X1 < X0 then Exit;
  if ELastSolid then EA := ELast;
  if X1 > X0 then EA := K_BLACK;
  EB := K_BLACK;
  ELastSolid := True;
  ELast := K_BLACK;
END;

PROCEDURE BuildCodeTab;
{ For every pair (A,B), colour F and coverage: the code whose mix is
  nearest the target, in integer light units (0..1000) -- built once,
  so the encoder needs no floating point.  ThinOn: the target is
  coverage taken as VOLTAGE fraction (like gamma-naive software AA:
  thinner lines); otherwise coverage = light fraction (what Mode C
  physically does). }
VAR
  A, B, F, Cv, C, Ch, Best : Integer;
  LI : ARRAY[0..7, 0..2] OF Integer;
  Disp : ARRAY[8..15, 0..2] OF Integer;
  T : ARRAY[0..2] OF Integer;
  W : ARRAY[0..15] OF Single;
  D, BD, SumF, SumD : LongInt;
BEGIN
  for A := 0 to 7 do
    for Ch := 0 to 2 do LI[A, Ch] := Round(Lt[A, Ch] * 1000.0);
  for Cv := 0 to 15 do
    if ThinOn and (Cv > 0) then W[Cv] := Exp(CMC_GAMMA * Ln(Cv / 15.0))
    else W[Cv] := Cv / 15.0;
  for A := 0 to 7 do
    for B := 0 to 7 do
    begin
      for C := 8 to 15 do
        for Ch := 0 to 2 do
          Disp[C, Ch] := Round(ShA[C] * LI[A, Ch] + (1.0 - ShA[C]) * LI[B, Ch]);
      for F := 0 to 7 do
      begin
        SumF := LongInt(LI[F, 0]) + LI[F, 1] + LI[F, 2];
        for Cv := 0 to 15 do
        begin
          for Ch := 0 to 2 do T[Ch] := Round(LI[F, Ch] * W[Cv]);
          Best := 15;
          BD := 999999;
          for C := 8 to 15 do
          begin
            D := LongInt(Abs(Disp[C, 0] - T[0])) + Abs(Disp[C, 1] - T[1]) +
                 Abs(Disp[C, 2] - T[2]);
            if D < BD then begin BD := D; Best := C; end;
          end;
          SumD := LongInt(Disp[Best, 0]) + Disp[Best, 1] + Disp[Best, 2];
          if (SumF = 0) or (SumD * 100 < SumF * 35) then Best := Best + 128;
          CodeTab[((A * 8 + B) * 8 + F) * 16 + Cv] := Best;
        end;
      end;
    end;
  if ThinOn then begin BgMax := 3; FullMin := 15; end
  else begin BgMax := 1; FullMin := 14; end;
  for A := 0 to 255 do
    if (A AND 15) <= BgMax then ClsTab[A] := 0
    else if (A AND 15) >= FullMin then ClsTab[A] := 1
    else ClsTab[A] := 2;
END;

FUNCTION BestCode(F, Cov : Byte) : Byte;
VAR V : Byte;
BEGIN
  V := CodeTab[((EA * 8 + EB) * 8 + F) * 16 + Cov];
  EFaint := V >= 128;
  BestCode := V AND 127;
END;

FUNCTION UsableBg : Boolean;
BEGIN
  UsableBg := (EA = K_BLACK) or (EB = K_BLACK);
END;

FUNCTION UsableEdge(F : Byte) : Boolean;
BEGIN
  UsableEdge := ((EA = F) and (EB = K_BLACK)) or ((EA = K_BLACK) and (EB = F));
END;

FUNCTION UsableFull(F : Byte) : Boolean;
BEGIN
  UsableFull := (EA = F) or (EB = F);
END;

PROCEDURE EncBg(S, E, NCl : Integer; NCol : Byte);
VAR N, X : Integer;
    Ready : Boolean;
BEGIN
  N := E - S + 1;
  if ELastSolid then
  begin
    if (NCl = 2) and (N >= 4) then
    begin
      ESolidsK(S, E - 2);                 { >= 2 solids: pair (K,K) }
      ECode(E - 1, BestCode(K_BLACK, 0)); { shows K exactly         }
      ESolid(E, NCol);                    { hidden: pair (K,NCol)   }
    end
    else ESolidsK(S, E);
  end
  else if EFaint and (((NCl = 2) and (N >= 3)) or ((NCl <> 2) and (N >= 1)))
          and (EA = K_BLACK) then
  begin
    { faint tail: one hidden black solid repeats the faint last
      pixel once.  Judged in voltage (close to perceived lightness):
      0.35^0.4 = 0.66 = two 6 % pixels (2 x (1/16)^0.4) }
    ESolid(S, K_BLACK);                   { hidden: pair (K,K)      }
    if NCl = 2 then
    begin
      ESolidsK(S + 1, E - 2);
      ECode(E - 1, BestCode(K_BLACK, 0));
      ESolid(E, NCol);
    end
    else ESolidsK(S + 1, E);
  end
  else if ((NCl = 2) and (N >= 4)) or ((NCl <> 2) and (N >= 2)) then
  begin
    ECode(S, BestCode(K_BLACK, 0));       { nearest black (6 %)     }
    ESolid(S + 1, K_BLACK);               { hidden: B := K          }
    if NCl = 2 then
    begin
      ESolidsK(S + 2, E - 2);
      ECode(E - 1, BestCode(K_BLACK, 0));
      ESolid(E, NCol);
    end
    else ESolidsK(S + 2, E);
  end
  else
  begin
    { short gap after a code }
    if NCl = 2 then Ready := UsableEdge(NCol)
    else if NCl = 1 then Ready := UsableFull(NCol)
    else Ready := True;
    if Ready then
      for X := S to E do ECode(X, BestCode(K_BLACK, 0))
    else
    begin
      for X := S to E - 1 do ECode(X, BestCode(K_BLACK, 0));
      ESolid(E, NCol);
    end;
  end;
END;

PROCEDURE EncFull(S, E : Integer; F : Byte; NCl : Integer);
VAR X : Integer;
BEGIN
  if NCl = 2 then
  begin
    { an edge follows: keep a (K,F) pair, use codes once it is set }
    for X := S to E do
      if UsableFull(F) and ((EA = K_BLACK) or (EB = K_BLACK) or (EA = EB)) then
        ECode(X, BestCode(F, 15))
      else ESolid(X, F);
  end
  else
  begin
    { exact solids; after a code, first pixel is a code so the
      hidden solid that follows repeats a near-F value }
    X := S;
    if not ELastSolid and UsableFull(F) then
    begin
      ECode(X, BestCode(F, 15));
      Inc(X);
    end;
    while X <= E do
    begin
      ESolid(X, F);
      Inc(X);
    end;
  end;
END;

PROCEDURE EncEdge(S, E : Integer; F : Byte);
VAR X : Integer;
    Cov : Byte;
BEGIN
  for X := S to E do
  begin
    Cov := Fr^[X] AND 15;
    if UsableEdge(F) then ECode(X, BestCode(F, Cov))
    else if ELastSolid then
    begin
      if (Cov >= 8) and (ELast <> F) then ESolid(X, F)  { visible F }
      else ECode(X, BestCode(F, Cov));
    end
    else if UsableFull(F) then ESolid(X, K_BLACK) { (F,F)/(F,X): B := K }
    else ESolid(X, F);                    { hidden, shows previous   }
  end;
END;

{$IFDEF HARDWARE}
FUNCTION ScanEmpty(VAR Buf; Start, Limit : Integer; Th : Byte) : Integer; assembler;
{ first index >= Start whose coverage is > Th, or Limit }
ASM
  les  di, Buf
  mov  bx, Start
  mov  cx, Limit
  mov  ah, Th
@l:
  cmp  bx, cx
  jge  @done
  mov  al, es:[di+bx]
  and  al, 15
  cmp  al, ah
  ja   @done
  inc  bx
  jmp  @l
@done:
  mov  ax, bx
END;

PROCEDURE ThreshRow(VAR Src; VAR Dst; N : Word); assembler;
{ CEG off: colour where coverage >= 8, else black }
ASM
  push ds
  lds  si, Src
  les  di, Dst
  mov  cx, N
  cld
@l:
  lodsb
  mov  ah, al
  and  ah, 15
  cmp  ah, 8
  jb   @z
  shr  al, 1
  shr  al, 1
  shr  al, 1
  shr  al, 1
  jmp  @s
@z:
  xor  al, al
@s:
  stosb
  loop @l
  pop  ds
END;
{$ELSE}
FUNCTION ScanEmpty(VAR Buf; Start, Limit : Integer; Th : Byte) : Integer;
VAR P : PFbRow;
BEGIN
  P := @Buf;
  while (Start < Limit) and ((P^[Start] AND 15) <= Th) do Inc(Start);
  ScanEmpty := Start;
END;

PROCEDURE ThreshRow(VAR Src; VAR Dst; N : Word);
VAR S : PFbRow;
    X : Integer;
BEGIN
  S := @Src;
  for X := 0 to N - 1 do
    if (S^[X] AND 15) >= 8 then TRowC(Dst)[X] := S^[X] SHR 4
    else TRowC(Dst)[X] := 0;
END;
{$ENDIF}

{$IFDEF HARDWARE}
VAR
  ShRow : ARRAY[0..SW - 1] OF Byte;   { copy of the shadow row in DS }

PROCEDURE EncAsm; assembler;
{ The scanline encoder of EncodeRow (x 0..VP_X2) in BASM, decision for
  decision the same as the Pascal version below (checked byte for byte
  against it).  Row[0..VP_X2] must be zeroed by the caller.
  Reads ShRow (the shadow row copied into the data segment, so one
  index register DI addresses both it and Row).
  Registers: BL = A, BH = B, DL = last solid,
  DH bit0 = last pixel was a solid, bit1 = last code was faint,
  DI = x.  Subroutines are near (call/retn). }
CONST
  XEND = VP_X2 + 1;
VAR
  X, E, N : Integer;
  RCls, Col, NCl, NCol : Byte;   { not 'Cl': BASM reads that as register CL }
ASM
  xor  bx, bx
  xor  dl, dl
  mov  dh, 1
  mov  X, 0
@main:
  mov  di, X
  cmp  di, XEND
  jl   @cont
  jmp  @exit
@cont:
  mov  al, byte ptr ShRow[di]
  mov  ah, al
  shr  ah, 4
  mov  Col, ah
  mov  ch, al                      { V }
  push bx
  xor  bh, bh
  mov  bl, al
  mov  al, byte ptr ClsTab[bx]
  pop  bx
  mov  RCls, al
  cmp  al, 0
  jne  @nonempty
  mov  ah, BgMax
  push ds
  pop  es
@sc:
  inc  di
  cmp  di, XEND
  jge  @scd
  mov  cl, byte ptr ShRow[di]
  and  cl, 15
  cmp  cl, ah
  ja   @scd
  { skip a run of zero bytes with the string unit }
  mov  cx, XEND - 1
  sub  cx, di                      { bytes after DI }
  jle  @sc
  lea  di, ShRow[di + 1]
  xor  al, al
  cld
  repe scasb
  jne  @scz                        { stopped on a non-zero byte }
  inc  di                          { all zero: DI = end + 1 }
@scz:
  dec  di                          { DI -> the byte that stopped it }
  sub  di, offset ShRow
  dec  di                          { @sc increments first }
  jmp  @sc
@scd:
  dec  di
  mov  E, di
  jmp  @next
@nonempty:
@run:
  inc  di
  cmp  di, XEND
  jge  @rd
  mov  cl, byte ptr ShRow[di]
  mov  al, cl
  xor  al, ch
  test al, 0F0h
  jnz  @rd
  push bx
  xor  bh, bh
  mov  bl, cl
  mov  al, byte ptr ClsTab[bx]
  pop  bx
  cmp  al, RCls
  je   @run
@rd:
  dec  di
  mov  E, di
@next:
  inc  di
  cmp  di, XEND
  jge  @atend
  mov  cl, byte ptr ShRow[di]
  mov  al, cl
  shr  al, 4
  mov  NCol, al
  push bx
  xor  bh, bh
  mov  bl, cl
  mov  al, byte ptr ClsTab[bx]
  pop  bx
  mov  NCl, al
  jmp  @disp
@atend:
  mov  NCl, 1
  mov  NCol, K_GREY
@disp:
  mov  ax, E
  sub  ax, X
  mov  N, ax                       { N = E - X }
  test dh, 1
  jz   @slow
  mov  al, RCls
  cmp  al, 0
  jne  @fp2
  cmp  NCl, 2
  jne  @fpbg
  cmp  N, 3
  jge  @slow
@fpbg:
  cmp  N, 0
  jg   @fpbg1
  mov  bl, dl
  jmp  @fpbg2
@fpbg1:
  xor  bl, bl
@fpbg2:
  xor  bh, bh
  xor  dl, dl
  jmp  @adv
@fp2:
  cmp  al, 1
  jne  @slow
  cmp  NCl, 2
  je   @slow
  mov  al, Col
  mov  di, X
  mov  cx, N
  inc  cx
@fl:
  mov  byte ptr Row[di], al
  inc  di
  loop @fl
  cmp  N, 0
  jg   @fp2a
  mov  bl, dl
  jmp  @fp2b
@fp2a:
  mov  bl, al
@fp2b:
  mov  bh, al
  mov  dl, al
  jmp  @adv
@slow:
  mov  al, RCls
  cmp  al, 0
  jne  @sl1
  jmp  @bg
@sl1:
  cmp  al, 1
  jne  @sl2
  jmp  @full
@sl2:
  jmp  @edgerun
@adv:
  mov  ax, E
  inc  ax
  mov  X, ax
  jmp  @main

{ ---------- empty run (EncBg) ---------- }
@bg:
  test dh, 1
  jz   @bgnls
  cmp  NCl, 2
  jne  @bglsall
  cmp  N, 3
  jl   @bglsall
  mov  di, X
  mov  cx, E
  sub  cx, 2
  call @esolk
  call @etail
  jmp  @adv
@bglsall:
  mov  di, X
  mov  cx, E
  call @esolk
  jmp  @adv
@bgnls:
  test dh, 2
  jz   @bgc3
  cmp  bl, 0
  jne  @bgc3
  cmp  NCl, 2
  jne  @bgfok
  cmp  N, 2
  jl   @bgc3
@bgfok:
  mov  di, X
  xor  al, al
  call @esol
  mov  di, X
  inc  di
  mov  cx, E
  cmp  NCl, 2
  jne  @bgfrest
  sub  cx, 2
  call @esolk
  call @etail
  jmp  @adv
@bgfrest:
  call @esolk
  jmp  @adv
@bgc3:
  cmp  NCl, 2
  jne  @bgc3b
  cmp  N, 3
  jl   @bgc4
  jmp  @bgc3do
@bgc3b:
  cmp  N, 1
  jl   @bgc4
@bgc3do:
  xor  ax, ax
  call @ebest
  mov  di, X
  call @ecod
  inc  di
  xor  al, al
  call @esol
  mov  di, X
  add  di, 2
  mov  cx, E
  cmp  NCl, 2
  jne  @bgc3r
  sub  cx, 2
  call @esolk
  call @etail
  jmp  @adv
@bgc3r:
  call @esolk
  jmp  @adv
@bgc4:
  mov  al, NCol
  cmp  NCl, 2
  jne  @bgr1
  call @euse
  jmp  @bgr
@bgr1:
  cmp  NCl, 1
  jne  @bgrt
  call @eusf
  jmp  @bgr
@bgrt:
  mov  al, 1
@bgr:
  mov  di, X
  cmp  al, 0
  je   @bgnrl
@bgrl:
  cmp  di, E
  jle  @bgrl1
  jmp  @adv
@bgrl1:
  xor  ax, ax
  call @ebest
  call @ecod
  inc  di
  jmp  @bgrl
@bgnrl:
  cmp  di, E
  jge  @bgnre
  xor  ax, ax
  call @ebest
  call @ecod
  inc  di
  jmp  @bgnrl
@bgnre:
  mov  al, NCol
  call @esol
  jmp  @adv

{ ---------- full run (EncFull) ---------- }
@full:
  mov  di, X
  cmp  NCl, 2
  jne  @fub
@ful:
  cmp  di, E
  jle  @ful1
  jmp  @adv
@ful1:
  mov  al, Col
  cmp  bl, al
  je   @fuu1
  cmp  bh, al
  jne  @fus
@fuu1:
  cmp  bl, 0
  je   @fuc
  cmp  bh, 0
  je   @fuc
  cmp  bl, bh
  je   @fuc
@fus:
  mov  al, Col
  call @esol
  inc  di
  jmp  @ful
@fuc:
  mov  al, Col
  mov  ah, 15
  call @ebest
  call @ecod
  inc  di
  jmp  @ful
@fub:
  test dh, 1
  jnz  @fubs
  mov  al, Col
  cmp  bl, al
  je   @fubc
  cmp  bh, al
  jne  @fubs
@fubc:
  mov  al, Col
  mov  ah, 15
  call @ebest
  call @ecod
  inc  di
@fubs:
  cmp  di, E
  jle  @fubs1
  jmp  @adv
@fubs1:
  mov  al, Col
  call @esol
  inc  di
  jmp  @fubs

{ ---------- edge run (EncEdge) ---------- }
@edgerun:
  mov  di, X
@edl:
  cmp  di, E
  jle  @edl1
  jmp  @adv
@edl1:
  mov  ah, byte ptr ShRow[di]
  and  ah, 15
  mov  al, Col
  cmp  bl, al
  jne  @edu2
  cmp  bh, 0
  je   @edcode
@edu2:
  cmp  bl, 0
  jne  @ednu
  cmp  bh, al
  je   @edcode
@ednu:
  test dh, 1
  jz   @ednls
  cmp  ah, 8
  jb   @edcode
  cmp  dl, al
  je   @edcode
  call @esol
  inc  di
  jmp  @edl
@ednls:
  cmp  bl, al
  je   @edk
  cmp  bh, al
  je   @edk
  call @esol
  inc  di
  jmp  @edl
@edk:
  xor  al, al
  call @esol
  inc  di
  jmp  @edl
@edcode:
  call @ebest
  call @ecod
  inc  di
  jmp  @edl

{ ---------- subroutines ---------- }
@esol:                            { AL = colour, DI = x }
  mov  byte ptr Row[di], al
  test dh, 1
  jz   @so1
  mov  bl, dl
@so1:
  mov  bh, al
  mov  dl, al
  or   dh, 1
  retn
@ecod:                             { AL = code, DI = x }
  mov  byte ptr Row[di], al
  and  dh, 0FEh
  retn
@esolk:                          { black solids DI..CX (Row is 0) }
  cmp  cx, di
  jl   @skr
  test dh, 1
  jz   @sk1
  mov  bl, dl
@sk1:
  cmp  cx, di
  jle  @sk2
  xor  bl, bl
@sk2:
  xor  bh, bh
  xor  dl, dl
  or   dh, 1
@skr:
  retn
@ebest:                             { AL = F, AH = cov -> AL = code }
  push cx
  push di
  xor  cx, cx
  mov  cl, bl
  shl  cx, 3
  or   cl, bh
  shl  cx, 3
  or   cl, al
  shl  cx, 4
  or   cl, ah
  mov  di, cx
  mov  al, byte ptr CodeTab[di]
  and  dh, 0FDh
  test al, 80h
  jz   @be1
  or   dh, 2
  and  al, 7Fh
@be1:
  pop  di
  pop  cx
  retn
@etail:                            { code(E-1, best K), solid(E, NCol) }
  xor  ax, ax
  call @ebest
  mov  di, E
  dec  di
  call @ecod
  inc  di
  mov  al, NCol
  call @esol
  retn
@euse:                           { AL = F -> AL = 1 if pair (K,F) }
  cmp  bl, al
  jne  @ue2
  cmp  bh, 0
  je   @uyes
@ue2:
  cmp  bl, 0
  jne  @uno
  cmp  bh, al
  je   @uyes
@uno:
  xor  al, al
  retn
@uyes:
  mov  al, 1
  retn
@eusf:                           { AL = F -> AL = 1 if F in pair }
  cmp  bl, al
  je   @uyes
  cmp  bh, al
  je   @uyes
  xor  al, al
  retn
@exit:
END;
{$ENDIF}

VAR
  EncMenu : Boolean;   { also convert the chrome right of the drawing }

PROCEDURE EncodeRow(Y : Integer);
{ Only the drawing area (x 0..VP_X2, viewport rows) goes through the
  CEG encoder -- everything else is solid chrome and is copied as
  plain colours, as a real driver would leave menus and text alone.
  The frame line at x = VP_X2 is a visible solid after black solids,
  so the menu always starts from a known pair. }
CONST
  XE_ = VP_X2 + 1;                       { encoder stops here }
VAR
  X, E, Cl, NCl : Integer;
  V, V2, Col, NCol : Byte;
BEGIN
  Fr := Fb[Y];
  if (Y <= VP_Y1) or (Y >= VP_Y2) then
  begin
    ThreshRow(Fr^, Row, SW);
    Exit;
  end;
  if not AAOn then
  begin
    if EncMenu then ThreshRow(Fr^, Row, SW)
    else ThreshRow(Fr^, Row, XE_);
    Exit;
  end;
  FillChar(Row, XE_, 0);
  {$IFDEF HARDWARE}
  if UseAsm then
  begin
    Move(Fr^, ShRow, XE_);
    EncAsm;
    if EncMenu then ThreshRow(Fr^[XE_], Row[XE_], SW - XE_);
    Exit;
  end;
  {$ENDIF}
  EA := K_BLACK;  EB := K_BLACK;  ELast := K_BLACK;  ELastSolid := True;
  X := 0;
  while X < XE_ do
  begin
    V := Fr^[X];
    Cl := ClsTab[V];
    Col := V SHR 4;
    E := X;
    if Cl = 0 then
      E := ScanEmpty(Fr^, X + 1, XE_, BgMax) - 1
    else
    begin
      while (E + 1 < XE_) and (ClsTab[Fr^[E + 1]] = Cl) and
            (((Fr^[E + 1] XOR V) AND $F0) = 0) do Inc(E);
    end;
    if E + 1 < XE_ then
    begin
      V2 := Fr^[E + 1];
      NCl := ClsTab[V2];
      NCol := V2 SHR 4;
    end
    else
    begin
      NCl := 1;                          { the frame line, a solid }
      NCol := K_GREY;
    end;
    { inline fast paths for the common all-solid cases }
    if ELastSolid and (Cl = 0) and not ((NCl = 2) and (E - X >= 3)) then
    begin
      if E > X then EA := K_BLACK else EA := ELast;
      EB := K_BLACK;
      ELast := K_BLACK;
    end
    else if ELastSolid and (Cl = 1) and (NCl <> 2) then
    begin
      FillChar(Row[X], E - X + 1, Col);
      if E > X then EA := Col else EA := ELast;
      EB := Col;
      ELast := Col;
    end
    else
      case Cl of
        0: EncBg(X, E, NCl, NCol);
        1: EncFull(X, E, Col, NCl);
        2: EncEdge(X, E, Col);
      end;
    X := E + 1;
  end;
  if EncMenu then ThreshRow(Fr^[XE_], Row[XE_], SW - XE_);
END;

{ ===============================================================
  Output
  =============================================================== }
PROCEDURE MeasureRow(Y, X0, X1 : Integer);
{ FPC: displayed green voltage vs intended, from the chip model }
{$IFDEF FRONTLINUX}
VAR X : Integer;
    V : Byte;
    Want : Integer;
{$ENDIF}
BEGIN
  {$IFDEF FRONTLINUX}
  for X := X0 to X1 do
  begin
    V := Fb[Y]^[X];
    if ThinOn then Want := Round(PAL[V SHR 4, 1] * (V AND 15) / 15.0)
    else Want := CmcVolt(Lt[V SHR 4, 1] * (V AND 15) / 15.0);
    Inc(ErrN);
    if Abs(Want - CmcOut[X]) > 32 then Inc(ErrBig);
    ErrSum := ErrSum + Abs(Want - CmcOut[X]);
    if (V AND 15) >= 8 then ErrAli := ErrAli + Abs(Want - PAL[V SHR 4, 1])
    else ErrAli := ErrAli + Want;
  end;
  {$ENDIF}
END;

PROCEDURE Present(Y0, Y1, X0, X1 : Integer);
VAR Y : Integer;
BEGIN
  EncMenu := X1 > VP_X2;
  for Y := Y0 to Y1 do
  begin
    EncodeRow(Y);
    CmcPutSpan(Y, Row, X0, X1);
    if AAOn and (Y > VP_Y1) and (Y < VP_Y2) then
      MeasureRow(Y, 1, VP_X2 - 1);
  end;
END;

PROCEDURE RenderAll;
BEGIN
  FbClear(0, 0, SW - 1, SH - 1);
  DrawStatus;
  DrawMenu;
  DrawBadge;
  FbHLine(VP_X1, VP_X2, VP_Y1, K_GREY);
  FbHLine(VP_X1, VP_X2, VP_Y2, K_GREY);
  FbVLine(VP_X1, VP_Y1, VP_Y2, K_GREY);
  FbVLine(VP_X2, VP_Y1, VP_Y2, K_GREY);
  ErrN := 0;  ErrBig := 0;  ErrSum := 0.0;  ErrAli := 0.0;
  RegenTicks := Ticks;
  DrawScene;
  Present(VP_Y1 + 1, VP_Y2 - 1, 0, SW - 1);     { each row encoded once }
  RegenTicks := Ticks - RegenTicks;
  DrawCommand;
  Present(0, VP_Y1, 0, SW - 1);
  Present(VP_Y2, SH - 1, 0, SW - 1);
END;

PROCEDURE RenderView;
{ zoom/pan/twist: only the viewport (and the status/command text) }
BEGIN
  ErrN := 0;  ErrBig := 0;  ErrSum := 0.0;  ErrAli := 0.0;
  RegenTicks := Ticks;
  DrawScene;
  Present(VP_Y1 + 1, VP_Y2 - 1, 0, VP_X2);
  RegenTicks := Ticks - RegenTicks;
  DrawStatus;
  Present(0, VP_Y1 - 1, 0, VP_X2);
  DrawCommand;
  Present(CP_Y1, SH - 1, 0, SW - 1);
END;

{ ===============================================================
  Benchmark: per regen, average of 3, in ms (55 ms clock ticks)
  =============================================================== }
{$IFDEF HARDWARE}
PROCEDURE DirectBlit;
{ the "BGI way" for comparison: clear the viewport and write every
  aliased pixel straight to VRAM with bit mask + set/reset }
VAR X, Y : Integer;
    V : Byte;
    Ofs : Word;
    Dummy : Byte;
BEGIN
  Port[$03C4] := 2;  Port[$03C5] := $0F;
  for Y := VP_Y1 + 1 to VP_Y2 - 1 do
    FillChar(Mem[$A000 : Y * 80], 65, 0);
  Port[$03CE] := 1;  Port[$03CF] := $0F;          { enable set/reset }
  for Y := VP_Y1 + 1 to VP_Y2 - 1 do
    for X := VP_X1 + 1 to VP_X2 - 1 do
    begin
      V := Fb[Y]^[X];
      if (V AND 15) >= 8 then
      begin
        Ofs := Y * 80 + (X SHR 3);
        Port[$03CE] := 0;  Port[$03CF] := V SHR 4;
        Port[$03CE] := 8;  Port[$03CF] := $80 SHR (X AND 7);
        Dummy := Mem[$A000 : Ofs];
        Mem[$A000 : Ofs] := $FF;
      end;
    end;
  CmcGcSetup;
END;
{$ENDIF}

FUNCTION Ms(T : LongInt) : STRING;
VAR S : STRING;
BEGIN
  S := IStr(Round(T * 54.925 / 3.0));
  while Length(S) < 6 do S := ' ' + S;
  Ms := S;
END;

PROCEDURE Bench;
VAR
  Save, SaveAsm : Boolean;
  M, K, Y, MMax : Integer;
  T0, TD, TE, TW : LongInt;
BEGIN
  Save := AAOn;
  SaveAsm := UseAsm;
  BenchTxt[0] := 'BENCH ms/regen    draw  encode   write   total';
  {$IFDEF HARDWARE}
  MMax := 2;
  {$ELSE}
  MMax := 1;
  {$ENDIF}
  EncMenu := False;
  for M := 0 to MMax do
  begin
    AAOn := M >= 1;
    UseAsm := M = 2;
    if AAOn then SetCegMode(CEG_C) else SetCegMode(NO_CEG);
    T0 := Ticks;
    for K := 1 to 3 do DrawScene;
    TD := Ticks - T0;
    T0 := Ticks;
    for K := 1 to 3 do
      for Y := VP_Y1 + 1 to VP_Y2 - 1 do EncodeRow(Y);
    TE := Ticks - T0;
    T0 := Ticks;
    for K := 1 to 3 do
      for Y := VP_Y1 + 1 to VP_Y2 - 1 do
      begin
        EncodeRow(Y);
        CmcPutSpan(Y, Row, 0, VP_X2);
      end;
    TW := Ticks - T0 - TE;
    if TW < 0 then TW := 0;
    case M of
      0: BenchTxt[1] := 'Aliased buffer ';
      1: BenchTxt[2] := 'CEG, Pascal    ';
      2: BenchTxt[3] := 'CEG, assembler ';
    end;
    BenchTxt[M + 1] := BenchTxt[M + 1] + Ms(TD) + '  ' + Ms(TE) + '  ' + Ms(TW) + '  ' + Ms(TD + TE + TW);
  end;
  {$IFDEF HARDWARE}
  AAOn := False;
  SetCegMode(NO_CEG);
  T0 := Ticks;
  for K := 1 to 3 do
  begin
    DrawScene;
    DirectBlit;
  end;
  TD := Ticks - T0;
  BenchTxt[0] := BenchTxt[0] + '   direct BGI-style' + Ms(TD);
  {$ELSE}
  BenchTxt[3] := 'CEG, assembler and direct BGI-style: DOS build only';
  {$ENDIF}
  AAOn := Save;
  UseAsm := SaveAsm;
  if AAOn then SetCegMode(CEG_C) else SetCegMode(NO_CEG);
  HaveBench := True;
  RenderAll;
END;

{ ===============================================================
  VRAM dump (D): 320 bytes per row, high nibble = even pixel
  =============================================================== }
PROCEDURE Dump;
VAR
  F : FILE;
  Buf : ARRAY[0..SW DIV 2 - 1] OF Byte;
  Y, X : Integer;
  {$IFDEF HARDWARE}
  P, Bx, K : Integer;
  V : Byte;
  {$ENDIF}
BEGIN
  Assign(F, 'ACADCEG.VRM');
  Rewrite(F, 1);
  for Y := 0 to SH - 1 do
  begin
    {$IFDEF HARDWARE}
    FillChar(Row, SW, 0);
    for P := 0 to 3 do
    begin
      Port[$03CE] := 4;  Port[$03CF] := P;
      for Bx := 0 to 79 do
      begin
        V := Mem[$A000 : Y * 80 + Bx];
        for K := 0 to 7 do
          if (V AND ($80 SHR K)) <> 0 then
            Row[Bx * 8 + K] := Row[Bx * 8 + K] OR (1 SHL P);
      end;
    end;
    {$ELSE}
    EncMenu := True;
    EncodeRow(Y);
    {$ENDIF}
    for X := 0 to SW DIV 2 - 1 do
      Buf[X] := (Row[2 * X] SHL 4) OR (Row[2 * X + 1] AND 15);
    BlockWrite(F, Buf, SW DIV 2);
  end;
  Close(F);
END;

{ ===============================================================
  Main
  =============================================================== }
PROCEDURE ResetView;
BEGIN
  Zoom := 1.0;
  Twist := 0.0;
  VCX := DV_CX;
  VCY := DV_CY;
  SetView;
END;

PROCEDURE LoadPalette;
VAR K, Ch : Integer;
BEGIN
  CmcIdentityAttr;
  for K := 0 to 15 do
    if K < 8 then CegSetPalette(K, PAL[K, 0], PAL[K, 1], PAL[K, 2])
    else CegSetPalette(K, 0, 0, 0);
  for K := 0 to 7 do
    for Ch := 0 to 2 do Lt[K, Ch] := CmcLight(PAL[K, Ch]);
  for K := 8 to 15 do ShA[K] := CmcShareA(K);
END;

BEGIN
  AAOn := True;
  DoDump := False;
  ThinOn := True;
  UseAsm := True;
  DoBench := False;
  EncMenu := True;
  HaveBench := False;
  RegenTicks := 0;
  ErrN := 0;  ErrBig := 0;  ErrSum := 0.0;  ErrAli := 0.0;
  {$IFDEF FRONTLINUX}
  CmcInit := False;
  {$ENDIF}
  ResetView;
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    case UpCase(Arg[1]) of
      'C': AAOn := True;
      'A': AAOn := False;
      'D': DoDump := True;
      'B': DoBench := True;
      'L': ThinOn := False;             { light-linear instead of thin }
      'Z': begin
             Val(Copy(Arg, 2, 5), Zoom, Code);
             if (Code <> 0) or (Zoom < 10.0) then Zoom := 100.0;
             Zoom := Zoom / 100.0;
           end;
      'T': begin
             Val(Copy(Arg, 2, 5), Twist, Code);
             if Code <> 0 then Twist := 0.0;
           end;
    end;
  end;
  SetView;

  {$IFDEF HARDWARE}
  if MaxAvail < SW + 64 then
  begin
    WriteLn('ACADCEG: not enough memory');
    Halt(1);
  end;
  if MemAvail < LongInt(SW + 8) * SH + 4096 then
  begin
    WriteLn('ACADCEG needs about 310 KB free heap, have ', MemAvail DIV 1024, ' KB.');
    Halt(1);
  end;
  {$ENDIF}
  for I := 0 to SH - 1 do New(Fb[I]);
  CmcWidth := SW;

  {$IFDEF HARDWARE}
  SetVideoMode($12);
  CmcGcSetup;
  {$ELSE}
  WindowTitle := 'ACADCEG  AutoCAD R10 + Edsun CEG Mode C (chip model)';
  GraphDriver := VESA;
  GraphMode := m640x480x16m;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('ACADCEG: 640x480 true-colour mode not available');
    Halt(1);
  end;
  {$ENDIF}
  CegEnsurePalInit;
  LoadPalette;
  for I := 0 to 255 do CovTab[I] := (I * 15 + 128) DIV 256;
  BuildCodeTab;
  if AAOn then SetCegMode(CEG_C) else SetCegMode(NO_CEG);
  RenderAll;

  Ch := #0;
  if DoBench then
  begin
    Bench;
    Assign(BenF, 'ACADCEG.BEN');
    Rewrite(BenF);
    for I := 0 to 3 do WriteLn(BenF, BenchTxt[I]);
    Close(BenF);
    Ch := #27;
  end;
  if DoDump then
  begin
    Dump;
    Ch := #27;
  end;

  while Ch <> #27 do
  begin
    Ch := ReadKey;
    if Ch = #0 then
    begin
      Ch := ReadKey;
      case Ord(Ch) of
        72: VCY := VCY - 24.0 / Zoom;
        80: VCY := VCY + 24.0 / Zoom;
        75: VCX := VCX - 24.0 / Zoom;
        77: VCX := VCX + 24.0 / Zoom;
        71: ResetView;
      end;
      if Ord(Ch) in [71, 72, 75, 77, 80] then RenderView;
      Ch := #0;
    end
    else
      case UpCase(Ch) of
        'A': begin
               AAOn := not AAOn;
               if AAOn then SetCegMode(CEG_C) else SetCegMode(NO_CEG);
               RenderAll;
             end;
        '+', '=': begin Zoom := Zoom * 1.25; RenderView; end;
        '-':      begin Zoom := Zoom / 1.25; RenderView; end;
        '[':      begin Twist := Twist - 5.0; SetView; RenderView; end;
        ']':      begin Twist := Twist + 5.0; SetView; RenderView; end;
        'R':      begin HaveBench := False; RenderAll; end;
        'L':      begin ThinOn := not ThinOn; BuildCodeTab; RenderAll; end;
        'B':      Bench;
      end;
  end;

  SetCegMode(NO_CEG);
  {$IFDEF HARDWARE}
  SetVideoMode($03);
  {$ELSE}
  CloseGraph;
  if ErrN > 0 then
    WriteLn('ACADCEG chip model, viewport: mean green-voltage error CEG ',
            ErrSum / ErrN : 0 : 2, ', thresholded (no AA) ', ErrAli / ErrN : 0 : 2,
            ' of 255; CEG pixels off by > 1/8: ', ErrBig);
  {$ENDIF}
END.
