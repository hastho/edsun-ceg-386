@echo off
rem TSTWRITE.BAT - every CEGWRITE validation test in one run, for the 386
rem
rem   TSTWRITE      all tests; printing goes to files only, no paper
rem   TSTWRITE P    no tests: print TST\DE.MD, one page, to LPT1 (PCL)
rem   TSTWRITE PS   the same page as PostScript
rem   TSTWRITE 9    the same page to the 9-pin on LPT1, 120 dpi
rem   TSTWRITE 9H   ... 240 dpi
rem   TSTWRITE F    no tests: print TST\SERIF.MD twice to LPT1, the body
rem                 text in DejaVu Sans, then in Serif (F PCL: in PCL)
rem
rem Run it in the CEGWRITE directory: CEGWRITE.EXE, CEGWRITE.OVR,
rem CEGWRITE.FNT, CEGWRITE.PCF, EN_GB.DCT/.HYP/.THS, DE_DE.DCT/.HYP/
rem .THS, SPHERES.PGM, BIG.MD and the TST directory (test scripts
rem and documents, BIG.PGM and the GIFs from make: see README).
rem The tests run inside TST; the report is
rem TST\TSTWRITE.TXT.  Every "x of y" line must have x = y, and the
rem two RF jobs must compare equal.  The long-document tests take
rem the longest.  The written files stay in TST for comparing with
rem the references on Linux.  EMSTEST.EXE (tpc /M EMSTEST.PAS), if
rem it is there, runs first.

if not exist CEGWRITE.EXE goto nofile
if not exist CEGWRITE.OVR goto nofile
if not exist CEGWRITE.FNT goto nofile
if not exist CEGWRITE.PCF goto nofile
if not exist TST\T2.KEY goto nofile
if not exist TST\BIG.PGM goto nofile
for %%f in (SPH.GIF SPHI.GIF COL.GIF) do if not exist TST\%%f goto nofile
for %%f in (ALL.KEY BF.KEY BIG.KEY C1.KEY C2.KEY DE.KEY DEH.KEY E.KEY) do if not exist TST\%%f echo TST\%%f is missing
for %%f in (ALL.KEY BF.KEY BIG.KEY C1.KEY C2.KEY DE.KEY DEH.KEY E.KEY) do if not exist TST\%%f goto nofile
for %%f in (ESC.KEY FIND.KEY GIF.KEY GR.KEY GROW.KEY HL.KEY HYT.KEY) do if not exist TST\%%f echo TST\%%f is missing
for %%f in (ESC.KEY FIND.KEY GIF.KEY GR.KEY GROW.KEY HL.KEY HYT.KEY) do if not exist TST\%%f goto nofile
for %%f in (J.KEY L.KEY MS.KEY N.KEY PAGES.KEY PG.KEY PRN.KEY PSI.KEY) do if not exist TST\%%f echo TST\%%f is missing
for %%f in (J.KEY L.KEY MS.KEY N.KEY PAGES.KEY PG.KEY PRN.KEY PSI.KEY) do if not exist TST\%%f goto nofile
for %%f in (QUIT.KEY RF1.KEY RF2.KEY RV.KEY SPELL.KEY T2.KEY T3.KEY) do if not exist TST\%%f echo TST\%%f is missing
for %%f in (QUIT.KEY RF1.KEY RF2.KEY RV.KEY SPELL.KEY T2.KEY T3.KEY) do if not exist TST\%%f goto nofile
for %%f in (T4.KEY T7.KEY T8.KEY T9.KEY TB.KEY TH2.KEY U.KEY UL.KEY) do if not exist TST\%%f echo TST\%%f is missing
for %%f in (T4.KEY T7.KEY T8.KEY T9.KEY TB.KEY TH2.KEY U.KEY UL.KEY) do if not exist TST\%%f goto nofile
for %%f in (CEGWRITE.FNT CEGWRITE.PCF SPHERES.PGM BIG.MD) do copy %%f TST > NUL
for %%f in (EN_GB.DCT EN_GB.HYP EN_GB.THS DE_DE.DCT DE_DE.HYP DE_DE.THS) do if not exist TST\%%f copy %%f TST > NUL
cd TST
if "%1"=="P" goto prpcl
if "%1"=="p" goto prpcl
if "%1"=="PS" goto prps
if "%1"=="ps" goto prps
if "%1"=="Ps" goto prps
if "%1"=="9" goto pr9
if "%1"=="9H" goto pr9h
if "%1"=="9h" goto pr9h
if "%1"=="F" goto prfont
if "%1"=="f" goto prfont
if not "%1"=="" goto usage

rem remove what earlier runs wrote
if exist CEGWRITE.DIC del CEGWRITE.DIC
if exist CEGWRITE.SW? del CEGWRITE.SW?
if exist CEGWRITE.PPM del CEGWRITE.PPM
if exist V*.TXT del V*.TXT
if exist *.CGW del *.CGW
if exist *.PCL del *.PCL
if exist *.PS del *.PS
if exist *.ESC del *.ESC
if exist NEWT.MD del NEWT.MD
if exist SPELL2.MD del SPELL2.MD
if exist T4.MD del T4.MD
if exist RF.MD del RF.MD
if exist AD.MD del AD.MD
if exist BIG2.MD del BIG2.MD
if exist TSTWRITE.TXT del TSTWRITE.TXT
if exist FCRF.TXT del FCRF.TXT
if exist P0.MD del P0.MD
if exist BIG3.MD del BIG3.MD
if exist GROW.MD del GROW.MD
if exist FIND.MD del FIND.MD
if exist BIGF.MD del BIGF.MD
if exist U1.MD del U1.MD
if exist U2.MD del U2.MD
if exist U3.MD del U3.MD
if exist U4.MD del U4.MD
if exist U5.MD del U5.MD
if exist U6.MD del U6.MD
if exist U7.MD del U7.MD
if exist U8.MD del U8.MD
if exist L2.MD del L2.MD
if exist E2.MD del E2.MD
if exist NUM2.MD del NUM2.MD
if exist J2.MD del J2.MD
if exist PG2.MD del PG2.MD
if exist UL2.MD del UL2.MD
if exist TB2.MD del TB2.MD
if exist AB.MD del AB.MD
if exist AU.MD del AU.MD
if exist BC.MD del BC.MD
if exist HYT2.MD del HYT2.MD
if exist TH2.MD del TH2.MD
if exist GR2.MD del GR2.MD
if exist DE2.MD del DE2.MD
if exist DEH2.MD del DEH2.MD
if exist GIF2.MD del GIF2.MD
if exist HL2.MD del HL2.MD
if exist DE2.TXT del DE2.TXT

echo CEGWRITE tests > TSTWRITE.TXT
ver >> TSTWRITE.TXT
mem >> TSTWRITE.TXT
echo === EMSTEST: the EMS calls of the document store, all must be ok >> TSTWRITE.TXT
if exist ..\EMSTEST.EXE ..\EMSTEST >> TSTWRITE.TXT

echo test 1 of 37: T2 K=T2.KEY PCL
..\CEGWRITE K=T2.KEY PCL > V2.TXT
echo === T2: CEGWRITE K=T2.KEY PCL >> TSTWRITE.TXT
type V2.TXT >> TSTWRITE.TXT

echo test 2 of 37: T3 K=T3.KEY PCL
..\CEGWRITE K=T3.KEY PCL > V3.TXT
echo === T3: CEGWRITE K=T3.KEY PCL >> TSTWRITE.TXT
type V3.TXT >> TSTWRITE.TXT

echo test 3 of 37: T4 K=T4.KEY PCL
..\CEGWRITE K=T4.KEY PCL > V4.TXT
echo === T4: CEGWRITE K=T4.KEY PCL >> TSTWRITE.TXT
type V4.TXT >> TSTWRITE.TXT

echo test 4 of 37: V7 K=T7.KEY PCL
..\CEGWRITE K=T7.KEY PCL > V7.TXT
echo === V7: CEGWRITE K=T7.KEY PCL >> TSTWRITE.TXT
type V7.TXT >> TSTWRITE.TXT

echo test 5 of 37: T8 TPAGE.MD K=T8.KEY PCL
..\CEGWRITE TPAGE.MD K=T8.KEY PCL > V8.TXT
echo === T8: CEGWRITE TPAGE.MD K=T8.KEY PCL >> TSTWRITE.TXT
type V8.TXT >> TSTWRITE.TXT

echo test 6 of 37: T9 TPAGE.MD K=T9.KEY PCL
..\CEGWRITE TPAGE.MD K=T9.KEY PCL > V9.TXT
echo === T9: CEGWRITE TPAGE.MD K=T9.KEY PCL >> TSTWRITE.TXT
type V9.TXT >> TSTWRITE.TXT

echo test 7 of 37: PG PAGES.MD K=PAGES.KEY PCL
..\CEGWRITE PAGES.MD K=PAGES.KEY PCL > VP.TXT
copy DOC.PCL PG.PCL > NUL
echo === PG: CEGWRITE PAGES.MD K=PAGES.KEY PCL >> TSTWRITE.TXT
type VP.TXT >> TSTWRITE.TXT

echo test 8 of 37: SP SPELL.MD K=SPELL.KEY PCL
..\CEGWRITE SPELL.MD K=SPELL.KEY PCL > VS.TXT
echo === SP: CEGWRITE SPELL.MD K=SPELL.KEY PCL >> TSTWRITE.TXT
type VS.TXT >> TSTWRITE.TXT

echo test 9 of 37: BIG BIG.MD K=BIG.KEY PCL
..\CEGWRITE BIG.MD K=BIG.KEY PCL > VB.TXT
copy DOC.PCL BIG.PCL > NUL
echo === BIG: CEGWRITE BIG.MD K=BIG.KEY PCL >> TSTWRITE.TXT
type VB.TXT >> TSTWRITE.TXT

echo test 10 of 37: GROW PAGES.MD K=GROW.KEY PCL
..\CEGWRITE PAGES.MD K=GROW.KEY PCL > VG.TXT
echo === GROW: CEGWRITE PAGES.MD K=GROW.KEY PCL >> TSTWRITE.TXT
type VG.TXT >> TSTWRITE.TXT

echo test 11 of 37: FIND PAGES.MD K=FIND.KEY PCL
..\CEGWRITE PAGES.MD K=FIND.KEY PCL > VF.TXT
echo === FIND: CEGWRITE PAGES.MD K=FIND.KEY PCL >> TSTWRITE.TXT
type VF.TXT >> TSTWRITE.TXT

echo test 12 of 37: UNDO PAGES.MD K=U.KEY PCL
..\CEGWRITE PAGES.MD K=U.KEY PCL > VU.TXT
echo === UNDO: CEGWRITE PAGES.MD K=U.KEY PCL >> TSTWRITE.TXT
type VU.TXT >> TSTWRITE.TXT

echo test 13 of 37: BF BIG.MD K=BF.KEY PCL
..\CEGWRITE BIG.MD K=BF.KEY PCL > VBF.TXT
echo === BF: CEGWRITE BIG.MD K=BF.KEY PCL >> TSTWRITE.TXT
type VBF.TXT >> TSTWRITE.TXT

echo test 14 of 37: LISTS LISTS.MD K=L.KEY PCL
..\CEGWRITE LISTS.MD K=L.KEY PCL > VL.TXT
echo === LISTS: CEGWRITE LISTS.MD K=L.KEY PCL >> TSTWRITE.TXT
type VL.TXT >> TSTWRITE.TXT

echo test 15 of 37: EDIT EMPTY.MD K=E.KEY PCL
..\CEGWRITE EMPTY.MD K=E.KEY PCL > VE.TXT
copy DOC.PCL EDIT.PCL > NUL
echo === EDIT: CEGWRITE EMPTY.MD K=E.KEY PCL >> TSTWRITE.TXT
type VE.TXT >> TSTWRITE.TXT

echo test 16 of 37: NUM NUM.MD K=N.KEY PCL
..\CEGWRITE NUM.MD K=N.KEY PCL > VN.TXT
copy DOC.PCL NUM.PCL > NUL
echo === NUM: CEGWRITE NUM.MD K=N.KEY PCL >> TSTWRITE.TXT
type VN.TXT >> TSTWRITE.TXT

echo test 17 of 37: JUST BIG.MD K=J.KEY PCL
..\CEGWRITE BIG.MD K=J.KEY PCL > VJ.TXT
copy DOC.PCL JUST.PCL > NUL
echo === JUST: CEGWRITE BIG.MD K=J.KEY PCL >> TSTWRITE.TXT
type VJ.TXT >> TSTWRITE.TXT

echo test 18 of 37: PGSET PAGES.MD K=PG.KEY PCL
..\CEGWRITE PAGES.MD K=PG.KEY PCL > VPS.TXT
copy DOC.PCL PGSET.PCL > NUL
echo === PGSET: CEGWRITE PAGES.MD K=PG.KEY PCL >> TSTWRITE.TXT
type VPS.TXT >> TSTWRITE.TXT

echo test 19 of 37: RF BIG.MD K=RF1.KEY PCL
..\CEGWRITE BIG.MD K=RF1.KEY PCL > VRF.TXT
copy DOC.PCL RF.PCL > NUL
echo === RF: CEGWRITE BIG.MD K=RF1.KEY PCL >> TSTWRITE.TXT
type VRF.TXT >> TSTWRITE.TXT

echo test 20 of 37: RF2 RF.MD K=RF2.KEY PCL
..\CEGWRITE RF.MD K=RF2.KEY PCL > VRG.TXT
copy DOC.PCL RF2.PCL > NUL
echo === RF2: CEGWRITE RF.MD K=RF2.KEY PCL >> TSTWRITE.TXT
type VRG.TXT >> TSTWRITE.TXT

echo test 21 of 37: UL PAGES.MD K=UL.KEY PCL
..\CEGWRITE PAGES.MD K=UL.KEY PCL > VUL.TXT
copy DOC.PCL UL.PCL > NUL
echo === UL: CEGWRITE PAGES.MD K=UL.KEY PCL >> TSTWRITE.TXT
type VUL.TXT >> TSTWRITE.TXT

echo test 22 of 37: RV BIG.MD K=RV.KEY PCL
..\CEGWRITE BIG.MD K=RV.KEY PCL > VRV.TXT
echo === RV: CEGWRITE BIG.MD K=RV.KEY PCL >> TSTWRITE.TXT
type VRV.TXT >> TSTWRITE.TXT

echo test 23 of 37: TB NEWT.MD K=TB.KEY PCL
..\CEGWRITE NEWT.MD K=TB.KEY PCL > VTB.TXT
copy DOC.PCL TB.PCL > NUL
echo === TB: CEGWRITE NEWT.MD K=TB.KEY PCL >> TSTWRITE.TXT
type VTB.TXT >> TSTWRITE.TXT

echo test 24 of 37: MS K=MS.KEY PCL
..\CEGWRITE K=MS.KEY PCL > VMS.TXT
echo === MS: CEGWRITE K=MS.KEY PCL >> TSTWRITE.TXT
type VMS.TXT >> TSTWRITE.TXT

echo test 25 of 37: BIGW BIG.MD K=BIG.KEY W PCL
..\CEGWRITE BIG.MD K=BIG.KEY W PCL > VW.TXT
echo === BIGW: CEGWRITE BIG.MD K=BIG.KEY W PCL >> TSTWRITE.TXT
type VW.TXT >> TSTWRITE.TXT

echo test 26 of 37: ALL BIG.MD K=ALL.KEY PCL
..\CEGWRITE BIG.MD K=ALL.KEY PCL > VALL.TXT
echo === ALL: CEGWRITE BIG.MD K=ALL.KEY PCL >> TSTWRITE.TXT
type VALL.TXT >> TSTWRITE.TXT

echo test 27 of 37: VC1 BIG.MD K=C1.KEY PCL
..\CEGWRITE BIG.MD K=C1.KEY PCL > VC1.TXT
echo === VC1: CEGWRITE BIG.MD K=C1.KEY PCL >> TSTWRITE.TXT
type VC1.TXT >> TSTWRITE.TXT

echo test 28 of 37: CGW B.CGW K=C2.KEY PCL
..\CEGWRITE B.CGW K=C2.KEY PCL > VC2.TXT
echo === CGW: CEGWRITE B.CGW K=C2.KEY PCL >> TSTWRITE.TXT
type VC2.TXT >> TSTWRITE.TXT

echo test 29 of 37: HYT HYT.MD K=HYT.KEY PCL
..\CEGWRITE HYT.MD K=HYT.KEY PCL > VHY.TXT
copy DOC.PCL HYT.PCL > NUL
echo === HYT: CEGWRITE HYT.MD K=HYT.KEY PCL >> TSTWRITE.TXT
type VHY.TXT >> TSTWRITE.TXT

echo test 30 of 37: TH TH.MD K=TH2.KEY PCL
..\CEGWRITE TH.MD K=TH2.KEY PCL > VTH.TXT
echo === TH: CEGWRITE TH.MD K=TH2.KEY PCL >> TSTWRITE.TXT
type VTH.TXT >> TSTWRITE.TXT

echo test 31 of 37: GR GR.MD K=GR.KEY PCL
..\CEGWRITE GR.MD K=GR.KEY PCL > VGR.TXT
copy DOC.PCL GR.PCL > NUL
echo === GR: CEGWRITE GR.MD K=GR.KEY PCL >> TSTWRITE.TXT
type VGR.TXT >> TSTWRITE.TXT

echo test 32 of 37: PSI PSI.MD K=PSI.KEY PCL
..\CEGWRITE PSI.MD K=PSI.KEY PCL > VPI.TXT
copy DOC.PCL PSI.PCL > NUL
copy DOC.PS PSI.PS > NUL
echo === PSI: CEGWRITE PSI.MD K=PSI.KEY PCL >> TSTWRITE.TXT
type VPI.TXT >> TSTWRITE.TXT

echo test 33 of 37: ESC PSI.MD K=ESC.KEY 9H PCL
..\CEGWRITE PSI.MD K=ESC.KEY 9H PCL > VES.TXT
copy DOC.ESC ESC.ESC > NUL
echo === ESC: CEGWRITE PSI.MD K=ESC.KEY 9H PCL >> TSTWRITE.TXT
type VES.TXT >> TSTWRITE.TXT

echo test 34 of 37: DE DE.MD K=DE.KEY PCL
..\CEGWRITE DE.MD K=DE.KEY PCL > VDE.TXT
copy DOC.PCL DE.PCL > NUL
copy DOC.PS DE.PS > NUL
copy DOC.ESC DE.ESC > NUL
echo === DE: CEGWRITE DE.MD K=DE.KEY PCL >> TSTWRITE.TXT
type VDE.TXT >> TSTWRITE.TXT

echo test 35 of 37: DEH DEH.MD K=DEH.KEY S=DE_DE.DCT PCL
..\CEGWRITE DEH.MD K=DEH.KEY S=DE_DE.DCT PCL > VDH.TXT
copy DOC.PCL DEH.PCL > NUL
echo === DEH: CEGWRITE DEH.MD K=DEH.KEY S=DE_DE.DCT PCL >> TSTWRITE.TXT
type VDH.TXT >> TSTWRITE.TXT

echo test 36 of 37: GIF GIF.MD K=GIF.KEY PCL
..\CEGWRITE GIF.MD K=GIF.KEY PCL > VGI.TXT
copy DOC.PCL GIF.PCL > NUL
echo === GIF: CEGWRITE GIF.MD K=GIF.KEY PCL >> TSTWRITE.TXT
type VGI.TXT >> TSTWRITE.TXT

echo test 37 of 37: HL HL.MD K=HL.KEY PCL
..\CEGWRITE HL.MD K=HL.KEY PCL > VHL.TXT
copy DOC.PCL HL.PCL > NUL
copy DOC.PS HL.PS > NUL
echo === HL: CEGWRITE HL.MD K=HL.KEY PCL >> TSTWRITE.TXT
type VHL.TXT >> TSTWRITE.TXT

echo startup times
echo === startup times: the welcome page, then BIG.MD >> TSTWRITE.TXT
..\CEGWRITE K=QUIT.KEY T >> TSTWRITE.TXT
..\CEGWRITE BIG.MD K=QUIT.KEY T >> TSTWRITE.TXT

echo === RF.PCL and RF2.PCL (must be equal) >> TSTWRITE.TXT
dir RF*.PCL | find "PCL" >> TSTWRITE.TXT
fc /b RF.PCL RF2.PCL > FCRF.TXT
echo (the byte compare is in FCRF.TXT) >> TSTWRITE.TXT
echo === swap file test (must name the swap file) >> TSTWRITE.TXT
find "swap file" VW.TXT >> TSTWRITE.TXT
echo === summary: every "x of y" must have x = y >> TSTWRITE.TXT
for %%f in (V*.TXT) do find "equal" %%f >> TSTWRITE.TXT
cd ..
echo Done: see TST\TSTWRITE.TXT
goto end

:prpcl
echo Printing one page (DE.MD) to LPT1 PCL
..\CEGWRITE DE.MD K=PRN.KEY PCL
cd ..
goto end
:prps
echo Printing one page (DE.MD) to LPT1 PS
..\CEGWRITE DE.MD K=PRN.KEY PS
cd ..
goto end
:pr9
echo Printing one page (DE.MD) to LPT1 9
..\CEGWRITE DE.MD K=PRN.KEY 9
cd ..
goto end
:pr9h
echo Printing one page (DE.MD) to LPT1 9H
..\CEGWRITE DE.MD K=PRN.KEY 9H
cd ..
goto end
:prfont
echo Printing TST\SERIF.MD to LPT1, Sans then Serif %2
..\CEGWRITE SERIF.MD K=PRN.KEY %2
..\CEGWRITE SERIF.MD K=PRN.KEY SERIF %2
cd ..
goto end
:usage
cd ..
echo Usage: TSTWRITE [P / PS / 9 / 9H / F / F PCL]
goto end
:nofile
echo CEGWRITE.EXE, .OVR, .FNT, .PCF and TST\ (BIG.PGM, the GIFs, every .KEY) needed here
:end
