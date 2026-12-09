{===================================================================
  SVGA800.INC -- 800x600x256 on the WD90C00 without a BIOS mode

  This card's BIOS has no 800x600x256 mode: its mode $5C is
  1024x768 interlaced with 2/4 colours (SVGADIAG dump 2026-12-09:
  128 columns, 384 lines per field, odd/even addressing).  But the
  two modes that work give everything needed:
    $5F  640x480x256: packed 8-bit pixels, one pixel per dot clock
         (CR01 = 4F: 80 character clocks of 8 pixels), doubleword
         addressing (stride = CR13 * 8 = 640), > 256 KB scanned out.
    $58  800x600x16:  standard 800x600 56 Hz timing, 36 MHz clock
         (Misc clock select 2), 1024 x 625 total, also 8 pixels per
         character clock.
  Svga800Mode sets $5F, then loads $58's clock and CRTC timing and
  an 800-byte stride (CR13 = 100 * 8).  All values are the ones the
  card's own BIOS wrote for $58 (DIAG58.TXT).

  RESULT (HW 2026-12-09): the geometry is right, but on every line
  the pixels around one fixed horizontal position are doubled and
  the rest of the line shifts right, on the CRT too.  Mode $5F with
  only its clock raised shows the same at 36 and 28.3 MHz: in 256
  colours the WD90C00 is clean only at 25 MHz.  Kept for SVGADIAG
  800; the demos use mode $5F (640x480) instead.

  Include after USES Dos.  Hardware only.
===================================================================}

CONST
  SVGA800_BASE = $5F;      { BIOS mode the 800x600 mode is built on }
  SVGA800_N = 15;
  SVGA800_IDX : ARRAY[1..SVGA800_N] OF Byte =
    ($00, $01, $02, $03, $04, $05, $06, $07, $09,
     $10, $12, $13, $15, $16, $11);
  SVGA800_VAL : ARRAY[1..SVGA800_N] OF Byte =
    ($7B, $63, $64, $9E, $69, $92, $6F, $F0, $60,
     $58, $57, $64, $58, $6F, $8A);
  { CR11 last: its bit 7 write-protects CR00..CR07 again }

PROCEDURE Svga800Mode;
VAR
  Reg : Registers;
  I   : Integer;
BEGIN
  Reg.AH := $00;  Reg.AL := SVGA800_BASE;
  Intr($10, Reg);

  { 36 MHz clock and $58's sync polarities: Misc output = $EB.
    The sequencer is held in synchronous reset while the clock
    changes. }
  Port[$03C4] := $00;  Port[$03C5] := $01;
  Port[$03C2] := $EB;
  Port[$03C4] := $00;  Port[$03C5] := $03;

  { unprotect CR00..CR07 (CR11 bit 7), then load the timing }
  Port[$03D4] := $11;
  Port[$03D5] := Port[$03D5] AND $7F;
  for I := 1 to SVGA800_N do
  begin
    Port[$03D4] := SVGA800_IDX[I];
    Port[$03D5] := SVGA800_VAL[I];
  end;
END;
