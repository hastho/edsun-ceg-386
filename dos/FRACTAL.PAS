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

  Screen: mode 13h (320x200, one flat 64KB segment).  Compiled with
  CEG_SVGA defined it becomes FRAC640: 640x480x256 in WD90C00 BIOS
  mode $5F (300KB of the card's 512KB), written row by row through
  the bank register PR0A (CegVramOfs in CEGRASTR.INC).  Both give
  the full 256-entry palette the chip's Mode D 792,096-colour blend
  table lives in.  A full 640x480 render computes 5 times as many
  pixels.  Build:
    TP 6.0:  tpc /DCEG_SVGA FRACTAL.PAS, then ren FRACTAL.EXE FRAC640.EXE
             (TP does not allow a program to end in an include file,
             so there is no FRAC640.PAS wrapper)
    FPC:     make FRAC640  (fpc -dCEG_SVGA -oFRAC640 FRACTAL.PAS)
  (800x600x256 does not work on this card: see CEGRASTR.INC.)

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

  Command line: FRACTAL [A | I | D | P] [span]
    A, I  run the oracle once after the first render
    D     write the encoded draw rows to FRACTAL.VRM and quit
    P     CEG mode 14 (pixel replication compensation) instead of
          15, in case the card sends each pixel to the DAC twice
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
  DRAW_H = CEG_DRAW_H;   { 184 / 584 renderable rows }
  { initial zoom: the whole set fits the width }
  ZOOM0  = 120.0 * CEG_SCR_W / 320;
  ZOOMMIN = 20.0 * CEG_SCR_W / 320;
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
  UseRep     : Boolean;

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
  X, Y : Integer;
  B   : Byte;
  OK  : Boolean;
  S   : STRING;
{$IFDEF HARDWARE}
  Buf : TCegRow;
{$ENDIF}
BEGIN
  VramBF := 0;  VramBlend := 0;  VramSolid := 0;
{$IFDEF HARDWARE}
  { Read-back oracle: DRAW_H rows of SCR_W bytes, row by row (the
    640x480 frame is bank switched) }
  for Y := 0 to DRAW_H - 1 do
  begin
    Move(Mem[$A000 : CegVramOfs(LongInt(Y) * SCR_W)], Buf, SCR_W);
    for X := 0 to SCR_W - 1 do
    begin
      B := Buf[X];
      if B = 191 then Inc(VramBF)
      else if (B >= 192) and (B <= 223) then Inc(VramBlend)
      else Inc(VramSolid);
    end;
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
  VRamText - blit string to 8bpp VRAM using BIOS 8x8 ROM font.
  One Mem write per lit pixel (through CegVramOfs: 640x480 is bank
  switched).
  Dark pixels are skipped (background already cleared to 0).
---------------------------------------------------------------}
PROCEDURE VRamText(S : STRING; X, Y : Integer; Col : Byte;
                   FontSeg, FontOfs : Word);
VAR
  CI   : Integer;
  Row  : Integer;
  Bits : Byte;
  Bit  : Integer;
  VX, VY, GOfs, VO : Word;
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
        if VX + 7 < SCR_W then
        begin
          VO := CegVramOfs(LongInt(VY) * SCR_W + VX);
          for Bit := 7 downto 0 do
          begin
            if (Bits AND (1 SHL Bit)) <> 0 then Mem[$A000 : VO] := Col;
            Inc(VO);
          end;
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
  Y       : Integer;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  { Clear the 16 status bar rows, then the separator in colour 8 }
  for Y := DRAW_H to SCR_H - 1 do
    FillChar(Mem[$A000 : CegVramOfs(LongInt(Y) * SCR_W)], SCR_W, 0);
  FillChar(Mem[$A000 : CegVramOfs(LongInt(SY) * SCR_W)], SCR_W, 8);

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
  Y : Integer;
  TH, TM, TS, THS : Word;
  T0, T1, TD : LongInt;
{$ELSE}
VAR
  T0 : TDateTime;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  { Clear the draw area row by row (640x480 is bank switched) }
  for Y := 0 to DRAW_H - 1 do
    FillChar(Mem[$A000 : CegVramOfs(LongInt(Y) * SCR_W)], SCR_W, 0);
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
{$IFDEF HARDWARE}
  Reg : Registers;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  SetVideoMode(CEG_VMODE);   { 13h: 320x200, or $5F: 640x480 (WD90C00) }
  { a BIOS without the mode leaves the old one set: check }
  Reg.AH := $0F;
  Intr($10, Reg);
  if Reg.AL AND $7F <> CEG_VMODE then
  begin
    SetVideoMode($03);
    WriteLn('FRACTAL: the video BIOS did not set mode $',
            Copy('0123456789ABCDEF', CEG_VMODE SHR 4 + 1, 1),
            Copy('0123456789ABCDEF', CEG_VMODE AND 15 + 1, 1),
            ' (current mode: ', Reg.AL, ')');
    Halt(1);
  end;
{$ELSE}
  { FPC preview: VESA 320x200x32bpp (DirectColor).
    The true-colour rasterizer needs > 256 colours to emulate
    the CEG DAC's per-pixel blending. }
  WindowTitle := 'FRACTAL v2 stage5 CEG-D  ADV7146';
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
  UseRep := False;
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
      if Opt = 'P' then UseRep := True;
    end;
  end;

  { Mode 15 (as measured), no DPL written; palette after CEG on
    so the ramp is stored with 8-bit values.  P: mode 14. }
  if UseRep then
    SetCegMode(CEG_D + REP_ON)
  else
    SetCegMode(CEG_D + EDP_ON);
  CegLoadRampPalette;

  MX      := -0.75;
  MY      :=  0.0;
  MZoom   := ZOOM0;   { 120 px/unit at 320x184, 240 at 640x464 }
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
            if MZoom < ZOOMMIN then MZoom := ZOOMMIN;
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
