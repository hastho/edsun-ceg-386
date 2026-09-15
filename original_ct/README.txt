==================================================================
  original_ct/  --  Original c't 11/91 Kalwa CEG demos (DOS/TPC)
==================================================================

Source:  Achim Kalwa, "Alles paletti", c't 11/91 (Heise Verlag)
         Kasten 8 (CEG_DEMO), Kasten 9 (EDP_DEMO), Kasten 10
         (BIOSGRAF.INC).

Contents
--------
  CEG_DEMO.PAS   Kasten 8 - diagonal line with/without CEG Mode C
                 anti-aliasing (640x480 16-colour, VGAHi + BGI).
  EDP_DEMO.PAS   Kasten 9 - dynamic palette reload via EDP escape
                 code (320x200 256-colour, mode 13h via BIOS).
                 Restored to original article listing (FPC ifdefs
                 and English comments stripped).
  BIOSGRAF.INC   Kasten 10 - BIOS graphics helpers (SetVideoMode,
                 SetPixel via INT 10h).
  CEGMODE.INC    CEG driver include from repo commit 95c3bc7
                 (pre-true-colour-rasterizer).  HARDWARE path only
                 under TPC; has been hardware-validated on the
                 ADV7146KN50.  This INC has evolved from the original
                 Kalwa article but is backward-compatible with the
                 original API (SetCegMode, SetVideoMode, SetPixel).

Build on real DOS hardware
--------------------------
  Copy this entire directory to the DOS machine and run:

    TPC CEG_DEMO.PAS
    TPC EDP_DEMO.PAS

  Both produce .EXE files.  Run them directly on the VGA+CEG system.

  CEG_DEMO:
    Adjust BGIPath (line 29) to your EGAVGA.BGI directory, or set
    to '' if EGAVGA.BGI is in the current directory.
    Shows two diagonal lines:
      Top    : normal Bresenham (stair-step aliasing)
      Bottom : CEG Mode C anti-aliased (smooth edge)
    ESC to quit.

  EDP_DEMO:
    Phase 1: writes EDP opcodes into VRAM (coloured speckles)
    ENTER  : activates CEG Mode D + EDP
    Phase 2: smooth red->blue gradient from a single palette entry
    ENTER  : deactivates CEG, restores text mode

  NOTE: These do NOT compile under FPC (they use TP Graph / BIOS
  direct, not ptcgraph).  TPC on real DOS only.

Reference capture
-----------------
  After running on real HW, photograph or screen-capture:
    ceg_demo_ref.png   (CEG_DEMO showing the two diagonal lines)
    edp_demo_ref.png   (EDP_DEMO phase 2 showing the red->blue
                        gradient)
  These become the ground-truth for validating the FPC true-colour
  emulation in the parent directory.
==================================================================
