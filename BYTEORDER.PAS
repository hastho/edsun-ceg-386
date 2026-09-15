{===================================================================
  BYTEORDER.PAS - probe ptcgraph 32bpp mode + pixel packing format

  Opens VESA 320x200x32bpp ($10F), paints five known-color pixels at
  the top-left, captures, and reports max dimensions.  Sampling the
  captured PNG tells us the byte order (0xRRGGBB vs 0xBBGGRR).
===================================================================}

PROGRAM BYTEORDER;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
{$ENDIF}

USES
  {$IFDEF FRONTLINUX}
  cthreads,
  ptccrt,
  ptcgraph;
  {$ELSE}
  Crt,
  Graph;
  {$ENDIF}

CONST
  M320X200X16M = $10F;

VAR
  GD, GM : SmallInt;
BEGIN
  WriteLn('byteorder: trying VESA / $10F (320x200x32bpp)');
  GD := VESA;
  GM := M320X200X16M;
  InitGraph(GD, GM, '');
  if GraphResult <> grOK then
  begin
    WriteLn('byteorder: InitGraph FAILED (gd=', GD, ' gm=', GM, ')');
    Halt;
  end;
  WriteLn('byteorder: init OK  MaxX=', GetMaxX, ' MaxY=', GetMaxY,
          ' MaxColor=', GetMaxColor, ' DirectColor-check via GetMaxColor');

  { Five probe pixels: pure R, G, B, white, mid-gray }
  PutPixel(0,  0, $FF0000);
  PutPixel(2,  0, $00FF00);
  PutPixel(4,  0, $0000FF);
  PutPixel(6,  0, $FFFFFF);
  PutPixel(8,  0, $808080);

  { A label so we can confirm text color works too }
  SetColor($FFFFFF);
  OutTextXY(10, 10, 'BYTEORDER 32bpp probe');

  WriteLn('byteorder: holding 8s');
  Delay(8000);
  CloseGraph;
  WriteLn('byteorder: done');
END.
