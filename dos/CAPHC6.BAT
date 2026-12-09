@echo off
rem CAPHC6.BAT - HELICEG: brightness correction (key G).
echo.
echo The scripted session presses G three times (the screen flashes
echo off, mild, full and back) and writes HELICEG.GCK.
HELICEG G
echo.
echo Next: on the title press G to step through the brightness
echo (shown in the status line: off, mild, full).  Capture the title
echo in each as HELICEG_G0.PNG, HELICEG_G1.PNG and HELICEG_G2.PNG.
echo Also play a little with each.  Leave the one you like best
echo selected and quit with Esc: it is saved in HELICEG.GAM.
pause
HELICEG
echo.
echo Now the loading screen with your choice.  Capture it during the
echo 4 s it is held after drawing (full picture, full bar) as
echo HELICEG_LD.PNG, and a game picture as HELICEG_GM.PNG.  Esc quits.
pause
HELICEG
echo.
echo All done.  Bring back HELICEG.GCK, HELICEG.GAM and the captures.
