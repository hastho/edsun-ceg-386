@echo off
rem CAPACAD.BAT - ACADCEG round 4: benchmarks to text files (MS-DOS 5.0).
rem No captures needed, just let it run (about a minute).
echo Benchmark, default view ...
ACADCEG C B
copy ACADCEG.BEN BENCH_C.TXT
echo Benchmark, zoom 140 twist 12 ...
ACADCEG C Z140 T12 B
copy ACADCEG.BEN BENCH_CT.TXT
echo Dump for the byte check ...
ACADCEG C Z140 T12 D
type BENCH_C.TXT
type BENCH_CT.TXT
echo All done: bring back BENCH_C.TXT, BENCH_CT.TXT and ACADCEG.VRM
