@echo off
rem CAPHC5.BAT - HELICEG phase 5: loading screen, fades, demo mode.
echo.
echo The first start encodes the loading screen once (about 4 s,
echo drawn top down), later starts read it from HELICEG.LDS.
echo The scripted session now also waits for the demo (20 s on the
echo title) and ends it with a key; it writes HELICEG.GCK.
HELICEG G
echo.
echo Next: play.  Capture the loading screen as HELICEG_LD.PNG, the
echo title fading in, then wait 20 s on the title for the demo and
echo capture it as HELICEG_DM.PNG.  Any key ends the demo.
pause
HELICEG
echo.
echo All done.  Bring back HELICEG.GCK and the captures.
