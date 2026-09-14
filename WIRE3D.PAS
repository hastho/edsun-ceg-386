{====================================================================
  WIRE3D.PAS  --  Amiga Boing Ball  --  CEG Anti-Aliased Wireframe

  FRAME ARCHITECTURE: RAM BACK BUFFER + ATOMIC DIRTY-RECT COPY
  ------------------------------------------------------------
  The definitive fix for the "watching lines draw" flicker on the
  386DX-25.  VGA mode 12h cannot page-flip (only one visible page),
  so the demo keeps a system-RAM replica of all 4 VGA planes:

    4 x TPlaneBuf (38,400 bytes each) on the TP6 heap = 153,600 B

  Per frame:
    1. Clear + draw the ball into the RAM planes  (pure RAM writes,
       ~40 cycles/pixel, NO ISA port I/O -- the screen is untouched
       while we compute, so the old frame stays fully displayed)
    2. BGI floor line + shadow (direct VRAM, below the copy region)
    3. WaitVSync (vertical blanking gate)
    4. Copy the ball's dirty rect to VRAM per plane via Sequencer
       Map Mask ($3C4 idx 2) + System.Move (REP MOVSB)

  The visible update is a single ~20-30 ms block transfer: the worst
  artifact is ONE clean tear line instead of progressive line-by-line
  drawing or double-ball ghosting.

  WHY THIS KILLS THE CEG/NON-CEG SPEED GAP
  ----------------------------------------
  There is NO erase pass and NO pair-setup overhead on the critical
  path: "erase" = clearing RAM (free-ish), the CEG pair pixel is one
  RAM write, blend codes cost exactly the same as solid colours
  (same BufPixel call, 4 plane RMWs).  CEG and non-CEG rendering are
  now EQUAL speed by construction.

  CEG COMPATIBILITY
  -----------------
  The ADV7146 chip interprets pixel values during the DISPLAY SCAN,
  regardless of how they reached VRAM.  Blend codes 8..15 set plane
  bit 3 (value >= 8), so the buffer keeps all 4 planes and the copy
  transfers them verbatim.  The chip's per-scanline colour context
  sees: [black ...][solid fg pixel][blend codes ...][black ...] --
  exactly the final VRAM sequence the validated direct-VRAM path
  produced.  (The old BlendTo pre-write at the pair-setup position
  wrote to the SAME address as the Color write, so only the final
  value ever reached VRAM -- the buffer reproduces that final
  content and skips the redundant write.)

  P4 (inline-asm VgaPixel) from the review is MOOT under this
  architecture: no per-pixel VRAM writes remain, only the row-wise
  Move() copy.

  Sphere geometry
  ---------------
  NL=7 latitude bands (rings 0..NL) x NM=12 meridians = 156 edges.
  Vertex screen offsets are precomputed once per frame into flat
  arrays VXO/VYO/VZO (96 LongInt mul+div) -- DrawSphereEdges indexes
  the arrays directly.

  Tilted rotation axis (23 deg, Earth-like -- original Amiga demo)
    VXO = RING_R[i]*MER_COS[jj] / FP_ONE
    VYO = (RING_Y[i]*TILT_COS - vz_loc*TILT_SIN) / FP_ONE
    VZO = (RING_Y[i]*TILT_SIN + vz_loc*TILT_COS) / FP_ONE
  VZO >= 0 => front hemisphere => checker colour; else C_BACK.

  Checker colouring:  (i + j + SpinJ) AND 1 -> C_RED / C_WHITE.
  SpinJ advances by 1 per frame -> pattern revolves around Y axis.

  Ball physics
  ------------
  Starts at floor level with an upward kick (INIT_VY = -25).
  Gravity = 3 px/frame^2.  Apex = 92 px above the floor (ball top
  reaches y=16).  Horizontal: constant VX, wall reflect.

  Energy decay and rest (by design):
  The discrete Euler integrator + floor clamp bleed a little energy
  at every bounce -- the outgoing speed term is never added to the
  position, and the overshoot past the floor is clamped away.  The
  bounce apex therefore decays (92 -> 77 -> 70 -> ... px) and after
  ~15-20 bounces (~25 s at 10 fps) the ball settles on the floor.
  Below contact speed 8 the remainder is discarded (VY := 0) so the
  ball comes to a clean REST instead of a 1-3 px tremble.
  SPACE relaunches the ball with the full kick (INIT_VY), from rest
  or mid-air; a mid-air kick can carry the ball partly above the
  screen top -- BufPixel clips that cleanly (no artifacts, the
  clipped rows redraw when the ball comes back down).

  Shadow sits FULLY BELOW the floor line (centre y = FLOOR_Y+H):
  the ball-rect copy is clipped to y < FLOOR_Y, so the copy never
  erases shadow rows.  (The ball's bottom pole touches the floor
  line row exactly at bounce; that row is white anyway.)

  Controls: A = toggle CEG   SPACE = jump   +/- = speed
            R = reverse   ESC = quit
  On `A`: the old ball is instantly blanked by clear+copy of its
  own dirty rect (no 1-frame palette flash of stray blend codes).

  Hardware : ECS 386A / Intel 386DX-25 / IIT 3C87-25
             WD90C00-JK SVGA / ADV7146KN50 CEG-DSP-DAC
  Compiler : Turbo Pascal 6.0 (DOS)  /  Free Pascal 3.x (Linux)
====================================================================}

PROGRAM WIRE3D;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}
{$IFNDEF FRONTLINUX}
  { Enable 387 FPU: N+ = use 8087, E- = no software emulation.
    Required for the IIT 3C87-25 on this machine.
    BufLine uses Double for the blend fraction; on the IIT 3C87
    FDIV + FMUL + FRNDINT = ~20 cycles, faster than two integer
    DIV instructions (~40 cy each) that would otherwise be needed. }
  {$N+}{$E-}
{$ENDIF}

USES
  {$IFDEF FRONTLINUX}
  cthreads,
  ptccrt,
  ptcgraph,
  SysUtils;
  {$ELSE}
  Crt,
  Dos,
  Graph;
  {$ENDIF}

{$I CEGMODE.INC}

CONST
  BGIPath   = 'C:\TP\BGI';
  SCR_W     = 640;
  SCR_H     = 480;

  { Sphere grid }
  NL        = 7;    { latitude bands: rings 0..NL              }
  NM        = 12;   { meridians: 0..NM-1                       }
  NV        = (NL + 1) * NM;  { total vertex count = 96        }

  { Ball }
  R_PIX     = 150;            { radius in screen pixels         }
  FLOOR_Y   = 408;            { floor y                         }
  WALL_L    = R_PIX + 18;     { left wall x for ball centre     }
  WALL_R    = SCR_W - R_PIX - 18; { right wall x                }
  GRAVITY   = 3;              { px/frame^2 downward             }
  INIT_VY   = -25;            { launch kick: apex = 92 px above floor }
  REST_VY   = 8;              { contact speed below this -> ball rests }
  INIT_VX   = 7;              { horizontal speed (px/frame)     }

  { Bottom label row }
  LABEL_Y   = 462;

  { Fixed-point Q14 }
  FP_ONE    = 16384;

  { Tilted axis: 23-deg rotation around X (Q14) }
  TILT_COS  = 15082;   { round(cos(23 deg) * 16384) }
  TILT_SIN  =  6402;   { round(sin(23 deg) * 16384) }

  { Back buffer }
  PLANE_BYTES = SCR_W * SCR_H DIV 8;   { 38,400 bytes per plane }

  { Colours -- all in 0..7 for CEG Mode C }
  C_BG      = 0;   { black -- background, clear  }
  C_BACK    = 1;   { dark blue -- back hemisphere }
  C_RED     = 4;   { dark red -- red checker      }
  C_SHADOW  = 5;   { dark magenta -- shadow       }
  C_WHITE   = 7;   { gray -- white checker, floor }

  { Precomputed ring pixel radii and un-tilted Y offsets }
  RING_R : ARRAY[0..NL] OF Integer =
    ( 0,  65, 117, 146, 146, 117,  65,   0);
  RING_Y : ARRAY[0..NL] OF Integer =
    (150, 135,  94,  33, -33, -94, -135, -150);

  { Meridian sin/cos tables  (j*2*pi/NM, Q14) }
  MER_SIN : ARRAY[0..NM-1] OF Integer =
    (0, 8192, 14189, 16384, 14189, 8192, 0, -8192, -14189, -16384, -14189, -8192);
  MER_COS : ARRAY[0..NM-1] OF Integer =
    (16384, 14189, 8192, 0, -8192, -14189, -16384, -14189, -8192, 0, 8192, 14189);

TYPE
  TVerts    = ARRAY[0..NV - 1] OF Integer;
  TPlaneBuf = ARRAY[0..PLANE_BYTES - 1] OF Byte;
  PPlaneBuf = ^TPlaneBuf;

VAR
  GraphDriver, GraphMode : Integer;
  Ch        : Char;
  CegOn     : Boolean;

  BallX, BallY : Integer;
  VX, VY       : Integer;
  SpinJ        : Integer;

  { Current-frame vertex offsets from ball centre }
  VXO, VYO     : TVerts;
  VZO          : TVerts;

  { Previous ball centre -- dirty-rect union (old ∪ new) }
  PrevBX, PrevBY : Integer;

  { RAM back buffer: one buffer per VGA plane }
  BufPlane : ARRAY[0..3] OF PPlaneBuf;

{$IFDEF HARDWARE}
  GrErr : Integer;
{$ENDIF}

{ ================================================================
  WaitVSync  --  wait for vertical retrace start (hardware only)
  ================================================================ }
{$IFDEF HARDWARE}
PROCEDURE WaitVSync;
BEGIN
  while (Port[$3DA] AND 8) <> 0 do ;   { wait until NOT in retrace }
  while (Port[$3DA] AND 8) =  0 do ;   { wait for retrace start    }
END;
{$ENDIF}

{ ================================================================
  BufPixel  --  write one pixel into the RAM plane buffers
  Colour c sets plane bit p where (c AND (1 shl p)) <> 0.
  Blend codes 8..15 touch plane 3; solid colours 0..7 do not.
  Clipped outside the screen; colour 0 = no-op (buffer pre-cleared).
  ~4 RAM read-modify-writes, no port I/O.
  ================================================================ }
{$IFDEF HARDWARE}
PROCEDURE BufPixel(X, Y : Integer; C : Byte);
VAR
  Ofs  : Word;
  Bit  : Byte;
  MaxP : Integer;
  p    : Integer;
  PB   : PPlaneBuf;
BEGIN
  if (X < 0) or (X >= SCR_W) or (Y < 0) or (Y >= SCR_H) then Exit;
  if C = 0 then Exit;                  { buffer is pre-cleared }
  Ofs  := Word(Y) * 80 + Word(X) SHR 3;
  Bit  := $80 SHR (X AND 7);
  if C < 8 then MaxP := 2 else MaxP := 3;
  for p := 0 to MaxP do
  begin
    PB := BufPlane[p];
    if (C AND (1 SHL p)) <> 0 then
      PB^[Ofs] := PB^[Ofs] OR Bit
    else
      PB^[Ofs] := PB^[Ofs] AND (Bit XOR $FF);
  end;
END;

{ ================================================================
  ClearDirtyRect  --  FillChar rows of all 4 planes (RAM, ~1 ms)
  ================================================================ }
PROCEDURE ClearDirtyRect(X1, Y1, X2, Y2 : Integer);
VAR
  p, y     : Integer;
  b1, b2   : Integer;
  RowBytes : Word;
  Ofs      : Word;
BEGIN
  b1 := X1 SHR 3;  b2 := X2 SHR 3;
  RowBytes := Word(b2 - b1 + 1);
  for p := 0 to 3 do
    for y := Y1 to Y2 do
    begin
      Ofs := Word(y) * 80 + Word(b1);
      FillChar(BufPlane[p]^[Ofs], RowBytes, 0);
    end;
END;

{ ================================================================
  CopyDirtyRect  --  push rows to VRAM, one plane at a time
  Sequencer Map Mask selects the destination plane; System.Move
  compiles to REP MOVSB.  Ball rect ~= 340 rows x 43 B x 4 planes
  ~= 58 KB ~= 20-30 ms on the ISA bus.  Neutral GC state first so
  BGI's leftover raster settings cannot corrupt the copy.
  ================================================================ }
PROCEDURE CopyDirtyRect(X1, Y1, X2, Y2 : Integer);
VAR
  p, y     : Integer;
  b1, b2   : Integer;
  RowBytes : Word;
  Ofs      : Word;
BEGIN
  Port[$03CE] := 5;  Port[$03CF] := 0;    { write mode 0      }
  Port[$03CE] := 3;  Port[$03CF] := 0;    { data rotate none  }
  Port[$03CE] := 1;  Port[$03CF] := 0;    { set/reset off     }
  Port[$03CE] := 8;  Port[$03CF] := $FF;  { bit mask all      }
  b1 := X1 SHR 3;  b2 := X2 SHR 3;
  RowBytes := Word(b2 - b1 + 1);
  for p := 0 to 3 do
  begin
    Port[$03C4] := 2;  Port[$03C5] := 1 SHL p;  { map mask: plane p }
    for y := Y1 to Y2 do
    begin
      Ofs := Word(y) * 80 + Word(b1);
      Move(BufPlane[p]^[Ofs], Ptr($A000, Ofs)^, RowBytes);
    end;
  end;
  Port[$03C4] := 2;  Port[$03C5] := $0F;    { restore all planes }
END;
{$ENDIF}

{ ================================================================
  BufLine  --  Bresenham into the back buffer (or ptcgraph on FPC)
  DivB hoisted before REPEAT (loop-invariant).  Blend computed only
  on the blend branch.  Pair-setup = ONE solid fg pixel at each new
  scanline start (the chip registers Color B at scan time; the old
  BlendTo pre-write hit the same address and never reached VRAM).
  Y-dominant fix kept: extra solid fg pixel at X+SX per scanline.
  ================================================================ }
PROCEDURE BufLine(X1, Y1, X2, Y2 : Integer; Color : Byte; Ceg : Boolean);
VAR
  DX, DY    : Integer;
  SX, SY    : Integer;
  Err, E2   : Integer;
  DivB      : Integer;
  Blend     : Double;
{$IFDEF HARDWARE}
  LastY     : Integer;
  BlendCode : Integer;
{$ENDIF}
BEGIN
  DX := Abs(X2 - X1);  DY := Abs(Y2 - Y1);
  if X1 < X2 then SX :=  1 else SX := -1;
  if Y1 < Y2 then SY :=  1 else SY := -1;
  Err := DX - DY;
  { P1: DivB = min(DX,DY) is LOOP-INVARIANT -- hoist out of REPEAT }
  if DX >= DY then begin DivB := DY; if DivB = 0 then DivB := 1; end
  else              begin DivB := DX; if DivB = 0 then DivB := 1; end;
  CegOldColor := C_BG;         { background is always black }
  CegNewColor := Color;
{$IFDEF HARDWARE}
  LastY := -1;
{$ENDIF}
  REPEAT
{$IFDEF HARDWARE}
    if (NOT Ceg) or (Color = 0) then
      BufPixel(X1, Y1, Color)              { alias mode: solid }
    else if Y1 <> LastY then
    begin
      { New scanline: one solid fg pixel seeds the chip's Color B }
      BufPixel(X1, Y1, Color);
      if DY > DX then BufPixel(X1 + SX, Y1, Color);  { raytest4 fix }
      LastY := Y1;
    end
    else
    begin
      { P2: Blend (FDIV) computed HERE only }
      Blend := Abs(Err) / DivB;
      if Blend < 0.12 then
        BufPixel(X1, Y1, Color)
      else
      begin
        if Blend > 1.0 then Blend := 1.0;
        { IIT 3C87: FDIV+FMUL+FRNDINT ~20 cycles }
        BlendCode := 15 - Round(Blend * 7.0);
        BufPixel(X1, Y1, BlendCode);
      end;
    end;
{$ELSE}
    if (NOT Ceg) or (Color = 0) then
      PutPixel(X1, Y1, Color)
    else
    begin
      Blend := Abs(Err) / DivB;
      if Blend < 0.12 then PutPixel(X1, Y1, Color)
      else CegBlendPixel(X1, Y1, 1.0 - Blend);
    end;
{$ENDIF}
    if NOT ((X1 = X2) and (Y1 = Y2)) then
    begin
      E2 := 2 * Err;
      if E2 > -DY then begin Err := Err - DY;  X1 := X1 + SX; end;
      if E2 <  DX then begin Err := Err + DX;  Y1 := Y1 + SY; end;
    end;
  UNTIL (X1 = X2) and (Y1 = Y2);
END;

{ ================================================================
  WrapMer  --  meridian index wrap-around for NM=12
  ================================================================ }
FUNCTION WrapMer(j : Integer) : Integer;
BEGIN
  if j >= NM then WrapMer := j - NM
  else WrapMer := j;
END;

{ ================================================================
  ComputeVerts  --  build vertex tables for the current spin phase
  See header "Tilted rotation axis" for the formulas.
  ================================================================ }
PROCEDURE ComputeVerts(Phase : Integer;
                       VAR Vx, Vy, Vz : TVerts);
VAR
  i, j, jj : Integer;
  vx_loc   : LongInt;
  vy_loc   : LongInt;
  vz_loc   : LongInt;
BEGIN
  for i := 0 to NL do
  begin
    vy_loc := LongInt(RING_Y[i]);
    for j := 0 to NM-1 do
    begin
      jj     := WrapMer(j + Phase);
      vx_loc := (LongInt(RING_R[i]) * LongInt(MER_COS[jj])) DIV FP_ONE;
      vz_loc := (LongInt(RING_R[i]) * LongInt(MER_SIN[jj])) DIV FP_ONE;
      Vx[i * NM + j] := Integer(vx_loc);
      Vy[i * NM + j] := Integer(
        (vy_loc * TILT_COS - vz_loc * TILT_SIN) DIV FP_ONE);
      Vz[i * NM + j] := Integer(
        (vy_loc * TILT_SIN + vz_loc * TILT_COS) DIV FP_ONE);
    end;
  end;
END;

{ ================================================================
  CheckerCol  --  (i+j+Phase) parity -> C_RED or C_WHITE
  ================================================================ }
FUNCTION CheckerCol(i, j, Phase : Integer) : Byte;
BEGIN
  if ((i + j + Phase) AND 1) = 1 then CheckerCol := C_RED
                                  else CheckerCol := C_WHITE;
END;

{ ================================================================
  DrawSphereEdges  --  draw all 156 edges into the back buffer
  Single unified loop (the pixel layer inside BufLine picks
  RAM-vs-ptcgraph).  Front edges: checker colour (blend codes when
  Ceg=TRUE); back edges: solid C_BACK (no AA needed).
  ================================================================ }
PROCEDURE DrawSphereEdges(BX, BY : Integer;
                          VAR Vx, Vy, Vz : TVerts;
                          Phase  : Integer;
                          Ceg    : Boolean);
VAR
  i, j, j1 : Integer;
  Ax, Ay   : Integer;
  Ex, Ey   : Integer;
  Col      : Byte;
BEGIN
  { Parallel arcs  (i=1..NL-1, j=0..NM-1) }
  for i := 1 to NL-1 do
    for j := 0 to NM-1 do
    begin
      j1 := j + 1;  if j1 >= NM then j1 := 0;
      Ax := BX + Vx[i * NM + j ];  Ay := BY - Vy[i * NM + j ];
      Ex := BX + Vx[i * NM + j1];  Ey := BY - Vy[i * NM + j1];
      if (Vz[i * NM + j] >= 0) or (Vz[i * NM + j1] >= 0) then
        Col := CheckerCol(i, j, Phase)
      else
        Col := C_BACK;
      BufLine(Ax, Ay, Ex, Ey, Col, Ceg);
    end;

  { Meridional arcs  (j=0..NM-1, i=0..NL-1) }
  for j := 0 to NM-1 do
    for i := 0 to NL-1 do
    begin
      Ax := BX + Vx[ i    * NM + j];  Ay := BY - Vy[ i    * NM + j];
      Ex := BX + Vx[(i+1) * NM + j];  Ey := BY - Vy[(i+1) * NM + j];
      if (Vz[i * NM + j] >= 0) or (Vz[(i+1) * NM + j] >= 0) then
        Col := CheckerCol(i, j, Phase)
      else
        Col := C_BACK;
      BufLine(Ax, Ay, Ex, Ey, Col, Ceg);
    end;
END;

{ ================================================================
  DrawFloor  --  floor line + shadow (BGI, direct VRAM)
  Shadow ellipse is centred at y = FLOOR_Y + ShadowH so it lies
  FULLY BELOW the floor line: the ball-rect copy is clipped to
  y < FLOOR_Y and can never erase shadow rows.
  ================================================================ }
PROCEDURE DrawFloor(BX, BY : Integer; Draw : Boolean);
VAR
  ShadowW, ShadowH, Height : Integer;
BEGIN
  if Draw then SetColor(C_WHITE) else SetColor(C_BG);
  Line(0, FLOOR_Y, SCR_W - 1, FLOOR_Y);

  Height  := FLOOR_Y - BY;
  if Height < 0 then Height := 0;
  ShadowW := R_PIX - (Height * (R_PIX - 6)) DIV (FLOOR_Y - 60);
  if ShadowW < 5  then ShadowW := 5;
  if ShadowW > R_PIX then ShadowW := R_PIX;
  ShadowH := ShadowW DIV 5 + 1;
  if ShadowH > 25 then ShadowH := 25;   { keep above label row }

  if Draw then SetColor(C_SHADOW) else SetColor(C_BG);
  Ellipse(BX, FLOOR_Y + ShadowH, 0, 359, ShadowW, ShadowH);
END;

{ ================================================================
  StatusText
  ================================================================ }
PROCEDURE StatusText;
BEGIN
  SetCegMode(NO_CEG);
  SetFillStyle(SolidFill, C_BG);
  Bar(0, LABEL_Y, SCR_W - 1, SCR_H - 1);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(CenterText, TopText);
  if CegOn then
  begin
    SetColor(3);
    OutTextXY(SCR_W DIV 2, LABEL_Y + 2, 'CEG ANTI-ALIAS ON');
  end
  else
  begin
    SetColor(6);
    OutTextXY(SCR_W DIV 2, LABEL_Y + 2, 'CEG ANTI-ALIAS OFF');
  end;
  SetColor(C_WHITE);
  OutTextXY(SCR_W DIV 2, LABEL_Y + 12, 'A=toggle  SPACE=jump  +/-=speed  R=reverse  ESC=quit');
END;

{ ================================================================
  BallRect  --  clamped dirty rect covering one ball position
  Margin +6 px covers the Y-dominant X+SX extra pixels.
  Bottom clipped to FLOOR_Y-1: the ball's bottom pole row (= the
  white floor line at bounce) is BGI territory, never copied.
  ================================================================ }
{$IFDEF HARDWARE}
PROCEDURE BallRect(BX, BY : Integer;
                   VAR X1, Y1, X2, Y2 : Integer);
BEGIN
  X1 := BX - R_PIX - 6;  if X1 < 0          then X1 := 0;
  X2 := BX + R_PIX + 6;  if X2 > SCR_W - 1  then X2 := SCR_W - 1;
  Y1 := BY - R_PIX - 6;  if Y1 < 0          then Y1 := 0;
  Y2 := BY + R_PIX + 6;  if Y2 > FLOOR_Y-1  then Y2 := FLOOR_Y-1;
END;
{$ENDIF}

{ ================================================================
  Animate
  ================================================================ }
PROCEDURE Animate;
{$IFDEF HARDWARE}
VAR
  UX1, UY1, UX2, UY2 : Integer;
  TX1, TY1, TX2, TY2 : Integer;
{$ENDIF}
BEGIN
  REPEAT
    { ── Physics ── }
    VY    := VY + GRAVITY;
    BallX := BallX + VX;
    BallY := BallY + VY;

    if (BallX <= WALL_L) and (VX < 0) then begin BallX := WALL_L; VX := -VX; end;
    if (BallX >= WALL_R) and (VX > 0) then begin BallX := WALL_R; VX := -VX; end;
    if BallY >= FLOOR_Y - R_PIX then
    begin
      BallY := FLOOR_Y - R_PIX;
      { Discrete integration + clamp bleed energy every bounce --
        the ball settles after ~15-20 bounces.  Below REST_VY the
        remainder is discarded so it rests cleanly (no 1-3 px
        tremble).  SPACE relaunches with the full kick. }
      if VY < REST_VY then VY := 0
      else VY := -VY;
    end;

    { ── Advance spin ── }
    SpinJ := SpinJ + 1;
    if SpinJ >= NM then SpinJ := 0;

    { ── Vertex tables ── }
    ComputeVerts(SpinJ, VXO, VYO, VZO);

{$IFDEF HARDWARE}
    { ── Union dirty rect: old ∪ new ball ── }
    BallRect(PrevBX, PrevBY, UX1, UY1, UX2, UY2);
    BallRect(BallX,  BallY,  TX1, TY1, TX2, TY2);
    if TX1 < UX1 then UX1 := TX1;
    if TY1 < UY1 then UY1 := TY1;
    if TX2 > UX2 then UX2 := TX2;
    if TY2 > UY2 then UY2 := TY2;

    { 1. Clear + draw ball into RAM planes -- screen untouched }
    ClearDirtyRect(UX1, UY1, UX2, UY2);
    DrawSphereEdges(BallX, BallY, VXO, VYO, VZO, SpinJ, CegOn);

    { 2. BGI floor + shadow (below the copy region) }
    DrawFloor(PrevBX, PrevBY, FALSE);
    DrawFloor(BallX,  BallY,  TRUE);

    { 3. Atomic visible update }
    WaitVSync;
    CopyDirtyRect(UX1, UY1, UX2, UY2);

    PrevBX := BallX;
    PrevBY := BallY;

{$ELSE}
    { ── FPC/Linux: clear bounding box then draw ── }
    SetCegMode(NO_CEG);
    SetFillStyle(SolidFill, C_BG);
    Bar(PrevBX - R_PIX - 4, PrevBY - R_PIX - 4,
        PrevBX + R_PIX + 4, FLOOR_Y + 38);
    DrawFloor(BallX, BallY, TRUE);

    SetCegMode(NO_CEG);
    if CegOn then SetCegMode(CEG_C);
    DrawSphereEdges(BallX, BallY, VXO, VYO, VZO, SpinJ, CegOn);

    PrevBX := BallX;
    PrevBY := BallY;
{$ENDIF}

    { ── Keys ── }
    if KeyPressed then
    begin
      Ch := ReadKey;
      case Ch of
        'a','A': begin
                   CegOn := NOT CegOn;
{$IFDEF HARDWARE}
                   { Chip mode must match: blend codes 8..15 are
                     interpreted by the chip only in CEG_C mode }
                   if CegOn then
                   begin
                     if CegActive <> CEG_C then SetCegMode(CEG_C);
                   end
                   else
                   begin
                     if CegActive <> NO_CEG then SetCegMode(NO_CEG);
                   end;
                   { Instantly blank the old ball from VRAM: the old
                     frame's blend codes would otherwise display as
                     palette colours for one frame after the switch }
                   BallRect(PrevBX, PrevBY, UX1, UY1, UX2, UY2);
                   ClearDirtyRect(UX1, UY1, UX2, UY2);
                   CopyDirtyRect(UX1, UY1, UX2, UY2);
{$ENDIF}
                   StatusText;
                 end;
        ' ':     VY := -INIT_VY;    { SPACE: jump again (rest or mid-air) }
        '-':     begin if Abs(VX) > 2  then if VX >= 0 then VX := VX - 2 else VX := VX + 2; end;
        'r','R': VX := -VX;
      end;
    end;

{$IFNDEF HARDWARE}
    Sleep(40);
{$ENDIF}
  UNTIL Ch = #27;
END;

{ ================================================================
  Back buffer alloc / free (hardware path)
  ================================================================ }
{$IFDEF HARDWARE}
PROCEDURE AllocBuffers;
VAR p : Integer;
BEGIN
  for p := 0 to 3 do
  begin
    GetMem(BufPlane[p], SizeOf(TPlaneBuf));
    FillChar(BufPlane[p]^, SizeOf(TPlaneBuf), 0);
  end;
END;

PROCEDURE FreeBuffers;
VAR p : Integer;
BEGIN
  for p := 3 downto 0 do
  begin
    FreeMem(BufPlane[p], SizeOf(TPlaneBuf));
    BufPlane[p] := NIL;
  end;
END;
{$ENDIF}

{ ================================================================
  Main
  ================================================================ }
BEGIN
  GraphDriver := VGA;
  GraphMode   := VGAHi;

{$IFDEF HARDWARE}
  InitGraph(GraphDriver, GraphMode, BGIPath);
  GrErr := GraphResult;
  if GrErr <> grOk then begin InitGraph(GraphDriver, GraphMode, ''); GrErr := GraphResult; end;
  if GrErr <> grOk then begin WriteLn('BGI init failed, err=', GrErr); Halt(1); end;
  SetVgaPalette;
  AllocBuffers;
{$ELSE}
  WindowTitle := 'WIRE3D -- Amiga Boing Ball -- CEG Anti-Aliasing';
  InitGraph(GraphDriver, GraphMode, '');
{$ENDIF}

  CegOn  := TRUE;
  Ch     := #0;

  { Start at floor level with upward kick }
  BallX  := WALL_L + 60;
  BallY  := FLOOR_Y - R_PIX;
  VX     := INIT_VX;
  VY     := INIT_VY;
  SpinJ  := 0;

  ComputeVerts(SpinJ, VXO, VYO, VZO);
  PrevBX := BallX;
  PrevBY := BallY;

  SetCegMode(NO_CEG);
  SetFillStyle(SolidFill, C_BG);
  Bar(0, 0, SCR_W - 1, SCR_H - 1);
  DrawFloor(BallX, BallY, TRUE);
  StatusText;

  SetCegMode(CEG_C);   { matches CegOn = TRUE }
  Animate;

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  FreeBuffers;
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
