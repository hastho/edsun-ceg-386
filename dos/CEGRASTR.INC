{===================================================================
  CEGRASTR.INC -- CEG Mode D Adjacent-Pair Rasterizer Include

  Shared code for FRACTAL.PAS, RAYDEMO.PAS, and future photo
  converter/viewer demos.  Provides:
    - Screen constants (320x200, 184 draw rows + 16 status)
    - Palette ramp (7-stop, 175 dense samples at indices 16-190)
    - Adjacent-pair CEG Mode D row encoder (EncodeRow)
    - Palette loader (LoadRampPalette via CegSetPalette)
    - Status bar colour constants (32bpp + 8bpp paths)

  The adjacent-pair encoder is the key innovation: each pixel shows
  its exact colour at 1/32-step resolution within the 5600-shade
  space (175 palette entries * 32 blend steps).  Suitable for any
  source that produces fractional palette positions -- fractals,
  ray-traced scenes, photos.

  Include with the I-compiler-directive on CEGRASTR.INC
  after CEGMODE.INC is included (for CegSetPixel, CegBlendPixel,
  CegSetPalette, SetCegMode, etc.)
===================================================================}

{ ---------------------------------------------------------------
  Screen constants for 320x200 mode 13h
  --------------------------------------------------------------- }
CONST
  CEG_SCR_W  = 320;
  CEG_SCR_H  = 200;
  CEG_STAT_H =  16;
  CEG_DRAW_H = CEG_SCR_H - CEG_STAT_H;   { 184 renderable rows }

  { FPC preview: VESA 320x200x32bpp (DirectColor, $10F) }
  {$IFDEF FRONTLINUX}
  CEG_M_VESA_32BPP = $10F;
  {$ENDIF}

  { Adjacent-pair encoder parameters.
    MIN_BLEND_RUN: minimum run length for blending (2 setup pixels
      needed before any blend codes).
    LAST_RAMP_INTERN: highest "low" for a pair.  Entry 191 ($BF)
      is the EDP escape code; pair (190, 191) is illegal. }
  CEG_MIN_BLEND_RUN = 3;
  CEG_LAST_RAMP_INTERN = 173;   { RAMP_N - 2 = 175 - 2 }

  { Palette layout: 0-15 standard VGA, 16-190 dense ramp (175 entries) }
  CEG_FIRST_RAMP = 16;
  CEG_RAMP_N     = 175;

TYPE
  TFloat  = Double;
  TPosRow = ARRAY[0..CEG_SCR_W - 1] OF TFloat;

{ ---------------------------------------------------------------
  Colour ramp: 7 perceptual stops (dark blue -> deep blue ->
  cyan -> green-yellow -> orange -> red -> warm white).
  --------------------------------------------------------------- }
CONST
  CEG_N_STOPS = 7;
  CEG_STOPS_R : ARRAY[0..CEG_N_STOPS - 1] OF Byte =
    (  0,   0,   0, 140, 240, 230, 255 );
  CEG_STOPS_G : ARRAY[0..CEG_N_STOPS - 1] OF Byte =
    (  0,  70, 160, 220, 190,  80, 240 );
  CEG_STOPS_B : ARRAY[0..CEG_N_STOPS - 1] OF Byte =
    ( 90, 170, 220,  60,  40,  30, 210 );

  { Status bar colours.  In 32bpp DirectColor (FPC preview),
    SetColor takes a packed 0xRRGGBB LongInt; in 8bpp indexed
    (hardware mode 13h), SetColor takes a palette index. }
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

{ ---------------------------------------------------------------
  RampColor - sample the 7-stop ramp at fixed-point position
  Pos (0..255).  Piecewise-linear between adjacent stops.
  --------------------------------------------------------------- }
PROCEDURE CegRampColor(Pos : Byte; VAR R, G, B : Byte);
VAR
  Seg, SegEnd, SegStart : Integer;
  Frac : Integer;
  I0, I1 : Integer;
  Found : Boolean;
BEGIN
  { TP 5.5/6.0-safe segment search: no Break (TP 7.0+ only) }
  Found := False;
  Seg := 0;
  for I1 := 1 to CEG_N_STOPS - 1 do
  begin
    SegEnd := I1 * 255 div (CEG_N_STOPS - 1);
    if (not Found) and (Pos <= SegEnd) then
    begin
      Seg := I1;
      Found := True;
    end;
  end;
  if Seg = 0 then
  begin
    R := CEG_STOPS_R[0];  G := CEG_STOPS_G[0];  B := CEG_STOPS_B[0];
    Exit;
  end;
  I0       := Seg - 1;
  SegStart := I0 * 255 div (CEG_N_STOPS - 1);
  SegEnd   := Seg * 255 div (CEG_N_STOPS - 1);
  if SegEnd = SegStart then
    Frac := 0
  else
    Frac := (Pos - SegStart) * 256 div (SegEnd - SegStart);
  if Frac > 256 then Frac := 256;
  { LongInt intermediates: Byte*Byte*Frac can exceed the 16-bit
    signed Integer range on TP }
  R := Byte(CEG_STOPS_R[I0] + LongInt(CEG_STOPS_R[Seg] - CEG_STOPS_R[I0]) * Frac div 256);
  G := Byte(CEG_STOPS_G[I0] + LongInt(CEG_STOPS_G[Seg] - CEG_STOPS_G[I0]) * Frac div 256);
  B := Byte(CEG_STOPS_B[I0] + LongInt(CEG_STOPS_B[Seg] - CEG_STOPS_B[I0]) * Frac div 256);
END;

{ ---------------------------------------------------------------
  LoadRampPalette - write the dense ramp into indices 16-190.
  Uses CegSetPalette: on hardware calls BIOS INT 10h AX=1010
  (6-bit DAC); on FPC (32bpp DirectColor) updates the virtual
  256-entry CLUT that the true-colour rasterizer reads.
  --------------------------------------------------------------- }
PROCEDURE CegLoadRampPalette;
VAR
  I    : Integer;
  R, G, B : Byte;
  Pos  : Integer;
BEGIN
  for I := 0 to CEG_RAMP_N - 1 do
  begin
    Pos := I * 255 div (CEG_RAMP_N - 1);
    CegRampColor(Pos, R, G, B);
    CegSetPalette(CEG_FIRST_RAMP + I, R, G, B);
  end;
END;

{ ---------------------------------------------------------------
  EncodeRow - adjacent-pair CEG Mode D row encoder.

  Takes an array of fractional palette positions (0.0 .. 174.0, or
  < 0 for background black) and encodes it as CEG Mode D blend
  codes.  Groups consecutive pixels with the same floor(P) into
  runs; runs >= CEG_MIN_BLEND_RUN get blend codes (2 setup +
  per-pixel CegBlendPixel with ratio = frac(P)), shorter runs get
  exact solids.

  175 entries * 32 blend steps = 5600 effective shades.  Each
  pixel shows its exact mu/scene-derived colour at 1/32-step
  resolution, without run-length averaging or banding.

  This is the photo-viewer groundwork: any source that produces
  fractional palette positions (fractal, ray-traced scene, photo)
  can be encoded with this procedure.
  --------------------------------------------------------------- }
PROCEDURE CegEncodeRow(PY : Integer; VAR Pos : TPosRow);
VAR
  PX, X   : Integer;
  LowIdx  : ARRAY[0..CEG_SCR_W - 1] OF Integer;
  Fracs   : ARRAY[0..CEG_SCR_W - 1] OF TFloat;
  RunStart, RunEnd, RunLen : Integer;
  Lo      : Integer;
  PairLo, PairHi : Byte;
BEGIN
  for PX := 0 to CEG_SCR_W - 1 do
  begin
    if Pos[PX] < 0.0 then
    begin
      LowIdx[PX] := -1;
      Fracs[PX] := 0.0;
    end
    else
    begin
      if Pos[PX] > CEG_LAST_RAMP_INTERN then Pos[PX] := CEG_LAST_RAMP_INTERN;
      LowIdx[PX] := Trunc(Pos[PX]);
      Fracs[PX] := Pos[PX] - LowIdx[PX];
    end;
  end;

  PX := 0;
  while PX < CEG_SCR_W do
  begin
    { TP 5.5/6.0-safe: if/else instead of Continue (TP 7.0+ only) }
    if LowIdx[PX] < 0 then
      CegSetPixel(PX, PY, 0)
    else
    begin
    RunStart := PX;
    Lo := LowIdx[PX];
    while (PX + 1 < CEG_SCR_W) and (LowIdx[PX + 1] = Lo) do
      Inc(PX);
    RunEnd := PX;
    RunLen := RunEnd - RunStart + 1;

    if (RunLen >= CEG_MIN_BLEND_RUN) and (Lo < CEG_LAST_RAMP_INTERN) then
    begin
      PairLo := CEG_FIRST_RAMP + Lo;
      PairHi := PairLo + 1;
      CegSetPixel(RunStart, PY, PairLo);
      if RunLen >= 2 then
        CegSetPixel(RunStart + 1, PY, PairHi);
      CegOldColor := PairLo;
      CegNewColor := PairHi;
      for X := RunStart + 2 to RunEnd do
        CegBlendPixel(X, PY, Fracs[X]);
    end
    else
      for X := RunStart to RunEnd do
        CegSetPixel(X, PY, CEG_FIRST_RAMP + LowIdx[X]);

    end;

    Inc(PX);
  end;
END;
