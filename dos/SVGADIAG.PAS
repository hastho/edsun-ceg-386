{===================================================================
  SVGADIAG.PAS - WD90C00 256-colour SVGA mode diagnosis (DOS only)

  Sets a BIOS video mode (no CEG), writes every register that
  decides the picture to SVGADIAG.TXT, then draws a test grid
  through the bank register PR0A, the same way CEGRASTR.INC's
  CegVramOfs does.  Any key returns to text mode.

  Usage:  SVGADIAG [mode]      mode in hex, default 5C
            5C = 800x600x256 on the WD90C11, but 1024x768
                 interlaced 2/4 colours on this card's BIOS
            5E = 640x400x256   5F = 640x480x256
          SVGADIAG 800        800x600x256 built from $5F + $58's
                              timing (Svga800Mode, SVGA800.INC)
          SVGADIAG mode Rii=vv ...   then set registers (all hex):
            Cii=vv  CRTC     (WD 29..3F unlocked: CR29 := 85)
            Gii=vv  GC       (PR0A..PR5; PR5 := 05 first)
            Sii=vv  sequencer (WD 06.. unlocked: SR06 := 48)
            M=vv    Misc output (sequencer held in reset)
          e.g. SVGADIAG 800 C2E=02     PR15 display enable timing
          The settings are listed at the top of SVGADIAG.TXT.

  Test grid (stride assumed = width):
    background: 8 vertical colour bands, palette 1..8 (one per
                1/8 of the width)
    white:      grid lines every 100 pixels, plus the last row and
                column (a frame)
    yellow:     diagonal X = Y
  If the stride is wrong the diagonal and the grid shear; if the
  banking is wrong blocks of 4 KB rows repeat or appear twice.

  SVGADIAG.TXT: Misc output, sequencer 00..04 and WD 06..15 (PR20+),
  CRTC 00..18 and WD 29..3F (PR10+), GC 00..0F (incl. PR0A..PR5),
  attribute 10..14, BIOS data (mode, columns, rows, page size).
  The WD registers are unlocked first (PR5, PR10, PR20).

  Compiler: Turbo Pascal 6.0, real hardware only.
===================================================================}
PROGRAM SVGADIAG;

USES Crt, Dos;

{$I SVGA800.INC}

VAR
  F    : Text;
  Mode : Integer;
  Own  : Boolean;          { SVGADIAG 800: Svga800Mode }
  W, H : Integer;
  Reg  : Registers;
  Bank : Integer;
  Row  : ARRAY[0..1023] OF Byte;
  X, Y, Code : Integer;
  S    : STRING;
  Ch   : Char;

FUNCTION Hex2(B : Byte) : STRING;
CONST
  HX : STRING[16] = '0123456789ABCDEF';
BEGIN
  Hex2 := HX[B SHR 4 + 1] + HX[B AND 15 + 1];
END;

FUNCTION RdIdx(P : Word; I : Byte) : Byte;
BEGIN
  Port[P] := I;
  RdIdx := Port[P + 1];
END;

PROCEDURE DumpRange(Name : STRING; P : Word; A, B : Integer);
VAR
  I : Integer;
BEGIN
  Write(F, Name);
  for I := A to B do
  begin
    if (I - A) MOD 16 = 0 then
    begin
      WriteLn(F);
      Write(F, '  ', Hex2(I), ':');
    end;
    Write(F, ' ', Hex2(RdIdx(P, I)));
  end;
  WriteLn(F);
END;

PROCEDURE SetRegs;
{ command line arguments 2.. : Rii=vv }
VAR
  I, Idx, V, C1, C2 : Integer;
  A : STRING;
  K : Char;
BEGIN
  Port[$03CE] := $0F;  Port[$03CF] := $05;
  Port[$03D4] := $29;  Port[$03D5] := $85;
  Port[$03C4] := $06;  Port[$03C5] := $48;
  for I := 2 to ParamCount do
  begin
    A := ParamStr(I);
    K := UpCase(A[1]);
    if K = 'M' then
    begin
      Val('$' + Copy(A, 3, 2), V, C2);
      if C2 = 0 then
      begin
        Port[$03C4] := $00;  Port[$03C5] := $01;
        Port[$03C2] := V;
        Port[$03C4] := $00;  Port[$03C5] := $03;
      end;
    end
    else
    begin
      Val('$' + Copy(A, 2, 2), Idx, C1);
      Val('$' + Copy(A, 5, 2), V, C2);
      if (C1 = 0) and (C2 = 0) and (A[4] = '=') then
        case K of
          'C': begin
                 if Idx <= 7 then
                 begin
                   Port[$03D4] := $11;
                   Port[$03D5] := Port[$03D5] AND $7F;
                 end;
                 Port[$03D4] := Idx;  Port[$03D5] := V;
               end;
          'G': begin Port[$03CE] := Idx;  Port[$03CF] := V; end;
          'S': begin Port[$03C4] := Idx;  Port[$03C5] := V; end;
        end;
    end;
  end;
END;

PROCEDURE DumpRegs;
VAR
  I : Integer;
  B : Byte;
BEGIN
  Assign(F, 'SVGADIAG.TXT');
  Rewrite(F);
  if Own then
    WriteLn(F, 'SVGADIAG 800: Svga800Mode ($5F + $58 timing)')
  else
    WriteLn(F, 'SVGADIAG mode requested $', Hex2(Mode));
  if ParamCount >= 2 then
  begin
    Write(F, 'set:');
    for I := 2 to ParamCount do Write(F, ' ', ParamStr(I));
    WriteLn(F);
  end;
  WriteLn(F, 'BIOS: mode $', Hex2(Mem[$40 : $49]),
             '  columns ', MemW[$40 : $4A],
             '  rows ', Mem[$40 : $84] + 1,
             '  page size ', MemW[$40 : $4C]);
  WriteLn(F, 'Misc output (3CC): ', Hex2(Port[$03CC]),
             '   PEL mask (3C6): ', Hex2(Port[$03C6]));

  { unlock the WD extensions: PR5 (GC 0F), PR10 (CR 29), PR20 (SR 06) }
  Port[$03CE] := $0F;  Port[$03CF] := $05;
  Port[$03D4] := $29;  Port[$03D5] := $85;
  Port[$03C4] := $06;  Port[$03C5] := $48;

  DumpRange('Sequencer 00..04', $03C4, $00, $04);
  DumpRange('Sequencer WD 06..15', $03C4, $06, $15);
  DumpRange('CRTC 00..18', $03D4, $00, $18);
  DumpRange('CRTC WD 29..3F', $03D4, $29, $3F);
  DumpRange('GC 00..0F (09 PR0A, 0A PR0B, 0B PR1, 0C PR2, 0D PR3, 0E PR4, 0F PR5)',
            $03CE, $00, $0F);

  Write(F, 'Attribute 10..14:');
  for I := $10 to $14 do
  begin
    B := Port[$03DA];             { reset the address/data flip-flop }
    Port[$03C0] := I OR $20;      { keep the screen on (PAS bit) }
    Write(F, ' ', Hex2(Port[$03C1]));
  end;
  B := Port[$03DA];
  WriteLn(F);
  Close(F);
END;

FUNCTION VramOfs(L : LongInt) : Word;
{ as CegVramOfs: PR0A in 4 KB steps, one call per row }
VAR
  B : Integer;
BEGIN
  B := Integer(L SHR 12);
  if B <> Bank then
  begin
    Port[$03CE] := $0F;  Port[$03CF] := $05;
    Port[$03CE] := $09;  Port[$03CF] := B;
    Bank := B;
  end;
  VramOfs := Word(L AND $0FFF);
END;

PROCEDURE DrawGrid;
VAR
  C : Byte;
BEGIN
  Bank := -1;
  for Y := 0 to H - 1 do
  begin
    for X := 0 to W - 1 do
    begin
      C := 1 + X DIV (W DIV 8);
      if (X MOD 100 = 0) or (Y MOD 100 = 0) or
         (X = W - 1) or (Y = H - 1) then C := 15
      else if X = Y then C := 14;
      Row[X] := C;
    end;
    Move(Row, Mem[$A000 : VramOfs(LongInt(Y) * W)], W);
  end;
END;

BEGIN
  Mode := $5C;
  Own := False;
  if ParamCount >= 1 then
  begin
    S := ParamStr(1);
    if S = '800' then
    begin
      Own := True;
      Mode := SVGA800_BASE;
    end
    else
    begin
      Val('$' + S, X, Code);
      if Code = 0 then Mode := X;
    end;
  end;
  if Own then
  begin
    W := 800;  H := 600;
  end
  else
  case Mode of
    $5E: begin W := 640; H := 400; end;
    $5F: begin W := 640; H := 480; end;
  else
    begin W := 800; H := 600; end;
  end;

  { make sure CEG is off: Kalwa disable sequence }
  Port[$03C7] := $BF;  Port[$03C9] := 0;

  if Own then
    Svga800Mode
  else
  begin
    Reg.AH := $00;  Reg.AL := Mode;
    Intr($10, Reg);
  end;
  SetRegs;
  DumpRegs;
  DrawGrid;

  Ch := ReadKey;
  Reg.AX := $0003;
  Intr($10, Reg);
  WriteLn('SVGADIAG: registers written to SVGADIAG.TXT');
END.
