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

  CEG LINES (rewritten 2026-12 after the CEGTESTC measurements)
  ------------------------------------------------------------
  The old line code followed a wrong chip model: it doubled every
  steep line with an extra solid pixel and used the blend codes in
  reverse order (on the real chip code 15 shows 15/16 of the pair's
  FIRST colour, here black), so shallow lines came out dotted and
  the aliased mode looked better.  AALine now gives every line real
  coverage (Wu-style, two pixels per column or row), regroups the
  pixels into one run per scanline and writes each run as
  code + hidden solid + coverage codes, so the chip blends black
  with the line colour.  Limits that come from the chip: AA lines
  look softer and wider than 1-px aliased ones, the faintest code
  still shows a third of the colour's voltage, and where several
  lines meet on one scanline (poles, junctions) the later line's
  colour pair wins.  CEG also writes about three times as many
  pixels as aliased drawing, so it costs frame rate.

  DRAWING SPEED
  -------------
  BufPixel, the aliased Bresenham loop and the CEG run writer are
  assembler on the DOS build (all four planes written inline, no
  call per pixel).  On the 386 the old Pascal BufPixel took about
  0.3 s per ball; see the benchmark (key T, arg B) for the rest of
  the frame budget: transform, draw, copy to VRAM.

  The Linux preview uses the same plane buffers and sends each row
  through the exact Mode C chip model (CEGMODEC.INC).

  Sphere geometry
  ---------------
  NL=7 latitude bands (rings 0..NL) x NM=12 meridians = 156 edges.
  Vertex screen offsets are precomputed once per frame into flat
  arrays VXO/VYO/VZO (96 LongInt mul+div) -- DrawSphereEdges indexes
  the arrays directly.

  Tilted rotation axis (double 24-deg lean)
    lon  = j*LON_STEP + SpinPhase          (Q14, 65536 = full turn)
    1. camera-ward tilt -- rotation around the screen-X axis:
       vy1 = (RING_Y[i]*TILT_COS - vz_loc*TILT_SIN) / FP_ONE
       VZO = (RING_Y[i]*TILT_SIN + vz_loc*TILT_COS) / FP_ONE
    2. right lean -- rotation around the depth axis (screen plane):
       VXO = (vx_loc*LEAN_COS + vy1*LEAN_SIN) / FP_ONE
       VYO = (vy1*LEAN_COS - vx_loc*LEAN_SIN) / FP_ONE
  VZO >= 0 => front hemisphere => checker colour; else C_BACK.

  Checker colouring:  (i + j) AND 1 -> C_RED / C_WHITE.
  Colours are FIXED per mesh cell -- painted on the surface, they
  rotate WITH the ball.  SpinPhase (Q14, 65536 = full turn)
  advances 15 deg per frame (SPIN_DELTA): the meridians slide
  continuously around the (tilted) vertical axis via the 256-entry
  quarter-wave SIN_TAB -- true surface rotation, no 30-degree
  aliasing, no per-frame checker flicker.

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

  IIT 3C87 F4X4 VERTEX TRANSFORM
  ------------------------------
  Three interchangeable vertex transforms (key F):
    Q14   the original integer path (TP LongInt mul/div)
    387   one 4x4 matrix per frame, 3 rows x (3 FMUL + 3 FADD) per
          vertex, hand-written 387 code (BASM)
    F4X4  the same matrix loaded once per frame into the IIT 3C87's
          extra register banks 1 and 2 (FSBP1/FSBP2), then each
          vertex: 4 FLD into bank 0, F4X4 (one instruction, 242
          clocks), 3 FISTP + 1 FSTP.
  Encodings from the IIT 3C87DX data sheet, table p. 25:
    FSBP0 = DB E8, FSBP1 = DB EB, FSBP2 = DB EA, F4X4 = DB F1.
  (The sample listing on p. 26 writes 0EBh for fsb0 -- a typo.)
  Bank layout as in the data sheet's _F4X4 listing (row-major
  4x4 of Doubles, row stride 32 bytes):
    bank 1: A02 A12 A22 A32 A03 A13 A23 A33   (pushed in this order)
    bank 2: A00 A10 A20 A30 A01 A11 A21 A31
    bank 0: W Z Y X pushed -> ST0 = X ... ST3 = W; F4X4 replaces
            them with Xn Yn Zn Wn.
  The matrix = spin (about the vertical axis) * 24-deg tilt * 24-deg
  lean, so the sphere's base vertices are computed once at start.
  The chip is detected with the data sheet's F4X4 test (load 1.0
  everywhere, expect 4.0); arg N skips the test.  T benchmarks all
  available paths (us per frame of 96 vertices) and cross-checks
  387 against F4X4.  Arg B: benchmark only, write WIRE3D.BEN, quit.

  Args: A = start aliased, S = still (ball and spin frozen, for
  captures), B = benchmark only, N = skip the IIT test, D = draw one
  still frame and write the four plane buffers to WIRE3D.VRM.
  Controls: A = toggle CEG   F = transform   T = benchmark
            SPACE = jump   +/- = speed   R = reverse   ESC = quit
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
  {$N+}{$E-}{$G+}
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
{$I CEGMODEC.INC}

CONST
  BGIPath   = 'C:\TP\BGI';
  SCR_W     = 640;
  SCR_H     = 480;

  { Sphere grid }
  NL        = 7;    { latitude bands: rings 0..NL              }
  NM        = 12;   { meridians: 0..NM-1                       }
  NV        = (NL + 1) * NM;  { total vertex count = 96        }
  LON_STEP  = 65536 DIV NM;  { Q14 phase per meridian (30 deg) }
  SPIN_DELTA= 65536 DIV 24;  { Q14 phase per frame (15 deg/frame: full turn in 24 frames = 2.4 s at 10 fps) }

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

  { Tilted axis, step 1: 24-deg lean toward the camera,
    rotation around the screen-X axis (Q14) }
  TILT_COS  = 14968;   { round(cos(24 deg) * 16384) }
  TILT_SIN  =  6664;   { round(sin(24 deg) * 16384) }

  { Tilted axis, step 2: 24-deg lean to the right, rotation around
    the depth axis (Q14).  Applied to the projected X/Y pair, so it
    turns the whole ball pattern; depth VZO is unchanged. }
  LEAN_COS  = 14968;   { round(cos(24 deg) * 16384) }
  LEAN_SIN  =  6664;   { round(sin(24 deg) * 16384) }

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

  { Quarter-wave sine table, Q14 (256 entries spanning pi/2).
    Q14 full turn = 65536 counts -> quarter = 16384 counts,
    64 counts per entry.  index 0..255 -> sin(index*pi/512). }
  SIN_TAB : ARRAY[0..255] OF Integer =
    (    0,   101,   201,   302,   402,   503,   603,   704,
       804,   904,  1005,  1105,  1205,  1306,  1406,  1506,
      1606,  1706,  1806,  1906,  2006,  2105,  2205,  2305,
      2404,  2503,  2603,  2702,  2801,  2900,  2999,  3098,
      3196,  3295,  3393,  3492,  3590,  3688,  3786,  3883,
      3981,  4078,  4176,  4273,  4370,  4467,  4563,  4660,
      4756,  4852,  4948,  5044,  5139,  5235,  5330,  5425,
      5520,  5614,  5708,  5803,  5897,  5990,  6084,  6177,
      6270,  6363,  6455,  6547,  6639,  6731,  6823,  6914,
      7005,  7096,  7186,  7276,  7366,  7456,  7545,  7635,
      7723,  7812,  7900,  7988,  8076,  8163,  8250,  8337,
      8423,  8509,  8595,  8680,  8765,  8850,  8935,  9019,
      9102,  9186,  9269,  9352,  9434,  9516,  9598,  9679,
      9760,  9841,  9921, 10001, 10080, 10159, 10238, 10316,
     10394, 10471, 10549, 10625, 10702, 10778, 10853, 10928,
     11003, 11077, 11151, 11224, 11297, 11370, 11442, 11514,
     11585, 11656, 11727, 11797, 11866, 11935, 12004, 12072,
     12140, 12207, 12274, 12340, 12406, 12472, 12537, 12601,
     12665, 12729, 12792, 12854, 12916, 12978, 13039, 13100,
     13160, 13219, 13279, 13337, 13395, 13453, 13510, 13567,
     13623, 13678, 13733, 13788, 13842, 13896, 13949, 14001,
     14053, 14104, 14155, 14206, 14256, 14305, 14354, 14402,
     14449, 14497, 14543, 14589, 14635, 14680, 14724, 14768,
     14811, 14854, 14896, 14937, 14978, 15019, 15059, 15098,
     15137, 15175, 15213, 15250, 15286, 15322, 15357, 15392,
     15426, 15460, 15493, 15525, 15557, 15588, 15619, 15649,
     15679, 15707, 15736, 15763, 15791, 15817, 15843, 15868,
     15893, 15917, 15941, 15964, 15986, 16008, 16029, 16049,
     16069, 16088, 16107, 16125, 16143, 16160, 16176, 16192,
     16207, 16221, 16235, 16248, 16261, 16273, 16284, 16295,
     16305, 16315, 16324, 16332, 16340, 16347, 16353, 16359,
     16364, 16369, 16373, 16376, 16379, 16381, 16383, 16384);

TYPE
  TVerts    = ARRAY[0..NV - 1] OF Integer;
  TPlaneBuf = ARRAY[0..PLANE_BYTES - 1] OF Byte;
  PPlaneBuf = ^TPlaneBuf;

TYPE
  TBaseV = ARRAY[0..NV * 4 - 1] OF Double;   { x y z w per vertex }

VAR
  GraphDriver, GraphMode : Integer;

  { Float transform }
  Mat      : ARRAY[0..15] OF Double;   { row-major 4x4 }
  BaseV    : TBaseV;
  SavCW    : Word;
  HasIIT   : Boolean;
  XMode    : Integer;                  { 0 Q14, 1 387, 2 F4X4 }
  BenchStr : String[80];
  BenchUs  : ARRAY[0..6] OF LongInt;   { 0-2 xform, 3 matrix, 4/5 draw CEG/alias, 6 copy }
  BenchDiff: Integer;
  Still    : Boolean;            { arg S: ball and spin frozen }
  Ch        : Char;
  CegOn     : Boolean;

  BallX, BallY : Integer;
  VX, VY       : Integer;
  SpinPhase    : Word;     { Q14 rotation phase, 65536 = full turn }

  { Current-frame vertex offsets from ball centre }
  VXO, VYO     : TVerts;
  VZO          : TVerts;

  { Previous ball centre -- dirty-rect union (old ∪ new) }
  PrevBX, PrevBY : Integer;

  { RAM back buffer: one buffer per VGA plane }
  BufPlane : ARRAY[0..3] OF PPlaneBuf;

{$IFDEF HARDWARE}
  GrErr : Integer;
{$ELSE}
  CopyRow : TRowC;              { preview: one unpacked row }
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

{ Palette index -> colour value for BGI calls (the preview runs in a
  true-colour mode, so it needs the RGB value of the index) }
FUNCTION PalCol(I : Byte) : LongInt;
BEGIN
{$IFDEF HARDWARE}
  PalCol := I;
{$ELSE}
  PalCol := CegPackColor(VGA_PAL_R[I], VGA_PAL_G[I], VGA_PAL_B[I]);
{$ENDIF}
END;

{ ================================================================
  BufPixel  --  write one pixel into the RAM plane buffers.
  All four planes are always written (a solid over an earlier blend
  code must clear plane 3).  Clipped to the screen.
  Hardware: assembler, about 70 clocks per pixel (was ~500 in
  Pascal).  Row offset = 80*Y = 16*Y + 64*Y.
  ================================================================ }
{$IFDEF HARDWARE}
PROCEDURE BufPixel(X, Y : Integer; C : Byte); assembler;
asm
  mov  ax, X
  cmp  ax, SCR_W
  jb   @xok                    { unsigned: also catches X < 0 }
  jmp  @out
@xok:
  mov  dx, Y
  cmp  dx, SCR_H
  jb   @yok
  jmp  @out
@yok:
  mov  di, dx
  shl  di, 4
  shl  dx, 6
  add  di, dx                  { 80 * Y }
  mov  cx, ax
  shr  ax, 3
  add  di, ax
  and  cl, 7
  mov  ch, $80
  shr  ch, cl                  { CH = bit }
  mov  cl, ch
  not  cl                      { CL = ~bit }
  mov  dl, C
  les  bx, dword ptr BufPlane[0]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[4]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[8]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[12]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
@out:
end;
{$ELSE}
PROCEDURE BufPixel(X, Y : Integer; C : Byte);
VAR
  Ofs : Word;
  Bit : Byte;
  p   : Integer;
BEGIN
  if (X < 0) or (X >= SCR_W) or (Y < 0) or (Y >= SCR_H) then Exit;
  Ofs := Word(Y) * 80 + Word(X) SHR 3;
  Bit := $80 SHR (X AND 7);
  for p := 0 to 3 do
    if (C AND (1 SHL p)) <> 0 then
      BufPlane[p]^[Ofs] := BufPlane[p]^[Ofs] OR Bit
    else
      BufPlane[p]^[Ofs] := BufPlane[p]^[Ofs] AND (Bit XOR $FF);
END;
{$ENDIF}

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
  CopyDirtyRect  --  push rows to VRAM, one plane at a time.
  Hardware: Sequencer Map Mask selects the plane, System.Move does
  REP MOVSB.  Preview: each whole row is unpacked and sent through
  the exact Mode C chip model (CEGMODEC.INC), which needs the row
  from x = 0 because the chip's colour pair runs along the scanline.
  ================================================================ }
{$IFDEF HARDWARE}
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
{$ELSE}
PROCEDURE CopyDirtyRect(X1, Y1, X2, Y2 : Integer);
VAR
  y, x, p : Integer;
  Ofs : Word;
  Bit, V : Byte;
BEGIN
  for y := Y1 to Y2 do
  begin
    for x := 0 to SCR_W - 1 do
    begin
      Ofs := Word(y) * 80 + Word(x) SHR 3;
      Bit := $80 SHR (x AND 7);
      V := 0;
      for p := 0 to 3 do
        if (BufPlane[p]^[Ofs] AND Bit) <> 0 then V := V OR (1 SHL p);
      CopyRow[x] := V;
    end;
    CmcPutSpan(y, CopyRow, X1, X2);
  end;
END;
{$ENDIF}

{ ================================================================
  AliasLine  --  plain Bresenham, solid colour
  Hardware: the whole loop in assembler, the pixel written inline
  into the four plane buffers (no call per pixel).
  ================================================================ }
{$IFDEF HARDWARE}
PROCEDURE AliasLine(X1, Y1, X2, Y2 : Integer; Color : Byte); assembler;
VAR
  ADX, ADY, SX, SY, Err : Integer;
asm
  mov  ax, X2
  sub  ax, X1
  mov  SX, 1
  jge  @ax1
  neg  ax
  mov  SX, -1
@ax1:
  mov  ADX, ax
  mov  ax, Y2
  sub  ax, Y1
  mov  SY, 1
  jge  @ay1
  neg  ax
  mov  SY, -1
@ay1:
  mov  ADY, ax
  mov  ax, ADX
  sub  ax, ADY
  mov  Err, ax
@loop:
  mov  ax, X1
  cmp  ax, SCR_W
  jae  @adv
  mov  dx, Y1
  cmp  dx, SCR_H
  jae  @adv
  mov  di, dx
  shl  di, 4
  shl  dx, 6
  add  di, dx
  mov  cx, ax
  shr  ax, 3
  add  di, ax
  and  cl, 7
  mov  ch, $80
  shr  ch, cl
  mov  cl, ch
  not  cl
  mov  dl, Color
  les  bx, dword ptr BufPlane[0]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[4]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[8]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[12]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
@adv:
  mov  ax, X1
  cmp  ax, X2
  jne  @step
  mov  ax, Y1
  cmp  ax, Y2
  je   @done
@step:
  mov  ax, Err
  shl  ax, 1                   { E2 }
  mov  cx, ADY
  neg  cx
  cmp  ax, cx
  jle  @nox
  mov  bx, ADY
  sub  Err, bx
  mov  bx, SX
  add  X1, bx
@nox:
  cmp  ax, ADX
  jge  @noy
  mov  bx, ADX
  add  Err, bx
  mov  bx, SY
  add  Y1, bx
@noy:
  jmp  @loop
@done:
end;
{$ELSE}
PROCEDURE AliasLine(X1, Y1, X2, Y2 : Integer; Color : Byte);
VAR
  DX, DY, SX, SY, Err, E2 : Integer;
BEGIN
  DX := Abs(X2 - X1);  DY := Abs(Y2 - Y1);
  if X1 < X2 then SX := 1 else SX := -1;
  if Y1 < Y2 then SY := 1 else SY := -1;
  Err := DX - DY;
  while True do
  begin
    BufPixel(X1, Y1, Color);
    if (X1 = X2) and (Y1 = Y2) then Exit;
    E2 := 2 * Err;
    if E2 > -DY then begin Err := Err - DY;  X1 := X1 + SX; end;
    if E2 <  DX then begin Err := Err + DX;  Y1 := Y1 + SY; end;
  end;
END;
{$ENDIF}

{ ================================================================
  PutSpan  --  write SpanBuf[0..N-1] to row Y from column X0 on.
  Hardware: offset and bit computed once, then the bit rotates.
  ================================================================ }
VAR
  SpanBuf : ARRAY[0..SCR_W + 3] OF Byte;

{$IFDEF HARDWARE}
PROCEDURE PutSpan(X0, Y, N : Integer); assembler;
asm
  mov  dx, Y
  cmp  dx, SCR_H
  jb   @yok
  jmp  @done
@yok:
  xor  si, si                  { index into SpanBuf }
  mov  ax, X0
  or   ax, ax
  jge  @l0
  sub  si, ax                  { skip the part left of x = 0 }
  add  N, ax
  xor  ax, ax
  mov  X0, ax
@l0:
  mov  bx, X0
  add  bx, N
  sub  bx, SCR_W
  jle  @r0
  sub  N, bx                   { cut the part right of the screen }
@r0:
  cmp  N, 0
  jg   @go
  jmp  @done
@go:
  mov  di, dx
  shl  di, 4
  shl  dx, 6
  add  di, dx
  mov  cx, ax
  shr  ax, 3
  add  di, ax
  and  cl, 7
  mov  ch, $80
  shr  ch, cl
  mov  cl, ch
  not  cl
@px:
  mov  dl, byte ptr SpanBuf[si]
  les  bx, dword ptr BufPlane[0]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[4]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[8]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  les  bx, dword ptr BufPlane[12]
  mov  al, es:[bx+di]
  and  al, cl
  shr  dl, 1
  sbb  ah, ah
  and  ah, ch
  or   al, ah
  mov  es:[bx+di], al
  inc  si
  ror  ch, 1
  ror  cl, 1
  cmp  ch, $80
  jne  @nb
  inc  di
@nb:
  dec  N
  jz   @done
  jmp  @px
@done:
end;
{$ELSE}
PROCEDURE PutSpan(X0, Y, N : Integer);
VAR
  I : Integer;
BEGIN
  for I := 0 to N - 1 do BufPixel(X0 + I, Y, SpanBuf[I]);
END;
{$ENDIF}

{ ================================================================
  AALine  --  anti-aliased line for the measured Mode C chip.

  Coverage: Wu-style tent, every column (shallow line) or row
  (steep line) gives two pixels with coverage 1-f and f.  The chip
  can only blend along a scanline, so the pixels are regrouped into
  one horizontal RUN per scanline, and each run is written as

      x0-2: blend code     pair is (black, black): shows black
      x0-1: solid colour   follows a code -> hidden (shows black),
                           only sets the pair's B to the colour
      x0..: blend codes    black/colour mixed by coverage
      next: background     a solid after a code is hidden again
                           (repeats the last, faint, run pixel)

  These are the rules measured with CEGTESTC.  Codes come from
  CovCode: the thin-line choice that worked in ACADCEG (coverage
  read as a voltage fraction, Mode C mixes in linear light).  Run
  ends below CovMin are dropped: the faintest code still shows 1/16
  of the colour's light, about a third of its voltage.

  Where two runs meet on one scanline (line junctions, crossings)
  the later line overwrites the earlier one's pixels: the chip can
  only hold one colour pair at a time.
  ================================================================ }
CONST
  COV_BIAS = 1024;           { keeps fixed-point coordinates positive }
  CovMin   = 42;             { of 255 }
VAR
  LnYI  : ARRAY[0..SCR_W] OF Integer;
  LnCF  : ARRAY[0..SCR_W] OF Byte;
  RunCv : ARRAY[0..SCR_W + 1] OF Byte;
  CovCode : ARRAY[0..255] OF Byte;

PROCEDURE BuildCovCode;
VAR
  I, K : Integer;
  L : Double;
BEGIN
  for I := 0 to 255 do
  begin
    if I = 0 then L := 0.0
    else L := Exp(2.5 * Ln(I / 255.0));     { light share wanted }
    { code 8+K shows (15-2K)/16 of B (the line colour) in light }
    K := Round(((1.0 - L) * 16.0 - 1.0) / 2.0);
    if K < 0 then K := 0;
    if K > 7 then K := 7;
    CovCode[I] := 8 + K;
  end;
END;

PROCEDURE EmitRun(Y, X0, N : Integer; Color : Byte);
VAR
  F, L, I : Integer;
BEGIN
  F := 0;  L := N - 1;
  while (F <= L) and (RunCv[F] < CovMin) do Inc(F);
  while (L >= F) and (RunCv[L] < CovMin) do Dec(L);
  if F > L then Exit;
  SpanBuf[0] := 8;
  SpanBuf[1] := Color;
  for I := F to L do SpanBuf[I - F + 2] := CovCode[RunCv[I]];
  PutSpan(X0 + F - 2, Y, L - F + 3);
END;

PROCEDURE AALine(X1, Y1, X2, Y2 : Integer; Color : Byte);
VAR
  DX, DY, N, K, R, KS, KE, T : Integer;
  G, P : LongInt;
  PW : ARRAY[0..1] OF Word ABSOLUTE P;   { PW[1] = integer part }
BEGIN
  DX := Abs(X2 - X1);  DY := Abs(Y2 - Y1);
  if DX >= DY then
  begin
    { shallow: one column after the other, left to right }
    if X1 > X2 then
    begin
      T := X1; X1 := X2; X2 := T;  T := Y1; Y1 := Y2; Y2 := T;
    end;
    N := X2 - X1;
    if N = 0 then
    begin
      RunCv[0] := 255;
      EmitRun(Y1, X1, 1, Color);
      Exit;
    end;
    G := (LongInt(Y2 - Y1) * 65536) DIV N;
    P := LongInt(Y1 + COV_BIAS) * 65536;
    for K := 0 to N do
    begin
      LnYI[K] := Integer(PW[1]) - COV_BIAS;
      LnCF[K] := Hi(PW[0]);
      P := P + G;
    end;
    { regroup into scanline runs: row R takes the columns whose
      upper pixel is R (coverage 1-f) or R-1 (lower pixel, f) }
    KS := 0;  KE := 0;
    if LnYI[N] >= LnYI[0] then
    begin
      for R := LnYI[0] to LnYI[N] + 1 do
      begin
        while (KS <= N) and (LnYI[KS] < R - 1) do Inc(KS);
        while (KE < N) and (LnYI[KE + 1] <= R) do Inc(KE);
        for K := KS to KE do
          if LnYI[K] = R then RunCv[K - KS] := 255 - LnCF[K]
          else RunCv[K - KS] := LnCF[K];
        EmitRun(R, X1 + KS, KE - KS + 1, Color);
      end;
    end
    else
    begin
      for R := LnYI[0] + 1 downto LnYI[N] do
      begin
        while (KS <= N) and (LnYI[KS] > R) do Inc(KS);
        while (KE < N) and (LnYI[KE + 1] >= R - 1) do Inc(KE);
        for K := KS to KE do
          if LnYI[K] = R then RunCv[K - KS] := 255 - LnCF[K]
          else RunCv[K - KS] := LnCF[K];
        EmitRun(R, X1 + KS, KE - KS + 1, Color);
      end;
    end;
  end
  else
  begin
    { steep: one row after the other, 2-pixel run per row }
    if Y1 > Y2 then
    begin
      T := X1; X1 := X2; X2 := T;  T := Y1; Y1 := Y2; Y2 := T;
    end;
    N := Y2 - Y1;
    G := (LongInt(X2 - X1) * 65536) DIV N;
    P := LongInt(X1 + COV_BIAS) * 65536;
    for K := 0 to N do
    begin
      RunCv[1] := Hi(PW[0]);
      RunCv[0] := 255 - RunCv[1];
      EmitRun(Y1 + K, Integer(PW[1]) - COV_BIAS, 2, Color);
      P := P + G;
    end;
  end;
END;

PROCEDURE BufLine(X1, Y1, X2, Y2 : Integer; Color : Byte; Ceg : Boolean);
BEGIN
  if Ceg then AALine(X1, Y1, X2, Y2, Color)
  else AliasLine(X1, Y1, X2, Y2, Color);
END;

{ ================================================================
  SinFP / CosFP  --  sine and cosine from the quarter-wave table.
  Phase: 0..65535 counts = 0..2*pi, result Q14 (-16384..16384).
  Quarter symmetry: 65536/4 = 16384 counts per quadrant,
  256 table entries per quadrant (16384 counts / 64 per entry).
  ================================================================ }
FUNCTION SinFP(Phase : Word) : Integer;
VAR
  Quad : Word;
  Idx  : Word;
BEGIN
  Quad := Phase DIV 16384;            { 4 quadrants of 16384 counts }
  Idx  := (Phase MOD 16384) DIV 64;   { 0..255 within quadrant      }
  CASE Quad OF
    0:  SinFP :=  SIN_TAB[Idx];         {   0 ..  90 deg }
    1:  SinFP :=  SIN_TAB[255 - Idx];   {  90 .. 180 deg }
    2:  SinFP := -SIN_TAB[Idx];         { 180 .. 270 deg }
    3:  SinFP := -SIN_TAB[255 - Idx];   { 270 .. 360 deg }
  END;
END;

FUNCTION CosFP(Phase : Word) : Integer;
BEGIN
  CosFP := SinFP(Word(Phase + 16384));
END;

{ ================================================================
  ComputeVerts  --  build vertex tables for the current spin phase.
  Meridian j longitude = j*LON_STEP + SpinPhase (Q14 counts, 65536
  = full turn) -- continuous rotation around the (tilted) vertical
  axis.  See header "Tilted rotation axis" for the formulas.
  ================================================================ }
PROCEDURE ComputeVerts(Phase : Word;
                       VAR Vx, Vy, Vz : TVerts);
VAR
  i, j    : Integer;
  lon     : Word;
  vx_loc   : LongInt;
  vy_loc   : LongInt;
  vz_loc   : LongInt;
  vx_mid   : LongInt;
  vy_mid   : LongInt;
BEGIN
  for i := 0 to NL do
  begin
    vy_loc := LongInt(RING_Y[i]);
    for j := 0 to NM-1 do
    begin
      lon    := Word(j * LON_STEP + Phase);
      vx_loc := (LongInt(RING_R[i]) * CosFP(lon)) DIV FP_ONE;
      vz_loc := (LongInt(RING_R[i]) * SinFP(lon)) DIV FP_ONE;
      { step 1: camera-ward tilt around the screen-X axis }
      vx_mid := vx_loc;
      vy_mid := (vy_loc * TILT_COS - vz_loc * TILT_SIN) DIV FP_ONE;
      { step 2: lean to the right around the depth axis }
      Vx[i * NM + j] := Integer(
        (vx_mid * LEAN_COS + vy_mid * LEAN_SIN) DIV FP_ONE);
      Vy[i * NM + j] := Integer(
        (vy_mid * LEAN_COS - vx_mid * LEAN_SIN) DIV FP_ONE);
      Vz[i * NM + j] := Integer(
        (vy_loc * TILT_SIN + vz_loc * TILT_COS) DIV FP_ONE);
    end;
  end;
END;

{ ================================================================
  Float transform: base vertices, matrix, 387 and F4X4 paths
  ================================================================ }
PROCEDURE BuildBase;
VAR
  i, j, k : Integer;
  a       : Double;
BEGIN
  for i := 0 to NL do
    for j := 0 to NM - 1 do
    begin
      a := j * (2.0 * Pi / NM);
      k := (i * NM + j) * 4;
      BaseV[k]     := RING_R[i] * Cos(a);
      BaseV[k + 1] := RING_Y[i];
      BaseV[k + 2] := RING_R[i] * Sin(a);
      BaseV[k + 3] := 1.0;
    end;
END;

{ Spin, tilt and lean of one point -- the same steps as ComputeVerts }
PROCEDURE XformPt(c, s, x, y, z : Double; VAR ox, oy, oz : Double);
VAR
  x1, z1, ym : Double;
BEGIN
  x1 := c * x - s * z;                       { spin }
  z1 := s * x + c * z;
  ym := (TILT_COS / FP_ONE) * y - (TILT_SIN / FP_ONE) * z1;   { tilt }
  oz := (TILT_SIN / FP_ONE) * y + (TILT_COS / FP_ONE) * z1;
  ox := (LEAN_COS / FP_ONE) * x1 + (LEAN_SIN / FP_ONE) * ym;  { lean }
  oy := (LEAN_COS / FP_ONE) * ym - (LEAN_SIN / FP_ONE) * x1;
END;

{ Column k of the matrix = the transformed unit vector e_k }
PROCEDURE BuildMat(Phase : Word);
VAR
  c, s, p, ox, oy, oz : Double;
  k : Integer;
BEGIN
  p := Phase * (2.0 * Pi / 65536.0);
  c := Cos(p);  s := Sin(p);
  for k := 0 to 2 do
  begin
    if k = 0 then XformPt(c, s, 1, 0, 0, ox, oy, oz)
    else if k = 1 then XformPt(c, s, 0, 1, 0, ox, oy, oz)
    else XformPt(c, s, 0, 0, 1, ox, oy, oz);
    Mat[k] := ox;  Mat[4 + k] := oy;  Mat[8 + k] := oz;  Mat[12 + k] := 0;
  end;
  Mat[3] := 0;  Mat[7] := 0;  Mat[11] := 0;  Mat[15] := 1;
END;

{$IFDEF HARDWARE}
{ 387 path: 3 rows, w = 1 so column 3 is an add }
PROCEDURE Xform387; assembler;
asm
  mov  si, offset BaseV
  xor  bx, bx
  mov  cx, NV
@lp:
  fld  qword ptr [si]
  fmul qword ptr Mat[0]
  fld  qword ptr [si+8]
  fmul qword ptr Mat[8]
  faddp st(1), st
  fld  qword ptr [si+16]
  fmul qword ptr Mat[16]
  faddp st(1), st
  fadd qword ptr Mat[24]
  fistp word ptr VXO[bx]
  fld  qword ptr [si]
  fmul qword ptr Mat[32]
  fld  qword ptr [si+8]
  fmul qword ptr Mat[40]
  faddp st(1), st
  fld  qword ptr [si+16]
  fmul qword ptr Mat[48]
  faddp st(1), st
  fadd qword ptr Mat[56]
  fistp word ptr VYO[bx]
  fld  qword ptr [si]
  fmul qword ptr Mat[64]
  fld  qword ptr [si+8]
  fmul qword ptr Mat[72]
  faddp st(1), st
  fld  qword ptr [si+16]
  fmul qword ptr Mat[80]
  faddp st(1), st
  fadd qword ptr Mat[88]
  fistp word ptr VZO[bx]
  add  si, 32
  add  bx, 2
  dec  cx
  jz   @done
  jmp  @lp                      { body is longer than a short jump }
@done:
  wait
end;

{ Matrix into banks 1 and 2 exactly as the data sheet's _F4X4 }
PROCEDURE LoadMatIIT; assembler;
asm
  fnstcw SavCW
  wait
  fninit
  wait
  db   $DB, $EB                 { FSBP1 }
  fld  qword ptr Mat[$10]
  fld  qword ptr Mat[$30]
  fld  qword ptr Mat[$50]
  fld  qword ptr Mat[$70]
  fld  qword ptr Mat[$18]
  fld  qword ptr Mat[$38]
  fld  qword ptr Mat[$58]
  fld  qword ptr Mat[$78]
  wait
  fninit
  wait
  db   $DB, $EA                 { FSBP2 }
  fld  qword ptr Mat[$00]
  fld  qword ptr Mat[$20]
  fld  qword ptr Mat[$40]
  fld  qword ptr Mat[$60]
  fld  qword ptr Mat[$08]
  fld  qword ptr Mat[$28]
  fld  qword ptr Mat[$48]
  fld  qword ptr Mat[$68]
  wait
  fninit
  wait
  db   $DB, $E8                 { FSBP0 }
  fldcw SavCW
end;

{ Stream all vertices through bank 0 }
PROCEDURE XformIIT; assembler;
asm
  mov  si, offset BaseV
  xor  bx, bx
  mov  cx, NV
@lp:
  fld  qword ptr [si+24]        { W }
  fld  qword ptr [si+16]        { Z }
  fld  qword ptr [si+8]         { Y }
  fld  qword ptr [si]           { X = ST0 }
  wait
  db   $DB, $F1                 { F4X4 }
  wait
  fistp word ptr VXO[bx]
  fistp word ptr VYO[bx]
  fistp word ptr VZO[bx]
  fstp st(0)                    { Wn }
  add  si, 32
  add  bx, 2
  loop @lp
  wait
end;

{ Data sheet test: 1.0 in every register, F4X4 must give 4.0 }
FUNCTION IITDetect : Boolean;
VAR
  R : Integer;
BEGIN
  R := 0;
  if Test8087 = 3 then
  asm
    fnstcw SavCW
    wait
    fninit
    wait
    db   $DB, $EB               { FSBP1 }
    fld1; fld1; fld1; fld1; fld1; fld1; fld1; fld1
    wait
    fninit
    wait
    db   $DB, $EA               { FSBP2 }
    fld1; fld1; fld1; fld1; fld1; fld1; fld1; fld1
    wait
    fninit
    wait
    db   $DB, $E8               { FSBP0 }
    fld1; fld1; fld1; fld1
    wait
    db   $DB, $F1               { F4X4 }
    wait
    fistp word ptr R
    wait
    fninit
    fldcw SavCW
  end;
  IITDetect := R = 4;
END;
{$ELSE}
PROCEDURE Xform387;
VAR
  k, n : Integer;
  x, y, z : Double;
BEGIN
  for n := 0 to NV - 1 do
  begin
    k := n * 4;
    x := BaseV[k];  y := BaseV[k + 1];  z := BaseV[k + 2];
    VXO[n] := Round(x * Mat[0] + y * Mat[1] + z * Mat[2] + Mat[3]);
    VYO[n] := Round(x * Mat[4] + y * Mat[5] + z * Mat[6] + Mat[7]);
    VZO[n] := Round(x * Mat[8] + y * Mat[9] + z * Mat[10] + Mat[11]);
  end;
END;

PROCEDURE LoadMatIIT;
BEGIN
END;

{ Preview: F4X4 emulated -- full 4x4 incl. the w row }
PROCEDURE XformIIT;
VAR
  k, n : Integer;
  v : ARRAY[0..3] OF Double;
BEGIN
  for n := 0 to NV - 1 do
  begin
    k := n * 4;
    v[0] := BaseV[k];  v[1] := BaseV[k + 1];
    v[2] := BaseV[k + 2];  v[3] := BaseV[k + 3];
    VXO[n] := Round(v[0]*Mat[0] + v[1]*Mat[1] + v[2]*Mat[2] + v[3]*Mat[3]);
    VYO[n] := Round(v[0]*Mat[4] + v[1]*Mat[5] + v[2]*Mat[6] + v[3]*Mat[7]);
    VZO[n] := Round(v[0]*Mat[8] + v[1]*Mat[9] + v[2]*Mat[10] + v[3]*Mat[11]);
  end;
END;

FUNCTION IITDetect : Boolean;
BEGIN
  IITDetect := True;            { emulated in the preview }
END;
{$ENDIF}

PROCEDURE ComputeFrame(Phase : Word);
BEGIN
  case XMode of
    0: ComputeVerts(Phase, VXO, VYO, VZO);
    1: begin BuildMat(Phase); Xform387; end;
    2: begin BuildMat(Phase); LoadMatIIT; XformIIT; end;
  end;
END;

FUNCTION XName(M : Integer) : String;
BEGIN
  case M of
    0: XName := 'Q14';
    1: XName := '387';
  else XName := 'F4X4';
  end;
END;

FUNCTION NowTicks : LongInt;
BEGIN
{$IFDEF HARDWARE}
  NowTicks := MemL[$40:$6C];          { 18.2 Hz BIOS tick }
{$ELSE}
  NowTicks := LongInt(GetTickCount64);    { ms }
{$ENDIF}
END;

{ ================================================================
  CheckerCol  --  (i+j) parity -> C_RED or C_WHITE.
  Colour is FIXED per mesh cell (painted on the surface) and
  rotates WITH the ball as ComputeVerts slides the meridians.
  ================================================================ }
FUNCTION CheckerCol(i, j : Integer) : Byte;
BEGIN
  if ((i + j) AND 1) = 1 then CheckerCol := C_RED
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
        Col := CheckerCol(i, j)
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
        Col := CheckerCol(i, j)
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
  if Draw then SetColor(PalCol(C_WHITE)) else SetColor(PalCol(C_BG));
  Line(0, FLOOR_Y, SCR_W - 1, FLOOR_Y);

  Height  := FLOOR_Y - BY;
  if Height < 0 then Height := 0;
  ShadowW := R_PIX - (Height * (R_PIX - 6)) DIV (FLOOR_Y - 60);
  if ShadowW < 5  then ShadowW := 5;
  if ShadowW > R_PIX then ShadowW := R_PIX;
  ShadowH := ShadowW DIV 5 + 1;
  if ShadowH > 25 then ShadowH := 25;   { keep above label row }

  if Draw then SetColor(PalCol(C_SHADOW)) else SetColor(PalCol(C_BG));
  Ellipse(BX, FLOOR_Y + ShadowH, 0, 359, ShadowW, ShadowH);
END;

{ ================================================================
  StatusText
  ================================================================ }
PROCEDURE StatusText;
VAR
  S : String;
BEGIN
  SetCegMode(NO_CEG);
  SetFillStyle(SolidFill, PalCol(C_BG));
  Bar(0, LABEL_Y, SCR_W - 1, SCR_H - 1);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(CenterText, TopText);
  if CegOn then
  begin
    SetColor(PalCol(3));
    S := 'CEG ON';
  end
  else
  begin
    SetColor(PalCol(6));
    S := 'CEG OFF';
  end;
  if BenchStr <> '' then S := S + ' ' + XName(XMode) + ' | ' + BenchStr
  else S := S + '   XFORM ' + XName(XMode);
  OutTextXY(SCR_W DIV 2, LABEL_Y + 2, S);
  SetColor(PalCol(C_WHITE));
  OutTextXY(SCR_W DIV 2, LABEL_Y + 12, 'A=CEG F=xform T=bench SPACE=jump +/-=speed R=reverse ESC=quit');
  { StatusText switched CEG off for the text: switch it back }
  if CegOn then SetCegMode(CEG_C);
END;

{ ================================================================
  BallRect  --  clamped dirty rect covering one ball position
  Margin +6 px covers the Y-dominant X+SX extra pixels.
  Bottom clipped to FLOOR_Y-1: the ball's bottom pole row (= the
  white floor line at bounce) is BGI territory, never copied.
  ================================================================ }
PROCEDURE BallRect(BX, BY : Integer;
                   VAR X1, Y1, X2, Y2 : Integer);
BEGIN
  X1 := BX - R_PIX - 6;  if X1 < 0          then X1 := 0;
  X2 := BX + R_PIX + 6;  if X2 > SCR_W - 1  then X2 := SCR_W - 1;
  Y1 := BY - R_PIX - 6;  if Y1 < 0          then Y1 := 0;
  Y2 := BY + R_PIX + 6;  if Y2 > FLOOR_Y-1  then Y2 := FLOOR_Y-1;
END;

{ ================================================================
  Benchmark: us per run of each job.  Jobs 0-2 = the three vertex
  transforms (whole frame: matrix + 96 vertices), 3 = matrix set-up
  alone (shared by 387 and F4X4), 4/5 = clear + draw the ball into
  the RAM planes with / without CEG, 6 = copy the ball rect to VRAM
  (graphics mode only).
  ================================================================ }
FUNCTION TimeJob(Job : Integer) : LongInt;
VAR
  n, t0, t : LongInt;
  X1, Y1, X2, Y2 : Integer;
BEGIN
  BallRect(BallX, BallY, X1, Y1, X2, Y2);
  t0 := NowTicks;
  repeat until NowTicks <> t0;
  t0 := NowTicks;
  n := 0;
  repeat
    case Job of
      0..2: begin XMode := Job; ComputeFrame(Word(n * 977)); end;
      3:    BuildMat(Word(n * 977));
      4, 5: begin
              ClearDirtyRect(X1, Y1, X2, Y2);
              DrawSphereEdges(BallX, BallY, VXO, VYO, VZO, Job = 4);
            end;
      6:    CopyDirtyRect(X1, Y1, X2, Y2);
    end;
    Inc(n);
    t := NowTicks - t0;
{$IFDEF HARDWARE}
  until t >= 18;
  TimeJob := (t * 54925) DIV n;
{$ELSE}
  until t >= 1000;
  TimeJob := (t * 1000) DIV n;
{$ENDIF}
END;

{ us -> 'ms.d' }
FUNCTION MsStr(Us : LongInt) : String;
VAR
  A, B : String[8];
BEGIN
  Str(Us DIV 1000, A);
  Str((Us MOD 1000) DIV 100, B);
  MsStr := A + '.' + B;
END;

PROCEDURE RunBench(Gfx : Boolean);
VAR
  m, k, Save : Integer;
  TX, TY, TZ : TVerts;
  S : String[12];
BEGIN
  Save := XMode;
  for m := 0 to 6 do BenchUs[m] := -1;
  for m := 0 to 2 do
    if (m < 2) or HasIIT then BenchUs[m] := TimeJob(m);
  BenchUs[3] := TimeJob(3);
  XMode := Save;
  ComputeFrame(SpinPhase);
  BenchUs[4] := TimeJob(4);
  BenchUs[5] := TimeJob(5);
  if Gfx then BenchUs[6] := TimeJob(6)
{$IFDEF HARDWARE}
  else
  begin
    { text-mode benchmark: borrow mode 12h for the copy timing }
    SetVideoMode($12);
    BenchUs[6] := TimeJob(6);
    SetVideoMode($03);
  end
{$ENDIF}
  ;
  BenchDiff := -1;
  if HasIIT then
  begin
    XMode := 1;  ComputeFrame(12345);
    TX := VXO;  TY := VYO;  TZ := VZO;
    XMode := 2;  ComputeFrame(12345);
    BenchDiff := 0;
    for k := 0 to NV - 1 do
    begin
      if Abs(TX[k] - VXO[k]) > BenchDiff then BenchDiff := Abs(TX[k] - VXO[k]);
      if Abs(TY[k] - VYO[k]) > BenchDiff then BenchDiff := Abs(TY[k] - VYO[k]);
      if Abs(TZ[k] - VZO[k]) > BenchDiff then BenchDiff := Abs(TZ[k] - VZO[k]);
    end;
  end;
  XMode := Save;
  ComputeFrame(SpinPhase);
  { status line, in ms }
  BenchStr := 'ms';
  for m := 0 to 2 do
    if BenchUs[m] >= 0 then BenchStr := BenchStr + ' ' + XName(m) + ' ' + MsStr(BenchUs[m]);
  BenchStr := BenchStr + ' mat ' + MsStr(BenchUs[3]);
  if BenchUs[4] >= 0 then BenchStr := BenchStr + ' draw ' + MsStr(BenchUs[4]);
  if BenchUs[6] >= 0 then BenchStr := BenchStr + ' copy ' + MsStr(BenchUs[6]);
  if BenchDiff >= 0 then
  begin
    Str(BenchDiff, S);
    BenchStr := BenchStr + ' d' + S;
  end;
END;

PROCEDURE WriteBench;
VAR
  F : Text;
  m : Integer;
BEGIN
  Assign(F, 'WIRE3D.BEN');
  Rewrite(F);
  WriteLn(F, 'WIRE3D, us per frame (', NV, ' vertices, ball at rest position)');
  if HasIIT then WriteLn(F, 'IIT 3C87 F4X4 test: passed')
  else WriteLn(F, 'IIT 3C87 F4X4 test: not passed or skipped');
  for m := 0 to 2 do
    if BenchUs[m] >= 0 then
      WriteLn(F, 'transform ', XName(m):5, BenchUs[m]:8);
  WriteLn(F, 'matrix set-up alone (in 387 and F4X4) ', BenchUs[3]:8);
  if BenchUs[4] >= 0 then WriteLn(F, 'clear+draw ball into RAM, CEG   ', BenchUs[4]:8);
  if BenchUs[5] >= 0 then WriteLn(F, 'clear+draw ball into RAM, alias ', BenchUs[5]:8);
  if BenchUs[6] >= 0 then WriteLn(F, 'copy ball rect to VRAM          ', BenchUs[6]:8);
  if BenchDiff >= 0 then
    WriteLn(F, 'max difference 387 vs F4X4: ', BenchDiff, ' px');
  Close(F);
END;

{ ================================================================
  Animate
  ================================================================ }
PROCEDURE Animate;
VAR
  UX1, UY1, UX2, UY2 : Integer;
  TX1, TY1, TX2, TY2 : Integer;
BEGIN
  REPEAT
    { ── Physics ── }
    if Still then begin VX := 0; VY := 0; end
    else VY := VY + GRAVITY;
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
    if not Still then SpinPhase := Word(SpinPhase + SPIN_DELTA);
    { Word cast: 65536 counts = full turn, wraps naturally }

    { ── Vertex tables ── }
    ComputeFrame(SpinPhase);

    { ── Union dirty rect: old ∪ new ball ── }
    BallRect(PrevBX, PrevBY, UX1, UY1, UX2, UY2);
    BallRect(BallX,  BallY,  TX1, TY1, TX2, TY2);
    if TX1 < UX1 then UX1 := TX1;
    if TY1 < UY1 then UY1 := TY1;
    if TX2 > UX2 then UX2 := TX2;
    if TY2 > UY2 then UY2 := TY2;

    { 1. Clear + draw ball into RAM planes -- screen untouched }
    ClearDirtyRect(UX1, UY1, UX2, UY2);
    DrawSphereEdges(BallX, BallY, VXO, VYO, VZO, CegOn);

    { 2. BGI floor + shadow (below the copy region) }
    DrawFloor(PrevBX, PrevBY, FALSE);
    DrawFloor(BallX,  BallY,  TRUE);

    { 3. Atomic visible update }
{$IFDEF HARDWARE}
    WaitVSync;
{$ENDIF}
    CopyDirtyRect(UX1, UY1, UX2, UY2);

    PrevBX := BallX;
    PrevBY := BallY;

    { ── Keys ── }
    if KeyPressed then
    begin
      Ch := ReadKey;
      case Ch of
        'a','A': begin
                   CegOn := NOT CegOn;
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
                   StatusText;
                 end;
        'f','F': begin
                   XMode := (XMode + 1) MOD 3;
                   if (XMode = 2) and not HasIIT then XMode := 0;
                   StatusText;
                 end;
        't','T': begin
                   RunBench(True);
                   StatusText;
                 end;
        '+','=': begin if Abs(VX) < 15 then if VX >= 0 then VX := VX + 2 else VX := VX - 2; end;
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

{ ================================================================
  Main
  ================================================================ }
VAR
  ArgI : Integer;
  ArgS : String;
  NoIIT, BenchOnly, StartAlias, DumpOnly : Boolean;
  DumpF : File;
  DP : Integer;
BEGIN
  GraphDriver := VGA;
  GraphMode   := VGAHi;

  NoIIT := False;  BenchOnly := False;  StartAlias := False;  Still := False;  DumpOnly := False;
  for ArgI := 1 to ParamCount do
  begin
    ArgS := ParamStr(ArgI);
    if (ArgS = 'N') or (ArgS = 'n') then NoIIT := True;
    if (ArgS = 'B') or (ArgS = 'b') then BenchOnly := True;
    if (ArgS = 'A') or (ArgS = 'a') then StartAlias := True;
    if (ArgS = 'S') or (ArgS = 's') then Still := True;
    if (ArgS = 'D') or (ArgS = 'd') then DumpOnly := True;
  end;
  BuildBase;
  BuildCovCode;
  CmcWidth := SCR_W;
  BenchStr := '';
  if NoIIT then HasIIT := False else HasIIT := IITDetect;
  if HasIIT then XMode := 2 else XMode := 1;
  if DumpOnly then
  begin
    { one still frame into the plane buffers -> WIRE3D.VRM, quit }
    AllocBuffers;
    ComputeFrame(0);
    DrawSphereEdges(WALL_L + 60, FLOOR_Y - R_PIX, VXO, VYO, VZO, not StartAlias);
    Assign(DumpF, 'WIRE3D.VRM');
    Rewrite(DumpF, 1);
    for DP := 0 to 3 do BlockWrite(DumpF, BufPlane[DP]^, PLANE_BYTES);
    Close(DumpF);
    Halt(0);
  end;
  if BenchOnly then
  begin
    BallX := WALL_L + 60;
    BallY := FLOOR_Y - R_PIX;
    AllocBuffers;
    RunBench(False);
    WriteBench;
    WriteLn('WIRE3D bench: ', BenchStr);
    Halt(0);
  end;

{$IFDEF HARDWARE}
  InitGraph(GraphDriver, GraphMode, BGIPath);
  GrErr := GraphResult;
  if GrErr <> grOk then begin InitGraph(GraphDriver, GraphMode, ''); GrErr := GraphResult; end;
  if GrErr <> grOk then begin WriteLn('BGI init failed, err=', GrErr); Halt(1); end;
  SetVgaPalette;
  CmcIdentityAttr;            { pixel value n -> DAC entry n, as measured }
{$ELSE}
  WindowTitle := 'WIRE3D -- Amiga Boing Ball -- CEG Mode C (chip model)';
  GraphDriver := VESA;
  GraphMode := m640x480x16m;
  InitGraph(GraphDriver, GraphMode, '');
  CegEnsurePalInit;
{$ENDIF}
  AllocBuffers;

  CegOn  := not StartAlias;
  Ch     := #0;

  { Start at floor level with upward kick }
  BallX  := WALL_L + 60;
  BallY  := FLOOR_Y - R_PIX;
  VX     := INIT_VX;
  VY     := INIT_VY;
  SpinPhase := 0;

  ComputeFrame(SpinPhase);
  PrevBX := BallX;
  PrevBY := BallY;

  SetCegMode(NO_CEG);
  SetFillStyle(SolidFill, PalCol(C_BG));
  Bar(0, 0, SCR_W - 1, SCR_H - 1);
  DrawFloor(BallX, BallY, TRUE);
  StatusText;

  if CegOn then SetCegMode(CEG_C);
  Animate;

  SetCegMode(NO_CEG);
  FreeBuffers;
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
