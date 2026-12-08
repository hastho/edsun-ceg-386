{===================================================================
  HELISND.INC -- sound for HELICEG (phase 4)

  Music: the Sound Blaster's YM3812 (the AdLib chip, ports 388h/389h)
  plays a register stream made by MKOPL.PY from a VGM tune.  The
  700 Hz game timer calls MusicTick: it waits the given number of
  ticks, then writes the next registers.  The tune needs no CPU time
  in between, the chip makes the sound on its own.

  Effects: heli-rescue's effects (shot, bomb, explosion, hit, pickup,
  victory jingle), computed once at start from the same formulas
  (square waves, noise, sine sweeps) as 8-bit samples at 11025 Hz.
  The Sound Blaster plays one at a time by DMA from memory; a more
  important effect cuts a less important one.  Port, IRQ and DMA
  channel come from the BLASTER variable (e.g. A220 I7 D1).

  The preview (FRONTLINUX) has no sound; arg M there logs the music
  writes for a check against MKOPL.PY --log.
 ===================================================================}

CONST
  OPL_ADDR = $388;
  MUS_MAX  = 65000;
  SFX_RATE = 11025;
  SFX_SHOOT = 0;  SFX_BOMB = 1;  SFX_EXPL = 2;  SFX_PICK = 3;
  SFX_HIT = 4;  SFX_WIN = 5;  N_SFX = 6;
  SFX_PRIO : ARRAY[0..N_SFX - 1] OF Byte = (1, 2, 4, 3, 4, 5);
  SFX_MS   : ARRAY[0..N_SFX - 1] OF Integer = (40, 200, 200, 120, 150, 400);
  SFX_SZ   = 13000;
  { at most this many register writes per timer tick (about 40 us
    each): a long burst would hold up the retrace work of the frame,
    which then shows as streaks at the left edge.  The rest follows
    in the next ticks; the waits after it are shortened by as much,
    so the tempo stays exact. }
  MUS_BURST = 6;

TYPE
  TMus = ARRAY[0..MUS_MAX - 1] OF Byte;
  PMus = ^TMus;
  TSfxBuf = ARRAY[0..SFX_SZ - 1] OF Byte;

VAR
  { music: two tunes, the one playing, its position and wait }
  Tune     : ARRAY[1..2] OF PMus;
  TuneLen, TuneLoop : ARRAY[1..2] OF Word;
  NTunes   : Integer;
  MusOn    : Boolean;
  MusCur   : PMus;
  MusPos, MusWait, MusLoop, MusLate : Word;
  HasOpl, MusicWanted : Boolean;
  { effects }
  HasSb    : Boolean;
  SbBase, SbIrq, SbDma : Word;
  SfxBuf   : ^TSfxBuf;
  SfxOfs, SfxLen : ARRAY[0..N_SFX - 1] OF Word;
  SfxPhys  : LongInt;                   { physical address of SfxBuf }
  SfxBusy  : Boolean;
  SfxEnd   : LongInt;                   { timer tick when the effect ends }
  SbFrom   : STRING[20];                { where the settings came from }
  SfxNow   : Integer;
  OldSbVec, OldExitS : Pointer;
  SoundOn  : Boolean;
  NMusW, NSfx, NSbIrq : LongInt;          { counters for the reports }
  NoiseS   : LongInt;
  {$IFDEF FRONTLINUX}
  MusLog   : Text;
  LogTick  : LongInt;
  {$ENDIF}

{ --- the YM3812 --- }
PROCEDURE OplOut(R, V : Byte);
{ the chip needs 3.3 us after the register number and 23 us after the
  value; reading the status port takes about 1 us on the ISA bus }
VAR I : Integer;
  D : Byte;
BEGIN
  {$IFDEF HARDWARE}
  Port[OPL_ADDR] := R;
  for I := 1 to 6 do D := Port[OPL_ADDR];
  Port[OPL_ADDR + 1] := V;
  for I := 1 to 35 do D := Port[OPL_ADDR];
  {$ELSE}
  if MusOn then WriteLn(MusLog, LogTick, ' ', R, ' ', V);
  {$ENDIF}
END;

FUNCTION OplDetect : Boolean;
{ the AdLib test: start timer 1, its overflow flag must come up }
VAR A, B : Byte;
  I : Integer;
BEGIN
  {$IFDEF HARDWARE}
  OplOut($04, $60);
  OplOut($04, $80);
  A := Port[OPL_ADDR];
  OplOut($02, $FF);
  OplOut($04, $21);
  for I := 1 to 200 do B := Port[OPL_ADDR];      { > 80 us }
  B := Port[OPL_ADDR];
  OplOut($04, $60);
  OplOut($04, $80);
  OplDetect := ((A AND $E0) = 0) and ((B AND $E0) = $C0);
  {$ELSE}
  OplDetect := False;
  {$ENDIF}
END;

PROCEDURE OplSilence;
VAR R : Integer;
BEGIN
  for R := $01 to $F5 do OplOut(R, 0);
END;

PROCEDURE MusicTick;
{ called by the timer interrupt 700 times a second }
VAR R, V : Byte;
  W : Integer;
  Go : Boolean;
BEGIN
  if not MusOn then Exit;
  if MusWait > 0 then
  begin
    Dec(MusWait);
    Exit;
  end;
  W := 0;
  Go := True;
  while Go do
  begin
    R := MusCur^[MusPos];
    V := MusCur^[MusPos + 1];
    if R <> 0 then
    begin
      if W = MUS_BURST then
      begin
        Inc(MusLate);                    { the rest in the next tick }
        Go := False;
      end
      else
      begin
        OplOut(R, V);
        Inc(NMusW);
        Inc(W);
        Inc(MusPos, 2);
      end;
    end
    else
    begin
      Inc(MusPos, 2);
      if V = 0 then MusPos := MusLoop    { end of the tune }
      else if V > MusLate then
      begin
        MusWait := V - 1 - MusLate;      { this tick counts as one }
        MusLate := 0;
        Go := False;
      end
      else MusLate := MusLate - V;       { already late: go on }
    end;
  end;
END;

PROCEDURE LoadTune(N : Integer; Name : STRING);
VAR F : FILE;
  H : ARRAY[0..15] OF Byte;
  Got : Word;
BEGIN
  Assign(F, Name);
  {$I-} Reset(F, 1); {$I+}
  if IOResult <> 0 then Exit;
  BlockRead(F, H, 16, Got);
  if (Got = 16) and (H[0] = Ord('O')) and (H[3] = Ord('2')) then
  begin
    TuneLen[N] := H[4] + 256 * Word(H[5]);
    TuneLoop[N] := H[6] + 256 * Word(H[7]);
    GetMem(Tune[N], TuneLen[N]);
    BlockRead(F, Tune[N]^, TuneLen[N], Got);
    if Got = TuneLen[N] then NTunes := N
    else FreeMem(Tune[N], TuneLen[N]);
  end;
  Close(F);
END;

PROCEDURE MusicStop;
BEGIN
  {$IFDEF HARDWARE} asm cli end; {$ENDIF}
  MusOn := False;
  {$IFDEF HARDWARE} asm sti end; {$ENDIF}
  if HasOpl then OplSilence;
END;

PROCEDURE MusicStart(N : Integer);
{ tune N from the start, looping; tune 2 falls back to tune 1 }
BEGIN
  MusicStop;
  if N > NTunes then N := 1;
  if not (HasOpl and MusicWanted and SoundOn) or (N > NTunes) then Exit;
  {$IFDEF HARDWARE} asm cli end; {$ENDIF}
  MusCur := Tune[N];
  MusPos := 0;  MusWait := 0;  MusLate := 0;  MusLoop := TuneLoop[N];
  MusOn := True;
  {$IFDEF HARDWARE} asm sti end; {$ENDIF}
END;

{ --- the Sound Blaster DSP --- }
{$IFDEF HARDWARE}
{$F+}
PROCEDURE DspOut(V : Byte);
VAR T : Integer;
BEGIN
  T := 0;
  while ((Port[SbBase + $C] AND $80) <> 0) and (T < 10000) do Inc(T);
  Port[SbBase + $C] := V;
END;

FUNCTION DspReset : Boolean;
VAR T : Integer;
  D : Byte;
BEGIN
  Port[SbBase + 6] := 1;
  for T := 1 to 10 do D := Port[SbBase + 6];      { > 3 us }
  Port[SbBase + 6] := 0;
  T := 0;
  while ((Port[SbBase + $E] AND $80) = 0) and (T < 10000) do Inc(T);
  DspReset := Port[SbBase + $A] = $AA;
END;

PROCEDURE SbInt; INTERRUPT;
{ end of an effect: acknowledge the DSP and the interrupt controller }
VAR D : Byte;
BEGIN
  D := Port[SbBase + $E];
  SfxBusy := False;
  Inc(NSbIrq);
  if SbIrq >= 8 then Port[$A0] := $20;
  Port[$20] := $20;
END;

{ --- finding the IRQ line: DSP command F2h raises an interrupt; a
  small handler on each candidate line notes which one arrives --- }
VAR
  IrqSeen : Integer;

PROCEDURE Irq2;  INTERRUPT; BEGIN IrqSeen := 2;  Port[$A0] := $20; Port[$20] := $20; END;
PROCEDURE Irq3;  INTERRUPT; BEGIN IrqSeen := 3;  Port[$20] := $20; END;
PROCEDURE Irq5;  INTERRUPT; BEGIN IrqSeen := 5;  Port[$20] := $20; END;
PROCEDURE Irq7;  INTERRUPT; BEGIN IrqSeen := 7;  Port[$20] := $20; END;
PROCEDURE Irq10; INTERRUPT; BEGIN IrqSeen := 10; Port[$A0] := $20; Port[$20] := $20; END;

FUNCTION FindIrq : Integer;
{ -1 when no line answers.  On the AT, the card's IRQ 2 arrives as
  IRQ 9 (cascade) }
CONST
  VEC : ARRAY[0..4] OF Byte = ($71, $0B, $0D, $0F, $72);
  LIN : ARRAY[0..4] OF Byte = (2, 3, 5, 7, 10);
VAR
  Old : ARRAY[0..4] OF Pointer;
  M1, M2, D : Byte;
  I : Integer;
  T0 : LongInt;
BEGIN
  for I := 0 to 4 do GetIntVec(VEC[I], Old[I]);
  asm cli end;
  SetIntVec($71, @Irq2);  SetIntVec($0B, @Irq3);  SetIntVec($0D, @Irq5);
  SetIntVec($0F, @Irq7);  SetIntVec($72, @Irq10);
  M1 := Port[$21];  M2 := Port[$A1];
  Port[$21] := M1 AND NOT ($08 OR $20 OR $80 OR $04);
  Port[$A1] := M2 AND NOT ($02 OR $04);
  asm sti end;
  IrqSeen := -1;
  T0 := TimerT;
  while TimerT < T0 + 7 do ;             { 10 ms: a line busy anyway shows here }
  if IrqSeen = -1 then
  begin
    DspOut($F2);
    T0 := TimerT;
    while (IrqSeen = -1) and (TimerT < T0 + 35) do ;
  end
  else IrqSeen := -1;                    { something else is talking }
  D := Port[SbBase + $E];                { acknowledge the DSP }
  asm cli end;
  Port[$21] := M1;  Port[$A1] := M2;
  for I := 0 to 4 do SetIntVec(VEC[I], Old[I]);
  asm sti end;
  FindIrq := IrqSeen;
END;

PROCEDURE SbExit;
BEGIN
  DspOut($D0);                           { stop DMA }
  DspOut($D3);                           { speaker off }
  if SbIrq < 8 then Port[$21] := Port[$21] OR (1 SHL SbIrq)
  else Port[$A1] := Port[$A1] OR (1 SHL (SbIrq - 8));
  if SbIrq < 8 then SetIntVec(8 + SbIrq, OldSbVec)
  else SetIntVec($70 + SbIrq - 8, OldSbVec);
  ExitProc := OldExitS;
END;
{$ENDIF}

FUNCTION HexVal(T : STRING) : Word;
VAR I : Integer;
  V : Word;
BEGIN
  V := 0;
  for I := 1 to Length(T) do
    case UpCase(T[I]) of
      '0'..'9': V := V * 16 + Ord(T[I]) - 48;
      'A'..'F': V := V * 16 + Ord(UpCase(T[I])) - 55;
    end;
  HexVal := V;
END;

FUNCTION BlasterField(E : STRING; K : Char; Hex : Boolean; Def : Word) : Word;
{ the value after letter K in the BLASTER variable }
VAR P, Q, Code : Integer;
  V : Word;
BEGIN
  BlasterField := Def;
  P := Pos(K, E);
  if P = 0 then Exit;
  Q := P + 1;
  while (Q <= Length(E)) and (E[Q] <> ' ') do Inc(Q);
  if Hex then BlasterField := HexVal(Copy(E, P + 1, Q - P - 1))
  else
  begin
    Val(Copy(E, P + 1, Q - P - 1), V, Code);
    if Code = 0 then BlasterField := V;
  end;
END;

FUNCTION Noise : TFloat;
{ -1 .. 1, a small linear congruential generator of its own }
BEGIN
  {$IFDEF FPC} {$PUSH} {$Q-} {$R-} {$ENDIF}
  NoiseS := NoiseS * 1103515245 + 12345;
  Noise := ((NoiseS SHR 16) AND $7FFF) / 16383.5 - 1.0;
  {$IFDEF FPC} {$POP} {$ENDIF}
END;

PROCEDURE MakeSfx;
{ heli-rescue's init_sounds, at 11025 Hz, 8 bits (128 = silence).
  Its volumes (sample amplitude x set_volume) are kept relative to
  each other; the loudest, the explosion, gets +-60. }
VAR K, I, N, P : Integer;
  T, F, A, Ph : TFloat;
  V : Integer;
BEGIN
  P := 0;
  for K := 0 to N_SFX - 1 do
  begin
    N := LongInt(SFX_RATE) * SFX_MS[K] DIV 1000;
    if P + N > SFX_SZ then N := SFX_SZ - P;
    SfxOfs[K] := P;  SfxLen[K] := N;
    Ph := 0.0;
    for I := 0 to N - 1 do
    begin
      T := I / SFX_RATE;
      case K of
        SFX_SHOOT:                       { 40 ms noise, volume 0.15 }
          A := 30.0 * Noise;
        SFX_BOMB:                        { 600 -> 80 Hz sine, 0.2 x 0.75 }
          begin
            F := 600.0 - 520.0 * T / 0.2;
            Ph := Ph + 2.0 * Pi * F / SFX_RATE;
            A := 30.0 * Sin(Ph);
          end;
        SFX_EXPL:                        { 200 ms noise, volume 0.3 }
          A := 60.0 * Noise * (1.0 - T / 0.25);
        SFX_PICK:                        { 500 -> 1500 Hz sine }
          begin
            F := 500.0 + 1000.0 * T / 0.12;
            Ph := Ph + 2.0 * Pi * F / SFX_RATE;
            A := 35.0 * Sin(Ph);
          end;
        SFX_HIT:                         { 80 Hz square }
          if Frac(T * 80.0) < 0.5 then A := 40.0 else A := -40.0;
        SFX_WIN:                         { C5 E5 G5 C6, 100 ms each, fading }
          begin
            case I DIV (N DIV 4) of
              0: F := 523.0;
              1: F := 659.0;
              2: F := 784.0;
            else
              F := 1047.0;
            end;
            A := 50.0 * Sin(2.0 * Pi * F * T) *
                 (1.0 - (I MOD (N DIV 4)) / (N DIV 4));
          end;
      end;
      V := 128 + Round(A);
      if V < 0 then V := 0;
      if V > 255 then V := 255;
      SfxBuf^[P + I] := V;
    end;
    Inc(P, N);
  end;
END;

PROCEDURE SfxInit;
{ BLASTER variable, DSP reset, a DMA buffer inside one 64 KB page,
  the interrupt handler }
VAR E : STRING;
  P : Pointer;
  I : Integer;
BEGIN
  HasSb := False;
  SfxBusy := False;  SfxNow := -1;  SfxEnd := 0;
  SbBase := 0;  SbIrq := 0;  SbDma := 0;  SbFrom := 'none';
  {$IFDEF HARDWARE}
  E := GetEnv('BLASTER');
  if E <> '' then
  begin
    SbFrom := 'BLASTER';
    SbBase := BlasterField(E, 'A', True, $220);
    SbIrq := BlasterField(E, 'I', False, 7);
    SbDma := BlasterField(E, 'D', False, 1);
    if (SbDma > 3) or (SbIrq > 15) then Exit;
    if not DspReset then Exit;
  end
  else
  begin
    { no BLASTER variable (older driver disks did not set one): try
      the two usual ports, with the factory IRQ 7 and DMA 1 }
    SbFrom := 'probe';
    SbIrq := 7;  SbDma := 1;
    SbBase := $220;
    if not DspReset then
    begin
      SbBase := $240;
      if not DspReset then Exit;
    end;
  end;
  { the 8237 DMA controller counts in a 16-bit address within a 64 KB
    page: the buffer must not cross a page border }
  New(SfxBuf);
  SfxPhys := LongInt(Seg(SfxBuf^)) * 16 + Ofs(SfxBuf^);
  if (SfxPhys AND $FFFF) + SFX_SZ > $10000 then
  begin
    New(SfxBuf);                         { the next one is past the border }
    SfxPhys := LongInt(Seg(SfxBuf^)) * 16 + Ofs(SfxBuf^);
    if (SfxPhys AND $FFFF) + SFX_SZ > $10000 then Exit;
  end;
  MakeSfx;
  { the line the card really uses (BLASTER may say otherwise) }
  I := FindIrq;
  if I > 0 then
  begin
    if I <> SbIrq then SbFrom := SbFrom + ' IRQ test';
    SbIrq := I;
  end;
  if SbIrq = 2 then SbIrq := 9;          { the AT's cascade }
  if SbIrq < 8 then GetIntVec(8 + SbIrq, OldSbVec)
  else GetIntVec($70 + SbIrq - 8, OldSbVec);
  if SbIrq < 8 then SetIntVec(8 + SbIrq, @SbInt)
  else SetIntVec($70 + SbIrq - 8, @SbInt);
  if SbIrq < 8 then Port[$21] := Port[$21] AND NOT (1 SHL SbIrq)
  else
  begin
    Port[$A1] := Port[$A1] AND NOT (1 SHL (SbIrq - 8));
    Port[$21] := Port[$21] AND NOT 4;    { cascade }
  end;
  OldExitS := ExitProc;
  ExitProc := @SbExit;
  DspOut($D1);                           { speaker on }
  DspOut($40);                           { time constant: 256 - 10^6 / rate }
  DspOut(256 - 1000000 DIV SFX_RATE);
  HasSb := True;
  {$ENDIF}
END;

PROCEDURE Sfx(K : Integer);
{ play effect K unless a more important one is still playing }
CONST
  DMA_PAGE : ARRAY[0..3] OF Byte = ($87, $83, $81, $82);
VAR A : LongInt;
  L : Word;
BEGIN
  if not (HasSb and SoundOn) then Exit;
  {$IFDEF HARDWARE}
  { busy by the clock, so a wrong IRQ setting cannot block the sound }
  SfxBusy := TimerT < SfxEnd;
  if SfxBusy and (SFX_PRIO[K] < SFX_PRIO[SfxNow]) then Exit;
  if SfxBusy then DspOut($D0);           { stop the one playing }
  A := SfxPhys + SfxOfs[K];
  L := SfxLen[K] - 1;
  Port[$0A] := 4 + SbDma;                { mask the channel }
  Port[$0C] := 0;                        { byte flip-flop }
  Port[$0B] := $48 + SbDma;              { single cycle, memory to card }
  Port[SbDma * 2] := Lo(A);
  Port[SbDma * 2] := Hi(Word(A));
  Port[DMA_PAGE[SbDma]] := A SHR 16;
  Port[SbDma * 2 + 1] := Lo(L);
  Port[SbDma * 2 + 1] := Hi(L);
  Port[$0A] := SbDma;                    { unmask }
  SfxBusy := True;  SfxNow := K;
  SfxEnd := TimerT + LongInt(SfxLen[K]) * 700 DIV SFX_RATE + 1;
  Inc(NSfx);
  DspOut($14);                           { 8-bit single-cycle output }
  DspOut(Lo(L));
  DspOut(Hi(L));
  {$ENDIF}
END;

PROCEDURE SoundInit;
BEGIN
  NoiseS := 1;
  NMusW := 0;  NSfx := 0;  NSbIrq := 0;
  NTunes := 0;  MusOn := False;  MusicWanted := True;
  LoadTune(1, 'HELI1.OPL');
  if NTunes = 1 then LoadTune(2, 'HELI2.OPL');
  HasOpl := OplDetect;
  if HasOpl then OplSilence;
  SfxInit;
END;

{$IFDEF FRONTLINUX}
PROCEDURE MusicCheck;
{ preview arg M: the writes of the first 30000 ticks of HELI2.OPL (or
  HELI1.OPL) to HELICEG.MUS, for comparing with MKOPL.PY --log }
BEGIN
  NTunes := 0;
  LoadTune(1, 'HELI1.OPL');
  LoadTune(2, 'HELI2.OPL');
  HasOpl := True;  MusicWanted := True;  SoundOn := True;
  Assign(MusLog, 'HELICEG.MUS');
  Rewrite(MusLog);
  MusicStart(NTunes);
  for LogTick := 0 to 29999 do MusicTick;
  MusOn := False;
  Close(MusLog);
END;
{$ENDIF}
