{===================================================================
  CEGVID.PAS -- CEGMODE.INC and CEGRASTR.INC as a unit, for CEGWRITE
                (whose code is split into units: 64 KB per unit in
                Turbo Pascal)

  The includes are compiled twice: with CEG_INTF for their
  declarations and headings, with CEG_IMPL for their code.  The demos
  still include them directly.
===================================================================}
UNIT CEGVID;

{$I CEGWDEF.INC}

INTERFACE

USES
  {$IFDEF FRONTLINUX}
  ptccrt, ptcgraph;
  {$ELSE}
  Crt, Dos;
  {$ENDIF}

{$DEFINE CEG_INTF}
{$I CEGMODE.INC}
{$I CEGRASTR.INC}
{$UNDEF CEG_INTF}

IMPLEMENTATION

{$DEFINE CEG_IMPL}
{$I CEGMODE.INC}
{$I CEGRASTR.INC}

END.
