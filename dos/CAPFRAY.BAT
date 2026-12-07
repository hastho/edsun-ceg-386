@echo off
rem CAPFRAY.BAT - FRACTAL and RAYDEMO with encoder v3 (MS-DOS 5.0).
rem Esc ends each demo.
echo.
echo Next capture: FRACTAL_V3.PNG  (wait for the AUDIT line, then Esc)
pause
FRACTAL A
echo.
echo Next capture: RAYDEMO_V3.PNG  (wait until the image is complete, then Esc)
pause
RAYDEMO
echo.
echo Writing FRACTAL.VRM and RAYDEMO.VRM (no capture needed)
FRACTAL D
RAYDEMO D
echo.
echo All done.  Bring back the two PNG files and the two VRM files.
