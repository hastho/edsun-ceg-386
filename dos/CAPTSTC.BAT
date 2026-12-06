@echo off
rem CAPTSTC.BAT - CEG Mode C test pages, 800x600 (MS-DOS 5.0).
rem Same session = same capture settings: do not change the capture
rem device between the runs.  Any key in CEGTESTC ends a page.
echo.
echo Next capture: CEGTESTC_3.PNG
pause
CEGTESTC 3
echo.
echo Next capture: CEGTESTC_1.PNG
pause
CEGTESTC 1
echo.
echo Next capture: CEGTESTC_2.PNG
pause
CEGTESTC 2
echo.
echo Next capture: CEGTESTC_3B.PNG
pause
CEGTESTC 3
echo.
echo All done.
