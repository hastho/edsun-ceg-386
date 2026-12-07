program CEGTEST;
{ CEG Mode D diagnostic: controlled patterns to isolate blend behavior.
  Build: FPC:  fpc -Mtp -O2 CEGTEST.PAS
         TPC:  tpc CEGTEST.PAS
  Run:   CEGTEST [pattern]
    1 = horizontal ramp (all 175 pairs, 1px each ratio step)
    2 = vertical ramp
    3 = single-color blocks (4x4) at various positions
    4 = pair-boundary test (one long run, one pair)
    5 = diagonal ramp with circle
    6 = solid-ref(top) vs blend-ramp(bottom)
    7 = DAC ladder 0-240 red
    8 = EDP + blend interaction (LIVE-vs-LATCHED, 3 bands)
    Default = all 8 in sequence
}
{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ELSE}
  {$DEFINE HARDWARE}
{$ENDIF}

{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
{$ENDIF}

USES
{$IFDEF FRONTLINUX}
  cthreads, ptccrt, ptcgraph;
{$ELSE}
  Crt, Dos;
{$ENDIF}

{$I CEGMODE.INC}

CONST
  SCR_W = 320;
  SCR_H = 200;
  DRAW_H = 184;

VAR
  Ch : Char;
  Pattern : Integer;
  {$IFDEF FRONTLINUX}
  GraphDriver, GraphMode : Integer;
  {$ENDIF}
  S1 : STRING;
  Opt : Char;
  ErrPos : Integer;

PROCEDURE DrawStatusBar(S : STRING);
{$IFDEF HARDWARE}
VAR
  Reg : Registers;
  FontSeg, FontOfs : Word;
  Ofs : Word;
  CI, Row : Integer;
  Bits, Bit : Integer;
  VX, VY, GOfs : Word;
BEGIN
  for Ofs := Word(SCR_W) * Word(DRAW_H) to Word(SCR_W) * Word(SCR_H) - 1 do
    Mem[$A000 : Ofs] := 0;
  Reg.AX := $1130;  Reg.BX := $0300;  Intr($10, Reg);
  FontSeg := Reg.ES;  FontOfs := Reg.BP;
  { Inline VRamText blit (BIOS 8x8 font) }
  for CI := 1 to Length(S) do
  begin
    GOfs := FontOfs + Ord(S[CI]) * 8;
    for Row := 0 to 7 do
    begin
      Bits := Mem[FontSeg : GOfs + Row];
      VY := DRAW_H + 1 + Row;
      if VY < SCR_H then
      begin
        VX := (CI - 1) * 8;
        for Bit := 7 downto 0 do
        begin
          if (VX < SCR_W) and ((Bits AND (1 SHL Bit)) <> 0) then
            Mem[$A000 : Word(VY * SCR_W + VX)] := 15;
          Inc(VX);
        end;
      end;
    end;
  end;
{$ELSE}
BEGIN
  SetFillStyle(SolidFill, 0);
  Bar(0, DRAW_H, SCR_W - 1, SCR_H - 1);
  SetColor(15);
  OutTextXY(0, DRAW_H + 1, S);
{$ENDIF}
END;

PROCEDURE LoadTestPalette;
{ Load a simple 16-entry ramp: black -> red -> yellow -> white
  into palette entries 16-31 (16 entries, 15 blend steps between) }
VAR
  I : Integer;
  R, G, B : Byte;
BEGIN
  for I := 0 to 15 do
  begin
    if I < 5 then
    begin
      R := I * 51;  G := 0;  B := 0;   { black -> red }
    end
    else if I < 11 then
    begin
      R := 255;  G := (I - 5) * 42;  B := 0;  { red -> yellow }
    end
    else
    begin
      R := 255;  G := 255;  B := (I - 11) * 51;  { yellow -> white }
    end;
    CegSetPalette(16 + I, R, G, B);
  end;
END;

PROCEDURE Pattern1_HorizRamp;
{ Horizontal ramp: solids A@0 + B@1 (the chip's pair = the first
  TWO solids of the scanline -- a throwaway would be eaten as
  solid #1, making the pair (16,16) = black), blends 2-319.
  Bright pair (20,21) = (204,0,0)->(255,0,0) so the ramp is
  visible regardless of monitor/camera brightness. }
VAR
  X, Y : Integer;
  Ratio : Double;
BEGIN
  for Y := 0 to DRAW_H - 1 do
  begin
    { 2-pixel setup: Color A at 0, Color B at 1 }
    CegSetPixel(0, Y, 20);
    CegSetPixel(1, Y, 21);
    CegOldColor := 20;
    CegNewColor := 21;
    { Blend from pixel 2: ratio 0.0 -> 1.0 }
    for X := 2 to SCR_W - 1 do
    begin
      Ratio := (X - 2) / (SCR_W - 3);
      CegBlendPixel(X, Y, Ratio);
    end;
  end;
  DrawStatusBar('P1v6 horiz ramp pair(20,21) bright');
END;

PROCEDURE Pattern2_VertRamp;
{ Vertical ramp: each ROW is a solid color from the 16-entry ramp.
  No blending -- just solids.  Tests palette loading + solid display. }
VAR
  X, Y, I : Integer;
BEGIN
  for I := 0 to 15 do
  begin
    Y := I * (DRAW_H div 16);
    while (Y < (I + 1) * (DRAW_H div 16)) and (Y < DRAW_H) do
    begin
      for X := 0 to SCR_W - 1 do
        CegSetPixel(X, Y, 16 + I);
      Inc(Y);
    end;
  end;
  DrawStatusBar('P2v4 vert ramp 16 solids no blend');
END;

PROCEDURE Pattern3_Blocks;
{ 4x4 single-color blocks at various positions.
  Some isolated (surrounded by black), some adjacent.
  Tests what happens when a single solid pixel is written
  after blends or after other solids. }
VAR
  BX, BY, DX, DY : Integer;
  Col : Byte;
BEGIN
  { Clear to black }
  for BY := 0 to DRAW_H - 1 do
    for BX := 0 to SCR_W - 1 do
      CegSetPixel(BX, BY, 0);

  { Row of 4x4 blocks, spaced 20px apart, colors 16-31 (shifted +1) }
  for Col := 16 to 31 do
  begin
    BX := (Col - 16) * 20 + 1;
    BY := 10;
    for DY := 0 to 3 do
      for DX := 0 to 3 do
        CegSetPixel(BX + DX, BY + DY, Col);
  end;

  { Same but adjacent (no gap) }
  for Col := 16 to 31 do
  begin
    BX := (Col - 16) * 10 + 1;
    BY := 30;
    for DY := 0 to 3 do
      for DX := 0 to 3 do
        CegSetPixel(BX + DX, BY + DY, Col);
  end;

  { 4x4 blocks on a blended background (tests suppression) }
  { First draw a horizontal blend ramp on row 60 (with throwaway at 0) }
  CegSetPixel(0, 60, 16);
  CegSetPixel(1, 60, 16);
  CegSetPixel(1, 60, 17);
  CegOldColor := 16;
  CegNewColor := 17;
  for BX := 2 to SCR_W - 1 do
    CegBlendPixel(BX, 60, (BX - 2) / (SCR_W - 3));
  { Now write 4x4 solid blocks on top of the ramp (shifted +1) }
  for Col := 16 to 31 do
  begin
    BX := (Col - 16) * 20 + 1;
    for DY := 0 to 3 do
      for DX := 0 to 3 do
        CegSetPixel(BX + DX, 60 + DY, Col);
  end;

  { Single pixels (1x1) at row 100 (shifted +1) }
  for Col := 16 to 31 do
    CegSetPixel((Col - 16) * 10 + 1, 100, Col);

  DrawStatusBar('P3v4 blocks spaced-adjacent-onblend-single');
END;

PROCEDURE Pattern4_PairBoundary;
{ One long horizontal blend run using pair (20, 21).
  Throwaway at 0, setup at 1, blends 2-159.  Then a SINGLE solid
  pixel of color 24 at position 160, followed by setup at 161
  and blends of pair (24, 25) from 162 onwards.
  Tests what the chip does at the single-solid interruption. }
VAR
  X, Y : Integer;
BEGIN
  for Y := 0 to DRAW_H - 1 do
  begin
    { Throwaway at pixel 0 }
    CegSetPixel(0, Y, 20);

    { First half: setup pair (20,21) at pixel 1 }
    CegSetPixel(1, Y, 20);
    CegSetPixel(1, Y, 21);
    CegOldColor := 20;
    CegNewColor := 21;
    for X := 2 to 159 do
      CegBlendPixel(X, Y, (X - 2) / 319);

    { Single solid at 160 }
    CegSetPixel(160, Y, 24);

    { Second half: setup pair (24,25) at pixel 161 }
    CegSetPixel(161, Y, 24);
    CegSetPixel(161, Y, 25);
    CegOldColor := 24;
    CegNewColor := 25;
    for X := 162 to SCR_W - 1 do
      CegBlendPixel(X, Y, (X - 162) / (SCR_W - 162));
  end;
  DrawStatusBar('P4v4 pair-boundary blend-21 solid24 blend-25');
END;

PROCEDURE Pattern5_DiagRamp;
{ Diagonal ramp with a solid-color circle in the centre.
  Uses run-based encoding: blends before/after the circle, with
  proper 2-pixel setup at each run boundary. }
VAR
  X, Y : Integer;
  Ratio : Double;
  RowOff : Double;
  DX, DY : Integer;
  Cx, Cy : Integer;
  XLeft, XRight : Integer;
  Tmp : Integer;
BEGIN
  Cx := SCR_W div 2;   { 160 }
  Cy := DRAW_H div 2;  { 92 }
  for Y := 0 to DRAW_H - 1 do
  begin
    RowOff := Y / (DRAW_H - 1) * 0.5;
    { Throwaway at pixel 0 (scanline-start suppression) }
    CegSetPixel(0, Y, 16);

    { Compute circle intersection with this scanline }
    DY := Y - Cy;
    Tmp := 900 - DY * DY;  { r^2 - dy^2 }
    if Tmp > 0 then
    begin
      XLeft := Cx - Round(Sqrt(Tmp));
      XRight := Cx + Round(Sqrt(Tmp));
      if XLeft < 1 then XLeft := 1;
      if XRight > SCR_W - 1 then XRight := SCR_W - 1;
    end
    else
    begin
      XLeft := -1;  { no intersection }
      XRight := -1;
    end;

    if XLeft < 0 then
    begin
      { No circle on this row: one long blend run }
      CegSetPixel(1, Y, 16);
      CegSetPixel(2, Y, 17);
      CegOldColor := 16;
      CegNewColor := 17;
      for X := 3 to SCR_W - 1 do
      begin
        Ratio := (X - 3) / (SCR_W - 4) + RowOff;
        if Ratio > 1.0 then Ratio := 1.0;
        CegBlendPixel(X, Y, Ratio);
      end;
    end
    else
    begin
      { Segment 1: blend from 1 to XLeft-1 }
      if XLeft > 3 then
      begin
        CegSetPixel(1, Y, 16);
        CegSetPixel(2, Y, 17);
        CegOldColor := 16;
        CegNewColor := 17;
        for X := 3 to XLeft - 1 do
        begin
          Ratio := (X - 3) / (SCR_W - 4) + RowOff;
          if Ratio > 1.0 then Ratio := 1.0;
          CegBlendPixel(X, Y, Ratio);
        end;
      end
      else
        CegSetPixel(1, Y, 16);  { minimal fill }

      { Segment 2: solid circle pixels }
      for X := XLeft to XRight do
        CegSetPixel(X, Y, 31);

      { Segment 3: re-establish pair and blend from XRight+3 }
      if XRight + 3 < SCR_W then
      begin
        CegSetPixel(XRight + 1, Y, 16);
        CegSetPixel(XRight + 2, Y, 17);
        CegOldColor := 16;
        CegNewColor := 17;
        for X := XRight + 3 to SCR_W - 1 do
        begin
          Ratio := (X - 3) / (SCR_W - 4) + RowOff;
          if Ratio > 1.0 then Ratio := 1.0;
          CegBlendPixel(X, Y, Ratio);
        end;
      end;
    end;
  end;
  DrawStatusBar('P5v4 diag ramp circle 2px setup');
END;

PROCEDURE Pattern6_RefVsBlend;
{ THE decisive test: top half = 16 SOLID bands (entries 16-31,
  11 rows each) as the exact colour reference.
  Bottom half = encoder-style blend ramp over the WHOLE 16-entry
  ramp (run-based, same structure as CEGRASTR's CegEncodeRow).
  Any place where the blend output differs from the solid
  reference directly above reveals the chip's true blend
  semantics: direction, clamping, suppression artifacts. }
VAR
  X, Y, I, PX : Integer;
  Lo      : Integer;
  Frac    : Double;
  PosF    : Double;
  LowIdx  : ARRAY[0..SCR_W - 1] OF Integer;
  Fracs   : ARRAY[0..SCR_W - 1] OF Double;
BEGIN
  { Top half: 16 solid reference bands }
  for I := 0 to 15 do
    for Y := I * 11 to I * 11 + 10 do
      for X := 0 to SCR_W - 1 do
        CegSetPixel(X, Y, 16 + I);

  { Bottom half: proper run-based blend ramp (rows 176..183) }
  for Y := 176 to DRAW_H - 1 do
  begin
    { Pass 1: per-pixel palette position 0..15 }
    for X := 0 to SCR_W - 1 do
    begin
      PosF := X / (SCR_W - 1) * 15.0;
      if PosF > 14.999 then PosF := 14.999;
      LowIdx[X] := Trunc(PosF);
      Fracs[X] := PosF - LowIdx[X];
    end;
    { Pass 2: run-based encode like the real encoder }
    PX := 0;
    while PX < SCR_W do
    begin
      Lo := LowIdx[PX];
      X := PX;
      while (X + 1 < SCR_W) and (LowIdx[X + 1] = Lo) do
        Inc(X);
      { Run [PX..X], all Lo }
      CegSetPixel(PX, Y, 16 + Lo);
      if X > PX then
        CegSetPixel(PX + 1, Y, 16 + Lo + 1);
      CegOldColor := 16 + Lo;
      CegNewColor := 16 + Lo + 1;
      if X > PX + 1 then
        for I := PX + 2 to X do
          CegBlendPixel(I, Y, Fracs[I]);
      PX := X + 1;
    end;
  end;
  DrawStatusBar('P6v5 solid-ref(top) vs blend-ramp(bottom)');
END;

PROCEDURE Pattern7_DacLadder;
{ 6-bit DAC calibration: 16 solid bands with 8-bit values
  0, 16, 32, ..., 240 on the RED channel only (G=B=0).
  Expected 6-bit DAC values: 0, 4, 8, ..., 60.
  Measure the displayed 8-bit values -> reveals the actual
  SHR-2 / DAC / display behaviour end-to-end. }
VAR
  I, X, Y : Integer;
BEGIN
  for I := 0 to 15 do
    for Y := I * 11 to I * 11 + 10 do
      for X := 0 to SCR_W - 1 do
        CegSetPalette(16 + I, I * 16, 0, 0);
  for I := 0 to 15 do
    for Y := I * 11 to I * 11 + 10 do
      for X := 0 to SCR_W - 1 do
        CegSetPixel(X, Y, 16 + I);
  DrawStatusBar('P7v4 DAC ladder 0-240 red 16 bands');
END;

PROCEDURE Pattern8_EdpBlend;
{ Clean v2-encoder test: every row uses the SAME scheme (anchor 16 +
  per-run EDP reload + B-solid + blends), so there is no cross-row
  CLUT pollution.  Draws the 16-band ramp (same structure as P6's
  bottom half) so the result can be compared directly against P6's
  top half (the solid reference).

  v2 encoder per row:
    x=0       : solid 16            (anchor: chip latches A = entry 16)
    per run   : EDP reload entry 16 -> RGB(16+Lo)  [5 pixels: 191,R,G,B,16]
                solid 16+Lo+1        (chip latches B = entry 16+Lo+1)
                blends with ratio = frac  (mix reloaded-A, B)

  If the chip reads the CLUT live (LIVE hypothesis), each run's
  blends mix (RGB(16+Lo), RGB(16+Lo+1)) = the desired adjacent pair.
  The display should show 16 smooth bands matching P6-top.

  No mode switch at the end (stays in Mode 15 until the main program
  exits via SetCegMode(NO_CEG)), so the display remains stable for
  capture. }
CONST
  EDP_ESC = 191;
VAR
  X, Y, PX, Lo : Integer;
  R6, G6, B6 : Byte;
  PosF   : Double;
  LowIdx : ARRAY[0..SCR_W - 1] OF Integer;
  Fracs  : ARRAY[0..SCR_W - 1] OF Double;
  RunStart, RunEnd : Integer;
BEGIN
  SetCegMode(CEG_D + EDP_ON);   { Mode 15: Advanced-8 + DPL }

  for Y := 0 to DRAW_H - 1 do
  begin
    { Pass 1: per-pixel palette position 0..15 (same as P6) }
    for X := 0 to SCR_W - 1 do
    begin
      PosF := X / (SCR_W - 1) * 15.0;
      if PosF > 14.999 then PosF := 14.999;
      LowIdx[X] := Trunc(PosF);
      Fracs[X] := PosF - LowIdx[X];
    end;

    { Pass 2: v2-encode the row }
    { Anchor: solid 16 at x=0 -- chip latches A = entry 16 }
    CegSetPixel(0, Y, 16);

    PX := 1;  { skip anchor; first run starts at x=1 }
    while PX < SCR_W do
    begin
      Lo := LowIdx[PX];
      RunStart := PX;
      while (PX + 1 < SCR_W) and (LowIdx[PX + 1] = Lo) do
        Inc(PX);
      RunEnd := PX;

      { Need at least 7px (5 EDP + 1 B-solid + 1 blend) for a run }
      if (RunEnd - RunStart >= 6) and (Lo < 15) then
      begin
        { EDP reload entry 16 -> RGB(16+Lo) (6-bit DAC values).
          LoadTestPalette formula: I<5: (I*51,0,0);
          I<11: (255,(I-5)*42,0); else: (255,255,(I-11)*51).
          6-bit = 8-bit shr 2. }
        if Lo < 5 then
        begin
          R6 := (Lo * 51) shr 2;  G6 := 0;  B6 := 0;
        end
        else if Lo < 11 then
        begin
          R6 := 63;  G6 := ((Lo - 5) * 42) shr 2;  B6 := 0;
        end
        else
        begin
          R6 := 63;  G6 := 63;  B6 := ((Lo - 11) * 51) shr 2;
        end;
        CegSetPixel(RunStart, Y, EDP_ESC);
        CegSetPixel(RunStart + 1, Y, R6);
        CegSetPixel(RunStart + 2, Y, G6);
        CegSetPixel(RunStart + 3, Y, B6);
        CegSetPixel(RunStart + 4, Y, 16);
        { B-solid: chip latches B = entry 16+Lo+1 }
        CegSetPixel(RunStart + 5, Y, 16 + Lo + 1);
        CegOldColor := 16;
        CegNewColor := 16 + Lo + 1;
        for X := RunStart + 6 to RunEnd do
          if X < SCR_W then
            CegBlendPixel(X, Y, Fracs[X]);
      end
      else
      begin
        { Short run: write solids }
        for X := RunStart to RunEnd do
          CegSetPixel(X, Y, 16 + LowIdx[X]);
      end;
      PX := RunEnd + 1;
    end;
  end;

  DrawStatusBar('P8v2 v2-encoder 16-band ramp (cmp P6-top)');
END;

{ ------------------------------------------------------------------
   Shared v2 encoder with anchor fix.
   Fills G_LowIdx/G_Fracs, then V2EncodeRow emits the EDP sequence.
   First run: [EDP 5px] [anchor 16] [B-solid 16+Lo+1] [blends]  (7px oh)
   Later runs: [EDP 5px] [B-solid 16+Lo+1] [blends]              (6px oh)
   ------------------------------------------------------------------ }
VAR
  G_LowIdx : ARRAY[0..SCR_W - 1] OF Integer;
  G_Fracs  : ARRAY[0..SCR_W - 1] OF Double;

PROCEDURE V2EncodeRow(Y : Integer);
CONST
  EDP_ESC = 191;
VAR
  X, PX, Lo, RunStart, RunEnd : Integer;
  R6, G6, B6 : Byte;
  FirstRun : Boolean;
BEGIN
  FirstRun := True;
  PX := 0;
  while PX < SCR_W do
  begin
    Lo := G_LowIdx[PX];
    RunStart := PX;
    while (PX + 1 < SCR_W) and (G_LowIdx[PX + 1] = Lo) do Inc(PX);
    RunEnd := PX;

    if (RunEnd - RunStart >= 7) and (Lo < 15) then
    begin
      { 6-bit DAC for entry 16+Lo (LoadTestPalette formula) }
      if Lo < 5 then
      begin R6 := (Lo * 51) shr 2;  G6 := 0;  B6 := 0; end
      else if Lo < 11 then
      begin R6 := 63;  G6 := ((Lo - 5) * 42) shr 2;  B6 := 0; end
      else
      begin R6 := 63;  G6 := 63;  B6 := ((Lo - 11) * 51) shr 2; end;

      { EDP reload entry 16 -> RGB(16+Lo) }
      CegSetPixel(RunStart,     Y, EDP_ESC);
      CegSetPixel(RunStart + 1, Y, R6);
      CegSetPixel(RunStart + 2, Y, G6);
      CegSetPixel(RunStart + 3, Y, B6);
      CegSetPixel(RunStart + 4, Y, 16);

      if FirstRun then
      begin
        { Anchor: solid 16 (chip latches A = entry 16, now reloaded) }
        CegSetPixel(RunStart + 5, Y, 16);
        { B-solid: chip latches B = entry 16+Lo+1 }
        CegSetPixel(RunStart + 6, Y, 16 + Lo + 1);
        CegOldColor := 16;
        CegNewColor := 16 + Lo + 1;
        for X := RunStart + 7 to RunEnd do
          if X < SCR_W then
            CegBlendPixel(X, Y, G_Fracs[X]);
        FirstRun := False;
      end
      else
      begin
        { B-solid: chip updates B = entry 16+Lo+1 }
        CegSetPixel(RunStart + 5, Y, 16 + Lo + 1);
        CegOldColor := 16;
        CegNewColor := 16 + Lo + 1;
        for X := RunStart + 6 to RunEnd do
          if X < SCR_W then
            CegBlendPixel(X, Y, G_Fracs[X]);
      end;
    end
    else
    begin
      { Short run (< 7px): write solids }
      for X := RunStart to RunEnd do
        CegSetPixel(X, Y, 16 + G_LowIdx[X]);
    end;
    PX := RunEnd + 1;
  end;
END;

PROCEDURE Pattern9_LongRuns;
{ 4 runs x 80px (best case: minimal banding, ~7.5% overhead).
   Each run covers one palette segment with 73-74 blend pixels.
   Simulates RAYDEMO sky (one long run per row). }
VAR
  X, Y, I : Integer;
  Lo : Integer;
  PosF : Double;
BEGIN
  SetCegMode(CEG_D + EDP_ON);
  for Y := 0 to DRAW_H - 1 do
  begin
    for X := 0 to SCR_W - 1 do
    begin
      { 4 bands of 80px: Lo = 0, 5, 10, 14 }
      I := X div 80;
      Lo := I * 5;
      if Lo > 14 then Lo := 14;
      G_LowIdx[X] := Lo;
      PosF := Lo + (X - I * 80) / 79.0;
      if PosF > 14.999 then PosF := 14.999;
      G_LowIdx[X] := Trunc(PosF);
      if G_LowIdx[X] > 14 then G_LowIdx[X] := 14;
      G_Fracs[X] := PosF - G_LowIdx[X];
    end;
    V2EncodeRow(Y);
  end;
  DrawStatusBar('P9 4x80px long runs (best case)');
END;

PROCEDURE Pattern10_ShortRuns;
{ 20 runs x 16px (realistic FRACTAL: moderate banding, ~37% overhead).
   Each run = 5 EDP + 1 B-solid + 10 blends.  Tests the banding level
   a smooth FRACTAL area would show with the v2 encoder. }
VAR
  X, Y : Integer;
  PosF : Double;
BEGIN
  SetCegMode(CEG_D + EDP_ON);
  for Y := 0 to DRAW_H - 1 do
  begin
    for X := 0 to SCR_W - 1 do
    begin
      PosF := X / (SCR_W - 1) * 15.0;
      if PosF > 14.999 then PosF := 14.999;
      { Quantize to 16px runs: floor to run boundary, then Lo = band }
      G_LowIdx[X] := Trunc(PosF);
      G_Fracs[X] := PosF - G_LowIdx[X];
    end;
    V2EncodeRow(Y);
  end;
  DrawStatusBar('P10 20x16px runs (FRACTAL-like)');
END;

PROCEDURE Pattern11_RefVsV2;
{ A/B comparison: top half = 16 solid reference bands (same as P6-top),
   bottom half = v2 encoder 16-band ramp with anchor fix.
   Direct visual comparison of color accuracy. }
VAR
  X, Y, I : Integer;
  PosF : Double;
BEGIN
  SetCegMode(CEG_D + EDP_ON);

  { Top half: 16 solid reference bands (rows 0..91) }
  for I := 0 to 15 do
    for Y := I * 6 to I * 6 + 5 do
      if Y < 92 then
        for X := 0 to SCR_W - 1 do
          CegSetPixel(X, Y, 16 + I);

  { Bottom half: v2 encoder 16-band ramp (rows 92..183) }
  for Y := 92 to DRAW_H - 1 do
  begin
    for X := 0 to SCR_W - 1 do
    begin
      PosF := X / (SCR_W - 1) * 15.0;
      if PosF > 14.999 then PosF := 14.999;
      G_LowIdx[X] := Trunc(PosF);
      G_Fracs[X] := PosF - G_LowIdx[X];
    end;
    V2EncodeRow(Y);
  end;

  DrawStatusBar('P11 top=solid-ref bottom=v2-ramp (A/B cmp)');
END;

BEGIN
  Pattern := 0;
  if ParamCount >= 1 then
  begin
    S1 := ParamStr(1);
    Val(S1, Pattern, ErrPos);
    if (ErrPos <> 0) or (Pattern < 1) or (Pattern > 11) then
      Pattern := 0;
  end;

{$IFDEF HARDWARE}
  SetVideoMode($13);
{$ELSE}
  GraphDriver := VESA;
  GraphMode := $10F;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then Halt;
{$ENDIF}

  LoadTestPalette;
  SetCegMode(CEG_D + REP_ON);

  if Pattern = 0 then
  begin
    { Run all in sequence, wait for keypress between each }
    Pattern1_HorizRamp;  Ch := ReadKey;
    Pattern2_VertRamp;   Ch := ReadKey;
    Pattern3_Blocks;     Ch := ReadKey;
    Pattern4_PairBoundary; Ch := ReadKey;
    Pattern5_DiagRamp;   Ch := ReadKey;
    Pattern6_RefVsBlend; Ch := ReadKey;
    Pattern7_DacLadder; Ch := ReadKey;
    Pattern8_EdpBlend;  Ch := ReadKey;
    Pattern9_LongRuns;  Ch := ReadKey;
    Pattern10_ShortRuns; Ch := ReadKey;
    Pattern11_RefVsV2;  Ch := ReadKey;
  end
  else
  begin
    case Pattern of
      1: Pattern1_HorizRamp;
      2: Pattern2_VertRamp;
      3: Pattern3_Blocks;
      4: Pattern4_PairBoundary;
      5: Pattern5_DiagRamp;
      6: Pattern6_RefVsBlend;
      7: Pattern7_DacLadder;
      8: Pattern8_EdpBlend;
      9: Pattern9_LongRuns;
      10: Pattern10_ShortRuns;
      11: Pattern11_RefVsV2;
    end;
    Ch := ReadKey;
  end;

  SetCegMode(NO_CEG);
{$IFDEF HARDWARE}
  SetVideoMode($03);
{$ELSE}
  CloseGraph;
{$ENDIF}
END.
