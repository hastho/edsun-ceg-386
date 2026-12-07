@echo off
rem CAPTSTD.BAT - CEG Mode D test pages, 320x200 (MS-DOS 5.0).
rem Same session = same capture settings: do not change the capture
rem device between the runs.  Any key in CEGTESTD ends a page.
echo.
echo Next capture: CEGTESTD_3.PNG
pause
CEGTESTD 3
echo.
echo Next capture: CEGTESTD_1.PNG
pause
CEGTESTD 1
echo.
echo Next capture: CEGTESTD_2.PNG
pause
CEGTESTD 2
echo.
echo Next capture: CEGTESTD_3B.PNG
pause
CEGTESTD 3
echo.
echo Writing CEGTESTD.VRM (page 1 read-back)
CEGTESTD 1 D
echo.
echo All done.  Bring back the four PNG files and CEGTESTD.VRM.
