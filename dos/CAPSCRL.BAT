@echo off
rem CAPSCRL.BAT - SCROLLT hardware scroll test (MS-DOS 5.0).  Esc ends each run.
echo.
echo Writing SCROLLT.VRM and SCROLLT.BEN (no capture needed, takes a few seconds)
SCROLLT V
SCROLLT B
echo.
echo Next capture: SCROLLT_ON.PNG  (left-edge fix on: let it scroll, note the fps,
echo try keys 1 and 4 for speed, then Esc)
pause
SCROLLT
echo.
echo Next capture: SCROLLT_OFF.PNG  (fix off: watch the left screen edge, then Esc)
pause
SCROLLT N
echo.
echo All done.  Bring back SCROLLT_ON.PNG, SCROLLT_OFF.PNG, SCROLLT.VRM, SCROLLT.BEN
