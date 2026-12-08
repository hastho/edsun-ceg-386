@echo off
rem CAPHC4.BAT - HELICEG phase 4: music and sound effects.
echo.
echo Needs HELI1.OPL and HELI2.OPL (made by MKOPL.PY from the tunes)
echo and the BLASTER variable:
set BLASTER
echo.
echo The next run plays a scripted session with sound (about a minute)
echo and writes HELICEG.GCK.
HELICEG G
echo.
echo Next: play.  The title tune should start at once; shots, bombs,
echo explosions, hits and pickups have their own sounds, the music
echo stops on the result screens.  HELICEG Q plays without sound.
pause
HELICEG
echo.
echo All done.  Bring back HELICEG.GCK
