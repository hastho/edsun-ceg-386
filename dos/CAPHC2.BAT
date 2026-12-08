@echo off
rem CAPHC2.BAT - HELICEG phase 2: sprites, guns, civilians.
echo.
echo HELICEG.LND from phase 1 is still valid (no new level build).
echo Writing HELICEG.VRM, HELICEG.BEN and HELICEG.FPS (no capture)
HELICEG V
HELICEG B
echo The next run plays itself for about 40 seconds.
HELICEG X
echo.
echo Next: play.  Space fire, M bomb (or B), arrows or W A S D fly,
echo land next to civilians to pick them up, R return mode, T theme,
echo P pause, Esc ends.  The fps should stay at 35.0, also while shooting.
echo Save one capture with bullets, a gun and an explosion: HELICEG_P2.PNG
pause
HELICEG
echo.
echo All done.  Bring back HELICEG_P2.PNG, HELICEG.VRM, HELICEG.BEN
echo and HELICEG.FPS
