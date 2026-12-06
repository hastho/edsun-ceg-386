program DFLTPAL;
{$IFDEF FPC} {$DEFINE FRONTLINUX} {$ELSE} {$DEFINE HARDWARE} {$ENDIF}
{$IFDEF HARDWARE}
uses Dos;
{$ENDIF}
var
  {$IFDEF HARDWARE}
  Reg : Registers;
  TH, TM, TS, THS : Word;
  T0, T1 : LongInt;
  {$ENDIF}
  i : Integer;
BEGIN
{$IFDEF HARDWARE}
  Reg.AH := 0;  Reg.AL := $13;  Intr($10, Reg);
  Reg.AH := $0C;  Reg.BH := 0;
  for i := 0 to 255 do
  begin
    Reg.CX := (i mod 32) * 10;
    Reg.DX := (i div 32) * 8 + 32;
    Reg.AL := i;
    Intr($10, Reg);
  end;
  { stay alive 20 seconds (BIOS tick clock) }
  GetTime(TH, TM, TS, THS);
  T0 := (LongInt(TH) * 3600 + TM * 60 + TS) * 100 + THS;
  repeat
    GetTime(TH, TM, TS, THS);
    T1 := (LongInt(TH) * 3600 + TM * 60 + TS) * 100 + THS;
    if T1 < T0 then T1 := T1 + 8640000;
  until T1 - T0 >= 2000;
  Reg.AH := 0;  Reg.AL := 3;  Intr($10, Reg);
{$ENDIF}
END.
