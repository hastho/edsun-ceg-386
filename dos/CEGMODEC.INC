{===================================================================
  CEGMODEC.INC  --  CEG Mode C (Advanced-4) rows, 16-colour planar modes

  Shared by CEGTESTC, CEGTXTC (800x600, mode $58) and ACADCEG
  (640x480, mode 12h: set CmcWidth := 640).  Include after CEGMODE.INC.

  Hardware: a row (or a byte-aligned span of it) is written plane by
  plane (map mask), so the chip sees exactly the row buffer -- no
  draw-order effects.

  FPC preview: an exact model of the HW-measured Mode C behaviour
  (CEGTESTC, 2026-12-06; see the CEGMODE.INC header):
    per scanline the left border counts as a solid 0, pair (A,B)=(0,0)
    solid S after a solid T : A := T, B := S, shows S
    solid S after a code    : B := S, shows the previous pixel's output
    code C                  : shows A and B mixed in linear light,
                              A share a = (2(C-8)+1)/16, gamma 2.5
  With CEG off (CegActive = NO_CEG) the preview shows plain palette
  colours.  CmcOut[] holds the green channel the model displayed for
  the last row, so a program can measure its encoder's error.
===================================================================}

CONST
  CMC_W      = 800;               { maximum row width              }
  CMC_H      = 600;
  CMC_GAMMA  = 2.5;
  CmcWidth : Integer = 800;       { pixels per row of the mode in use }

TYPE
  TRowC = ARRAY[0..CMC_W - 1] OF Byte;

VAR
  CmcOut  : TRowC;
  {$IFDEF FRONTLINUX}
  CmcLin  : ARRAY[0..255] OF Double;  { (v/255)^gamma }
  CmcInit : Boolean;
  {$ENDIF}

FUNCTION CmcShareA(C : Byte) : Double;
{ A share of code C (8..15) in linear light }
BEGIN
  CmcShareA := (2 * (C - 8) + 1) / 16.0;
END;

FUNCTION CmcLight(V : Byte) : Double;
{ DAC value (0..255) -> linear light (0..1), gamma 2.5 }
BEGIN
  if V = 0 then CmcLight := 0.0
  else CmcLight := Exp(CMC_GAMMA * Ln(V / 255.0));
END;

FUNCTION CmcVolt(L : Double) : Byte;
{ linear light (0..1) -> DAC value (0..255) }
BEGIN
  if L <= 0.0 then CmcVolt := 0
  else if L >= 1.0 then CmcVolt := 255
  else CmcVolt := Round(255.0 * Exp(Ln(L) / CMC_GAMMA));
END;

{$IFDEF HARDWARE}
VAR
  CmcPl01, CmcPl23 : ARRAY[0..15] OF Word;   { pixel -> plane bits }
  CmcPlane : ARRAY[0..3, 0..CMC_W DIV 8 - 1] OF Byte;

PROCEDURE CmcGcSetup;
{ plain write mode 0, no set/reset, no logic op, all bits; also
  builds the plane tables (TP does not zero global variables) }
VAR I : Integer;
BEGIN
  for I := 0 to 15 do
  begin
    CmcPl01[I] := (I AND 1) OR (((I SHR 1) AND 1) SHL 8);
    CmcPl23[I] := ((I SHR 2) AND 1) OR (((I SHR 3) AND 1) SHL 8);
  end;
  Port[$03CE] := 1;  Port[$03CF] := 0;
  Port[$03CE] := 3;  Port[$03CF] := 0;
  Port[$03CE] := 5;  Port[$03CF] := 0;
  Port[$03CE] := 8;  Port[$03CF] := $FF;
END;
{$ENDIF}

PROCEDURE CmcIdentityAttr;
{ attribute controller: pixel n -> DAC n (BIOS maps 6 -> 20 and
  8..15 -> 56..63), overscan 0 }
{$IFDEF HARDWARE}
VAR
  Reg : Registers;
  Att : ARRAY[0..16] OF Byte;
  I   : Integer;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  for I := 0 to 15 do Att[I] := I;
  Att[16] := 0;
  Reg.AX := $1002;
  Reg.ES := Seg(Att);
  Reg.DX := Ofs(Att);
  Intr($10, Reg);
  {$ENDIF}
END;

{$IFDEF HARDWARE}
PROCEDURE CmcPack(VAR Src; VAR Dst; N : Word); assembler;
{ N groups of 8 pixels (bytes 0..15) -> 4 plane bytes each, stored at
  Dst, Dst+100, Dst+200, Dst+300 (CmcPlane rows) }
ASM
  push ds
  lds  si, Src
  les  di, Dst
  mov  cx, N
  cld
@grp:
  push cx
  mov  cx, 8
@pix:
  lodsb
  shr  al, 1
  rcl  bl, 1
  shr  al, 1
  rcl  bh, 1
  shr  al, 1
  rcl  dl, 1
  shr  al, 1
  rcl  dh, 1
  loop @pix
  mov  es:[di], bl
  mov  es:[di+100], bh
  mov  es:[di+200], dl
  mov  es:[di+300], dh
  inc  di
  pop  cx
  loop @grp
  pop  ds
END;

PROCEDURE CmcWriteSpan(Y : Integer; VAR R : TRowC; X0, X1 : Integer);
{ write pixels X0..X1 (widened to whole bytes) to the 4 planes;
  CmcGcSetup must have been called once }
VAR
  B0, B1, I, N : Integer;
  Ofs : Word;
BEGIN
  B0 := X0 DIV 8;
  B1 := X1 DIV 8;
  CmcPack(R[B0 * 8], CmcPlane[0, B0], B1 - B0 + 1);   { BASM packer }
  Ofs := Word(Y) * Word(CmcWidth DIV 8) + Word(B0);
  N := B1 - B0 + 1;
  for I := 0 to 3 do
  begin
    Port[$03C4] := 2;  Port[$03C5] := 1 SHL I;
    Move(CmcPlane[I, B0], Mem[$A000 : Ofs], N);
  end;
  Port[$03C4] := 2;  Port[$03C5] := $0F;
END;
{$ENDIF}

PROCEDURE CmcPutSpan(Y : Integer; VAR R : TRowC; X0, X1 : Integer);
{ The row buffer must always hold the WHOLE row (the chip's pair
  state runs from x=0); only X0..X1 are sent to VRAM on hardware. }
{$IFNDEF HARDWARE}
VAR
  X, I : Integer;
  A, B, V, LastIdx : Byte;
  LastSolid : Boolean;
  OR_, OG, OB : Byte;            { output of the current pixel  }
  PR, PG, PB : Byte;             { output of the previous pixel }
  Sh : Double;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  CmcWriteSpan(Y, R, X0, X1);
  {$ELSE}
  if not CmcInit then
  begin
    for I := 0 to 255 do CmcLin[I] := CmcLight(I);
    CmcInit := True;
  end;
  A := 0;  B := 0;
  LastSolid := True;  LastIdx := 0;          { border = solid 0 }
  PR := CegPalR[0];  PG := CegPalG[0];  PB := CegPalB[0];
  for X := 0 to CmcWidth - 1 do
  begin
    V := R[X];
    if (CegActive = NO_CEG) or (V < 8) then
    begin
      if (CegActive = NO_CEG) or LastSolid then
      begin
        A := LastIdx;  B := V;
        OR_ := CegPalR[V];  OG := CegPalG[V];  OB := CegPalB[V];
      end
      else
      begin
        B := V;                              { hidden latch }
        OR_ := PR;  OG := PG;  OB := PB;
      end;
      LastSolid := True;
      LastIdx := V;
    end
    else
    begin
      Sh := CmcShareA(V);
      OR_ := CmcVolt(CmcLin[CegPalR[A]] * Sh + CmcLin[CegPalR[B]] * (1.0 - Sh));
      OG  := CmcVolt(CmcLin[CegPalG[A]] * Sh + CmcLin[CegPalG[B]] * (1.0 - Sh));
      OB  := CmcVolt(CmcLin[CegPalB[A]] * Sh + CmcLin[CegPalB[B]] * (1.0 - Sh));
      LastSolid := False;
    end;
    if (X >= X0) and (X <= X1) then
      PutPixel(X, Y, CegPackColor(OR_, OG, OB));
    CmcOut[X] := OG;
    PR := OR_;  PG := OG;  PB := OB;
  end;
  {$ENDIF}
END;

PROCEDURE CmcPutRow(Y : Integer; VAR R : TRowC);
BEGIN
  CmcPutSpan(Y, R, 0, CmcWidth - 1);
END;
