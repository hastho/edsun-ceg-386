{===================================================================
  RAYDEMO.PAS - Edsun CEG Mode D Ray-Traced Billiard Balls Demo

  Three billiard balls on a checkered floor, ray-traced with
  Lambert diffuse shading + ambient, encoded with the CEG Mode D
  encoder in CEGRASTR.INC.

  Encoder v3 (2026-12-07, measured chip model, see CEGRASTR.INC):
  each run is [P][Q] + blend codes, two set-up pixels, no dynamic
  palette load; the 175-entry scene palette is written with 8-bit
  values after CEG is switched on.  The old encoder reloaded one
  entry per run with 6-bit data the chip reads as 8-bit, which
  caused the sky sawtooth and the 6-px smears beside the balls.

  Command line:  RAYDEMO [span] [D]
    span  max palette entries per blend run (2..32, default 2)
    D     write the encoded draw rows to RAYDEMO.VRM and quit

  Lighting model (consistent point light):
    - Single point light at (-3, 8, 2): upper-left, in front of
      the balls (between camera and balls, clearly above them).
    - ALL shading uses the per-hit light vector L = LightPos-Hit
      (normalised), so ball highlights and floor brightness agree
      with the shadow geometry.
    - Floor pixels cast a shadow ray toward the light; if a ball
      blocks it, the floor drops to ambient-only darkness.
    - Side effects of the point light (free of charge): a bright
      light pool on the floor under the light, and natural floor
      darkening toward the horizon (Diffuse = Ly falls with
      distance).

  IIT 3C87 banking: removed (2026-12).  Earlier versions wrapped
    the sphere tests in "FSBP" bank switches coded as DB $DB,$E0/
    $E1/$E2 -- really FENI/FDISI/FNCLEX, no-ops on a 387, so no bank
    was ever switched.  WIRE3D.PAS shows a real use (F4X4).

  Controls:  R = redraw    ESC = quit

  Hardware : ECS 386A + Intel 386DX-25 + IIT 3C87-25
             WD90C00-JK VGA + ADV7146KN50 CEG DAC
  Compiler : Turbo Pascal 5.5/6.0 (DOS) / Free Pascal 3.x (Linux)
===================================================================}

PROGRAM RAYDEMO;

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
  { TPC 5.5/6.0: no Graph unit needed -- the hardware path is
    Mem/Intr-only }
  Crt,
  Dos;
  {$ENDIF}

{$I CEGMODE.INC}
{$I CEGRASTR.INC}

{ ===============================================================
  Scene constants
  =============================================================== }
CONST
  { Scene palette segments (palette positions, 0-based within ramp)
    Sky:         0..29   (30 entries)  dark blue -> horizon
    Floor dark:  30..49  (20 entries)  brown check
    Floor light: 50..69  (20 entries)  light brown check
    Ball 0:      70..104 (35 entries)  red shading
    Ball 1:     105..139 (35 entries)  yellow shading
    Ball 2:     140..174 (35 entries)  blue shading }
  SKY_PBASE  = 0.0;    SKY_PRANGE  = 29.0;
  FDRK_PBASE = 30.0;   FDRK_PRANGE = 19.0;
  FLGT_PBASE = 50.0;   FLGT_PRANGE = 19.0;
  BALL_PRANGE = 34.0;

  { Scene geometry }
  FLOOR_Y    = 0.0;
  LIGHT_X    = -3.0;
  LIGHT_Y    =  8.0;   { clearly above the scene -> classic top-left light }
  LIGHT_Z    =  2.0;   { in front of the balls (z=5..7), behind the camera }
  AMBIENT    = 0.15;

  { Camera: FOV ~50 deg, distance 4.0 }
  CAM_DIST   = 4.0;
  FOV_SCALE = 0.5;   { tan(FOV/2) ~= 0.5 for 50 deg }

{ ===============================================================
  Scene state
  =============================================================== }
VAR
  GraphDriver, GraphMode : Integer;
  Ch      : Char;
  DoDump  : Boolean;
  Arg     : STRING;
  I, V, Code : Integer;

  { Ball centres + radii + palette base }
  BallCx, BallCy, BallCz, BallR : ARRAY[0..2] OF TFloat;
  BallPBase : ARRAY[0..2] OF TFloat;

  { Camera matrix: 3 basis vectors (right, up, forward)
    Ray direction = Right * sx + Up * sy + Forward
    For the simple case (no rotation): Right=(1,0,0), Up=(0,1,0),
    Forward=(0,0,1).  The matrix structure allows easy camera
    rotation by changing these vectors. }
  CamRX, CamRY, CamRZ : TFloat;  { right }
  CamUX, CamUY, CamUZ : TFloat;  { up }
  CamFX, CamFY, CamFZ : TFloat;  { forward }
  CamOX, CamOY, CamOZ : TFloat;  { position }
  Aspect : TFloat;

{ ===============================================================
  Vector helpers (3D, Double precision)
  =============================================================== }
PROCEDURE VecSub(AX, AY, AZ, BX, BY, BZ : TFloat;
                 VAR RX, RY, RZ : TFloat);
BEGIN
  RX := AX - BX;  RY := AY - BY;  RZ := AZ - BZ;
END;

PROCEDURE VecNorm(VAR X, Y, Z : TFloat);
VAR
  L : TFloat;
BEGIN
  L := Sqrt(X * X + Y * Y + Z * Z);
  if L > 0.0 then
  begin
    X := X / L;  Y := Y / L;  Z := Z / L;
  end;
END;

FUNCTION VecDot(AX, AY, AZ, BX, BY, BZ : TFloat) : TFloat;
BEGIN
  VecDot := AX * BX + AY * BY + AZ * BZ;
END;

{ ===============================================================
  Ray tracing
  =============================================================== }

{---------------------------------------------------------------
  RaySphere - ray-sphere intersection.
  Returns nearest positive t, or -1.0 if no hit.
  a = D.D (=1 for normalised D)
  b = 2 * D.(O-C)
  c = |O-C|^2 - R^2
  disc = b^2 - 4ac
  t = (-b - sqrt(disc)) / 2a
---------------------------------------------------------------}
FUNCTION RaySphere(OX, OY, OZ, DX, DY, DZ,
                   CX, CY, CZ, R : TFloat) : TFloat;
VAR
  FX, FY, FZ : TFloat;
  B, C, Disc, T : TFloat;
BEGIN
  VecSub(OX, OY, OZ, CX, CY, CZ, FX, FY, FZ);
  B := 2.0 * VecDot(DX, DY, DZ, FX, FY, FZ);
  C := VecDot(FX, FY, FZ, FX, FY, FZ) - R * R;
  Disc := B * B - 4.0 * C;
  if Disc < 0.0 then
    RaySphere := -1.0
  else
  begin
    T := (-B - Sqrt(Disc)) * 0.5;
    if T < 0.001 then
      T := (-B + Sqrt(Disc)) * 0.5;
    if T < 0.001 then
      RaySphere := -1.0
    else
      RaySphere := T;
  end;
END;

{---------------------------------------------------------------
  RayPlane - ray-plane intersection (y = FLOOR_Y).
---------------------------------------------------------------}
FUNCTION RayPlane(OY, DY : TFloat) : TFloat;
VAR
  T : TFloat;
BEGIN
  if Abs(DY) < 0.001 then
    RayPlane := -1.0
  else
  begin
    T := (FLOOR_Y - OY) / DY;
    if T < 0.001 then
      RayPlane := -1.0
    else
      RayPlane := T;
  end;
END;

{---------------------------------------------------------------
  LightAt - point-light vector from hit point P toward the light.
  Returns normalised L and the distance to the light.  BOTH the
  shading (N.L) and the shadow test use this same vector, so the
  highlight position and the cast shadows always agree -- this is
  the invariant that makes it read as a real raytrace.
---------------------------------------------------------------}
PROCEDURE LightAt(PX, PY, PZ : TFloat;
                  VAR LX, LY, LZ, Dist : TFloat);
BEGIN
  LX := LIGHT_X - PX;
  LY := LIGHT_Y - PY;
  LZ := LIGHT_Z - PZ;
  Dist := Sqrt(LX * LX + LY * LY + LZ * LZ);
  if Dist > 0.001 then
  begin
    LX := LX / Dist;  LY := LY / Dist;  LZ := LZ / Dist;
  end;
END;

{---------------------------------------------------------------
  InShadow - test if point (PX,PY,PZ) is shadowed by any sphere.
  LX/LY/LZ = normalised direction from the point to the light
  (from LightAt), Dist = distance to the light (ray length cap).
---------------------------------------------------------------}
FUNCTION InShadow(PX, PY, PZ, LX, LY, LZ, Dist : TFloat) : Boolean;
VAR
  T : TFloat;
BEGIN
  { Ball 0 }
  T := RaySphere(PX, PY, PZ, LX, LY, LZ,
                 BallCx[0], BallCy[0], BallCz[0], BallR[0]);
  if (T > 0.001) and (T < Dist) then
  begin
    InShadow := True;
    Exit;
  end;

  { Ball 1 }
  T := RaySphere(PX, PY, PZ, LX, LY, LZ,
                 BallCx[1], BallCy[1], BallCz[1], BallR[1]);
  if (T > 0.001) and (T < Dist) then
  begin
    InShadow := True;
    Exit;
  end;

  { Ball 2 }
  T := RaySphere(PX, PY, PZ, LX, LY, LZ,
                 BallCx[2], BallCy[2], BallCz[2], BallR[2]);
  InShadow := (T > 0.001) and (T < Dist);
END;

{---------------------------------------------------------------
  RenderBilliards - ray-trace the scene.

  Per pixel:
    1. Compute screen coordinates from pixel position.
    2. Ray direction = camera_matrix * screen_coord (3x3 multiply).
    3. Test 3 spheres.
    4. If no sphere hit, test floor plane.
    5. If no floor hit, sky background.
    6. Compute Lambert shading (N dot L) + ambient.
    7. Map intensity to fractional palette position.
    8. CegEncodeRow writes CEG Mode D blend codes.
---------------------------------------------------------------}
PROCEDURE RenderBilliards;
VAR
  PX, PY : Integer;
  SX, SY : TFloat;        { screen coordinates }
  RX, RY, RZ : TFloat;    { ray direction }
  HitX, HitY, HitZ : TFloat;  { surface hit point }
  NX, NY, NZ : TFloat;    { surface normal }
  T, BestT : TFloat;
  Hit     : Integer;      { -1 = sky, -2 = floor, 0..2 = ball }
  Intensity : TFloat;
  FX, FZ  : TFloat;       { floor intersection point }
  Check   : Integer;
  Diffuse : TFloat;
  LX, LY, LZ, LDist : TFloat;  { light vector from hit point }
  PosRow : TPosRow;
  B      : Integer;
BEGIN
  for PY := 0 to CEG_DRAW_H - 1 do
  begin
    for PX := 0 to CEG_SCR_W - 1 do
    begin
      { Screen coordinates: [-1, 1] x [-1/aspect, 1/aspect], y inverted }
      SX := (Integer(PX) - CEG_SCR_W div 2) * FOV_SCALE * Aspect /
            (CEG_SCR_W div 2);
      SY := -(Integer(PY) - CEG_DRAW_H div 2) * FOV_SCALE /
            (CEG_DRAW_H div 2);

      { Ray direction = Right * SX + Up * SY + Forward (camera matrix) }
      RX := CamRX * SX + CamUX * SY + CamFX;
      RY := CamRY * SX + CamUY * SY + CamFY;
      RZ := CamRZ * SX + CamUZ * SY + CamFZ;
      VecNorm(RX, RY, RZ);

      { Test 3 spheres for intersection }
      BestT := 1e30;
      Hit := -1;

      { Ball 0 }
      T := RaySphere(CamOX, CamOY, CamOZ, RX, RY, RZ,
                     BallCx[0], BallCy[0], BallCz[0], BallR[0]);
      if (T > 0.0) and (T < BestT) then
      begin
        BestT := T;
        Hit := 0;
      end;

      { Ball 1 }
      T := RaySphere(CamOX, CamOY, CamOZ, RX, RY, RZ,
                     BallCx[1], BallCy[1], BallCz[1], BallR[1]);
      if (T > 0.0) and (T < BestT) then
      begin
        BestT := T;
        Hit := 1;
      end;

      { Ball 2 }
      T := RaySphere(CamOX, CamOY, CamOZ, RX, RY, RZ,
                     BallCx[2], BallCy[2], BallCz[2], BallR[2]);
      if (T > 0.0) and (T < BestT) then
      begin
        BestT := T;
        Hit := 2;
      end;

      if Hit >= 0 then
      begin
        { Sphere hit: compute surface point + normal }
        HitX := CamOX + RX * BestT;
        HitY := CamOY + RY * BestT;
        HitZ := CamOZ + RZ * BestT;
        NX := (HitX - BallCx[Hit]) / BallR[Hit];
        NY := (HitY - BallCy[Hit]) / BallR[Hit];
        NZ := (HitZ - BallCz[Hit]) / BallR[Hit];
        { Point light: L from THIS hit point toward the light }
        LightAt(HitX, HitY, HitZ, LX, LY, LZ, LDist);
        Diffuse := VecDot(NX, NY, NZ, LX, LY, LZ);
        if Diffuse < 0.0 then Diffuse := 0.0;
        Intensity := AMBIENT + (1.0 - AMBIENT) * Diffuse;
        PosRow[PX] := BallPBase[Hit] + Intensity * BALL_PRANGE;
      end
      else
      begin
        { Test floor }
        T := RayPlane(CamOY, RY);
        if T > 0.0 then
        begin
          FX := CamOX + RX * T;
          FZ := CamOZ + RZ * T;
          Check := (Trunc(FX * 0.5) + Trunc(FZ * 0.5)) and 1;
          { Same point-light vector as the balls use -- the floor
            brightness (N.L = LY, floor normal is (0,1,0)) and the
            shadow test share it, so light pool + shadows + ball
            highlights all agree on one light position. }
          LightAt(FX, FLOOR_Y, FZ, LX, LY, LZ, LDist);
          Diffuse := LY;
          if Diffuse < 0.0 then Diffuse := 0.0;
          if InShadow(FX, FLOOR_Y, FZ, LX, LY, LZ, LDist) then
            { Whitted-style: shadow kills the diffuse term, ambient
              survives -- no magic multiplier }
            Intensity := AMBIENT
          else
            Intensity := AMBIENT + (1.0 - AMBIENT) * Diffuse;
          if Check = 0 then
            PosRow[PX] := FDRK_PBASE + Intensity * FDRK_PRANGE
          else
            PosRow[PX] := FLGT_PBASE + Intensity * FLGT_PRANGE;
        end
        else
        begin
          { Sky: fade from horizon (PY near middle) to dark blue (top) }
          Intensity := Integer(PY) / CEG_DRAW_H;
          PosRow[PX] := SKY_PBASE + Intensity * SKY_PRANGE;
        end;
      end;
    end;

    { Encode this scanline with the adjacent-pair encoder }
    CegEncodeRow(PY, PosRow);
  end;
END;

{ ===============================================================
  Status bar
  =============================================================== }

{$IFDEF HARDWARE}
{---------------------------------------------------------------
  VRamText - blit string to mode 13h using BIOS 8x8 ROM font.
  8bpp linear VRAM: one Mem write per lit pixel.
  Dark pixels are skipped (background already cleared to 0).
---------------------------------------------------------------}
PROCEDURE VRamText(S : STRING; X, Y : Integer; Col : Byte;
                   FontSeg, FontOfs : Word);
VAR
  CI   : Integer;
  Row  : Integer;
  Bits : Byte;
  Bit  : Integer;
  VX, VY, GOfs : Word;
BEGIN
  for CI := 1 to Length(S) do
  begin
    GOfs := FontOfs + Ord(S[CI]) * 8;
    for Row := 0 to 7 do
    begin
      Bits := Mem[FontSeg : GOfs + Row];
      VY   := Y + Row;
      if VY < CEG_SCR_H then
      begin
        VX := X + (CI - 1) * 8;
        for Bit := 7 downto 0 do
        begin
          if (VX < CEG_SCR_W) and ((Bits AND (1 SHL Bit)) <> 0) then
            Mem[$A000 : Word(VY * CEG_SCR_W + VX)] := Col;
          Inc(VX);
        end;
      end;
    end;
  end;
END;
{$ENDIF}

PROCEDURE DrawStatusBar;
CONST
  SY  = CEG_DRAW_H;
  R1Y = CEG_DRAW_H + 1;
  R2Y = CEG_DRAW_H + 9;
{$IFDEF HARDWARE}
VAR
  Reg     : Registers;
  FontSeg : Word;
  FontOfs : Word;
  Ofs     : Word;
  Line1   : STRING;
BEGIN
  { Fast clear of status bar rows: 16 rows * 320 bytes = 5120 bytes }
  for Ofs := Word(CEG_SCR_W) * Word(CEG_DRAW_H) to
             Word(CEG_SCR_W) * Word(CEG_SCR_H) - 1 do
    Mem[$A000 : Ofs] := 0;

  { Separator line in colour 8 }
  for Ofs := 0 to CEG_SCR_W - 1 do
    Mem[$A000 : Word(SY * CEG_SCR_W + Ofs)] := 8;

  { Get BIOS 8x8 font pointer }
  Reg.AX := $1130;  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;
  FontOfs := Reg.BP;

  Line1 := 'RAYDEMO 3 billiard balls  CEG Mode D  320x200';
  VRamText(Line1, 0, R1Y, 15, FontSeg, FontOfs);
  VRamText('R=redraw  ESC=quit', 0, R2Y, 7, FontSeg, FontOfs);
{$ELSE}
BEGIN
  SetFillStyle(SolidFill, CEG_COL_UI_BG);
  Bar(0, SY, CEG_SCR_W - 1, CEG_SCR_H - 1);
  SetColor(CEG_COL_UI_SEP);
  Line(0, SY, CEG_SCR_W - 1, SY);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(LeftText, TopText);
  SetColor(CEG_COL_UI_WHITE);
  OutTextXY(0, R1Y, 'RAYDEMO 3 billiard balls  CEG Mode D  320x200');
  SetColor(CEG_COL_UI_LGRAY);
  OutTextXY(0, R2Y, 'R=redraw  ESC=quit');
{$ENDIF}
END;

{ ===============================================================
  Scene dispatch
  =============================================================== }
PROCEDURE RenderScene;
{$IFDEF HARDWARE}
VAR
  Ofs : Word;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  { Fast clear: mode 13h is linear 8bpp, 184 rows * 320 bytes }
  for Ofs := 0 to Word(CEG_SCR_W) * Word(CEG_DRAW_H) - 1 do
    Mem[$A000 : Ofs] := 0;
{$ELSE}
  SetFillStyle(SolidFill, 0);
  Bar(0, 0, CEG_SCR_W - 1, CEG_DRAW_H - 1);
{$ENDIF}
  RenderBilliards;
  DrawStatusBar;
END;

{ ===============================================================
  Scene-specific palette
  ===============================================================

  The billiards scene needs distinct colour bands:
    Sky  (0-29):   dark blue -> cyan horizon
    Floor (30-69):  brown checks (dark + light)
    Ball 0 (70-104):  red (dark shadow -> bright highlight)
    Ball 1 (105-139): yellow
    Ball 2 (140-174): blue

  Each segment is a linear ramp from a dark version (ambient) to
  a bright highlight version.  CegLoadRampPalette loads these into
  the virtual 256-entry CLUT (32bpp) or BIOS DAC (hardware).
---------------------------------------------------------------}
PROCEDURE LoadScenePalette;
CONST
  { 30 stops: 7 for sky, 2 for floor dark, 2 for floor light,
    3 each for the 3 balls (dark/mid/bright).  Each stop is an
    8-bit RGB triple. }
  NS = 17;
  STOPS : ARRAY[0..NS-1, 0..3] OF Byte = (
    { idx  R   G   B  }
    (  0,  0,  0, 60 ),   { sky top (dark blue) }
    ( 29, 30, 90,180 ),   { sky horizon (cyan-blue) }
    ( 30, 60, 40, 20 ),   { floor dark (dark brown) }
    ( 49,120, 80, 40 ),   { floor dark lit (mid brown) }
    ( 50,140,100, 60 ),   { floor light (light brown) }
    ( 69,200,160,110 ),   { floor light lit (bright brown) }
    ( 70, 60,  0,  0 ),   { ball 0 dark (dark red) }
    ( 87,180, 30, 20 ),   { ball 0 mid }
    (104,255,180,140 ),   { ball 0 bright (highlight) }
    (105, 60, 50,  0 ),   { ball 1 dark (dark yellow) }
    (122,200,150, 20 ),   { ball 1 mid }
    (139,255,240,180 ),   { ball 1 bright (highlight) }
    (140,  0,  0, 40 ),   { ball 2 dark (dark blue) }
    (157, 20, 60,160 ),   { ball 2 mid }
    (174,140,200,255 ),   { ball 2 bright (highlight) }
    (174,140,200,255 ),   { padding (last entry repeated) }
    (174,140,200,255 )    { padding }
  );
VAR
  I, J : Integer;
  Idx : Integer;
  R, G, B : Byte;
  Found : Boolean;
  PosF : TFloat;
  S0I, S1I : Integer;
  Frac : TFloat;
  R0, G0, B0, R1, G1, B1 : Integer;
  DR, DG, DB, FR, FG, FB : TFloat;
BEGIN
  { Fill each palette entry 16..190 by interpolating between stops.
    8-bit values: call after SetCegMode. }
  for I := 0 to CEG_RAMP_N - 1 do
  begin
    Idx := I;  { 0-based within ramp }
    { Find the segment containing Idx (TP 6.0-safe: no Break, use flag) }
    S0I := 0;
    Found := False;
    for J := 0 to NS - 2 do
    begin
      if (not Found) and (Idx >= STOPS[J, 0]) and (Idx <= STOPS[J+1, 0]) then
      begin
        S0I := J;
        Found := True;
      end;
    end;
    { Interpolate between S0I and S0I+1 }
    S1I := S0I + 1;
    if S1I >= NS then S1I := NS - 1;
    if STOPS[S1I, 0] = STOPS[S0I, 0] then
      Frac := 0.0
    else
      Frac := (Idx - STOPS[S0I, 0]) / (STOPS[S1I, 0] - STOPS[S0I, 0]);
    if Frac < 0.0 then Frac := 0.0;
    if Frac > 1.0 then Frac := 1.0;
    R0 := STOPS[S0I, 1];  G0 := STOPS[S0I, 2];  B0 := STOPS[S0I, 3];
    R1 := STOPS[S1I, 1];  G1 := STOPS[S1I, 2];  B1 := STOPS[S1I, 3];
    DR := R1 - R0;  DG := G1 - G0;  DB := B1 - B0;
    FR := R0 + Frac * DR;
    FG := G0 + Frac * DG;
    FB := B0 + Frac * DB;
    R := Round(FR);  G := Round(FG);  B := Round(FB);
    CegSetPal8(CEG_FIRST_RAMP + I, R, G, B);
  end;
  { stops: the entries where the ramp changes direction; runs never
    blend across them }
  for J := 0 to NS - 1 do CegSetStop(STOPS[J, 0]);
  CegBuildStops;
END;

{ ===============================================================
  Main
  =============================================================== }
BEGIN
{$IFDEF HARDWARE}
  SetVideoMode($13);
{$ELSE}
  WindowTitle := 'RAYDEMO  3 billiard balls  CEG Mode D  ADV7146';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('RAYDEMO: VESA $10F init failed');
    Halt;
  end;
{$ENDIF}

  CegRastInit;
  DoDump := False;
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    if UpCase(Arg[1]) = 'D' then
      DoDump := True
    else
    begin
      Val(Arg, V, Code);
      if (Code = 0) and (V >= 2) and (V <= 32) then CegMaxSpan := V;
    end;
  end;

  { Mode 15 (Advanced-8 + DPL), the mode the rules were measured
    in; no DPL sequences are written.  Palette after CEG on: 8-bit. }
  SetCegMode(CEG_D + EDP_ON);
  LoadScenePalette;

  { Camera matrix: looking straight at +Z, up = +Y, right = +X.
    Camera at y=3.5, z=-9.0 -- higher and further back so the
    larger balls sit clearly above the horizon with floor visible
    below them. }
  CamRX := 1.0;  CamRY := 0.0;  CamRZ := 0.0;
  CamUX := 0.0;  CamUY := 1.0;  CamUZ := 0.0;
  CamFX := 0.0;  CamFY := 0.0;  CamFZ := 1.0;
  CamOX := 0.0;  CamOY := 3.5;  CamOZ := -9.0;
  Aspect := CEG_SCR_W / CEG_DRAW_H;  { int/int = Real in TP and FPC }

  { 3 billiard balls: red, yellow, blue.
    Radius 1.5 (doubled again from 1.0).  Centres raised to y=1.5
    so the balls sit clearly above the horizon line.  Spread wider
    and pushed further in +Z to fit in the camera's view. }
  BallCx[0] := -4.5; BallCy[0] := 1.5;  BallCz[0] := 5.0;  BallR[0] := 1.5;
  BallPBase[0] := 70.0;

  BallCx[1] :=  0.0; BallCy[1] := 1.5;  BallCz[1] := 7.0;  BallR[1] := 1.5;
  BallPBase[1] := 105.0;

  BallCx[2] :=  4.5; BallCy[2] := 1.5;  BallCz[2] := 5.0;  BallR[2] := 1.5;
  BallPBase[2] := 140.0;

  { Light is a point light at LIGHT_X/Y/Z (see LightAt); no
    precomputed direction needed -- every hit derives its own
    light vector so shading and shadows stay consistent. }

  if DoDump then
  begin
    CegDumpStart('RAYDEMO.VRM');
    RenderBilliards;
    CegDumpStop;
    SetCegMode(NO_CEG);
    {$IFDEF HARDWARE}
    SetVideoMode($03);
    {$ELSE}
    CloseGraph;
    CegErrReport('RAYDEMO');
    {$ENDIF}
    Halt;
  end;

  RenderScene;

  Ch := #0;
  repeat
    if KeyPressed then
    begin
      Ch := ReadKey;
      case UpCase(Ch) of
        'R': RenderScene;
      end;
    end;
  until Ch = #27;

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
  CegErrReport('RAYDEMO');
{$ENDIF}
END.
