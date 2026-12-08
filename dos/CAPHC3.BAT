@echo off
rem CAPHC3.BAT - HELICEG phase 3: the game.
echo.
echo Writing HELICEG.VRM and HELICEG.GCK (no capture).
HELICEG V
echo The next run plays a scripted session through every screen
echo (title, high scores, a won game, a lost game) in about a minute.
HELICEG G
echo.
echo Next: play.  Space start, Tab high scores, Esc quit.
echo In the game: arrows or W A S D fly, Space fire, M bomb, P pause,
echo Esc back to the title.  Land next to civilians to pick them up,
echo then fly back and land on the helipad.
echo Save captures of: the title (HELICEG_TI.PNG), play with the hearts
echo in the status line (HELICEG_PL.PNG), mission complete or game over
echo (HELICEG_EN.PNG) and the high scores (HELICEG_HS.PNG).
pause
HELICEG
echo.
echo All done.  Bring back the captures, HELICEG.VRM, HELICEG.GCK and
echo HELICEG.HI
