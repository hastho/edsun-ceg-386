@echo off
rem CAPTURE.BAT - one CEGTEXT run per capture (MS-DOS 5.0).
rem The status bar tag (e.g. 2C) is the capture name CEGTEXT_2C.PNG
rem In CEGTEXT press Esc to go on to the next capture.
echo.
echo Next capture: CEGTEXT_1C.PNG
pause
CEGTEXT 1 C
echo.
echo Next capture: CEGTEXT_1R.PNG
pause
CEGTEXT 1 R
echo.
echo Next capture: CEGTEXT_1A.PNG
pause
CEGTEXT 1 A
echo.
echo Next capture: CEGTEXT_2C.PNG
pause
CEGTEXT 2 C
echo.
echo Next capture: CEGTEXT_2R.PNG
pause
CEGTEXT 2 R
echo.
echo Next capture: CEGTEXT_3C.PNG
pause
CEGTEXT 3 C
echo.
echo Next capture: CEGTEXT_3R.PNG
pause
CEGTEXT 3 R
echo.
echo All captures done.
