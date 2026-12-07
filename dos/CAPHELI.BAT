@echo off
rem CAPHELI.BAT - HELIT helicopter over hardware scrolling (MS-DOS 5.0).
echo.
echo First run: the landscape is computed once (about 45 s) and saved
echo to HELIT.LND; later starts load it in about a second.
echo Writing HELIT.VRM and HELIT.BEN (no capture needed)
HELIT V
HELIT B
echo.
echo Next capture: HELIT.PNG  (autopilot first; then fly with the arrow
echo keys or W A S D, note the fps and any flicker, then Esc)
pause
HELIT
echo.
echo All done.  Bring back HELIT.PNG, HELIT.VRM and HELIT.BEN
