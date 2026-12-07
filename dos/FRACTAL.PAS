{===================================================================
  FRACTAL.PAS - Edsun CEG Mode D Smooth Fractal Demo  (v2, 320x200)

  Smooth-coloured Mandelbrot with CEG Mode D blend codes in VGA
  mode 13h (320x200, 8bpp, 256-colour palette).

  Encoder v3 (2026-12-07): the shared CEGRASTR.INC encoder built on
  the measured chip rules -- each run is [P][Q] + blend codes, two
  set-up pixels, no dynamic palette load; 175-entry 8-bit ramp
  loaded after CEG is on.  The old encoder reloaded one entry per
  run with 6-bit data (read as 8-bit by the chip), which caused the
  streaks.  Colour mapping is now logarithmic in the iteration
  count, so the whole ramp is used instead of mostly blue.

  Why mode 13h: the ADV7146 has 256KB VRAM.  640x480x256 needs
  307KB, 800x600x256 needs 480KB -- neither fits.  Mode 13h needs
  only 64KB and gives the full 256-entry palette the chip's Mode D
  792,096-colour blend table lives in.

  Mode D (Kalwa, c't 11/91 Kasten 5/6):
    Codes 0-190 and 224-255 = solid palette colours.
    Codes 192-223           = blend codes.
    Code 191 ($BF)          = DPL escape (never written here).
    A run of blend codes starts with two solids [P][Q]; Q is
    hidden (shows P), the codes then blend P..Q.

  Build in two stages:
    Stage 1: plain mode 13h render, no CEG -- proves the skeleton
             runs without lockups on preview and hardware.
    Stage 2+: smooth iteration colouring, CEG Mode D row encoder
             (zero-expansion: 1 VRAM position per source pixel),
             EDP sunset scene, bench overlay.

  Controls
  --------
  +  /  -     zoom in / out
  4  /  6     pan left / right
  8  /  2     pan up / down
  R           redraw
  M           bench: re-render (render time shown in status bar)
  A           audit: Mode D encoder oracle (maxima < 191, on
              hardware also a VRAM read-back scan of the draw
              area: blend-code count must equal the encoder's)
  I           info: 175-entry palette ramp strip (visual palette
              oracle) + run / blend-pixel counts
  ESC         quit

  Command line: FRACTAL [A | I | D] [span]
    A, I  run the oracle once after the first render
    D     write the encoded draw rows to FRACTAL.VRM and quit
    span  max palette entries per blend run (2..32)

  Hardware : ECS 386A + Intel 386DX-25 + IIT 3C87-25
             WD90C00-JK VGA controller + ADV7146KN50 CEG DAC
  Compiler : Turbo Pascal 5.5/6.0  (DOS, real hardware)
             Free Pascal 3.x       (Linux/WSL2, ptcgraph)
===================================================================}

PROGRAM FRACTAL;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

(*---------------------------------------------------------------
  FPU: N+/E- enables the IIT 3C87 / Intel 387 for all Double
  arithmetic.  TP's built-in Real (48-bit) bypasses the FPU.
---------------------------------------------------------------*)
{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
{$ENDIF}

USES
  {$IFDEF FRONTLINUX}
  cthreads,
  ptccrt,
  ptcgraph,
  SysUtils;
  {$ELSE}
  { TPC 5.5/6.0: no Graph unit needed -- the hardware path is
    Mem/Intr-only }
  Crt,
  Dos;
  {$ENDIF}

{$I CEGMODE.INC}
{$I CEGRASTR.INC}

CONST
  SCR_W  = CEG_SCR_W;
  SCR_H  = CEG_SCR_H;
  DRAW_H = CEG_DRAW_H;   { 184 renderable rows }
  {$IFDEF FRONTLINUX}
  M_VESA_32BPP = CEG_M_VESA_32BPP;
  {$ENDIF}
  FIRST_RAMP = CEG_FIRST_RAMP;
  RAMP_N     = CEG_RAMP_N;
  COL_UI_BG    = CEG_COL_UI_BG;
  COL_UI_SEP   = CEG_COL_UI_SEP;
  COL_UI_WHITE = CEG_COL_UI_WHITE;
  COL_UI_LGRAY = CEG_COL_UI_LGRAY;

{ ---------------------------------------------------------------
  Demo state
  --------------------------------------------------------------- }
VAR
  GraphDriver, GraphMode : Integer;
  ResStrX, ResStrY       : STRING;
  Ch     : Char;
  MX, MY : TFloat;
  MZoom  : TFloat;
  MaxIter : Integer;

  { Bench / oracle state }
  BenchSecs  : TFloat;     { last RenderMandelbrot time in seconds }
  OracleStr    : STRING[40];               { status bar line 2 }
  DoDump     : Boolean;

{---------------------------------------------------------------
  MuToPos - map smooth iteration count mu to a FRACTIONAL palette
  position (0.0 .. RAMP_N-1), logarithmic in mu: the outer bands
  (mu 1..10) and the fine detail near the set (mu 50..MaxIter) both
  get a share of the ramp.

  mu < 0 = in-set: returns -1.0 (caller uses solid black).
---------------------------------------------------------------}
FUNCTION MuToPos(Mu : TFloat) : TFloat;
VAR
  T : TFloat;
BEGIN
  if Mu < 0.0 then
    MuToPos := -1.0
  else
  begin
    if Mu < 1.0 then Mu := 1.0;
    T := Ln(Mu) / Ln(MaxIter);
    if T > 1.0 then T := 1.0;
    MuToPos := T * (RAMP_N - 1);
  end;
END;

{ ===============================================================
  Mandelbrot
  =============================================================== }

{---------------------------------------------------------------
  SmoothMandel - Mandelbrot iteration with smooth escape count.

  Returns mu = I + 1 - log2(log2(|z|)) for out-set points (I =
  first iteration where |z| > 2, |z| the magnitude at escape) and
  mu = -1.0 for in-set points.  mu is continuous: neighbouring
  pixels differ by fractions of an iteration, which the dense
  ramp turns into smooth gradients instead of iteration bands.

  log2(x) = Ln(x) / Ln(2) -- all Double math, IIT 3C87 FPU.
---------------------------------------------------------------}
CONST
  LN2 = 0.6931471805599453;

PROCEDURE SmoothMandel(CX, CY : TFloat; VAR Mu : TFloat);
VAR
  ZX, ZY, ZX2, ZY2 : TFloat;
  I : Integer;
  Mag : TFloat;
BEGIN
  ZX := 0.0; ZY := 0.0; ZX2 := 0.0; ZY2 := 0.0;
  for I := 1 to MaxIter do
  begin
    ZX2 := ZX * ZX;
    ZY2 := ZY * ZY;
    if ZX2 + ZY2 > 4.0 then
    begin
      Mag := Sqrt(ZX2 + ZY2);
      Mu  := I + 1.0 - Ln(Ln(Mag) / LN2) / LN2;
      Exit;
    end;
    ZY := 2.0 * ZX * ZY + CY;
    ZX := ZX2 - ZY2 + CX;
  end;
  Mu := -1.0;
END;

{---------------------------------------------------------------
  RenderMandelbrot - smooth Mandelbrot, encoded per scanline by the
  shared CEGRASTR.INC encoder (runs of [P][Q] + blend codes).
---------------------------------------------------------------}
PROCEDURE RenderMandelbrot;
VAR
  PX, PY : Integer;
  CX, CY : TFloat;
  Mu     : TFloat;
  PosRow : TPosRow;
BEGIN
  CegStatRuns := 0;  CegStatBlend := 0;  CegStatSolid := 0;
  for PY := 0 to DRAW_H - 1 do
  begin
    CY := MY + (PY - DRAW_H div 2) / MZoom;
    for PX := 0 to SCR_W - 1 do
    begin
      CX := MX + (PX - SCR_W div 2) / MZoom;
      SmoothMandel(CX, CY, Mu);
      PosRow[PX] := MuToPos(Mu);
    end;
    CegEncodeRow(PY, PosRow);
  end;
END;

{ ===============================================================
  Runtime oracles (stage 5)
  =============================================================== }

PROCEDURE DrawStatusBar; FORWARD;

{---------------------------------------------------------------
  RunAudit - Mode D encoder oracle.

  Hardware read-back oracle (real VRAM scan of the draw area):
    - no byte may equal 191 (DPL escape),
    - count of blend codes (192..223) must equal the encoder's
      CegStatBlend exactly,
    - count of all other bytes must equal CegStatSolid.
  A mismatch means encoder and DAC disagree -> FAIL.
---------------------------------------------------------------}
PROCEDURE RunAudit;
VAR
  VramBF, VramBlend, VramSolid : LongInt;
  Ofs : Word;
  B   : Byte;
  OK  : Boolean;
  S   : STRING;
BEGIN
  VramBF := 0;  VramBlend := 0;  VramSolid := 0;
{$IFDEF HARDWARE}
  { Read-back oracle: 184 rows * 320 bytes = 58880 reads }
  for Ofs := 0 to Word(SCR_W) * Word(DRAW_H) - 1 do
  begin
    B := Mem[$A000 : Ofs];
    if B = 191 then Inc(VramBF)
    else if B >= 192 then Inc(VramBlend)
    else Inc(VramSolid);
  end;
{$ENDIF}

  OK := True;
{$IFDEF HARDWARE}
  if VramBF <> 0 then OK := False;
  if VramBlend <> CegStatBlend then OK := False;
  if VramSolid <> CegStatSolid then OK := False;
{$ENDIF}

  if OK then
  begin
    Str(CegStatBlend, S);
    OracleStr := 'AUDIT ok  bf=0  blends:' + S;
  end
  else
  begin
    Str(VramBF, S);
    OracleStr := 'AUDIT FAIL  bf:' + S;
  end;

  DrawStatusBar;
END;

{---------------------------------------------------------------
  ShowRampInfo - palette oracle: draw the 175 ramp entries as a
  1px-per-entry, 12-row strip across the top of the draw area
  (solids only).  On hardware this makes a wrong palette load
  instantly visible.  Also reports runs and blend pixels.
---------------------------------------------------------------}
PROCEDURE ShowRampInfo;
VAR
  I, R : Integer;
  S, S2 : STRING;
  Row  : TCegRow;
BEGIN
  for I := 0 to SCR_W - 1 do Row[I] := 0;
  for I := 0 to RAMP_N - 1 do Row[I] := FIRST_RAMP + I;
  for R := 0 to 11 do CegPutRow(R, Row);

  Str(CegStatRuns, S);
  Str(CegStatBlend, S2);
  OracleStr := 'ramp:175 runs:' + S + ' blend:' + S2;
  DrawStatusBar;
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
      if (VY >= 0) and (VY < SCR_H) then
      begin
        VX := X + (CI - 1) * 8;
        for Bit := 7 downto 0 do
        begin
          if (VX < SCR_W) and ((Bits AND (1 SHL Bit)) <> 0) then
            Mem[$A000 : Word(VY * SCR_W + VX)] := Col;
          Inc(VX);
        end;
      end;
    end;
  end;
END;
{$ENDIF}

PROCEDURE DrawStatusBar;
CONST
  SY  = DRAW_H;
  R1Y = DRAW_H + 1;
  R2Y = DRAW_H + 9;
VAR
  ZoomStr : STRING;
  Line1   : STRING;
  ItStr   : STRING;
  TimeStr : STRING;
{$IFDEF HARDWARE}
  Reg     : Registers;
  FontSeg : Word;
  FontOfs : Word;
  Ofs     : Word;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  { Fast clear of status bar rows: 16 rows * 320 bytes = 5120 bytes }
  for Ofs := Word(SCR_W) * Word(DRAW_H) to
             Word(SCR_W) * Word(SCR_H) - 1 do
    Mem[$A000 : Ofs] := 0;

  { Separator line in colour 8 }
  for Ofs := 0 to SCR_W - 1 do
    Mem[$A000 : Word(SY * SCR_W + Ofs)] := 8;

  { Get BIOS 8x8 font pointer }
  Reg.AX := $1130;  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;
  FontOfs := Reg.BP;

  Str(MZoom:6:1, ZoomStr);
  Str(MaxIter, ItStr);
  Str(BenchSecs:5:1, TimeStr);
  Line1 := 'Mandelbrot CEG-D z:' + ZoomStr + ' it:' + ItStr +
           ' t:' + TimeStr + 's';

  VRamText(Line1, 0, R1Y, 15, FontSeg, FontOfs);
  VRamText(OracleStr, 0, R2Y, 7, FontSeg, FontOfs);{$ELSE}
  SetFillStyle(SolidFill, COL_UI_BG);
  Bar(0, SY, SCR_W - 1, SCR_H - 1);
  SetColor(COL_UI_SEP);
  Line(0, SY, SCR_W - 1, SY);
  SetTextStyle(DefaultFont, HorizDir, 1);
  SetTextJustify(LeftText, TopText);
  Str(MZoom:6:1, ZoomStr);
  Str(MaxIter, ItStr);
  Str(BenchSecs:5:1, TimeStr);
  Line1 := 'Mandelbrot CEG-D z:' + ZoomStr + ' it:' + ItStr +
           ' t:' + TimeStr + 's';
  SetColor(COL_UI_WHITE);
  OutTextXY(0, R1Y, Line1);
  SetColor(COL_UI_LGRAY);
  OutTextXY(0, R2Y, OracleStr);
{$ENDIF}
END;

{ ===============================================================
  Scene dispatch
  =============================================================== }

PROCEDURE RenderScene;
{$IFDEF HARDWARE}
VAR
  Ofs : Word;
  TH, TM, TS, THS : Word;
  T0, T1, TD : LongInt;
{$ELSE}
VAR
  T0 : TDateTime;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  { Fast clear: mode 13h is linear 8bpp, 184 rows * 320 bytes }
  for Ofs := 0 to Word(SCR_W) * Word(DRAW_H) - 1 do
    Mem[$A000 : Ofs] := 0;
{$ELSE}
  SetFillStyle(SolidFill, 0);
  Bar(0, 0, SCR_W - 1, DRAW_H - 1);
{$ENDIF}

  { ── Bench: time the Mandelbrot + encoder pass only ── }
{$IFDEF FRONTLINUX}
  T0 := Now;
{$ELSE}
  GetTime(TH, TM, TS, THS);
  T0 := (LongInt(TH) * 3600 + TM * 60 + TS) * 100 + THS;
{$ENDIF}

  RenderMandelbrot;

{$IFDEF FRONTLINUX}
  BenchSecs := (Now - T0) * 86400.0;
{$ELSE}
  GetTime(TH, TM, TS, THS);
  T1 := (LongInt(TH) * 3600 + TM * 60 + TS) * 100 + THS;
  TD := T1 - T0;
  if TD < 0 then TD := TD + 8640000;   { midnight wrap }
  BenchSecs := TD / 100.0;
{$ENDIF}

  { Oracle line 2 resets to key help on every new frame }
  OracleStr := 'M=bench A=audit I=info 8/4/6/2 R ESC';
  DrawStatusBar;
END;

{ ===============================================================
  Palette loader
  =============================================================== }

{ ===============================================================
  Main program
  =============================================================== }
VAR
  S1  : STRING;   { TP 6.0: qualifier on function result (ParamStr(1)[1])
                    is illegal -- Error 121 -- so copy the result into a
                    variable first }
  Opt : Char;
  I, V, Code : Integer;
BEGIN
{$IFDEF HARDWARE}
  SetVideoMode($13);   { mode 13h: 320x200 8bpp 256-colour }
{$ELSE}
  { FPC preview: VESA 320x200x32bpp (DirectColor).
    The true-colour rasterizer needs > 256 colours to emulate
    the CEG DAC's per-pixel blending. }
  WindowTitle := 'FRACTAL v2 stage5 CEG-D  320x200  ADV7146';
  GraphDriver := VESA;
  GraphMode   := M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('FRACTAL: VESA $10F init failed, falling back to Detect');
    GraphDriver := Detect;
    InitGraph(GraphDriver, GraphMode, '');
  end;
  Str(GetMaxX + 1, ResStrX);
  Str(GetMaxY + 1, ResStrY);
  WindowTitle := 'FRACTAL stage5 CEG-D  ' + ResStrX + 'x' + ResStrY;
{$ENDIF}

  CegRastInit;
  DoDump := False;
  Opt := ' ';
  for I := 1 to ParamCount do
  begin
    S1 := ParamStr(I);
    Val(S1, V, Code);
    if Code = 0 then
    begin
      if (V >= 2) and (V <= 32) then CegMaxSpan := V;
    end
    else
    begin
      Opt := UpCase(S1[1]);
      if Opt = 'D' then DoDump := True;
    end;
  end;

  { Mode 15 (as measured), no DPL written; palette after CEG on
    so the ramp is stored with 8-bit values. }
  SetCegMode(CEG_D + EDP_ON);
  CegLoadRampPalette;

  MX      := -0.75;
  MY      :=  0.0;
  MZoom   := 120.0;   { 120 px/unit: full set visible at 320x184 }
  MaxIter := 96;      { grows with zoom, floor 96 cap 384 }
  BenchSecs := 0.0;
  OracleStr := 'M=bench A=audit I=info 8/4/6/2 R ESC';

  if DoDump then
  begin
    CegDumpStart('FRACTAL.VRM');
    RenderMandelbrot;
    CegDumpStop;
    SetCegMode(NO_CEG);
    {$IFDEF HARDWARE}
    SetVideoMode($03);
    {$ELSE}
    CloseGraph;
    CegErrReport('FRACTAL');
    {$ENDIF}
    Halt;
  end;

  RenderScene;

  { Unattended oracle validation: FRACTAL A | I }
  case Opt of
    'A': RunAudit;
    'I': ShowRampInfo;
  end;

  Ch := #0;
  repeat
    if KeyPressed then
    begin
      Ch := ReadKey;
      case UpCase(Ch) of
        'R': RenderScene;
        'M': RenderScene;   { bench: RenderScene is timed }
        'A': RunAudit;
        'I': ShowRampInfo;
        '+', '=':
          begin
            MZoom := MZoom * 2.0;
            if MaxIter < 384 then MaxIter := MaxIter * 2;
            RenderScene;
          end;
        '-':
          begin
            MZoom := MZoom / 2.0;
            if MZoom < 20.0 then MZoom := 20.0;
            if MaxIter > 96 then MaxIter := MaxIter div 2;
            RenderScene;
          end;
        '4': begin MX := MX - 0.5*(SCR_W/MZoom); RenderScene; end;
        '6': begin MX := MX + 0.5*(SCR_W/MZoom); RenderScene; end;
        '8': begin MY := MY - 0.5*(DRAW_H/MZoom); RenderScene; end;
        '2': begin MY := MY + 0.5*(DRAW_H/MZoom); RenderScene; end;
      end;
    end;
  until Ch = #27;

  SetCegMode(NO_CEG);   { deactivate CEG before leaving graphics mode }

{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
  CegErrReport('FRACTAL');
{$ENDIF}
END.
