# CEGWRITE: ideas for a more complete "what if, 1991" word processor

Collected 2026-12-13. The machine is the target: a 386 with Turbo Pascal 6
(64 KB code per unit, 64 KB per heap block, about 280 KB of heap), LIM EMS
(1.7 MB free after the glyph sets), a WD90C00 + Edsun CEG at 640×480, a
NetWare-captured HP LaserJet 5MP on LPT1 and a Seikosha SP-1900 9-pin printer.

Order agreed: page layout, print preview and PCL printing first (built
2026-12-13; the test page printed correctly on the LaserJet 5MP), then
the spell checker (built 2026-12-14).

## 1. Pages and printing

- [x] **Page model**: A4 (default), at 75 dpi on screen, so a screen
      pixel is exactly 4 printer dots at 300 dpi. Margins, page breaks
      (lines are never split), page numbers in the status bar (Pg).
- [x] **Soft page breaks in the edit view**: a thin desk-coloured gap,
      as WordPerfect's draft view showed a dashed line.
- [x] **Print preview** (Shift+F7, as WordPerfect's View Document): two A4
      pages side by side at half size. The screen glyphs are reduced
      2:1 in linear light: greyed-out text that CEG shows with
      anti-aliasing.
- [x] **PCL 5 printing to the LaserJet 5MP**: 300 dpi bitmap soft fonts
      made from DejaVu (MKPCL.PY), downloaded once per job; their advance
      widths are set to the screen widths at print time, so line breaks
      match the screen exactly. Images as PCL raster graphics, error
      diffused at 150 dpi. Output to LPT1 through DOS in raw mode (the
      NetWare capture sees it), then the capture is flushed so the job
      starts at once; or to a file for `COPY /B`.
- [x] **PostScript for the 5MP** as an alternative: the same 300 dpi
      bitmaps as Type 3 fonts (imagemask procedures, the screen advances
      as widths), rules as rectfill, colours as setgray.  A file name
      ending in `.PS` in the preview's F, or the `PS` switch for LPT1.
- [x] **Epson 9-pin graphics for the Seikosha SP-1900**: the page drawn
      once per band of the printer's passes, 120×216 (switch `9`, three
      passes 1/216 inch apart), 240×216 (`9H`, even and odd columns in
      separate passes, as quadruple density needs) or 120×72 (`9D`, one
      pass); the 300 dpi glyphs sampled at the printer's dots, images and
      greys an ordered dither.  A file name ending in `.ESC` in the
      preview's F.  As Signum!, GEOS and First Publisher did.
- [x] **A header and page numbers** (Shift+F8 H / N): a line of body
      text in the top margin, the number bottom centre, bottom right or
      top right; in the preview and in print.
- [x] **Letter paper and margins** (Shift+F8 P / M), in mm; the whole
      document is laid out again, EMS segments included.  The settings
      are kept in the Markdown file as a comment on its first line,
      `<!-- cegwrite: numbers=bottom; margins=25,25,30,30 -->`.
- [x] Coloured text: printed black (as WordPerfect did), or as grey
      halftones (Shift+F8 G, kept as `greys`): each colour's luminance
      gives a 90/70/45/30 % shade, PCL `*c#G`, PostScript `setgray`,
      a Bayer pattern on the 9-pin.

## 2. Spelling

Built 2026-12-14 (CEGSPELL), from an OpenSpellGEOS dictionary instead of
a Bloom filter: the `.DCT` file is read in place (index in the heap,
leaves cached in EMS), so there are no false "correct" answers and
suggestions come from real words.

- [x] **Check as you type, 1st Word Plus style**: a beep at the end of a
      word that is not in the dictionary.
- [x] Misspelled words marked with a red wave, worked out when a line is
      drawn (the attribute byte is full).
- [x] Suggestions: every one-edit variant looked up, the usual slips
      first, then two-edit words from the neighbouring leaves (F10).
- [x] A user dictionary file (`CEGWRITE.DIC`) and ignore for the session.
- [x] Word lists: OpenSpellGEOS EN_GB / EN_US (SCOWL-derived); not
      committed, `make EN_GB.DCT` takes them from the release.
- [x] German (`S=DE_DE.DCT`, with its `.HYP` and `.THS`): the text is
      Latin-1, and 32 letters beyond ASCII have glyphs on screen and in
      the printer fonts (ÄÖÜäöüß, French and Spanish accents, § ° £ « »);
      the PCL fonts are 8-bit, symbol set 0N.  Typed in code page
      850/437, plain text read and written in it, Markdown in UTF-8.  The
      dictionaries' GEOS (Mac Roman) codes are converted at the spelling
      unit's edges, with case tables for the accented letters;
      suggestions also try ä ö ü ß for ae oe ue ss (Maedchen → Mädchen).
- [x] Hyphenation from the matching `.HYP` file (Shift+F8 Y, kept as
      `hyphenate` in the settings comment): a word that does not fit is
      broken at its last break that leaves room for the hyphen, on the
      screen, in the preview and in print; no character is added to the
      text.  `make EN_GB.HYP`.
- [x] A thesaurus from `.THS` (Alt+F1, WordPerfect's key): the meanings
      of the word at the cursor one at a time, Enter puts the chosen
      synonym in its place.  `make EN_GB.THS`.

## 3. Bigger documents

- [x] A window of the document in the heap, the rest in EMS as segments
      of whole paragraphs on two stacks (WordPerfect 5.1 style), with
      line heights and page positions kept so that paging needs no
      relayout. Load, save, preview, print and F10 walk the whole
      document (`CEGSTORE.PAS`).
- [x] Without EMS (or with `W`) the segments go to two swap files,
      CEGWRITE.SW0 / .SW1, that grow at their ends; deleted on exit.
- [x] Search and replace across the whole document; Ctrl+A in a
      document larger than the window selects all of it: a style key
      (bold, italic, underline, strike, colour, F5 to F8) then works
      through it a window at a time, Del clears it (the clipboard is
      one window, so cut and copy say no).
- [x] Larger `.CGW` files: CGW2 holds the whole document, all eight image
      names, the style slots and the page settings (CGW1 still loads).

## 4. More Markdown

- [x] Horizontal rule `---` (Alt+H): a grey rule.
- [x] Bullet and numbered lists (Alt+L), two levels (Tab / Shift+Tab):
      a hanging indent per paragraph, kept as a format code at the
      paragraph's start; numbers counted when drawn, across the window.
- [x] Block quotes (Alt+Q), two levels: an indent and a grey bar.
- [x] Headings 3–6: heading 3 in its own size, 4–6 as bold body text.
- [x] Underline and strikethrough (Alt+U, Alt+K): the colour nibble
      became a slot in a 16-entry style table per document (colour,
      underline, strike); slots nothing uses are reclaimed (text, EMS
      segments, clipboard, undo logs).  Markdown `<u>` and `~~`;
      rectangles in PCL.
- [x] Tables (Alt+T): fixed column tabs, the 1991 answer.  A table row
      is a paragraph with a format code; its tabs jump to equal columns
      (one more than its tabs), with grey lines between them and under
      the first row.  Enter in a row starts one with as many cells, in
      an empty row it ends the table.  Markdown: GFM pipe tables, the
      first row the header.

## 5. Editing

- [x] Full justification (Alt+J): the spaces get the line's spare
      width in 1/64 px, on screen and in print.
- [x] Reveal Codes (Alt+F3), WordPerfect's best-known feature: the
      cursor's paragraph in a lower pane with [Bold] [bold], [Und],
      colours, [Bullet], [SRt] and [HRt], the cursor as a block.  The
      pane sits in the scrolling area, so while it is open moves redraw
      (rows that did not change are skipped) instead of scrolling.
- [x] Find, find again, replace (Ctrl+F / G / R), across the window
      and the EMS segments.
- [x] Undo of the last action, with redo (Ctrl+Z), 200 steps.
- [x] Word count (Ctrl+W).
- [x] Tabs and a ruler: Tab types a real tab, to stops every 12.7 mm
      (Shift+F8 T, kept in the file's settings comment); `&#9;` in
      Markdown.  The ruler is the Reveal Codes bar: margins, the line's
      indent and its stops or columns.

## 6. System

- [x] Mouse (INT 33h): click, drag to select, Shift+click, double click
      for a word, drag past the edge to scroll.  The pointer goes into
      each row in PutRow as solid pixels; after each run of them the
      next two pixels get the blend latches the row had there, so the
      codes after it decode as before (over text, images and the bar).
      Motion in mickeys: the driver's own positions are text cells in
      a mode it does not know.
- [x] TP6 overlays: CEGMD and CEGPRN share a 16 KB buffer, loaded from
      `CEGWRITE.OVR` (8.6 KB more heap).  From disk, not `OvrInitEMS`,
      which would map pages into the frame CEGEMS keeps its own in; the
      two units never call each other, so a load or a print job reads
      its unit once.
