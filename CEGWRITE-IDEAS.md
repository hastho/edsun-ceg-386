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
- [ ] **PostScript for the 5MP** as an alternative: needs our own fonts
      (Type 3 bitmaps), because DejaVu is not metric-compatible with the
      printer's Times and Helvetica.
- [ ] **Epson 9-pin graphics for the Seikosha SP-1900**: the page rendered
      as 1-bit bands, 120×72 dpi in one pass, or 120×216 / 240×216 in three
      passes with 1/216-inch line feeds; glyphs rendered for the printer
      resolution. As Signum!, GEOS and First Publisher did.
- [ ] Headers and footers, page numbers on the page.
- [ ] Other page sizes (Letter), margins as settings.
- [ ] Coloured text: printed black (as WordPerfect did); maybe grey
      halftones as an option.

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
- [ ] German (DE_DE.DCT exists): needs accented letters in the text,
      the glyph sets and the printer fonts first (GEOS character codes in
      the dictionary).
- [ ] Hyphenation from the matching `.HYP` file (same format, break
      positions per word) and a thesaurus from `.THS`.

## 3. Bigger documents

- [ ] Cheap step: text and attribute arrays to the full 65,520 characters
      (now 30,000, about 10–15 pages), lines from 2,500 up.
- [ ] Real step: the text in EMS in 4 KB blocks (a piece table or a
      block list, like Word 5 and WordPerfect 5.1, which spilled to disk).
      Every text access through an accessor: layout, search, Markdown,
      undo. The biggest refactor here.

## 4. More Markdown

- [ ] Horizontal rule `---`: draw a rule.
- [ ] Bullet and numbered lists: a hanging indent per paragraph (the
      reader already parses them).
- [ ] Block quotes: an indent and a grey bar.
- [ ] Headings 3–6 mapped onto the four sizes.
- [ ] Underline and strikethrough: an extra attribute byte or a style
      table.
- [ ] Tables: fixed column tabs, the 1991 answer.

## 5. Editing

- [ ] Full justification: pen positions are in 1/64 px, so the spaces can
      be spread smoothly.
- [ ] Reveal Codes (Alt+F3), WordPerfect's best-known feature: the
      Markdown codes in a lower pane.
- [ ] Search and replace.
- [ ] Undo of the last action.
- [ ] Word count.
- [ ] Tabs and a ruler.

## 6. System

- [ ] Mouse (INT 33h): a software pointer, re-encoding the rows under it
      (PutRow's checksums keep that cheap).
- [ ] TP6 overlays (`{$O+}`, `OvrInitEMS`): units loaded from EMS when
      called, to keep the code segment and conventional memory in bounds
      as printing and spelling grow.
