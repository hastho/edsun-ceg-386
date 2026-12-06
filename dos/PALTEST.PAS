program PALTEST;
{$IFDEF FPC} {$DEFINE FRONTLINUX} {$ELSE} {$DEFINE HARDWARE} {$ENDIF}
{$IFDEF HARDWARE}
uses Dos;
{$I CEGMODE.INC}
var
  Reg : Registers;
  y, x : Integer;
  TH, TM, TS, THS : Word;
  T0, T1 : LongInt;
{$ENDIF}
BEGIN
{$IFDEF HARDWARE}
  SetVideoMode($13);
  { Load 4 known primaries via the CegSetPalette fix path }
  CegSetPalette(16, 255, 0, 0);     { red   -> 6-bit (63,0,0)  -> expect (255,0,0) }
  CegSetPalette(17, 0, 255, 0);     { green -> 6-bit (0,63,0)  -> expect (0,255,0) }
  CegSetPalette(18, 0, 0, 255);     { blue  -> 6-bit (0,0,63)  -> expect (0,0,255) }
  CegSetPalette(19, 255, 255, 255); { white -> 6-bit (63,63,63) -> expect (255,255,255) }
  { Fill 4 bands: rows 0-49=16(red), 50-99=17(green), 100-149=18(blue), 150-199=19(white) }
  for y := 0 to 199 do
    for x := 0 to 319 do
      Mem[$A000 : y * 320 + x] := 16 + y div 50;
  { Wait 20 seconds }
  GetTime(TH, TM, TS, THS);
  T0 := (LongInt(TH) * 3600 + TM * 60 + TS) * 100 + THS;
  repeat
    GetTime(TH, TM, TS, THS);
    T1 := (LongInt(TH) * 3600 + TM * 60 + TS) * 100 + THS;
    if T1 < T0 then T1 := T1 + 8640000;
  until T1 - T0 >= 2000;
  SetVideoMode(3);
{$ENDIF}
END.
