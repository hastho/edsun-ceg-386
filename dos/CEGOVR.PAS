{===================================================================
  CEGOVR.PAS  --  CEGWRITE's overlays (TP6 only)
  CEGMD (Markdown reading and writing), CEGPRN (printing) and
  CEGGIF (the GIF reader) are overlaid: they share one buffer the
  size of the largest (about 16 KB) instead of their code, loaded
  from CEGWRITE.OVR when called.  CEGMD and CEGPRN never call each
  other, so a document load or a print job reads its unit once;
  CEGGIF stays loaded while an image loads, and CEGMD is read again
  at most once per GIF it names.  Disk only: OvrInitEMS would map pages
  into the EMS frame that CEGEMS keeps its own mappings in.
  This unit comes first in CEGWRITE's USES: OvrInit must run before
  CEGPRN's initialisation (code in the overlay).  FPC: empty.
===================================================================}
UNIT CEGOVR;

INTERFACE

IMPLEMENTATION

{$IFNDEF FPC}
USES Overlay;

VAR
  N : STRING;
  I : Integer;
{$ENDIF}

BEGIN
  {$IFNDEF FPC}
  { the .OVR next to the .EXE (DOS 3+ gives the full path) }
  N := ParamStr(0);
  I := Length(N);
  while (I > 0) and (N[I] <> '.') and (N[I] <> '\') do Dec(I);
  if (I > 0) and (N[I] = '.') then N := Copy(N, 1, I) + 'OVR'
  else N := 'CEGWRITE.OVR';
  OvrInit(N);
  if OvrResult <> ovrOk then
  begin
    WriteLn('CEGWRITE: ', N, ' not found or not readable (overlays: ',
            OvrResult, ')');
    Halt(1);
  end;
  {$ENDIF}
END.
