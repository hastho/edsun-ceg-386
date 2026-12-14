{===================================================================
  CEGEMS.PAS  --  expanded memory (LIM EMS 3.2/4.0) for CEGWRITE

  The EMS driver (EMM386, a memory board's driver) keeps 16 KB pages
  outside the 640 KB; four of them at a time can be mapped into the
  64 KB page frame (D000h on the 386) and used like normal memory.

    EmsInit           is there an EMS driver?  sets EmsFrame
    EmsAlloc(N, H)    N pages under a new handle H
    EmsFree(H)        give them back
    EmsMap(H, P, L)   logical page L of H into physical page P (0..3)
    EmsPtr(P, Ofs)    a pointer into physical page P
    EmsVersion        BCD, $40 for LIM EMS 4.0
    EmsRealloc(H, N)  give handle H N pages, keeping its contents (4.0)
    EmsCopy(ToEms, H, At, Buf, N)    copy N bytes between Buf and byte
                      At of handle H without touching the page frame
                      (4.0, function 57h)

  Every handle still open is freed at exit (also after a run-time
  error): EMS pages are not returned by DOS when a program ends.
  The FPC preview has no EMS: EmsInit is False there.
  Build: part of CEGWRITE (tpc /M CEGWRITE.PAS).
===================================================================}
UNIT CEGEMS;

INTERFACE

CONST
  EMS_PAGE = 16384;

VAR
  EmsOk    : Boolean;              { a driver answered }
  EmsFrame : Word;                 { segment of the page frame }
  EmsCalls : LongInt;              { maps that needed the driver }

FUNCTION EmsInit : Boolean;
FUNCTION EmsFreePages : Word;
FUNCTION EmsAlloc(N : Word; VAR H : Word) : Boolean;
PROCEDURE EmsFree(H : Word);
FUNCTION EmsMap(H : Word; P : Byte; L : Word) : Boolean;
FUNCTION EmsPtr(P : Byte; Ofs : Word) : Pointer;
FUNCTION EmsVersion : Byte;
FUNCTION EmsRealloc(H : Word; N : Word) : Boolean;
FUNCTION EmsCopy(ToEms : Boolean; H : Word; At : LongInt; VAR Buf;
                 N : Word) : Boolean;

IMPLEMENTATION

{$IFNDEF FPC}
USES Dos;
{$ENDIF}

CONST
  MAX_H = 48;                       { CEGWRITE's store takes up to 32 }

VAR
  Handles : ARRAY[0..MAX_H - 1] OF Word;
  NH : Integer;
  { what each physical page holds: a map that is already there costs
    no call (under EMM386 the INT 67h leaves V86 mode for its ring 0
    monitor, which rewrites page table entries and flushes the TLB) }
  MapH, MapL : ARRAY[0..3] OF Word;
  {$IFNDEF FPC}
  SaveExit : Pointer;
  {$ENDIF}

{$IFDEF FPC}
FUNCTION EmsInit : Boolean;
BEGIN
  EmsOk := False;  EmsInit := False;
END;

FUNCTION EmsFreePages : Word;
BEGIN
  EmsFreePages := 0;
END;

FUNCTION EmsAlloc(N : Word; VAR H : Word) : Boolean;
BEGIN
  H := 0;  EmsAlloc := False;
END;

PROCEDURE EmsFree(H : Word);
BEGIN
END;

FUNCTION EmsMap(H : Word; P : Byte; L : Word) : Boolean;
BEGIN
  EmsMap := False;
END;

FUNCTION EmsPtr(P : Byte; Ofs : Word) : Pointer;
BEGIN
  EmsPtr := NIL;
END;

FUNCTION EmsVersion : Byte;
BEGIN
  EmsVersion := 0;
END;

FUNCTION EmsRealloc(H : Word; N : Word) : Boolean;
BEGIN
  EmsRealloc := False;
END;

FUNCTION EmsCopy(ToEms : Boolean; H : Word; At : LongInt; VAR Buf;
                 N : Word) : Boolean;
BEGIN
  EmsCopy := False;
END;

{$ELSE}

FUNCTION EmsInit : Boolean;
CONST
  NAME : STRING[8] = 'EMMXXXX0';
VAR
  R : Registers;
  V : Pointer;
  I : Integer;
  Ok : Boolean;
BEGIN
  GetIntVec($67, V);
  Ok := V <> NIL;
  if Ok then
    for I := 1 to 8 do
      if Mem[Seg(V^) : $0A + I - 1] <> Ord(NAME[I]) then Ok := False;
  if Ok then
  begin
    R.AH := $40;                   { status }
    Intr($67, R);
    Ok := R.AH = 0;
  end;
  if Ok then
  begin
    R.AH := $41;                   { page frame segment }
    Intr($67, R);
    Ok := R.AH = 0;
    EmsFrame := R.BX;
  end;
  EmsOk := Ok;
  EmsInit := Ok;
END;

FUNCTION EmsFreePages : Word;
VAR R : Registers;
BEGIN
  EmsFreePages := 0;
  if not EmsOk then Exit;
  R.AH := $42;                     { unallocated pages in BX }
  Intr($67, R);
  if R.AH = 0 then EmsFreePages := R.BX;
END;

FUNCTION EmsAlloc(N : Word; VAR H : Word) : Boolean;
VAR R : Registers;
BEGIN
  EmsAlloc := False;  H := 0;
  if (not EmsOk) or (N = 0) or (NH >= MAX_H) then Exit;
  R.AH := $43;
  R.BX := N;
  Intr($67, R);
  if R.AH <> 0 then Exit;
  H := R.DX;
  Handles[NH] := H;
  Inc(NH);
  EmsAlloc := True;
END;

PROCEDURE EmsFree(H : Word);
VAR
  R : Registers;
  I, J : Integer;
BEGIN
  if not EmsOk then Exit;
  J := -1;
  for I := 0 to NH - 1 do
    if Handles[I] = H then J := I;
  if J < 0 then Exit;
  R.AH := $45;
  R.DX := H;
  Intr($67, R);
  Handles[J] := Handles[NH - 1];
  Dec(NH);
  for I := 0 to 3 do
    if MapH[I] = H then MapH[I] := 0;
END;

FUNCTION EmsMap(H : Word; P : Byte; L : Word) : Boolean;
VAR R : Registers;
BEGIN
  if (MapH[P] = H) and (MapL[P] = L) then
  begin
    EmsMap := True;  Exit;
  end;
  MapH[P] := 0;
  Inc(EmsCalls);
  R.AH := $44;
  R.AL := P;
  R.BX := L;
  R.DX := H;
  Intr($67, R);
  EmsMap := R.AH = 0;
  if R.AH = 0 then
  begin
    MapH[P] := H;  MapL[P] := L;
  end;
END;

FUNCTION EmsPtr(P : Byte; Ofs : Word) : Pointer;
BEGIN
  EmsPtr := Ptr(EmsFrame + Word(P) * (EMS_PAGE DIV 16), Ofs);
END;

FUNCTION EmsVersion : Byte;
VAR R : Registers;
BEGIN
  EmsVersion := 0;
  if not EmsOk then Exit;
  R.AH := $46;
  Intr($67, R);
  if R.AH = 0 then EmsVersion := R.AL;
END;

FUNCTION EmsRealloc(H : Word; N : Word) : Boolean;
VAR R : Registers;
BEGIN
  R.AH := $51;
  R.DX := H;
  R.BX := N;
  Intr($67, R);
  EmsRealloc := EmsOk and (R.AH = 0);
END;

{ function 5700h: move a memory region; the driver crosses the pages
  itself and leaves the mapping as it was }
FUNCTION EmsCopy(ToEms : Boolean; H : Word; At : LongInt; VAR Buf;
                 N : Word) : Boolean;
TYPE
  TRegion = PACKED RECORD
    Kind : Byte;                   { 0 conventional, 1 expanded }
    Handle, O, S : Word;           { offset, segment or logical page }
  END;
  TMove = PACKED RECORD
    Len : LongInt;
    Src, Dst : TRegion;
  END;
VAR
  M : TMove;
  C, E : TRegion;
  R : Registers;
BEGIN
  EmsCopy := False;
  if not EmsOk then Exit;
  if N = 0 then
  begin
    EmsCopy := True;  Exit;
  end;
  C.Kind := 0;  C.Handle := 0;  C.O := Ofs(Buf);  C.S := Seg(Buf);
  E.Kind := 1;  E.Handle := H;
  E.O := Word(At MOD EMS_PAGE);  E.S := Word(At DIV EMS_PAGE);
  M.Len := N;
  if ToEms then
  begin
    M.Src := C;  M.Dst := E;
  end
  else
  begin
    M.Src := E;  M.Dst := C;
  end;
  R.AX := $5700;
  R.DS := Seg(M);  R.SI := Ofs(M);
  Intr($67, R);
  EmsCopy := R.AH = 0;
END;

{$F+}
PROCEDURE EmsExit;
BEGIN
  ExitProc := SaveExit;
  while NH > 0 do EmsFree(Handles[NH - 1]);
END;
{$F-}

{$ENDIF}

BEGIN
  EmsOk := False;  EmsFrame := 0;  NH := 0;
  FillChar(MapH, SizeOf(MapH), 0);  EmsCalls := 0;
  {$IFNDEF FPC}
  SaveExit := ExitProc;
  ExitProc := @EmsExit;
  {$ENDIF}
END.
