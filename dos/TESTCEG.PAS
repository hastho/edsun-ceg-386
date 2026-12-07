{===================================================================
  TESTCEG.PAS - CEG Mode D emulation validator (FPC preview only)

  Purpose: isolate the CEGMODE.INC true-colour rasterizer and verify
  it renders Mode D blend codes correctly.  Runs in ptcgraph's 32bpp
  VESA mode (320x200, DirectColor) so the emulation can emit more
  than 256 distinct shades -- mirroring what the ADV7146 DAC does on
  hardware.

  Two bands side by side, same source gradient (dark-blue -> warm-white):
    Band A (top):    plain solids via CegSetPixel (NO_CEG)   [baseline]
    Band B (bottom): CegHLine under SetCegMode(CEG_D + REP)  [emulated blend]

  If the rasterizer works, Band B shows the same smooth gradient as
  Band A (interpolated shades between the 175 palette entries, i.e.
  potentially MORE distinct colours than the 175-entry baseline).

  Build:  fpc -O2 -Sg -Mtp TESTCEG.PAS
===================================================================}

PROGRAM TESTCEG;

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
  Graph;
  {$ENDIF}

{$I CEGMODE.INC}

CONST
  SCR_W      = 320;
  SCR_H      = 200;
  BAND_H     = 92;
  STAT_Y0    = 2 * BAND_H;          { 184 }
  RAMP_N     = 175;
  FIRST_RAMP = 16;
  LAST_RAMP  = FIRST_RAMP + RAMP_N - 1;   { 190 }
  M320X200X16M = $10F;              { ptcgraph VESA 320x200x32bpp mode }

{ Load a simple dark-blue -> warm-white ramp into palette 16..190.
  Uses CegSetPalette so the emulation's virtual CLUT is populated
  (SetRGBPalette is a no-op in 32bpp DirectColor modes). }
PROCEDURE LoadTestPalette;
VAR
  I : Integer;
  T : Double;
  R, G, B : Byte;
BEGIN
  for I := 0 to RAMP_N - 1 do
  begin
    T := I / (RAMP_N - 1);
    R := Round(  0 + T * 255);
    G := Round( 10 + T * 235);
    B := Round( 90 + T * 120);
    CegSetPalette(FIRST_RAMP + I, R, G, B);
  end;
END;

VAR
  GD, GM : SmallInt;
  X, Y   : Integer;
  Col    : Byte;

BEGIN
  WriteLn('TESTCEG: opening 320x200x32bpp (VESA $10F)');
  GD := VESA;
  GM := M320X200X16M;
  InitGraph(GD, GM, '');
  if GraphResult <> grOK then
  begin
    WriteLn('TESTCEG: InitGraph failed');
    Halt;
  end;
  WriteLn('TESTCEG: init OK  MaxX=', GetMaxX, ' MaxY=', GetMaxY,
          ' MaxColor=', GetMaxColor);
  LoadTestPalette;

  { Band A: plain 175-entry ramp via CegSetPixel (NO_CEG solids).
    Establishes the baseline: exactly the 175 palette colours. }
  SetCegMode(NO_CEG);
  for Y := 0 to BAND_H - 1 do
    for X := 0 to SCR_W - 1 do
    begin
      Col := FIRST_RAMP + (X * (RAMP_N - 1)) div (SCR_W - 1);
      CegSetPixel(X, Y, Col);
    end;
  WriteLn('TESTCEG: band A drawn (NO_CEG solids)');

  { Band B: same gradient via CEG Mode D emulated blend path.
    CegHLine writes [old][new(suppressed)] then mix codes; the
    emulation computes each mix as (B*Mix + A*(31-Mix) + 16)/31 and
    emits a true-colour pixel.  Expect a smooth interpolated gradient. }
  SetCegMode(CEG_D + REP_ON);
  for Y := BAND_H to 2 * BAND_H - 1 do
    CegHLine(0, SCR_W - 1, Y, FIRST_RAMP, LAST_RAMP);
  SetCegMode(NO_CEG);
  WriteLn('TESTCEG: band B drawn (Mode D emulated blend)');

  { Status strip -- true-colour text (32bpp: SetColor takes 0xRRGGBB) }
  SetColor($FFFFFF);
  OutTextXY(4, STAT_Y0 + 4, 'top=NO_CEG solids  bot=Mode D emulated');
  SetColor($808080);
  OutTextXY(4, STAT_Y0 + 12, 'if band B matches A, rasterizer OK');

  WriteLn('TESTCEG: holding 8s for capture');
  Delay(8000);
  CloseGraph;
  WriteLn('TESTCEG: done');
END.
