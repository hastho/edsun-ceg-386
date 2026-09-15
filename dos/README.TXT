STAGE 6 DOS HANDOFF
====================
GO.BAT       TPC quick build of the two stage-6 targets
BUILD.BAT    TPC build of all demos, logs to *.LOG
FRACTAL.PAS  Mandelbrot smooth-gradient via CEG mode D
RAYDEMO.PAS  Ray-traced CEG scene (sphere + plane + sun)
CEGMODE.INC  CEG mode-byte table for ADV7141/7146/7148 (shared)
CEGRASTR.INC CEG mode D encoder pass (shared by FRACTAL + RAYDEMO)
BIOSGRAF.INC BIOS INT 10h graphics helpers

All sources CRLF. Validated on the Linux side with FPC 3.2.2:
renders are pixel-identical to the Linux preview (cmp = 0).

ON THE ECS PC:
1. GO.BAT       (tpc FRACTAL.PAS + tpc RAYDEMO.PAS)
2. FRACTAL.EXE  (Mandelbrot render, status lines 25/26)
3. RAYDEMO.EXE  (ray-traced render, status lines 25/26)
4. Copy FRACTAL.LOG RAYDEMO.LOG back after the run
