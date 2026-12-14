{ CEGWDEF.INC -- the switches of every CEGWRITE unit and program:
  FPC builds the preview (FRONTLINUX: ptcgraph window, the card
  modelled), Turbo Pascal the DOS program (HARDWARE) }
{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
  {$DEFINE EMULATION}
{$ELSE}
  {$DEFINE HARDWARE}
  {$N+}
  {$E-}
{$ENDIF}
{$DEFINE CEG_SVGA}
