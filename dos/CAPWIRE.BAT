@echo off
rem CAPWIRE.BAT - WIRE3D round 2: new lines, benchmark (MS-DOS 5.0).
echo Benchmark, writes WBENCH2.TXT ...
WIRE3D B
copy WIRE3D.BEN WBENCH2.TXT
type WBENCH2.TXT
echo Still frame for the byte check, writes WIRE3D.VRM ...
WIRE3D D
echo Next: still ball WITH CEG.  Save the capture as WIRE3D_SC.PNG,
echo then press Esc.
pause
WIRE3D S
echo Next: still ball WITHOUT CEG.  Save as WIRE3D_SA.PNG, then Esc.
pause
WIRE3D A S
echo Next: the moving demo.  Press T for the benchmark incl. the copy
echo to VRAM, save that screen as WIRE3D_T.PNG, then Esc.
pause
WIRE3D
echo All done: bring back WBENCH2.TXT, WIRE3D.VRM and the PNGs
