==================================================================
  original_ct/  --  reference captures of the c't 11/91 Kalwa demos
==================================================================

Source:  Achim Kalwa, "Alles paletti", c't 11/91 (Heise Verlag)
         Kasten 8 (CEG_DEMO), Kasten 9 (EDP_DEMO), Kasten 10
         (BIOSGRAF.INC).

The listings themselves are not included (copyright Heise); type
them in from the magazine.  They build with TPC on real DOS only
(TP Graph / BIOS calls, no ptcgraph path).

Captures from the ADV7146KN50 hardware, the ground truth for the
FPC true-colour emulation in the parent directory:

  ceg_demo_ref.png      CEG_DEMO: top line Bresenham staircase,
                        bottom line CEG Mode C anti-aliased
  edp_demo_ref_raw.png  EDP_DEMO phase 1: EDP opcodes in VRAM
                        (coloured speckles, CEG off)
  edp_demo_ref_edp.png  EDP_DEMO phase 2: red->blue gradient from
                        a single palette entry (Mode D + EDP)
==================================================================
