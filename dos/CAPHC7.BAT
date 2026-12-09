@echo off
rem CAPHC7.BAT - HELICEG: where the loading screen's 4.2 s go.
echo.
echo Run 1 encodes the loading screen again (HELICEG.LDS deleted),
echo run 2 reads it from the file.  Both are scripted sessions; the
echo first log is kept as HELICEG.GC1, the second is HELICEG.GCK.
del HELICEG.LDS
HELICEG G
copy HELICEG.GCK HELICEG.GC1
HELICEG G
echo.
echo All done.  Bring back HELICEG.GC1 and HELICEG.GCK.
