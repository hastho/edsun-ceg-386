@echo off
rem CAPSHOW.BAT - COPPER and WALKER (MS-DOS 5.0).  Esc ends each demo.
echo.
echo Next capture: COPPER.PNG  (let the bars move a while, note the fps, then Esc)
pause
COPPER
echo.
echo Next captures: WALKER_ON.PNG, then press F and capture WALKER_OFF.PNG, then Esc
pause
WALKER
echo.
echo Writing COPPER.VRM and WALKER.VRM (no capture needed)
COPPER D
WALKER D
echo.
echo All done.  Bring back the three PNG files and the two VRM files.
