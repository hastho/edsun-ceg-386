@echo off
rem CAPHC1.BAT - HELICEG phase 1: level, scrolling both ways, themes.
echo.
echo First run: the 1600 px level is computed once (1 to 2 minutes) and
echo saved to HELICEG.LND; later starts load it in a few seconds.
echo Writing HELICEG.VRM and HELICEG.BEN (no capture needed)
HELICEG V
HELICEG B
echo.
echo Next: fly over the level.  Arrow keys or W A S D fly, R toggles
echo return mode (camera scrolls back left), T changes the theme,
echo F left-edge fix, Space pause, Esc ends.  Land on the helipad.
echo Save one capture per theme: HELICEG_S.PNG HELICEG_A.PNG
echo HELICEG_W.PNG HELICEG_V.PNG and one in return mode: HELICEG_R.PNG
pause
HELICEG
echo.
echo All done.  Bring back the PNGs, HELICEG.VRM and HELICEG.BEN
