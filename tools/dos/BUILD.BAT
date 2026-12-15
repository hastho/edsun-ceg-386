@echo off
rem BUILD.BAT - build everything with Turbo Pascal 6.0 (TPC on the PATH).
rem Run it from this folder.  Each milestone folder gets its EXEs and a
rem .LOG per program; the shared include files come from COMMON.
rem (One line per program: DOS would send a FOR loop's output to one file.)
rem   BUILD        all four milestones
rem   BUILD 3      only 3-COLOUR (1 2 3 4 work the same way)
if "%1"=="1" goto m1
if "%1"=="2" goto m2
if "%1"=="3" goto m3
if "%1"=="4" goto m4

:m1
cd 1-START
tpc /I..\COMMON CEGDEMO.PAS > CEGDEMO.LOG
tpc /I..\COMMON CEGTEST.PAS > CEGTEST.LOG
tpc /I..\COMMON LINETEST.PAS > LINETEST.LOG
tpc /I..\COMMON RAYTEST.PAS > RAYTEST.LOG
tpc /I..\COMMON SVGADIAG.PAS > SVGADIAG.LOG
tpc /I..\COMMON DFLTPAL.PAS > DFLTPAL.LOG
tpc /I..\COMMON PALTEST.PAS > PALTEST.LOG
cd ..
if not "%1"=="" goto done

:m2
cd 2-LINES
tpc /I..\COMMON CEGTESTC.PAS > CEGTESTC.LOG
tpc /I..\COMMON CEGTESTD.PAS > CEGTESTD.LOG
tpc /I..\COMMON MYSTIFY.PAS > MYSTIFY.LOG
tpc /I..\COMMON WIRE3D.PAS > WIRE3D.LOG
tpc /I..\COMMON ACADCEG.PAS > ACADCEG.LOG
cd ..
if not "%1"=="" goto done

:m3
cd 3-COLOUR
tpc /I..\COMMON /DCEG_SVGA FRACTAL.PAS > FRAC640.LOG
if exist FRAC640.EXE del FRAC640.EXE
ren FRACTAL.EXE FRAC640.EXE
tpc /I..\COMMON FRACTAL.PAS > FRACTAL.LOG
tpc /I..\COMMON RAYDEMO.PAS > RAYDEMO.LOG
tpc /I..\COMMON COPPER.PAS > COPPER.LOG
tpc /I..\COMMON WALKER.PAS > WALKER.LOG
tpc /I..\COMMON SCROLLT.PAS > SCROLLT.LOG
tpc /I..\COMMON HELIT.PAS > HELIT.LOG
tpc /I..\COMMON HELICEG.PAS > HELICEG.LOG
cd ..
if not "%1"=="" goto done

:m4
cd 4-TEXT
tpc /I..\COMMON CEGTEXT.PAS > CEGTEXT.LOG
tpc /I..\COMMON CEGTXTC.PAS > CEGTXTC.LOG
tpc /I..\COMMON CEGTX640.PAS > CEGTX640.LOG
tpc /M /I..\COMMON CEGWRITE.PAS > CEGWRITE.LOG
tpc /M EMSTEST.PAS > EMSTEST.LOG
cd ..

:done
echo Build done, see the *.LOG files in each folder.
