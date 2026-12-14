{===================================================================
  CEGSTORE.PAS  --  the part of a CEGWRITE document outside the
                    editing window: two stacks of bytes in EMS

  Stack 0 holds the text before the window, stack 1 the text after
  it (its top is the text right after the window).  CEGWRITE pushes
  and pops whole segments; this unit only keeps the bytes.

    StInit(UseEms, Disk)  EMS 4.0, else (or with Disk) two swap files
                          CEGWRITE.SW0 / .SW1 in the current directory;
                          False: no store, documents stay as big as
                          the window
    StDone                the swap files deleted
    StPush(S, Buf, N)     put N bytes on top of stack S
    StRead(S, At, Buf, N) N bytes from byte At of stack S
    StDrop(S, N)          take N bytes off the top
    StClear               both stacks empty

  Each stack is a list of EMS handles of 64 KB, allocated as it grows
  and freed as it shrinks, and copied with function 57h (move memory
  region) a page at a time, so the page frame is never touched: the
  glyphs, images and the dictionary keep their mappings.  (The first
  store grew one handle with 51h and let 57h cross page ends; the
  386's EMM386 gave wrong text back from it, DOSBox-X did not.)  Without EMS each stack is a file
  that grows at its end (DOS and SMARTDRV cache it).  The FPC preview
  has no EMS and keeps the stacks in the heap, or in the files.
  Build: part of CEGWRITE (tpc /M CEGWRITE.PAS).
===================================================================}
UNIT CEGSTORE;

INTERFACE

VAR
  StOk   : Boolean;
  StDisk : Boolean;                  { the stacks are in swap files }
  StUsed : ARRAY[0..1] OF LongInt;  { bytes on each stack }
  StPages : Word;                    { EMS pages held }

FUNCTION StInit(UseEms, Disk : Boolean) : Boolean;
PROCEDURE StDone;
FUNCTION StPush(S : Integer; VAR Buf; N : Word) : Boolean;
FUNCTION StRead(S : Integer; At : LongInt; VAR Buf; N : Word) : Boolean;
PROCEDURE StDrop(S : Integer; N : LongInt);
PROCEDURE StClear;

IMPLEMENTATION

USES CEGEMS;

VAR
  SwF : ARRAY[0..1] OF FILE;

{ the swap files, empty }
FUNCTION DiskInit : Boolean;
VAR
  S : Integer;
  Ok : Boolean;
BEGIN
  Ok := True;
  {$I-}
  for S := 0 to 1 do
  begin
    Assign(SwF[S], 'CEGWRITE.SW' + Chr(48 + S));
    Rewrite(SwF[S], 1);
    if IOResult <> 0 then Ok := False;
  end;
  {$I+}
  StDisk := Ok;
  DiskInit := Ok;
END;

FUNCTION DiskPush(S : Integer; VAR Buf; N : Word) : Boolean;
VAR W : Word;
BEGIN
  {$I-}
  Seek(SwF[S], StUsed[S]);
  BlockWrite(SwF[S], Buf, N, W);
  {$I+}
  DiskPush := (IOResult = 0) and (W = N);
END;

FUNCTION DiskRead(S : Integer; At : LongInt; VAR Buf; N : Word) : Boolean;
VAR W : Word;
BEGIN
  {$I-}
  Seek(SwF[S], At);
  BlockRead(SwF[S], Buf, N, W);
  {$I+}
  DiskRead := (IOResult = 0) and (W = N);
END;

PROCEDURE StDone;
VAR S : Integer;
BEGIN
  if not (StDisk and StOk) then Exit;
  {$I-}
  for S := 0 to 1 do
  begin
    Close(SwF[S]);
    Erase(SwF[S]);
  end;
  if IOResult <> 0 then;
  {$I+}
  StOk := False;                     { StDisk stays, for the report }
END;

{$IFDEF FPC}
TYPE
  TBig = ARRAY[0..$7FFFFFF] OF Byte;
  PBig = ^TBig;
VAR
  Mem0 : ARRAY[0..1] OF PBig;
  Cap : ARRAY[0..1] OF LongInt;

FUNCTION StInit(UseEms, Disk : Boolean) : Boolean;
BEGIN
  Mem0[0] := NIL;  Mem0[1] := NIL;  Cap[0] := 0;  Cap[1] := 0;
  StClear;
  StOk := True;
  if Disk then StOk := DiskInit;
  StInit := StOk;
END;

FUNCTION StPush(S : Integer; VAR Buf; N : Word) : Boolean;
BEGIN
  if StDisk then
  begin
    StPush := False;
    if DiskPush(S, Buf, N) then
    begin
      StUsed[S] := StUsed[S] + N;
      StPush := True;
    end;
    Exit;
  end;
  if StUsed[S] + N > Cap[S] then
  begin
    Cap[S] := StUsed[S] + N + 65536;
    ReAllocMem(Mem0[S], Cap[S]);
  end;
  Move(Buf, Mem0[S]^[StUsed[S]], N);
  StUsed[S] := StUsed[S] + N;
  StPush := True;
END;

FUNCTION StRead(S : Integer; At : LongInt; VAR Buf; N : Word) : Boolean;
BEGIN
  StRead := (At >= 0) and (At + N <= StUsed[S]);
  if (At >= 0) and (At + N <= StUsed[S]) then
    if StDisk then StRead := DiskRead(S, At, Buf, N)
    else Move(Mem0[S]^[At], Buf, N);
END;

{$ELSE}
CONST
  PAGE = 16384;
  CHUNK_PG = 4;                      { pages per handle }
  CHUNK = LongInt(CHUNK_PG) * PAGE;
  MAXC = 16;                         { handles per stack: 1 MB }
TYPE
  TBytes = ARRAY[0..65519] OF Byte;
VAR
  H : ARRAY[0..1, 0..MAXC - 1] OF Word;
  NC : ARRAY[0..1] OF Integer;       { handles held }

FUNCTION StInit(UseEms, Disk : Boolean) : Boolean;
VAR S : Integer;
BEGIN
  StOk := False;  StInit := False;
  NC[0] := 0;  NC[1] := 0;
  StClear;
  if Disk or not UseEms or not EmsOk or (EmsVersion < $40) then
  begin
    StOk := DiskInit;
    StInit := StOk;
    Exit;
  end;
  for S := 0 to 1 do
  begin
    if not EmsAlloc(CHUNK_PG, H[S, 0]) then Exit;
    NC[S] := 1;
  end;
  StPages := 2 * CHUNK_PG;
  StOk := True;
  StInit := True;
END;

{ N bytes between Buf and byte At of stack S, a page at a time: no
  57h call crosses the end of a page (EMM386 of MS-DOS 5 returned
  wrong text from the old store, which let them cross and grew one
  handle with 51h) }
FUNCTION SCopy(ToEms : Boolean; S : Integer; At : LongInt; VAR Buf;
              N : Word) : Boolean;
VAR
  K, Off : Word;
  Done : Word;
BEGIN
  SCopy := False;
  Done := 0;
  while Done < N do
  begin
    Off := Word(At MOD CHUNK);
    K := PAGE - Off MOD PAGE;
    if K > N - Done then K := N - Done;
    if not EmsCopy(ToEms, H[S, At DIV CHUNK], Off, TBytes(Buf)[Done], K) then
      Exit;
    Done := Done + K;  At := At + K;
  end;
  SCopy := True;
END;

FUNCTION StPush(S : Integer; VAR Buf; N : Word) : Boolean;
BEGIN
  StPush := False;
  if not StOk then Exit;
  if StDisk then
  begin
    if DiskPush(S, Buf, N) then
    begin
      StUsed[S] := StUsed[S] + N;
      StPush := True;
    end;
    Exit;
  end;
  while StUsed[S] + N > NC[S] * CHUNK do
  begin
    if NC[S] >= MAXC then Exit;
    if not EmsAlloc(CHUNK_PG, H[S, NC[S]]) then Exit;
    Inc(NC[S]);
    StPages := StPages + CHUNK_PG;
  end;
  if not SCopy(True, S, StUsed[S], Buf, N) then Exit;
  StUsed[S] := StUsed[S] + N;
  StPush := True;
END;

FUNCTION StRead(S : Integer; At : LongInt; VAR Buf; N : Word) : Boolean;
BEGIN
  StRead := False;
  if not StOk or (At < 0) or (At + N > StUsed[S]) then Exit;
  if StDisk then StRead := DiskRead(S, At, Buf, N)
  else StRead := SCopy(False, S, At, Buf, N);
END;
{$ENDIF}

PROCEDURE StDrop(S : Integer; N : LongInt);
BEGIN
  if N > StUsed[S] then N := StUsed[S];
  StUsed[S] := StUsed[S] - N;
  {$IFNDEF FPC}
  { give back the handles past one spare: the other stack, the images
    and the dictionary may want the pages }
  if StOk and not StDisk then
    while (NC[S] > 1) and (LongInt(NC[S] - 2) * CHUNK >= StUsed[S]) do
    begin
      Dec(NC[S]);
      EmsFree(H[S, NC[S]]);
      StPages := StPages - CHUNK_PG;
    end;
  {$ENDIF}
END;

PROCEDURE StClear;
BEGIN
  StDrop(0, StUsed[0]);  StDrop(1, StUsed[1]);
END;

BEGIN
  StOk := False;  StDisk := False;  StPages := 0;
  {$IFNDEF FPC}
  NC[0] := 0;  NC[1] := 0;
  {$ENDIF}
  StUsed[0] := 0;  StUsed[1] := 0;
END.
