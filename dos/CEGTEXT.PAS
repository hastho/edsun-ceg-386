{===================================================================
  CEGTEXT.PAS  --  Anti-aliased outline text via the Edsun CEG DAC

  Prototype for a FreeGEOS font/video driver that does text
  anti-aliasing in CEG hardware.  Pipeline:

    TrueType quadratic outlines (CEGFONT.INC, from MKFONT.PY)
      -> flattened at render time for the requested pixel size
      -> exact-area coverage rasterizer (signed-area accumulation)
      -> per-pixel coverage 0..1
      -> CEG Mode D scanline encoding (blend codes 192..223)

  Encoding (hardware-validated model, see CEGRASTR.INC / CEGTEST):
    Color A = first solid pixel of the scanline
    Color B = latest solid pixel of the scanline
    blend code C shows  B * (224 - C)/32  +  A * (C - 192)/32
      [DS formula; confirmed on HW 2026-12-06, CEGTEXT_2C.png]
    192 = pure B; 223 = 31/32 A + 1/32 B -- pure A is NOT reachable
    with a blend code (CEGMODE.INC's emulation assumes it is).

  For one foreground on one background per scanline:
    x=0  solid FG    -> latches A
    x=1  solid BG    -> latches B
    x>=2 ONLY blend codes: code = 192 + Round(coverage * 32), max 223
  B = BG so empty pixels (code 192) are the exact background.  The
  1/32 residue lands in fully covered stroke pixels (31/32 FG),
  where it is invisible.  (v1 had A = BG: every background pixel
  got a 1/32 FG tint -- clearly visible on dark backgrounds.)
  With no further solids on the row, every pixel blends the same
  pair, so hairlines with no fully covered pixel still render
  correctly.  The price is the FG pixel at x=0 (a GEOS window
  border could hide it; EDP could re-anchor A mid-scanline).

  Comparison modes (same coverage, different encoding):
    C  CEG     : blend codes, 32 levels, palette needs only BG+FG
    A  Alias   : coverage >= 0.5 -> FG solid, else BG (1-bit look)
    R  Ramp    : 17-entry BG..FG palette ramp, solids only.  This
                 is what a plain 256-colour card can do; CEG should
                 match it while needing only 2 palette entries.

  Pages:  1 = size ladder   2 = colour pairs   3 = 4x zoom
  Keys :  1/2/3 page, C/A/R mode, D = dump VRAM to CEGTEXT.VRM,
          ESC = quit

  The FPC build emulates the chip per scanline from the encoded
  byte row (not from draw order), so encoder mistakes show up in
  the preview: a blend code with no solid latched yet is drawn
  MAGENTA.

  Build: FPC:  fpc -Mtp -O2 CEGTEXT.PAS      (Linux preview)
         TPC:  tpc CEGTEXT.PAS               (real DOS, mode 13h)
  Hardware: ECS 386A / 386DX-25 / IIT 3C87 / WD90C00 / ADV7146KN50
===================================================================}

PROGRAM CEGTEXT;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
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
{$I CEGFONT.INC}

CONST
  SCR_W    = 320;
  SCR_H    = 200;
  ACC_W    = SCR_W + 2;       { accumulation row stride (spill room) }
  ACC_HMAX = 48;              { tallest band in rows                }
  TEXT_X0  = 4.0;             { text starts right of the margin     }

  M_CEG    = 0;
  M_ALIAS  = 1;
  M_RAMP   = 2;

  NSCHEME  = 7;               { 6 demo pairs + status bar           }
  SC_STAT  = 6;
  RAMP_LV  = 16;              { ramp levels 0..16                   }
  PAL_BASE = 16;              { schemes at 16 + s*17 (all < 191)   }

  {$IFDEF FRONTLINUX}
  VESA_320_32BPP = $10F;
  {$ENDIF}

  { Colour pairs: background, foreground (8-bit RGB) }
  SC_BG : ARRAY[0..NSCHEME - 1, 0..2] OF Byte = (
    (255, 255, 255), (  0,   0, 168), (128,   0,   0),
    (192, 192, 192), (  0,   0,   0), (252, 244, 220),
    (  0,   0,   0));
  SC_FG : ARRAY[0..NSCHEME - 1, 0..2] OF Byte = (
    (  0,   0,   0), (255, 255, 255), (255, 255,  84),
    (  0,   0, 128), ( 84, 255,  84), (168,   0,   0),
    (192, 192, 192));
  SC_NAME : ARRAY[0..NSCHEME - 1] OF STRING[24] = (
    'Black on white', 'White on blue', 'Yellow on maroon',
    'Navy on grey', 'Green on black', 'Red on paper', 'Status');

TYPE
  TAcc   = ARRAY[0..ACC_W * ACC_HMAX - 1] OF Single;
  PAcc   = ^TAcc;
  TRow   = ARRAY[0..SCR_W - 1] OF Byte;
  TFrame = ARRAY[0..SCR_H - 1] OF TRow;
  PFrame = ^TFrame;

VAR
  Acc    : PAcc;
  AccH   : Integer;
  Cov    : ARRAY[0..ACC_HMAX - 1, 0..SCR_W - 1] OF Byte;
  Frame  : PFrame;
  Page   : Integer;
  Mode   : Integer;
  Ch     : Char;
  Arg    : STRING;
  Ticks  : LongInt;
  {$IFDEF FRONTLINUX}
  GraphDriver, GraphMode : Integer;
  {$ENDIF}

{ ===============================================================
  Small helpers (TP 5.5 has no Ceil/Floor/Max)
  =============================================================== }
FUNCTION FloorI(V : Single) : Integer;
VAR T : Integer;
BEGIN
  T := Trunc(V);
  if T > V then Dec(T);
  FloorI := T;
END;

FUNCTION CeilI(V : Single) : Integer;
VAR T : Integer;
BEGIN
  T := Trunc(V);
  if T < V then Inc(T);
  CeilI := T;
END;

FUNCTION IntStr(V : LongInt) : STRING;
VAR S : STRING;
BEGIN
  Str(V, S);
  IntStr := S;
END;

FUNCTION GetTicks : LongInt;
BEGIN
  {$IFDEF HARDWARE}
  GetTicks := MemL[$0040 : $006C];   { 18.2 Hz BIOS tick counter }
  {$ELSE}
  GetTicks := 0;
  {$ENDIF}
END;

{ ===============================================================
  Palette: per scheme a 17-entry ramp, level 0 = BG, 16 = FG.
  Loaded before SetCegMode: palette writes while CEG is active can
  hit the reserved disable addresses.
  =============================================================== }
FUNCTION SchemeIdx(S, Level : Integer) : Byte;
BEGIN
  SchemeIdx := PAL_BASE + S * (RAMP_LV + 1) + Level;
END;

PROCEDURE LoadPalettes;
VAR
  S, L, C : Integer;
  V : ARRAY[0..2] OF Byte;
BEGIN
  for S := 0 to NSCHEME - 1 do
    for L := 0 to RAMP_LV do
    begin
      for C := 0 to 2 do
        V[C] := (SC_BG[S, C] * (RAMP_LV - L) + SC_FG[S, C] * L
                 + RAMP_LV div 2) div RAMP_LV;
      CegSetPalette(SchemeIdx(S, L), V[0], V[1], V[2]);
    end;
END;

{ ===============================================================
  Row output.  Every row of the screen goes through PutRow, so the
  VRAM byte stream is the single source of truth on both paths.
  =============================================================== }
PROCEDURE PutRow(Y : Integer; VAR R : TRow);
{$IFDEF FRONTLINUX}
VAR
  X, Mix, A, B : Integer;
  V : Byte;
  RR, GG, BB : Integer;
{$ENDIF}
BEGIN
  Move(R, Frame^[Y], SCR_W);
  {$IFDEF HARDWARE}
  Move(R, Mem[$A000 : Word(Y) * SCR_W], SCR_W);
  {$ELSE}
  { Scanline model of the ADV7146 in Mode 15 (Advanced-8 + DPL) }
  A := -1;
  B := -1;
  for X := 0 to SCR_W - 1 do
  begin
    V := R[X];
    if (V >= 192) and (V <= 223) then
    begin
      if A < 0 then
        PutPixel(X, Y, $FF00FF)            { blend before any solid }
      else
      begin
        Mix := 224 - V;                    { B weight in 1/32 }
        RR := (CegPalR[B] * Mix + CegPalR[A] * (32 - Mix) + 16) div 32;
        GG := (CegPalG[B] * Mix + CegPalG[A] * (32 - Mix) + 16) div 32;
        BB := (CegPalB[B] * Mix + CegPalB[A] * (32 - Mix) + 16) div 32;
        PutPixel(X, Y, CegPackColor(RR, GG, BB));
      end;
    end
    else if V = 191 then
      PutPixel(X, Y, $FF00FF)              { stray EDP escape      }
    else
    begin
      if A < 0 then A := V;
      B := V;
      PutPixel(X, Y, CegPackColor(CegPalR[V], CegPalG[V], CegPalB[V]));
    end;
  end;
  {$ENDIF}
END;

{ ===============================================================
  Coverage rasterizer.
  Signed-area accumulation: each outline edge adds its exact area
  contribution to the cells it crosses; a running sum along each
  row then yields the coverage of every pixel.  Same idea as
  font-rs / stb_truetype v2 -- no scanline sorting, no edge list,
  and contours may overlap (sum is clamped to 1).
  =============================================================== }
PROCEDURE ClearBand(H : Integer);
VAR I : Integer;
BEGIN
  if H > ACC_HMAX then H := ACC_HMAX;
  AccH := H;
  for I := 0 to ACC_W * H - 1 do
    Acc^[I] := 0.0;
END;

PROCEDURE AccLine(X0, Y0, X1, Y1 : Single);
VAR
  Dir, DxDy, X, XNext, D, Dy, T : Single;
  XA, XB, X0F, X1F, S, A0, A1, A2, AM, XMF : Single;
  Y, YS, YE, X0I, X1I, XI, LS : Integer;
BEGIN
  { keep x inside the buffer: clamping points keeps the polygon
    closed, so stray area just lands in the edge column }
  if X0 < 0.0 then X0 := 0.0;
  if X1 < 0.0 then X1 := 0.0;
  if X0 > SCR_W - 0.001 then X0 := SCR_W - 0.001;
  if X1 > SCR_W - 0.001 then X1 := SCR_W - 0.001;
  if Abs(Y0 - Y1) < 1.0E-6 then Exit;
  if Y0 < Y1 then
    Dir := 1.0
  else
  begin
    Dir := -1.0;
    T := X0; X0 := X1; X1 := T;
    T := Y0; Y0 := Y1; Y1 := T;
  end;
  DxDy := (X1 - X0) / (Y1 - Y0);
  X := X0;
  if Y0 < 0.0 then
  begin
    X := X - Y0 * DxDy;
    YS := 0;
  end
  else
    YS := Trunc(Y0);
  YE := CeilI(Y1);
  if YE > AccH then YE := AccH;
  for Y := YS to YE - 1 do
  begin
    LS := Y * ACC_W;
    if Y + 1 < Y1 then Dy := Y + 1 else Dy := Y1;
    if Y > Y0 then Dy := Dy - Y else Dy := Dy - Y0;
    XNext := X + DxDy * Dy;
    D := Dy * Dir;
    if X < XNext then begin XA := X; XB := XNext; end
                 else begin XA := XNext; XB := X; end;
    X0I := FloorI(XA);
    X1I := CeilI(XB);
    if X1I <= X0I + 1 then
    begin
      XMF := 0.5 * (X + XNext) - X0I;
      Acc^[LS + X0I]     := Acc^[LS + X0I] + D - D * XMF;
      Acc^[LS + X0I + 1] := Acc^[LS + X0I + 1] + D * XMF;
    end
    else
    begin
      S   := 1.0 / (XB - XA);
      X0F := XA - X0I;
      A0  := 0.5 * S * (1.0 - X0F) * (1.0 - X0F);
      X1F := XB - X1I + 1.0;
      AM  := 0.5 * S * X1F * X1F;
      Acc^[LS + X0I] := Acc^[LS + X0I] + D * A0;
      if X1I = X0I + 2 then
        Acc^[LS + X0I + 1] := Acc^[LS + X0I + 1] + D * (1.0 - A0 - AM)
      else
      begin
        A1 := S * (1.5 - X0F);
        Acc^[LS + X0I + 1] := Acc^[LS + X0I + 1] + D * (A1 - A0);
        for XI := X0I + 2 to X1I - 2 do
          Acc^[LS + XI] := Acc^[LS + XI] + D * S;
        A2 := A1 + (X1I - X0I - 3) * S;
        Acc^[LS + X1I - 1] := Acc^[LS + X1I - 1] + D * (1.0 - A2 - AM);
      end;
      Acc^[LS + X1I] := Acc^[LS + X1I] + D * AM;
    end;
    X := XNext;
  end;
END;

{ Accumulated area -> coverage bytes 0..255 }
PROCEDURE FinishBand;
VAR
  X, Y : Integer;
  Sum, C : Single;
BEGIN
  for Y := 0 to AccH - 1 do
  begin
    Sum := 0.0;
    for X := 0 to SCR_W - 1 do
    begin
      Sum := Sum + Acc^[Y * ACC_W + X];
      C := Abs(Sum);
      if C > 1.0 then C := 1.0;
      Cov[Y, X] := Round(C * 255.0);
    end;
  end;
END;

{ ===============================================================
  Glyph outlines -> AccLine.  Quadratics are flattened into N
  chords, N chosen from the control-point deviation in pixels.
  =============================================================== }
VAR
  GPenX, GBase, GScale : Single;    { current glyph transform }
  GCurX, GCurY : Single;            { current point, pixels   }

PROCEDURE GLineTo(FX, FY : Integer);
VAR NX, NY : Single;
BEGIN
  NX := GPenX + FX * GScale;
  NY := GBase - FY * GScale;
  AccLine(GCurX, GCurY, NX, NY);
  GCurX := NX;
  GCurY := NY;
END;

PROCEDURE GQuadTo(CX, CY, FX, FY : Integer);
VAR
  PX0, PY0, QX, QY, PX2, PY2, Dev, T, U, NX, NY : Single;
  N, I : Integer;
BEGIN
  PX0 := GCurX;  PY0 := GCurY;
  QX  := GPenX + CX * GScale;  QY  := GBase - CY * GScale;
  PX2 := GPenX + FX * GScale;  PY2 := GBase - FY * GScale;
  Dev := Abs(PX0 - 2.0 * QX + PX2) + Abs(PY0 - 2.0 * QY + PY2);
  N := 1 + Trunc(Sqrt(Dev * 2.0));
  if N > 16 then N := 16;
  for I := 1 to N do
  begin
    T := I / N;
    U := 1.0 - T;
    NX := U * U * PX0 + 2.0 * U * T * QX + T * T * PX2;
    NY := U * U * PY0 + 2.0 * U * T * QY + T * T * PY2;
    AccLine(GCurX, GCurY, NX, NY);
    GCurX := NX;
    GCurY := NY;
  end;
END;

{ Draw one glyph with its origin at (PenX, Base) in band pixels.
  Returns the advance width in pixels. }
FUNCTION DrawGlyph(C : Char; PenX, Base, Size : Single) : Single;
VAR
  P, NC, NS, I, J : Integer;
BEGIN
  if (Ord(C) < 32) or (Ord(C) > 126) then C := '?';
  GScale := Size / FNT_UPEM;
  GPenX  := PenX;
  GBase  := Base;
  P  := FNT_OFS[Ord(C)];
  DrawGlyph := FNT_DATA[P] * GScale;
  NC := FNT_DATA[P + 1];
  Inc(P, 2);
  for I := 1 to NC do
  begin
    NS := FNT_DATA[P];
    GCurX := GPenX + FNT_DATA[P + 1] * GScale;
    GCurY := GBase - FNT_DATA[P + 2] * GScale;
    Inc(P, 3);
    for J := 1 to NS do
    begin
      if FNT_DATA[P] = 0 then
      begin
        GLineTo(FNT_DATA[P + 1], FNT_DATA[P + 2]);
        Inc(P, 3);
      end
      else
      begin
        GQuadTo(FNT_DATA[P + 1], FNT_DATA[P + 2],
                FNT_DATA[P + 3], FNT_DATA[P + 4]);
        Inc(P, 5);
      end;
    end;
  end;
END;

{ Unhinted text at a fractional pen position: AA makes sub-pixel
  placement visible, so the advance is never rounded.  Glyphs that
  from the first one that would run past the right edge are dropped (clamping would smear
  them into the last column). }
FUNCTION DrawText(X, Base, Size : Single; S : STRING) : Single;
VAR
  I : Integer;
  Adv : Single;
  Full : Boolean;
BEGIN
  Full := False;
  for I := 1 to Length(S) do
  begin
    Adv := FNT_DATA[FNT_OFS[Ord(S[I])]] * Size / FNT_UPEM;
    if X + Adv > SCR_W - 1 then Full := True;
    if not Full then
      X := X + DrawGlyph(S[I], X, Base, Size);
  end;
  DrawText := X;
END;

{ ===============================================================
  Scanline encoder.  Coverage band -> VRAM rows for one scheme.
  Zoom > 1 replicates pixels/rows (each CEG blend pixel stands on
  its own under the A/B model, so replication is safe).
  =============================================================== }
PROCEDURE EncodeRow(VAR R : TRow; S, CovRow : Integer; Zoom : Integer);
VAR
  X, SX, C : Integer;
BEGIN
  R[0] := SchemeIdx(S, RAMP_LV);    { A = FG }
  R[1] := SchemeIdx(S, 0);          { B = BG }
  for X := 2 to SCR_W - 1 do
  begin
    if CovRow < 0 then
      C := 0
    else
    begin
      SX := 2 + (X - 2) div Zoom;
      C := Cov[CovRow, SX];
    end;
    case Mode of
      M_CEG:
        begin
          C := 192 + (C * 32 + 127) div 255;
          if C > 223 then C := 223;
          R[X] := C;
        end;
      M_ALIAS:
        if C >= 128 then R[X] := SchemeIdx(S, RAMP_LV)
                    else R[X] := SchemeIdx(S, 0);
      M_RAMP:
        R[X] := SchemeIdx(S, (C * RAMP_LV + 127) div 255);
    end;
  end;
END;

PROCEDURE EmitBand(Y0, S, Zoom : Integer);
VAR
  Y, Z : Integer;
  R : TRow;
BEGIN
  for Y := 0 to AccH - 1 do
    for Z := 0 to Zoom - 1 do
      if Y0 + Y * Zoom + Z < SCR_H then
      begin
        EncodeRow(R, S, Y, Zoom);
        PutRow(Y0 + Y * Zoom + Z, R);
      end;
END;

PROCEDURE EmitBlank(Y0, Y1, S : Integer);
VAR
  Y : Integer;
  R : TRow;
BEGIN
  EncodeRow(R, S, -1, 1);
  for Y := Y0 to Y1 do
    if (Y >= 0) and (Y < SCR_H) then
      PutRow(Y, R);
END;

{ One text line as its own band: H rows, baseline at 0.8*Size }
PROCEDURE TextLine(Y0, H, S : Integer; X, Size : Single; T : STRING);
VAR Dummy : Single;
BEGIN
  ClearBand(H);
  Dummy := DrawText(X, Round(Size * 0.95), Size, T);
  FinishBand;
  EmitBand(Y0, S, 1);
END;

{ ===============================================================
  Pages
  =============================================================== }
CONST
  PANGRAM = 'The quick brown fox jumps over the lazy dog 0123456789';

PROCEDURE PageSizes;
CONST
  NSZ = 8;
  SIZES : ARRAY[0..NSZ - 1] OF Integer = (8, 9, 10, 11, 12, 14, 16, 20);
VAR
  I, Y, H : Integer;
BEGIN
  Y := 0;
  EmitBlank(0, 185, 0);
  Y := 2;
  for I := 0 to NSZ - 1 do
  begin
    H := Round(SIZES[I] * 1.25) + 1;
    TextLine(Y, H, 0, TEXT_X0, SIZES[I],
             IntStr(SIZES[I]) + 'px ' + PANGRAM);
    Y := Y + H + 3;
  end;
  { thin-feature line: no pixel of these stems is fully covered }
  TextLine(Y, 12, 0, TEXT_X0 + 0.5, 9, 'illicit filliill 1l|!:;,. ijijij');
END;

PROCEDURE PageColours;
VAR
  S, Y : Integer;
BEGIN
  Y := 0;
  for S := 0 to 5 do
  begin
    EmitBlank(Y, Y + 1, S);
    TextLine(Y + 2, 17, S, TEXT_X0, 13, SC_NAME[S] + ': Hamburgefonstiv');
    TextLine(Y + 19, 11, S, TEXT_X0, 9, 'Nimbus-Q / TrueType AA in hardware, 2 palette entries');
    EmitBlank(Y + 30, Y + 30, S);   { every row must be written: a stale
                                      row keeps the previous page's codes }
    Y := Y + 31;
  end;
  EmitBlank(Y, 185, 5);
END;

PROCEDURE PageZoom;
VAR Dummy : Single;
BEGIN
  EmitBlank(0, 185, 0);
  TextLine(1, 15, 0, TEXT_X0, 11, 'Hamburg  illicit  e a s g 17  (1:1 reference)');
  { 11 px word, 4x }
  ClearBand(16);
  Dummy := DrawText(3.0, 11, 11, 'Hamburg');
  FinishBand;
  EmitBand(20, 0, 4);
  { 9 px hairlines, 4x }
  ClearBand(12);
  Dummy := DrawText(3.25, 9, 9, 'illicit 17');
  FinishBand;
  EmitBand(94, 0, 4);
END;

PROCEDURE StatusBar;
CONST
  MNAME : ARRAY[0..2] OF STRING[6] = ('CEG', 'Alias', 'Ramp');
  MTAG  : ARRAY[0..2] OF Char = ('C', 'A', 'R');
  PNAME : ARRAY[1..3] OF STRING[8] = ('Sizes', 'Colours', 'Zoom 4x');
VAR
  T : STRING;
  SaveMode : Integer;
BEGIN
  { status bar always uses CEG text so it is readable in any mode }
  { leading tag = capture file name: CEGTEXT_<tag>.png }
  T := IntStr(Page) + MTAG[Mode] + ' ' + PNAME[Page] + ' [' + MNAME[Mode] + ']';
  {$IFDEF HARDWARE}
  T := T + ' ' + IntStr(Ticks * 55) + 'ms';
  {$ENDIF}
  T := T + '  1-3 C A R D Esc';
  SaveMode := Mode;
  Mode := M_CEG;
  EmitBlank(186, 186, SC_STAT);
  TextLine(187, 13, SC_STAT, TEXT_X0, 10, T);
  Mode := SaveMode;
END;

PROCEDURE Render;
BEGIN
  Ticks := GetTicks;
  case Page of
    1: PageSizes;
    2: PageColours;
    3: PageZoom;
  end;
  Ticks := GetTicks - Ticks;
  StatusBar;
END;

PROCEDURE DumpFrame;
VAR F : FILE;
BEGIN
  Assign(F, 'CEGTEXT.VRM');
  Rewrite(F, 1);
  BlockWrite(F, Frame^, SizeOf(TFrame));
  Close(F);
END;

{ ===============================================================
  Main
  =============================================================== }
BEGIN
  New(Acc);
  New(Frame);
  FillChar(Frame^, SizeOf(TFrame), 0);
  Page := 1;
  Mode := M_CEG;

{$IFDEF HARDWARE}
  SetVideoMode($13);
{$ELSE}
  WindowTitle := 'CEGTEXT  outline text AA  CEG Mode 15  ADV7146';
  GraphDriver := VESA;
  GraphMode   := VESA_320_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('CEGTEXT: VESA $10F init failed');
    Halt;
  end;
{$ENDIF}

  CegEnsurePalInit;
  LoadPalettes;
  SetCegMode(CEG_D + EDP_ON);   { Mode 15, as validated by FRACTAL/RAYDEMO }

  if ParamCount > 0 then
  begin
    { CEGTEXT <page> [C|A|R] [D]  -- for scripted captures }
    Arg := ParamStr(1);
    case Arg[1] of
      '2': Page := 2;
      '3': Page := 3;
    end;
    if ParamCount > 1 then
    begin
      Arg := ParamStr(2);
      case UpCase(Arg[1]) of
        'A': Mode := M_ALIAS;
        'R': Mode := M_RAMP;
      end;
    end;
  end;

  Render;

  { CEGTEXT <page> <mode> D : dump VRAM and quit (FPC/DOS audit) }
  Ch := #0;
  if ParamCount > 2 then
  begin
    DumpFrame;
    Ch := #27;
  end;
  while Ch <> #27 do
  begin
    if KeyPressed then
    begin
      Ch := ReadKey;
      case UpCase(Ch) of
        '1': begin Page := 1; Render; end;
        '2': begin Page := 2; Render; end;
        '3': begin Page := 3; Render; end;
        'C': begin Mode := M_CEG;   Render; end;
        'A': begin Mode := M_ALIAS; Render; end;
        'R': begin Mode := M_RAMP;  Render; end;
        'D': DumpFrame;
      end;
    end;
  end;

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
