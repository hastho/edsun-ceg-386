{===================================================================
  CEGWRITE.PAS -- a word processor with hardware anti-aliased text
                  and greyscale images on the Edsun CEG/DAC

  640x480 in 256 colours (WD90C00 mode $5F, bank switched as in
  FRAC640), CEG Mode 15 (Advanced-8 + DPL).  Text is DejaVu Sans and
  Sans Mono, pre-rendered with the fonts' TrueType hinting into
  CEGWRITE.FNT (MKGLYPH.PY wp); the RAMDAC blends every glyph edge.
  Images are GIF (colours shown as greys) or 8-bit greyscale PGM files.

  Keys:  arrows, Home/End, PgUp/PgDn, Ctrl+Home/End   move
         Shift + a move key (or Alt+M, then move), the mouse  select
         Ctrl+A select all, Ctrl+X/C/V cut/copy/paste, Ctrl+Z undo
         Ctrl+F/G/R find, again, replace   Ctrl+W word count
         Enter, Backspace, Del, Tab (to the next tab stop)
         F1 help  F2 save  F3 open  F4 insert image  F9 repaint
         F5 normal  F6 heading 1  F7 heading 2  F8 mono  (paragraph)
         Alt+B bold  Alt+I italic  Alt+U underline  Alt+K strike
         Alt+C colour  Alt+P highlight  (selection, or what you type next)
         Alt+L list  Alt+Q quote  Alt+T table  Alt+H rule  Alt+J justify
         Alt+F3 Reveal Codes  Alt+F1 thesaurus  Alt+G image gamma
         Shift+F8 format (justify, hyphenate, grey, page numbers,
         header, margins, tabs, paper)
         Shift+F7 print preview, F10 spelling, Alt+S spelling on/off
         Esc quit
         Accented letters as typed (code page 850 or 437)
  Command line:  CEGWRITE [file] [K=script] [S=dictionary] [switches]
         file   .MD (Markdown) or .CGW document, any other name as
                plain text (code page 850)
         K=     play keys from a file: text as typed, [name] for a
                key: [L] [R] [U] [D] [HOME] [END] [PGUP] [PGDN] [DEL]
                [BS] [ENTER] [TAB] [ESC] [F1]..[F10] [^A] [^C] [^X]
                [^V] [AB] [AI] [AC] [AM] [AS] [SF7] [SF8] [AF1] [AF3]
                [S+] [S-] (shift), [#228] a Latin-1 letter, [Q] quit
         S=     OpenSpellGEOS dictionary (default EN_GB.DCT, with its
                .HYP and .THS; S=DE_DE.DCT German; S= none)
         PS     print PostScript (the default; or a file name ending .PS)
         PCL    print PCL 5 instead (or a file name ending .PCL)
         SERIF  body text in DejaVu Serif (headings stay Sans)
         9      print to an Epson 9-pin (Seikosha SP-1900) at 120 dpi;
                9H 240 dpi, 9D draft 72 dpi down (or a name ending .ESC)
         W      without EMS: the long document in swap files
         T      at exit, the time of each startup step
         E      leave EMS alone (documents end at the window)
         G0..G3 image gamma 1.0 / 1.3 / 1.6 / 2.0
         B      benchmark: full redraws and line redraws, then quit
                and print the times
         R      reference: Pascal glyph blit and encoder (the DOS
                build uses assembly), for comparison
         D      write every encoded row to CEGWRITE.VRM
  Files: CEGWRITE.EXE, CEGWRITE.OVR (the overlaid units CEGMD,
         CEGPRN and CEGGIF), CEGWRITE.FNT (MKGLYPH.PY wp), CEGWRITE.PCF
         (MKPCL.PY), a dictionary, SPHERES.PGM

  Text encoding (as CEGTX640, measured on the hardware 2026-12-09):
  every run of covered pixels gets [BG] [FG] 223 in front and 223
  after it; coverage goes through the measured code curve.  Text
  colour and background are per column within a line, so the row
  splits into segments of one colour pair (page, selection, colour
  changes); runs never cross a segment boundary.  A run that starts
  too close to the previous one overwrites its last pixels with the
  set-up pair.

  Speed: only lines that changed are drawn again; glyph coverage is
  added and rows are encoded in assembly (BlitGlyph, EncodeSeg,
  FirstDiff; the
  Pascal versions are the reference); each image is encoded once
  when it is loaded, and lines show the cached rows.

  Images: entries 16..190 hold a grey ramp, and CegEncodeRange
  (CEGRASTR.INC) writes each row as runs of two neighbouring ramp
  entries plus blend codes, so gradients have sub-entry steps.  An
  image is at most 512 x 400 pixels and 64000 bytes; larger files are
  reduced by whole factors as they load.

  Document file (.CGW): 'CGW3', length (u32), all text bytes, all
  attribute bytes, 8 image file names (80 bytes each, Pascal
  strings), the 16 style slots, the page settings and the header,
  then per image slot width and height (u16, 0 = empty) and the
  encoded rows, so opening needs neither the PGM nor the encoder
  (CGW2 without the images and CGW1, one window of text and 3
  images, still open).
  Text: Latin-1 (ASCII 32..126 and the letters with glyphs), #13
  ends a paragraph, #1 is an image (its attribute byte is the image
  slot), #2 a paragraph format code, #9 a tab.  Attribute: bits 0-3 colour,
  bit 4 bold, bit 5 italic, bits 6-7 style (normal, heading 1,
  heading 2, mono).

  Build: FPC:  make CEGWRITE        (Linux preview, VESA 640x480)
         TPC:  tpc CEGWRITE.PAS     (real DOS; needs CEGWRITE.FNT)
  Hardware: ECS 386A / 386DX-25 / IIT 3C87 / WD90C00 / ADV7146KN50
===================================================================}

PROGRAM CEGWRITE;

{$I CEGWDEF.INC}

{$IFNDEF FRONTLINUX}
  {$M 16384, 0, 655360}
{$ENDIF}

USES
  {$IFDEF FRONTLINUX}
  cthreads,
  ptccrt,
  ptcgraph,
  {$ELSE}
  Overlay,
  CEGOVR,                          { first: OvrInit before CEGPRN starts }
  Crt,
  Dos,
  {$ENDIF}
  CEGVID, CEGMD, CEGEMS, CEGPRN, CEGSPELL, CEGSTORE, CEGWBASE, CEGGIF, CEGWDOC;

{$IFNDEF FRONTLINUX}
{$O CEGMD}
{$O CEGPRN}
{$O CEGGIF}
{$ENDIF}

{ ===============================================================
  The welcome document
  =============================================================== }
PROCEDURE Add(S : STRING; A : Byte);
VAR I : Integer;
BEGIN
  for I := 1 to Length(S) do
    if TLen < MAX_TEXT then
    begin
      Txt^[TLen] := S[I];
      Att^[TLen] := A;
      Inc(TLen);
    end;
END;

PROCEDURE Welcome;
CONST
  N = $00;  H1 = $40 OR A_BOLD;  H2 = $80 OR A_BOLD;  M = $C0;
VAR Y : Integer;
BEGIN
  NewDoc;
  Y := MdSlot(0, 1 SHL ST_HLSH);   { black on yellow }
  if Y < 0 then Y := 0;
  Add('CEGWRITE' + CH_PARA, H1 OR 1);
  Add('Every glyph on this page is anti-aliased by the RAMDAC. The Edsun ' +
      'CEG/DAC of 1991 blends two palette colours whenever it meets one of ' +
      '32 blend codes in the pixel stream, ', N);
  Add('so text keeps 16 palette entries for its colours and still gets 32 ' +
      'grey steps on every edge, in any colour on any background.' +
      CH_PARA, N);
  Add('Writing' + CH_PARA, H2);
  Add('Type as usual. Select with Shift and the arrow keys (or Alt+M), ' +
      'then cut, copy and paste with Ctrl+X, Ctrl+C and Ctrl+V. ', N);
  Add('Text can be ', N);
  Add('bold', N OR A_BOLD);
  Add(', ', N);
  Add('italic', N OR A_ITAL);
  Add(', ', N);
  Add('both', N OR A_BOLD OR A_ITAL);
  Add(', and in ', N);
  Add('red', N OR 4);
  Add(', ', N);
  Add('green', N OR 2);
  Add(', ', N);
  Add('blue', N OR 1);
  Add(' or any other of the 16 VGA colours (Alt+C). Alt+P ', N);
  Add('highlights text', N OR Y);
  Add(' in yellow or green, and the CEG blends every letter into its ' +
      'highlight as well. F5 to F8 set the style of a paragraph:' +
      CH_PARA, N);
  Add('F8: DejaVu Sans Mono for listings, 13 px' + CH_PARA, M);
  Add('Greyscale images' + CH_PARA, H2);
  Add('F4 inserts a GIF or an 8-bit greyscale PGM file, in grey. Each ' +
      'image row is encoded once, when the image loads: ', N);
  Add('runs of two neighbouring entries of a grey ramp plus blend codes, ' +
      'so gradients get steps finer than the palette has.' + CH_PARA, N);
END;

PROCEDURE WelcomeImage;
VAR
  T : ARRAY[0..1] OF Char;
  A : ARRAY[0..1] OF Byte;
BEGIN
  if LoadImage('SPHERES.PGM', 0) then
  begin
    T[0] := CH_IMG;  A[0] := 0;
    T[1] := CH_PARA;  A[1] := 0;
    Move(T, Txt^[TLen], 2);
    Move(A, Att^[TLen], 2);
    TLen := TLen + 2;
    Add('SPHERES.PGM, 320 x 200, ray traced by MKIMAGE.PY. The page uses ' +
        'the 16 VGA colours for text and 175 grey ramp entries for images; ',
        A_ITAL OR 8);
    Add('Mode D has 223 solid colours, and the blends need none.' + CH_PARA,
        A_ITAL OR 8);
  end;
  Msg := 'F1 for help';
  Modified := False;
END;

{ ===============================================================
  Keyboard and scripts
  =============================================================== }
PROCEDURE LoadScript(Name : STRING);
VAR
  F : FILE;
  Got : Word;
BEGIN
  Assign(F, Name);
  {$I-}
  Reset(F, 1);
  {$I+}
  if IOResult <> 0 then Fail('cannot open script ' + Name);
  GetMem(ScrBuf, 16384);
  BlockRead(F, ScrBuf^, 16384, Got);
  Close(F);
  ScrLen := Got;  ScrPos := 0;  ScriptOn := True;
END;

FUNCTION ScriptKey : Word;
VAR
  T : STRING;
  C : Char;
  K : Word;
  P, E : Integer;
BEGIN
  K := K_NONE;
  while (K = K_NONE) and (ScrPos < ScrLen) do
  begin
    C := Chr(ScrBuf^[ScrPos]);
    Inc(ScrPos);
    if C = '[' then
    begin
      T := '';
      while (ScrPos < ScrLen) and (Chr(ScrBuf^[ScrPos]) <> ']') do
      begin
        T := T + UpCase(Chr(ScrBuf^[ScrPos]));
        Inc(ScrPos);
      end;
      Inc(ScrPos);
      if (Copy(T, 1, 3) = 'MD ') or (Copy(T, 1, 3) = 'MM ') then
      begin
        { a mouse event at x,y }
        P := Pos(',', T);
        Val(Copy(T, 4, P - 4), MseX, E);
        Val(Copy(T, P + 1, 10), MseY, E);
        if T[2] = 'D' then
        begin
          MseB := 1;  K := K_MDOWN;
        end
        else if MseB = 1 then K := K_MDRAG
        else K := K_MMOVE;
      end
      else if T = 'MU' then
      begin
        MseB := 0;  K := K_MUP;
      end
      else if T = 'L' then K := K_LEFT
      else if T = 'R' then K := K_RIGHT
      else if T = 'U' then K := K_UP
      else if T = 'D' then K := K_DOWN
      else if T = 'HOME' then K := K_HOME
      else if T = 'END' then K := K_END
      else if T = 'PGUP' then K := K_PGUP
      else if T = 'PGDN' then K := K_PGDN
      else if T = 'CHOME' then K := K_CHOME
      else if T = 'CEND' then K := K_CEND
      else if T = 'DEL' then K := K_DEL
      else if T = 'BS' then K := 8
      else if T = 'ENTER' then K := 13
      else if T = 'TAB' then K := 9
      else if T = 'ESC' then K := 27
      else if (Length(T) = 2) and (T[1] = '^') and (T[2] >= 'A') and
              (T[2] <= 'Z') then
        K := Ord(T[2]) - 64                    { [^A] .. [^Z]: Ctrl }
      else if T = 'AB' then K := K_ALTB
      else if T = 'AI' then K := K_ALTI
      else if T = 'AC' then K := K_ALTC
      else if T = 'AG' then K := K_ALTG
      else if T = 'AM' then K := K_ALTM
      else if T = 'AL' then K := K_ALTL
      else if T = 'AQ' then K := K_ALTQ
      else if T = 'AH' then K := K_ALTH
      else if T = 'STAB' then K := K_STAB
      else if T = 'AJ' then K := K_ALTJ
      else if T = 'SF8' then K := K_SF8
      else if T = 'AF3' then K := K_AF3
      else if T = 'AF1' then K := K_AF1
      else if (Length(T) >= 2) and (T[1] = '#') then
      begin
        Val(Copy(T, 2, 3), K, E);               { [#228]: a Latin-1 code }
        if E <> 0 then K := K_NONE;
      end
      else if T = 'AT' then K := K_ALTT
      else if T = 'AU' then K := K_ALTU
      else if T = 'AK' then K := K_ALTK
      else if T = 'AP' then K := K_ALTP
      else if T = 'S+' then K := K_SHON
      else if T = 'S-' then K := K_SHOFF
      else if T = 'Q' then K := K_QUIT
      else if T = 'V' then K := K_VERIFY
      else if T = 'P' then K := K_SHOT
      else if T = 'RT' then K := K_RT
      else if T = 'SF7' then K := K_SF7
      else if T = 'AS' then K := K_ALTS
      else if (Length(T) >= 2) and (T[1] = 'F') then
      begin
        if T = 'F10' then K := K_F10
        else K := K_F1 + Ord(T[2]) - Ord('1');
      end;
    end
    else if (GlyOf[C] <> 255) then
      K := Ord(C);
  end;
  if K = K_NONE then ScriptOn := False;
  ScriptKey := K;
END;

{ a capital, Latin-1 too }
FUNCTION UpL1(C : Char) : Char;
BEGIN
  if ((C >= 'a') and (C <= 'z')) or ((C >= #$E0) and (C <= #$FE) and (C <> #$F7)) then
    UpL1 := Chr(Ord(C) - 32)
  else
    UpL1 := C;
END;

{ a key that types a character: one with a glyph }
FUNCTION IsTyped(K : Word) : Boolean;
BEGIN
  IsTyped := (K >= 32) and (K < 256) and (GlyOf[Chr(K)] <> 255);
END;

FUNCTION GetKey : Word;
VAR
  C : Char;
  K : Word;
BEGIN
  {$IFDEF HARDWARE}
  if Beeping then
  begin
    while not KeyPressed and (GetTicks - BeepT < 2) do;
    NoSound;
    Beeping := False;
  end;
  {$ENDIF}
  K := K_NONE;
  if ScriptOn then K := ScriptKey;
  {$IFDEF HARDWARE}
  if (K = K_NONE) and MouseWanted and MouseOk then
    while (K = K_NONE) and not KeyPressed do K := MousePoll;
  {$ENDIF}
  if K = K_NONE then
  begin
    C := ReadKey;
    if C = #0 then K := 256 + Ord(ReadKey)
    else if C >= #128 then
    begin
      { a letter of the DOS code page: its Latin-1 code, if it has a glyph }
      {$IFDEF HARDWARE}
      if DosToL1[C] <> #0 then K := Ord(DosToL1[C]) else K := K_NONE;
      {$ELSE}
      K := Ord(C);
      {$ENDIF}
    end
    else K := Ord(C);
  end;
  GetKey := K;
END;

FUNCTION ShiftDown : Boolean;
BEGIN
  {$IFDEF HARDWARE}
  ShiftDown := ScriptShift or MarkMode or ((Mem[$0040 : $0017] AND 3) <> 0);
  {$ELSE}
  ShiftDown := ScriptShift or MarkMode;
  {$ENDIF}
END;

{ a line of input in the status bar; '' if Esc }
FUNCTION Prompt(Q, Def : STRING) : STRING;
VAR
  S : STRING;
  K : Word;
  Done, Fresh : Boolean;
BEGIN
  S := Def;  Done := False;  Fresh := True;
  repeat
    DrawBar(STAT_Y, '~e^' + Q + '^~f ' + S + '_', 'Enter OK   Esc cancel');
    K := GetKey;
    { typing replaces the suggestion; Backspace edits it }
    if Fresh and IsTyped(K) then S := '';
    Fresh := False;
    if K = 13 then Done := True
    else if (K = 27) or (K = K_QUIT) then
    begin
      S := '';  Done := True;
    end
    else if K = 8 then
    begin
      if Length(S) > 0 then Delete(S, Length(S), 1);
    end
    else if IsTyped(K) and (Length(S) < 60) then
      S := S + Chr(K);
  until Done;
  Prompt := S;
END;

{ ===============================================================
  Help page
  =============================================================== }
PROCEDURE SaveShot; FORWARD;

PROCEDURE ShowHelp;
CONST
  NH = 44;                         { two pages of 22 lines }
  HL : ARRAY[0..NH - 1] OF STRING[80] = (
    '^CEGWRITE keys^  (1 of 2)',
    '',
    '^Arrows, Home, End, PgUp, PgDn^   move; Ctrl+Home/End: start/end',
    '^Shift^ + a move key   select (or ^Alt+M^, then move; again to stop)',
    '^Mouse^: click, drag to select, double click a word, Shift+click',
    '^Ctrl+A^ select all    ^Ctrl+X / C / V^ cut, copy, paste',
    '^Enter^ new paragraph  ^Tab^ a tab  ^Backspace, Del^ delete',
    '^Ctrl+Z^ undo the last action (again: redo)',
    '^Ctrl+F^ find   ^Ctrl+G^ find again   ^Ctrl+R^ replace   ^Ctrl+W^ count',
    '',
    '^F2^ save: .MD = Markdown with styles and images, .TXT = plain',
    '^F3^ open a Markdown (.MD), text or old .CGW document',
    '^F4^ insert an image (GIF or PGM, shown in grey)   ^F9^ repaint',
    '^Shift+F7^ preview: ^P^ prints, ^F^ to a file (.PS PostScript, .ESC Epson)',
    '^F10^ spelling: the next unknown word, with suggestions  ^Alt+S^ on/off',
    '^Alt+F1^ thesaurus: other words for the one at the cursor',
    'Long documents: with EMS 4.0 only part of the text is in memory;',
    'the rest waits in EMS or a swap file: far larger than 30 KB.',
    '^Esc^ quit (asks to save changes)',
    '',
    'Glyphs: DejaVu Sans and Sans Mono, TrueType hinted (FreeType v35),',
    'anti-aliased by the Edsun CEG/DAC.     Any key: page 2',
    '^Paragraphs and pages^  (2 of 2)',
    '',
    '^F5^ normal   ^F6^ heading 1   ^F7^ heading 2 (again: 3, 4, 5, 6)',
    '^F8^ mono     (the paragraph, or every paragraph in the selection)',
    '^Alt+B^ bold   ^Alt+I^ italic   ^Alt+C^ next colour   ^Alt+G^ image gamma',
    '^Alt+U^ underline   ^Alt+K^ strikethrough   ^Alt+P^ highlight',
    '      (for the selection, or for what you type next)',
    '^Alt+L^ list: bullets, numbers, none   ^Alt+Q^ quote on / off',
    '^Alt+T^ table rows: ^Tab^ goes to the next column (a tab elsewhere)',
    '^Tab / Shift+Tab^ at the start of an item: one level in / out',
    '^Enter^ in an empty item ends the list   ^Alt+H^ a rule above',
    '^Backspace^ at the start of an item removes its bullet',
    '^Shift+F8^ format: ^J^ justify, ^Y^ hyphenate, ^G^ colours print grey,',
    '      ^N^ page numbers, ^H^ header, ^M^ margins, ^T^ tabs, ^P^ paper',
    '^Alt+J^ justified / ragged right   ^Alt+F3^ Reveal Codes (the codes below)',
    '      (header and page numbers show in the preview and in print)',
    '',
    'Markdown keeps it all: lists, quotes, rules, headings 1 to 6, and',
    'the page settings in a comment at the top of the file.',
    '',
    'Accents as typed: '#196#214#220#228#246#252#223' '#233#232#234#224#231#241' '#167#176#163#171#187,
    '                                        Press any key.');
VAR
  I, Y, Dummy, P : Integer;
  K : Word;
BEGIN
  P := 0;
  while P < 2 do
  begin
    FillBg(DOC_Y0, DOC_Y1);
    Y := DOC_Y0 + 16;
    for I := 22 * P to 22 * P + 21 do
    begin
      Move(PageBg, BgCol, SCR_W);
      FillChar(FgCol, SCR_W, C_BLACK);
      Dummy := BandText(64, 14, 20, C_BLACK, HL[I]);
      EmitBand(Y, 20);
      Y := Y + 20;
    end;
    K := GetKey;
    while K = K_SHOT do                { a script's screenshot }
    begin
      InPreview := True;  SaveShot;  InPreview := False;
      K := GetKey;
    end;
    if K = K_QUIT then
    begin
      Quit := True;  P := 2;
    end
    else
      Inc(P);
  end;
  FullRedraw := True;
END;

{ ===============================================================
  Key handling
  =============================================================== }
{ script [V]: the screen as drawn so far must equal a full redraw.
  Compares a checksum of every document row, read back from VRAM
  (HW) or from the preview's copy; the result is printed at exit.
  The row's 20 chunk checksums (the drawing's own, in assembly on
  DOS) combined: a LongInt rotate per byte took TP6 about 24 s per
  [V] on the 386, as each shift is a loop of single-bit shifts. }
FUNCTION RowSum(Y : Integer) : LongInt;
VAR
  T : TCegRow;
  S : TRowSums;
  C : Integer;
  H : LongInt;
BEGIN
  {$IFDEF HARDWARE}
  Move(Mem[$A000 : CegVramOfs(LongInt(VramRow(Y)) * SCR_W)], T, SCR_W);
  ChunkSumsA(T, S, 0, NCHUNK);
  {$ELSE}
  T := Vram^[VramRow(Y)];
  ChunkSumsP(T, S, 0, NCHUNK);
  {$ENDIF}
  H := Y;
  for C := 0 to NCHUNK - 1 do H := H * 33 + S[C];
  RowSum := H;
END;

{ script [P]: the preview saves the screen as CEGWRITE.PPM (what the
  modelled card shows); nothing on DOS }
PROCEDURE SaveShot;
{$IFDEF FRONTLINUX}
VAR
  F : File;
  Y, X : Integer;
  T, R, G, B : TCegRow;
  Line : ARRAY[0..SCR_W * 3 - 1] OF Byte;
  H : STRING;
BEGIN
  if not InPreview then Redraw;
  Assign(F, 'CEGWRITE.PPM');
  Rewrite(F, 1);
  H := 'P6' + #10 + IntStr(SCR_W) + ' ' + IntStr(SCR_H) + #10 + '255' + #10;
  BlockWrite(F, H[1], Length(H));
  for Y := 0 to SCR_H - 1 do
  begin
    T := Vram^[VramRow(Y)];
    CegSimRow(T, R, G, B);
    for X := 0 to SCR_W - 1 do
    begin
      Line[3 * X] := R[X];  Line[3 * X + 1] := G[X];  Line[3 * X + 2] := B[X];
    end;
    BlockWrite(F, Line, SizeOf(Line));
  end;
  Close(F);
END;
{$ELSE}
BEGIN
END;
{$ENDIF}

{ script [RT]: save the document as Markdown (RT.MD), open it again and
  compare: every character, its style (headings are bold anyway;
  spaces and paragraph ends only by paragraph style) and the images
  by name.  A missing paragraph end at the very end may be added. }
{ a checksum of the whole document as a Markdown round trip has to
  keep it: the text; the style of spaces and paragraph marks; bold,
  italic, colour and style of the rest (headings are bold anyway);
  images by file name.  A paragraph mark at the very end is left out
  (reading adds one).  N: characters counted }
FUNCTION DocSum(VAR N : LongInt) : LongInt;
VAR
  H : LongInt;
  K : Integer;
  P, NP, ML, I : Word;
  TB, PT : PTextBuf;
  AB, PA : PAttBuf;
  C : Char;
  A, M, PendA : Byte;
  Pend, InH : Boolean;
  S : STRING[79];

  PROCEDURE AddB(B : Byte);
  BEGIN
    H := (H SHL 5) - H + B;
  END;

BEGIN
  H := 0;  N := 0;  Pend := False;  PendA := 0;  InH := False;
  AddB(Ord(Justify));
  if Hyphen then AddB(2);
  if PrnGrey then AddB(4);
  if not PartBufs(TB, AB, ML) then
  begin
    DocSum := -1;  N := -1;            { no room: never equal }
    Exit;
  end;
  for K := 0 to DocParts - 1 do
  begin
    DocPart(K, TB, AB, PT, PA, NP);
    if NP > 0 then
    for P := 0 to NP - 1 do
    begin
      C := PT^[P];  A := PA^[P];
      if Pend then
      begin
        AddB(13);  AddB(PendA AND A_CLS);  Inc(N);
        Pend := False;
      end;
      if C = CH_PARA then
      begin
        Pend := True;  PendA := A;  InH := False;
      end
      else if C = CH_FMT then
      begin
        AddB(2);  AddB(A);  Inc(N);
        InH := (A AND F_KIND in [F_H4..F_H6]);
      end
      else if C = CH_IMG then
      begin
        AddB(1);
        S := Img[A].Name;
        for I := 1 to Length(S) do AddB(Ord(S[I]));
        Inc(N);
      end
      else if (C = ' ') or (C = CH_TAB) then
      begin
        AddB(Ord(C));  AddB(A AND A_CLS);  Inc(N);
      end
      else
      begin
        M := $FF;
        if (A SHR 6 = 1) or (A SHR 6 = 2) or InH then M := $FF XOR A_BOLD;
        AddB(Ord(C));  AddB(A AND M AND $F0);  AddB(MdSty[A AND 15]);  Inc(N);
      end;
    end;
  end;
  if ML > 0 then
  begin
    FreeMem(TB, ML);  FreeMem(AB, ML);
  end;
  DocSum := H;
END;

{ [RT]: save as RT.MD, read it again, compare the whole document }
PROCEDURE RoundTrip;
VAR
  S0, S1, N0, N1, CurAbs, TopAbs : LongInt;
  OldName : STRING;
  OldMod, Bad : Boolean;
BEGIN
  S0 := DocSum(N0);
  CurAbs := HeadLen + Cur;
  TopAbs := HeadLen + Lines^[TopLine].Start;
  OldName := DocName;  OldMod := Modified;
  Bad := True;
  S1 := 0;  N1 := 0;
  if SaveDoc('RT.MD') then
    if LoadDoc('RT.MD') then
    begin
      S1 := DocSum(N1);
      Bad := (N0 < 0) or (N1 < 0) or (S1 <> S0) or (N1 <> N0);
    end;
  Inc(RtN);
  if Bad then
  begin
    Inc(RtBad);
    if RtFirst = 0 then
    begin
      RtFirst := RtN;  RtPos := Word(N1);
    end;
    Msg := 'Markdown round trip: different (' + IntStr(N0) + ' / ' +
           IntStr(N1) + ' characters)';
  end
  else
    Msg := 'Markdown round trip: equal';
  DocName := OldName;  Modified := OldMod;
  WinSeek(CurAbs);
  if (TopAbs >= HeadLen) and (TopAbs <= HeadLen + TLen) then
    TopLine := LineOf(TopAbs - HeadLen);
  EnsureVisible;
  SelA := -1;
  FullRedraw := True;
END;

PROCEDURE Verify;
VAR
  Sum : ARRAY[DOC_Y0..SCR_H - 1] OF LongInt;
  Y, N : Integer;
  A : Word;
BEGIN
  Redraw;
  for Y := DOC_Y0 to SCR_H - 1 do Sum[Y] := RowSum(Y);
  ForgetScreen;
  StatOk := False;
  FullRedraw := True;
  Redraw;
  N := 0;
  for Y := DOC_Y0 to SCR_H - 1 do
    if RowSum(Y) <> Sum[Y] then Inc(N);
  { and the card shows the window the rows were drawn for }
  if DispBase <> VBase then Inc(N);
  {$IFDEF HARDWARE}
  Port[$3D4] := $0C;  A := Port[$3D5];
  Port[$3D4] := $0D;  A := (A SHL 8) OR Port[$3D5];
  if A <> Word(VBase) * RowUnits then Inc(N);
  {$ENDIF}
  Inc(VerifyN);
  if N > 0 then
  begin
    Inc(VerifyBad);
    if VerifyFirst = 0 then VerifyFirst := VerifyN;
  end;
END;

{ ===============================================================
  Print preview and printing
  =============================================================== }
CONST
  PAGE_W  = PAGE_X1 - PAGE_X0 + 1;  { 620 }
  PV_Y0   = 12;                     { preview: first page row }
  PV_X0A  = 6;                      { left page }
  PV_X0B  = 324;                    { right page }
  PV_W    = PAGE_W DIV 2;           { 310 }
  { PCL: x = 0 is the left edge of the logical page, PCL_X0 dots in
    from the paper's edge (71 on A4 portrait, 6 mm, checked on a
    LaserJet 5MP; 75 on Letter); y = 0 the paper's top (with the top
    margin set to 0) }

TYPE
  TGreyRow = ARRAY[0..PAGE_W - 1] OF Byte;
  TGBand   = ARRAY[0..BAND_MAX - 1] OF TGreyRow;
  PGBand   = ^TGBand;
  TPgSrc = RECORD                   { a page, row by row }
    Pg, Line, RIn, Y : Integer;
    Band : PGBand;
    Rows : Integer;                 { rows Band holds: its tallest line }
  END;

VAR
  LinOf  : ARRAY[0..255] OF Byte;   { gamma encoded grey -> linear }
  RampOf : ARRAY[0..255] OF Byte;   { linear grey -> ramp entry }
  PvTabs : Boolean;
  PvN    : Integer;                { pages, while the preview is up }

{ the pages of the whole document: the window's, then the heights of
  the lines after it, broken into pages as Paginate does }
FUNCTION NPages : Integer;
VAR
  Hs : ARRAY[0..SEG_LINES - 1] OF Word;
  Pg, Y : Word;
  I, J : Integer;
  At : LongInt;
BEGIN
  Pg := WinPg0;  Y := WinY0;
  for I := 0 to RealLines - 1 do
  begin
    if Lines^[I].Pg <> Pg then
    begin
      Pg := Lines^[I].Pg;  Y := 0;
    end;
    Y := Y + Lines^[I].H - Lines^[I].Gap;
  end;
  At := StUsed[1];
  for I := NTail - 1 downto 0 do
  begin
    At := At - SegBytes(TailS^[I]);
    if StRead(1, At + 2 * LongInt(TailS^[I].Len), Hs, 2 * TailS^[I].NL) then
      for J := 0 to TailS^[I].NL - 1 do
      begin
        if (Y > 0) and (Y + Hs[J] > BODY_H) then
        begin
          Inc(Pg);  Y := 0;
        end;
        Y := Y + Hs[J];
      end;
  end;
  NPages := Pg + 1;
END;

FUNCTION FirstOfPage(P : Integer) : Integer;
VAR Lo, Hi, Mid : Integer;
BEGIN
  Lo := 0;  Hi := NLines;          { first line with Pg >= P }
  while Lo < Hi do
  begin
    Mid := (Lo + Hi) DIV 2;
    if Lines^[Mid].Pg < P then Lo := Mid + 1 else Hi := Mid;
  end;
  FirstOfPage := Lo;
END;

{ move the window so that pages P and P + 1 are in it }
PROCEDURE WinPage(P : Integer);
VAR
  Done, Ok : Boolean;
  Iter : Integer;
BEGIN
  Done := not WinOk;  Iter := 0;
  while not Done do
  begin
    Inc(Iter);
    if (NHead > 0) and ((P < WinPg0) or ((P = WinPg0) and (WinY0 > 0))) then
    begin
      if not RoomFor(HeadS^[NHead - 1]) then
        if PushTail(FirstOfPage(P + 2)) then;
      Done := not PullHead;
    end
    else if (NTail > 0) and (Lines^[RealLines - 1].Pg < P + 2) then
    begin
      if not RoomFor(TailS^[NTail - 1]) then
        if PushHead(FirstOfPage(P)) then;
      Done := not PullTail;
    end
    else
      Done := True;
    if Iter > 4000 then Done := True;
  end;
END;

{ an image row as grey, 0..255 gamma encoded: the encoded row decoded
  in ramp positions (blend codes mix the last two solid entries) }
PROCEDURE ImgGrey(S, IR : Integer; VAR G);
VAR
  Src : PSetData;
  Dst : TGreyRow ABSOLUTE G;
  X, V, A, B, P : Integer;
  PrevSolid : Boolean;
BEGIN
  Src := ImgRow(S, IR);
  A := CEG_FIRST_RAMP;  B := CEG_FIRST_RAMP;  PrevSolid := False;
  for X := 0 to Img[S].W - 1 do
  begin
    V := Src^[X];
    if (V >= 192) and (V <= 223) then
    begin
      P := ((B - CEG_FIRST_RAMP) * (224 - V) +
            (A - CEG_FIRST_RAMP) * (V - 192)) DIV 32;
      PrevSolid := False;
    end
    else
    begin
      if PrevSolid then A := Src^[X - 1];
      B := V;  PrevSolid := True;
      P := V - CEG_FIRST_RAMP;
    end;
    if P < 0 then P := 0;
    if P > CEG_RAMP_LAST then P := CEG_RAMP_LAST;
    Dst[X] := (LongInt(P) * 255 + CEG_RAMP_LAST DIV 2) DIV CEG_RAMP_LAST;
  end;
END;

{ text line I as linear grey rows (black text, the screen glyphs) }
PROCEDURE CovGrey(Rows : Integer; B : PGBand); FORWARD;

VAR
  UseShade : Boolean;              { CovGrey: FgCol holds each column's
                                     colour, printed as a grey }

{ colour C in print, in percent of black: black, or with Shift+F8 G a
  grey by its luminance, at the 5MP's shading levels }
CONST
  HL_SHADE : ARRAY[1..HL_N] OF Integer = (10, 20);   { highlights, percent }

FUNCTION ShadeOf(C : Byte) : Integer;
VAR L : LongInt;
BEGIN
  if (C = 0) or not PrnGrey then ShadeOf := 100
  else
  begin
    L := (299 * LongInt(MdPalR[C]) + 587 * LongInt(MdPalG[C]) +
          114 * LongInt(MdPalB[C])) DIV 1000;
    L := 90 - (L * 60) DIV 255;
    if L >= 80 then ShadeOf := 90
    else if L >= 56 then ShadeOf := 70
    else if L >= 36 then ShadeOf := 45
    else ShadeOf := 30;
  end;
END;

PROCEDURE GreyLine(I : Integer; B : PGBand);
VAR
  L : TLine;
  Rows, R, X, X0, C : Integer;
  P, LV : Word;
  Pen : Word;
  D : PSetData;
  G : PGlyph;
  A : Byte;
  HlX : ARRAY[0..SCR_W - 1] OF Byte;   { each column's highlight }
  AnyHl : Boolean;
BEGIN
  FillChar(HlX, SCR_W, 0);  AnyHl := False;
  L := Lines^[I];
  Rows := L.H - L.Gap;
  if Rows > BAND_MAX then Rows := BAND_MAX;
  PutDeco(I, Rows, False);
  FillChar(FgCol, SCR_W, 0);
  Pen := (TXT_X0 + L.X) * 64;
  LV := LastVis(L);
  if L.Len > 0 then
  for P := L.Start to L.Start + L.Len - 1 do
    if Txt^[P] = CH_TAB then
    begin
      X0 := (Pen + 32) SHR 6;
      Pen := Word(LongInt(TXT_X0 + L.X) * 64 +
                  TabNext(LongInt(Pen) - LongInt(TXT_X0 + L.X) * 64, L.Tw));
      if (StyHl(Att^[P]) <> 0) and ((Pen + 32) SHR 6 <= SCR_W) then
      begin
        FillChar(HlX[X0], (Pen + 32) SHR 6 - X0, StyHl(Att^[P]));
        AnyHl := True;
      end;
    end
    else if (GlyOf[Txt^[P]] <> 255) then
    begin
      A := Att^[P];
      D := SD(SetIdx[A SHR 4]);
      G := @PGlyphs(D)^[GlyOf[Txt^[P]]];
      X0 := (Pen + 32) SHR 6;
      if Txt^[P] <> ' ' then PutGlyph(D, G, X0, L.Base, Rows)
      else Pen := Pen + L.Jx;
      Pen := Pen + G^.Adv;
      if PrnGrey and ((Pen + 32) SHR 6 > X0) and ((Pen + 32) SHR 6 <= SCR_W) then
        FillChar(FgCol[X0], (Pen + 32) SHR 6 - X0, StyCol(A));
      if (StyHl(A) <> 0) and ((Pen + 32) SHR 6 > X0) and
         ((Pen + 32) SHR 6 <= SCR_W) then
      begin
        FillChar(HlX[X0], (Pen + 32) SHR 6 - X0, StyHl(A));
        AnyHl := True;
      end;
      if P < LV then DecoCov(A, X0, (Pen + 32) SHR 6, L.Base, Rows);
    end;
  if (L.Img = -2) and (L.Len > 0) then
  begin
    A := Att^[L.Start + L.Len - 1];
    D := SD(SetIdx[A SHR 4]);
    PutGlyph(D, @PGlyphs(D)^[GlyOf['-']], (Pen + 32) SHR 6, L.Base, Rows);
    if PrnGrey and ((Pen + 32) SHR 6 + 8 <= SCR_W) then
      FillChar(FgCol[(Pen + 32) SHR 6], 8, StyCol(A));
  end;
  UseShade := PrnGrey;
  CovGrey(Rows, B);
  UseShade := False;
  { highlights: the printed shade, linear, under the text }
  if AnyHl then
    for X := PAGE_X0 to PAGE_X1 do
      if HlX[X] <> 0 then
      begin
        C := 100 - HL_SHADE[HlX[X]];
        for R := 0 to Rows - 1 do
          B^[R][X - PAGE_X0] := (B^[R][X - PAGE_X0] * C) DIV 100;
      end;
END;

{ the band's coverage (rows 0..Rows-1) as linear grey, 255 white }
PROCEDURE CovGrey(Rows : Integer; B : PGBand);
VAR R, X, C : Integer;
BEGIN
  for R := 0 to Rows - 1 do
  begin
    FillChar(B^[R], PAGE_W, 255);
    if RowMax[R] >= 0 then
    begin
      for X := RowMin[R] to RowMax[R] do
      begin
        C := BCov^[R][X];
        if C > 32 then C := 32;
        if UseShade then C := (C * ShadeOf(FgCol[X])) DIV 100;
        if (X >= PAGE_X0) and (X <= PAGE_X1) then
          B^[R][X - PAGE_X0] := 255 - (C * 255) DIV 32;
      end;
      FillChar(BCov^[R][RowMin[R]], RowMax[R] - RowMin[R] + 1, 0);
      RowMin[R] := SCR_W;  RowMax[R] := -1;
    end;
  end;
END;

{ the header and page number: their rows on the page, their texts }
FUNCTION HdrY : Integer;
BEGIN
  if PG_TOP > 34 then HdrY := PG_TOP - 32 else HdrY := 2;
END;

FUNCTION FtrY : Integer;
BEGIN
  if PG_BOT > 34 then FtrY := PAGE_H - PG_BOT + 14 else FtrY := PAGE_H - 22;
END;

{ the texts of page P's top (Top) or bottom band: left, centre, right }
PROCEDURE PageTexts(P : Integer; Top : Boolean; VAR L, C, R : STRING);
VAR N : STRING[6];
BEGIN
  L := '';  C := '';  R := '';
  N := IntStr(P + 1);
  if Top then
  begin
    L := HeaderS;
    if NumPos = 3 then R := N;
  end
  else if NumPos = 1 then C := N
  else if NumPos = 2 then R := N;
END;

FUNCTION SetWidth(SI : Integer; S : STRING) : LongInt;
VAR
  I : Integer;
  W : LongInt;
BEGIN
  W := 0;
  for I := 1 to Length(S) do W := W + Adv64(SI, S[I]);
  SetWidth := W;
END;

{ page P's band of header or page number as grey rows (20 rows,
  baseline at 13), in body text }
PROCEDURE GreyPageBand(P : Integer; Top : Boolean; B : PGBand);
VAR
  L, C, R, S : STRING;
  SI, K, I : Integer;
  Pen : LongInt;
  D : PSetData;
  G : PGlyph;
BEGIN
  PageTexts(P, Top, L, C, R);
  SI := SetIdx[0];
  D := SD(SI);
  for K := 0 to 2 do
  begin
    case K of
      0: begin S := L;  Pen := LongInt(TXT_X0) * 64; end;
      1: begin S := C;  Pen := LongInt(TXT_X0) * 64 + (LongInt(TXT_W) * 64 - SetWidth(SI, C)) DIV 2; end;
    else
      begin S := R;  Pen := LongInt(TXT_X0 + TXT_W) * 64 - SetWidth(SI, R); end;
    end;
    for I := 1 to Length(S) do
      if (GlyOf[S[I]] <> 255) then
      begin
        G := @PGlyphs(D)^[GlyOf[S[I]]];
        if S[I] <> ' ' then PutGlyph(D, G, Integer((Pen + 32) DIV 64), 13, 20);
        Pen := Pen + G^.Adv;
      end;
  end;
  CovGrey(20, B);
END;

PROCEDURE SrcInit(VAR S : TPgSrc; P : Integer);
BEGIN
  S.Pg := P;  S.Line := FirstOfPage(P);  S.RIn := 0;  S.Y := 0;
END;

{ the page's next row, linear grey (255 white) }
PROCEDURE SrcRow(VAR S : TPgSrc; VAR Out : TGreyRow);
VAR
  L : TLine;
  CH, IR, X, X0 : Integer;
BEGIN
  FillChar(Out, PAGE_W, 255);
  { the header and page number, in the margins }
  if (S.Y >= HdrY) and (S.Y < HdrY + 20) and ((HeaderS <> '') or (NumPos = 3)) then
  begin
    if S.Y = HdrY then GreyPageBand(S.Pg, True, S.Band);
    Move(S.Band^[S.Y - HdrY], Out, PAGE_W);
  end;
  if (S.Y >= FtrY) and (S.Y < FtrY + 20) and (NumPos in [1, 2]) then
  begin
    if S.Y = FtrY then GreyPageBand(S.Pg, False, S.Band);
    Move(S.Band^[S.Y - FtrY], Out, PAGE_W);
  end;
  if (S.Y >= PG_TOP) and (S.Line < NLines) then
    if Lines^[S.Line].Pg = S.Pg then
    begin
      L := Lines^[S.Line];
      CH := L.H - L.Gap;
      if L.Img >= 0 then
      begin
        IR := S.RIn - IMG_PAD;
        if (L.Img < MAX_IMG) and Img[L.Img].Used then
          if (IR >= 0) and (IR < Img[L.Img].H) then
          begin
            X0 := TXT_X0 - PAGE_X0 + (TXT_W - Img[L.Img].W) DIV 2;
            ImgGrey(L.Img, IR, Out[X0]);
            for X := X0 to X0 + Img[L.Img].W - 1 do Out[X] := LinOf[Out[X]];
          end;
      end
      else
      begin
        if S.RIn = 0 then GreyLine(S.Line, S.Band);
        if S.RIn < S.Rows then Move(S.Band^[S.RIn], Out, PAGE_W);
      end;
      Inc(S.RIn);
      if S.RIn >= CH then
      begin
        Inc(S.Line);  S.RIn := 0;
      end;
    end;
  Inc(S.Y);
END;

PROCEDURE PvTables;
VAR
  I : Integer;
  V : Double;
BEGIN
  for I := 0 to 255 do
  begin
    V := I / 255.0;
    if I = 0 then LinOf[I] := 0
    else LinOf[I] := Round(255.0 * Exp(2.2 * Ln(V)));
    if I = 0 then V := 0 else V := Exp(Ln(V) / 2.2);
    RampOf[I] := CEG_FIRST_RAMP + Round(V * CEG_RAMP_LAST);
  end;
  PvTabs := True;
END;

{ the band rows page P needs: its tallest text line, at least the 20
  of the header and the page number }
FUNCTION PgRows(P : Integer) : Integer;
VAR I, H, R : Integer;
BEGIN
  R := 20;
  I := FirstOfPage(P);
  while (I < NLines) and (Lines^[I].Pg = P) do
  begin
    if Lines^[I].Img < 0 then
    begin
      H := Lines^[I].H - Lines^[I].Gap;
      if H > BAND_MAX then H := BAND_MAX;
      if H > R then R := H;
    end;
    Inc(I);
  end;
  PgRows := R;
END;

{ pages P and P + 1 at half size, reduced 2:1 in linear light; False
  (and nothing drawn) when the heap has no room for the bands }
FUNCTION DrawPreview(P : Integer) : Boolean;
VAR
  SA, SB : TPgSrc;
  R0, R1 : ^TGreyRow;
  Row : TCegRow;
  Y, X, K, N, PvH : Integer;
  Two : Boolean;
  BA, BB : Word;
BEGIN
  DrawPreview := False;
  if not PvTabs then PvTables;
  N := PvN;
  WinPage(P);
  Two := P + 1 < N;
  SrcInit(SA, P);
  SA.Rows := PgRows(P);  BA := SA.Rows * PAGE_W;  BB := 0;
  if Two then
  begin
    SrcInit(SB, P + 1);
    SB.Rows := PgRows(P + 1);  BB := SB.Rows * PAGE_W;
  end;
  { the bands are the large part: get them first }
  if HeapForAll(LongInt(BA) + BB + 2 * SizeOf(TGreyRow), BA) then;
  SA.Band := NIL;  SB.Band := NIL;  R0 := NIL;  R1 := NIL;
  if HeapFree >= BA then GetMem(SA.Band, BA);
  if (SA.Band <> NIL) and Two and (HeapFree >= BB) then GetMem(SB.Band, BB);
  if (SA.Band <> NIL) and ((SB.Band <> NIL) or not Two) and
     (HeapFree >= SizeOf(TGreyRow)) then New(R0);
  if (R0 <> NIL) and (HeapFree >= SizeOf(TGreyRow)) then New(R1);
  if R1 = NIL then
  begin
    if R0 <> NIL then Dispose(R0);
    if SB.Band <> NIL then FreeMem(SB.Band, BB);
    if SA.Band <> NIL then FreeMem(SA.Band, BA);
    Exit;
  end;
  FillChar(Row, SCR_W, DESK_C);
  for Y := DOC_Y0 to PV_Y0 - 1 do PutRow(Y, Row);
  PvH := PAGE_H DIV 2;
  for Y := 0 to PvH - 1 do
  begin
    SrcRow(SA, R0^);  SrcRow(SA, R1^);
    for X := 0 to PV_W - 1 do
    begin
      K := 2 * X;
      Row[PV_X0A + X] := RampOf[(Word(R0^[K]) + R0^[K + 1] +
                                 R1^[K] + R1^[K + 1]) SHR 2];
    end;
    if Two then
    begin
      SrcRow(SB, R0^);  SrcRow(SB, R1^);
      for X := 0 to PV_W - 1 do
      begin
        K := 2 * X;
        Row[PV_X0B + X] := RampOf[(Word(R0^[K]) + R0^[K + 1] +
                                   R1^[K] + R1^[K + 1]) SHR 2];
      end;
    end;
    PutRow(PV_Y0 + Y, Row);
  end;
  FillChar(Row, SCR_W, DESK_C);
  for Y := PV_Y0 + PvH to DOC_Y1 do PutRow(Y, Row);
  ShowBase;
  Dispose(R1);  Dispose(R0);
  if Two then FreeMem(SB.Band, BB);
  FreeMem(SA.Band, BA);
  DrawPreview := True;
END;

{ the whole document as a PCL 5 job: the soft fonts it uses, then
  each page; text black, images error diffused at 150 dpi }
{ dots across the paper for screen column X (1/64 px) }
FUNCTION DotX(Pen : LongInt) : LongInt;
BEGIN
  DotX := Pen DIV 16 - PAGE_X0 * 4 - PCL_X0;
END;

{ a black rectangle, in dots }
PROCEDURE PrnRect(X, Y, W, H : LongInt);
BEGIN
  PrnRule(X, Y, W, H, 100);
END;

VAR
  PrnShadeNow : Integer;           { the text shade sent: percent, -1 unknown }

{ text from now on at Shade percent: HP shading as the current pattern }
PROCEDURE PrnSetShade(Shade : Integer);
BEGIN
  if Shade = PrnShadeNow then Exit;
  PrnShade(Shade);
  PrnShadeNow := Shade;
END;

{ line LI's highlights as shaded rectangles, the line's height, under
  its text; Y: its top on the page (px) }
PROCEDURE PrnMarks(LI : Integer; Y : LongInt);
VAR
  L : TLine;
  P : Word;
  Pen, PA : LongInt;
  H, HA : Byte;
  C : Char;

  PROCEDURE Flush(PB : LongInt);
  BEGIN
    if (HA <> 0) and (PB > PA) then
    begin
      PrnRule(DotX(PA), Y * 4, DotX(PB) - DotX(PA),
              LongInt(L.H - L.Gap) * 4, HL_SHADE[HA]);
    end;
  END;

BEGIN
  L := Lines^[LI];
  Pen := LongInt(TXT_X0 + L.X) * 64;
  HA := 0;  PA := Pen;
  for P := L.Start to L.Start + L.Len - 1 do
  begin
    C := Txt^[P];
    if (C = CH_TAB) or (GlyOf[C] <> 255) then
    begin
      H := StyHl(Att^[P]);
      if H <> HA then
      begin
        Flush(Pen);
        HA := H;  PA := Pen;
      end;
      if C = CH_TAB then
        Pen := LongInt(TXT_X0 + L.X) * 64 +
               TabNext(Pen - LongInt(TXT_X0 + L.X) * 64, L.Tw)
      else
      begin
        if C = ' ' then Pen := Pen + L.Jx;
        Pen := Pen + AdvT[SetIdx[Att^[P] SHR 4]]^[GlyOf[C]];
      end;
    end;
  end;
  Flush(Pen);
END;

{ line LI's decoration, as PutDeco draws it on the screen; Y: its top
  on the page (px); CurF: the printer's current font }
PROCEDURE PrnDeco(LI : Integer; Y : LongInt; VAR CurF : Integer);
VAR
  L : TLine;
  PS : Word;
  F, A : Byte;
  SI, R, X0 : Integer;
  S : STRING[8];
  Pen, CX, CY, RD, DY, HW : LongInt;
BEGIN
  L := Lines^[LI];
  if (L.Img >= 0) or (L.Start >= TLen) then Exit;
  PS := ParaHead(L.Start);
  F := FmtAt(PS);
  if F = 0 then Exit;
  A := LineAttr(L);
  SI := SetOfAttr(A);
  X0 := TXT_X0 + L.X;
  case F AND F_KIND of
    F_BULLET:
      if L.Start = PS then
      begin
        { a disc of thin bars, 2 dots each }
        CX := DotX(LongInt(X0 - 12) * 64);
        CY := (Y + L.Base) * 4 - (LongInt(Hdr[SI].Asc) * 12) DIV 10;
        RD := (LongInt(Hdr[SI].Ppem) * 4) DIV 5;
        DY := -RD;
        while DY < RD do
        begin
          HW := Round(Sqrt(Sqr(RD + 0.0) - Sqr(DY + 1.0)));
          if HW > 0 then PrnRect(CX - HW, CY + DY, 2 * HW, 2);
          DY := DY + 2;
        end;
      end;
    F_NUM:
      if L.Start = PS then
      begin
        S := IntStr(ItemNum(PS)) + '.';
        Pen := 0;
        for R := 1 to Length(S) do Pen := Pen + AdvT[SI]^[GlyOf[S[R]]];
        Pen := LongInt(X0 - 6) * 64 - Pen;
        if SI <> CurF then
        begin
          PrnFont(SI + 1);
          CurF := SI;
        end;
        PrnMoveTo(DotX(Pen), (Y + L.Base) * 4);
        PrnText(S);
      end;
    F_QUOTE:
      PrnRect(DotX(LongInt(X0 - 15) * 64), Y * 4, 6, (L.H - L.Gap) * 4);
    F_RULE:
      if L.Start = PS then
      begin
        if L.H - L.Gap = 20 then R := 10 else R := RULE_H DIV 2 - 1;
        PrnRect(DotX(LongInt(TXT_X0) * 64), (Y + R) * 4, TXT_W * 4, 3);
      end;
    F_TABLE:
      begin
        Pen := L.Tw;
        while Pen + L.Tw DIV 2 < LongInt(TXT_W - L.X) * 64 do
        begin
          PrnRect(DotX((LongInt(X0) - 6) * 64 + Pen), Y * 4, 2, (L.H - L.Gap) * 4);
          Pen := Pen + L.Tw;
        end;
        if TableHead(L) then
          PrnRect(DotX(LongInt(X0) * 64), (Y + L.H - L.Gap - 2) * 4,
                  (TXT_X0 + TXT_W - X0) * 4, 3);
      end;
  end;
END;

{ page P's header or page number line (as GreyPageBand) }
PROCEDURE PrnPageTexts(P : Integer; Top : Boolean; VAR CurF : Integer);
VAR
  L, C, R, S : STRING;
  SI, K, Y : Integer;
  Pen : LongInt;
BEGIN
  PageTexts(P, Top, L, C, R);
  if (L = '') and (C = '') and (R = '') then Exit;
  SI := SetIdx[0];
  if Top then Y := HdrY else Y := FtrY;
  for K := 0 to 2 do
  begin
    case K of
      0: begin S := L;  Pen := LongInt(TXT_X0) * 64; end;
      1: begin S := C;  Pen := LongInt(TXT_X0) * 64 + (LongInt(TXT_W) * 64 - SetWidth(SI, C)) DIV 2; end;
    else
      begin S := R;  Pen := LongInt(TXT_X0 + TXT_W) * 64 - SetWidth(SI, R); end;
    end;
    if S <> '' then
    begin
      if SI <> CurF then
      begin
        PrnFont(SI + 1);
        CurF := SI;
      end;
      PrnMoveTo(DotX(Pen), LongInt(Y + 13) * 4);
      PrnText(S);
    end;
  end;
END;

{ a file name's ending chooses the printer language, else the command
  line: PostScript, PCL with PCL, the 9-pin with 9.  Its own procedure:
  TP6 gives every string expression a 256-byte temporary in the frame,
  and PrintDoc's frame is on the stack while CEGPRN prints }
PROCEDURE PrnLang(Name : STRING);
VAR E : STRING[4];
BEGIN
  E := '';
  if Length(Name) >= 4 then E := UpStr(Copy(Name, Length(Name) - 3, 4));
  PrnPS := UsePS and not UseDot;  PrnDot := UseDot;
  if Copy(E, 2, 3) = '.PS' then
  begin
    PrnPS := True;  PrnDot := False;
  end
  else if E = '.PCL' then
  begin
    PrnPS := False;  PrnDot := False;
  end
  else if E = '.ESC' then
  begin
    PrnPS := False;  PrnDot := True;
  end;
END;

PROCEDURE PrintDoc(Name : STRING);
VAR
  Used : ARRAY[0..MAX_SETS - 1] OF Boolean;
  I, SI, F, CurF, Pg, LI, NP : Integer;
  P : Word;
  Y, XD, YD : LongInt;
  Pen : Word;
  L : TLine;
  T : STRING;
  NeedPos : Boolean;
  G : TPrnGrey;
  C : Char;
  LV, P0 : Word;
  RA, RB : ARRAY[0..63] OF Word;   { a line's decoration runs, 1/64 px }
  RD, RP : ARRAY[0..63] OF Byte;
  RS : ARRAY[0..63] OF Byte;       { their shade, percent }
  NR, K, DT, DH : Integer;
  DC : Byte;
  Band : Integer;

  PROCEDURE Out;
  BEGIN
    if T <> '' then PrnText(T);
    T := '';
  END;

BEGIN
  if not PrnFontsOpen('CEGWRITE.PCF') then
  begin
    Msg := 'CEGWRITE.PCF (the printer fonts) not found';
    Exit;
  end;
  for I := 0 to MAX_SETS - 1 do Used[I] := False;
  if TLen > 0 then
    for P := 0 to TLen - 1 do
      if (Txt^[P] > ' ') and (GlyOf[Txt^[P]] <> 255) then
        Used[SetIdx[Att^[P] SHR 4]] := True;
  for I := 0 to 15 do
  begin
    for LI := 0 to NHead - 1 do
      if HeadS^[LI].Sets AND (1 SHL I) <> 0 then Used[SetIdx[I]] := True;
    for LI := 0 to NTail - 1 do
      if TailS^[LI].Sets AND (1 SHL I) <> 0 then Used[SetIdx[I]] := True;
  end;
  if (HeaderS <> '') or (NumPos <> 0) then Used[SetIdx[0]] := True;
  for I := 0 to NSets - 1 do
    if Used[I] then
      if PrnFontFind(Hdr[I].Face, Hdr[I].Ppem) < 0 then
      begin
        Msg := 'no printer font for ' + IntStr(Hdr[I].Ppem) + ' px';
        Exit;
      end;
  PrnLang(Name);
  { what CEGPRN takes: image rows (2 x 2.6 KB); PostScript a font
    buffer (8 KB); the 9-pin a band (6 KB), a scratch (8 KB), a
    column row (2 KB) and a font record (1.5 KB) per style }
  NR := 0;
  for I := 0 to NSets - 1 do if Used[I] then Inc(NR);
  if PrnDot then
    Y := 16384 + 6400 + 2048 + LongInt(NR) * 1600
  else if PrnPS then
    Y := 6144 + 8192
  else
    Y := 6144;
  if PrnDot or PrnPS then XD := 8192 else XD := 2600;
  if not HeapForAll(Y, XD) then
  begin
    Msg := 'Not enough memory to print';
    Exit;
  end;
  DrawBar(STAT_Y, '~e^Printing^~f to ' + Name + ' ...', '');
  if not PrnOpen(Name) then
  begin
    Msg := 'cannot open ' + Name;
    Exit;
  end;
  PrnXOfs := PCL_X0;
  PrnJobBegin(Paper = 1);
  PrnShadeNow := 100;               { after a reset: solid black }
  for I := 0 to NSets - 1 do
    if Used[I] then
    begin
      if SD(I) = NIL then;          { its advances }
      PrnFontSend(PrnFontFind(Hdr[I].Face, Hdr[I].Ppem), I + 1,
                  TPrnAdv(AdvT[I]^));
    end;
  NP := NPages;
  for Pg := 0 to NP - 1 do
  begin
    DrawBar(STAT_Y, '~e^Printing^~f page ' + IntStr(Pg + 1) + ' of ' +
            IntStr(NP) + ' to ' + Name, '');
    PrnPageBegin;
    WinPage(Pg);
    Band := 0;
    repeat
    { Epson: the page once for each band of the printer's passes }
    PrnBandBegin(Band, LongInt(PAGE_H) * 4);
    Inc(Band);
    LI := FirstOfPage(Pg);
    Y := PG_TOP;
    CurF := -1;  T := '';
    while (LI < NLines) and (Lines^[LI].Pg = Pg) do
    begin
      L := Lines^[LI];
      if not PrnSees(LongInt(Y) * 4 - 40, LongInt(Y + L.H - L.Gap) * 4 + 40) then
      else if L.Img >= 0 then
      begin
        if (L.Img < MAX_IMG) and Img[L.Img].Used then
        begin
          Out;
          XD := LongInt(TXT_X0 - PAGE_X0 + (TXT_W - Img[L.Img].W) DIV 2) * 4
                - PCL_X0;
          PrnRasterBegin(XD, (Y + IMG_PAD) * 4, Img[L.Img].W);
          for I := 0 to Img[L.Img].H - 1 do
          begin
            ImgGrey(L.Img, I, G);
            PrnRasterRow(G);
          end;
          PrnRasterEnd;
        end;
      end
      else if L.Len > 0 then
      begin
        YD := (Y + L.Base) * 4;
        Out;
        PrnSetShade(100);
        PrnMarks(LI, Y);
        PrnDeco(LI, Y, CurF);
        Pen := (TXT_X0 + L.X) * 64;
        NeedPos := True;
        LV := LastVis(L);  NR := 0;
        for P := L.Start to L.Start + L.Len - 1 do
        begin
          C := Txt^[P];
          if C = CH_TAB then
          begin
            Pen := Word(LongInt(TXT_X0 + L.X) * 64 +
                        TabNext(LongInt(Pen) - LongInt(TXT_X0 + L.X) * 64, L.Tw));
            NeedPos := True;
          end
          else if (GlyOf[C] <> 255) then
          begin
            P0 := Pen;
            SI := SetIdx[Att^[P] SHR 4];
            if C = ' ' then
            begin
              NeedPos := True;
              Pen := Pen + L.Jx;
            end
            else
            begin
              if ShadeOf(StyCol(Att^[P])) <> PrnShadeNow then
              begin
                Out;
                PrnSetShade(ShadeOf(StyCol(Att^[P])));
              end;
              if SI <> CurF then
              begin
                Out;
                PrnFont(SI + 1);
                CurF := SI;  NeedPos := True;
              end;
              if NeedPos then
              begin
                Out;
                XD := LongInt(Pen DIV 16) - PAGE_X0 * 4 - PCL_X0;
                PrnMoveTo(XD, YD);
                NeedPos := False;
              end;
              T := T + C;
              if Length(T) > 200 then Out;
            end;
            Pen := Pen + AdvT[SI]^[GlyOf[C]];
            { underline and strikethrough: runs of one kind }
            DC := StyDec(Att^[P]);
            if (P < LV) and (DC <> 0) then
              if (NR > 0) and (RB[NR - 1] = P0) and (RD[NR - 1] = DC) and
                 (RP[NR - 1] = Hdr[SI].Ppem) and
                 (RS[NR - 1] = ShadeOf(StyCol(Att^[P]))) then RB[NR - 1] := Pen
              else if NR < 64 then
              begin
                RA[NR] := P0;  RB[NR] := Pen;  RD[NR] := DC;
                RP[NR] := Hdr[SI].Ppem;  RS[NR] := ShadeOf(StyCol(Att^[P]));
                Inc(NR);
              end;
          end;
        end;
        if L.Img = -2 then T := T + '-';   { hyphenated: the last letter's font }
        Out;
        for I := 0 to NR - 1 do
          for K := 0 to 1 do
            if RD[I] AND (ST_U SHL K) <> 0 then
            begin
              DecoPos(RP[I], K, DT, DH);
              PrnRule(LongInt(RA[I] DIV 16) - PAGE_X0 * 4 - PCL_X0,
                       YD + DT DIV 2, (RB[I] - RA[I]) DIV 16, (DH + 1) DIV 2,
                       RS[I]);
            end;
      end;
      Y := Y + L.H - L.Gap;
      Inc(LI);
    end;
    Out;
    PrnSetShade(100);
    PrnPageTexts(Pg, True, CurF);
    PrnPageTexts(Pg, False, CurF);
    until not PrnBandEnd;
    PrnPageEnd;
  end;
  PrnJobEnd;
  PrnClose;
  if PrnOk then
    Msg := 'Printed ' + IntStr(NP) + ' pages to ' + Name + ', ' +
           IntStr((PrnBytes + 1023) DIV 1024) + ' KB'
  else
    Msg := 'Printing to ' + Name + ' failed';
END;

{ Shift+F7: WordPerfect's View Document, with printing }
PROCEDURE Preview;
VAR
  P, N, OldTop : Integer;
  CurAbs, TopAbs : LongInt;
  K : Word;
  Done : Boolean;
  Nm : STRING;
BEGIN
  CurAbs := HeadLen + Cur;
  TopAbs := HeadLen + Lines^[TopLine].Start;
  OldTop := TopLine;
  N := NPages;
  PvN := N;
  P := Lines^[CurLineIdx].Pg;
  if Odd(P) then Dec(P);
  Done := False;
  InPreview := True;
  repeat
    if not DrawPreview(P) then
    begin
      Msg := 'Not enough memory for the preview';
      Done := True;
    end
    else
    begin
      if P + 1 < N then
        Nm := 'Pages ' + IntStr(P + 1) + '-' + IntStr(P + 2)
      else
        Nm := 'Page ' + IntStr(P + 1);
      if Msg <> '' then Nm := Nm + '   ~e' + Msg;
      Msg := '';
      DrawBar(STAT_Y, '^Print preview^   ' + Nm + ' of ' + IntStr(N),
              KeyTag('PgUp PgDn') + ' pages   ' + KeyTag('P') + ' print   ' +
              KeyTag('F') + ' to file   ' + KeyTag('Esc') + ' back');
      K := GetKey;
      case K of
        K_PGDN: if P + 2 < N then P := P + 2;
        K_PGUP: if P >= 2 then P := P - 2;
        K_HOME: P := 0;
        K_END:  P := ((N - 1) DIV 2) * 2;
        K_SHOT: SaveShot;
        K_QUIT: begin
                  Quit := True;  Done := True;
                end;
        Ord('p'), Ord('P'): PrintDoc('LPT1');
        Ord('f'), Ord('F'):
          begin
            if UseDot then Nm := 'DOC.ESC'
            else if UsePS then Nm := 'DOC.PS'
            else Nm := 'DOC.PCL';
            Nm := Prompt('Print to file:', Nm);
            if Nm <> '' then PrintDoc(Nm);
          end;
        27, K_SF7: Done := True;
      end;
    end;
  until Done;
  InPreview := False;
  { back to where the cursor was }
  if NHead + NTail > 0 then
  begin
    WinSeek(CurAbs);
    if (TopAbs >= HeadLen) and (TopAbs <= HeadLen + TLen) then
      TopLine := LineOf(TopAbs - HeadLen);
    EnsureVisible;
  end
  else
  begin
    Cur := Word(CurAbs);  TopLine := OldTop;
    EnsureVisible;
  end;
  ForgetScreen;
  StatOk := False;
  FullRedraw := True;
END;

{ ===============================================================
  Spelling: F10 goes through the unknown words from the cursor on
  =============================================================== }
{ the next word to mark from P on (P not inside a word) }
FUNCTION NextBad(P : Word; VAR A, B : Word) : Boolean;
BEGIN
  NextBad := False;
  while P < TLen do
    if IsWC(Txt^[P]) then
    begin
      A := P;
      while (P < TLen) and IsWC(Txt^[P]) do Inc(P);
      B := P;
      if BadWord(A, B) then
      begin
        NextBad := True;  Exit;
      end;
    end
    else
      Inc(P);
END;

{ the lines the selection or cursor covers need drawing again }
PROCEDURE DirtySel;
BEGIN
  if (SelA >= 0) and (SelA < Cur) then MarkDirty(LineOf(SelA), LineOf(Cur))
  else if SelA >= 0 then MarkDirty(LineOf(Cur), LineOf(SelA))
  else MarkDirty(LineOf(Cur), LineOf(Cur));
END;

{ each unknown word is selected; its suggestions are in the bar:
  1..8 take one, A adds the word to the user's dictionary, I ignores
  it in this session, Space (or any other key) skips it, Esc stops }
PROCEDURE SpellCheck;
VAR
  P, A, B : Word;
  L : TSpList;
  N, I : Integer;
  K : Word;
  S, W : STRING;
  NA : ARRAY[0..SP_MAXW - 1] OF Byte;
  Done, Any, Found : Boolean;
  AbsA : LongInt;
BEGIN
  if not SpOk then
  begin
    Msg := 'No dictionary (' + DicName + ')';  Exit;
  end;
  if not SpellOn then
  begin
    SpellOn := True;  FullRedraw := True;
  end;
  P := Cur;
  while (P > 0) and IsWC(Txt^[P - 1]) do Dec(P);
  Done := False;  Any := False;
  repeat
    Found := NextBad(P, A, B);
    if not Found and (NTail > 0) then
    begin
      { on in the text after the window }
      DirtySel;
      WinSeek(HeadLen + TLen);
      P := Cur;
    end
    else if not Found then
    begin
      if Any then Msg := 'Spelling: no more unknown words'
      else Msg := 'Spelling: no unknown words after the cursor';
      Done := True;
    end
    else
    begin
      Any := True;
      DirtySel;
      SelA := A;  Cur := B;  MarkMode := False;
      { the window may move: keep the word by its place in the document }
      AbsA := HeadLen + A;
      WinBalance;
      A := Word(AbsA - HeadLen);  B := Word(A + (Cur - SelA));
      EnsureVisible;
      DirtySel;
      Redraw;
      W[0] := Chr(B - A);
      Move(Txt^[A], W[1], B - A);
      N := SpSuggest(W, L);
      S := '~e^' + W + '^~f ';
      if N = 0 then S := S + '  no suggestions';
      I := 0;
      while (I < N) and
            (UiWidth(S + '  ' + KeyTag(Chr(Ord('1') + I)) + ' ' + L[I]) < 400) do
      begin
        S := S + '  ' + KeyTag(Chr(Ord('1') + I)) + ' ' + L[I];
        Inc(I);
      end;
      N := I;
      DrawBar(STAT_Y, S, KeyTag('A') + ' add  ' + KeyTag('I') + ' ignore  ' +
              KeyTag('Space') + ' skip  ' + KeyTag('Esc'));
      K := GetKey;
      while K = K_SHOT do              { a script's screenshot of the bar }
      begin
        InPreview := True;  SaveShot;  InPreview := False;
        K := GetKey;
      end;
      DirtySel;
      P := B;
      if (K >= Ord('1')) and (K < Ord('1') + N) then
      begin
        S := L[K - Ord('1')];
        FillChar(NA, SizeOf(NA), Att^[A]);
        SelA := -1;
        DeleteAt(A, B - A);
        if InsertAt(A, S[1], NA, Length(S)) then P := A + Length(S)
        else P := A;
        Cur := P;
      end
      else if (K = Ord('A')) or (K = Ord('a')) then
      begin
        if not SpAdd(W) then Msg := 'Could not add ' + W + ' to ' + DIC_USER;
        FullRedraw := True;
      end
      else if (K = Ord('I')) or (K = Ord('i')) then
      begin
        SpIgnore(W);
        FullRedraw := True;
      end
      else if (K = 27) or (K = K_QUIT) then
      begin
        Done := True;
        if K = K_QUIT then Quit := True;
      end;
    end;
  until Done;
  DirtySel;
  SelA := -1;
END;

{ ===============================================================
  Thesaurus: Alt+F1 on a word (WordPerfect's key)
  =============================================================== }
CONST
  TH_MAX  = 4096;                  { the largest value }
  TH_COLS = 3;
  TH_ROWS = 17;
  TH_COLW = 176;
  POS_NAME : ARRAY[0..3] OF STRING[9] = ('adjective', 'noun', 'adverb', 'verb');
TYPE
  TThVal  = ARRAY[0..TH_MAX - 1] OF Byte;
  TThSyns = ARRAY[0..TH_COLS * TH_ROWS - 1] OF Word;

{ one meaning of a thesaurus value: its part of speech, label and
  synonyms (offsets into V); False if the value is damaged }
FUNCTION ThSense(VAR V : TThVal; N : Word; Sense : Integer; VAR PosK : Byte;
                 VAR Lab : STRING; VAR SynO : TThSyns; VAR NS : Integer) : Boolean;
VAR
  P : Word;
  I, J : Integer;
BEGIN
  ThSense := False;
  NS := 0;
  if (N < 1) or (Sense >= V[0]) then Exit;
  P := 1;
  for I := 0 to Sense do
  begin
    if P + 2 > N then Exit;
    PosK := V[P];
    Lab[0] := Chr(V[P + 1]);
    if P + 2 + V[P + 1] + 1 > N then Exit;
    Move(V[P + 2], Lab[1], V[P + 1]);
    Lab := SpFromGeos(Lab);
    P := P + 2 + V[P + 1];
    NS := V[P];  Inc(P);
    for J := 0 to NS - 1 do
    begin
      if P >= N then Exit;
      if J < TH_COLS * TH_ROWS then SynO[J] := P;
      P := P + 1 + V[P];
    end;
  end;
  if P > N then Exit;
  if NS > TH_COLS * TH_ROWS then NS := TH_COLS * TH_ROWS;
  ThSense := True;
END;

FUNCTION ThSyn(VAR V : TThVal; O : Word) : STRING;
VAR S : STRING;
BEGIN
  S[0] := Chr(V[O]);
  Move(V[O + 1], S[1], V[O]);
  ThSyn := SpFromGeos(S);
END;

PROCEDURE Thesaurus;
VAR
  A, B, N, Got : Word;
  W, S, Lab : STRING;
  V : ^TThVal;
  SynO : TThSyns;
  NS, Sense, NSense, Sel, I, Y, X, Dummy : Integer;
  PosK : Byte;
  K : Word;
  Done, Cap : Boolean;
  NA : ARRAY[0..63] OF Byte;
BEGIN
  if not ThOpen(ThFile) then
  begin
    Msg := 'No thesaurus (' + ThFile + ')';  Exit;
  end;
  { the word at or just before the cursor }
  A := Cur;
  while (A > 0) and IsLetter(Txt^[A - 1]) do Dec(A);
  B := Cur;
  while (B < TLen) and IsLetter(Txt^[B]) do Inc(B);
  if (B = A) or (B - A > 40) then
  begin
    Msg := 'Thesaurus: put the cursor on a word';  Exit;
  end;
  W[0] := Chr(B - A);
  Move(Txt^[A], W[1], B - A);
  if not HeapFor(SizeOf(TThVal)) then
  begin
    Msg := 'Not enough memory for the thesaurus';  Exit;
  end;
  New(V);
  if not ThLookup(W, V^, TH_MAX, N) and
     not ((Length(W) > 3) and (W[Length(W)] = 's') and
          ThLookup(Copy(W, 1, Length(W) - 1), V^, TH_MAX, N)) then
  begin
    Dispose(V);
    Msg := 'Thesaurus: no entry for ' + W;  Exit;
  end;
  Cap := UpL1(W[1]) = W[1];
  NSense := V^[0];
  Sense := 0;  Sel := 0;  Done := False;
  repeat
    if not ThSense(V^, N, Sense, PosK, Lab, SynO, NS) then
    begin
      NS := 0;  Lab := '(damaged entry)';
    end;
    if Sel >= NS then Sel := NS - 1;
    if Sel < 0 then Sel := 0;
    { the page: the word, the meaning, the synonyms in columns }
    FillBg(DOC_Y0, DOC_Y1);
    Y := DOC_Y0 + 16;
    Move(PageBg, BgCol, SCR_W);
    FillChar(FgCol, SCR_W, C_BLACK);
    S := '^Thesaurus:^ ' + W + '      meaning ' + IntStr(Sense + 1) + ' of ' +
         IntStr(NSense);
    Dummy := BandText(64, 14, 20, C_BLACK, S);
    EmitBand(Y, 20);  Y := Y + 24;
    Move(PageBg, BgCol, SCR_W);
    FillChar(FgCol, SCR_W, C_BLUE);
    if PosK <= 3 then S := '(' + POS_NAME[PosK] + ') ' else S := '';
    S := S + Lab;
    if UiWidth(S) > 520 then
    begin
      while (Length(S) > 1) and (UiWidth(S + '...') > 520) do Dec(S[0]);
      S := S + '...';
    end;
    Dummy := BandText(64, 14, 20, C_BLUE, S);
    EmitBand(Y, 20);  Y := Y + 28;
    for I := 0 to TH_ROWS - 1 do
    begin
      Move(PageBg, BgCol, SCR_W);
      FillChar(FgCol, SCR_W, C_BLACK);
      for X := 0 to TH_COLS - 1 do
        if X * TH_ROWS + I < NS then
        begin
          S := ThSyn(V^, SynO[X * TH_ROWS + I]);
          if X * TH_ROWS + I = Sel then
            FillChar(BgCol[60 + X * TH_COLW], UiWidth(S) + 8, SEL_C);
          Dummy := BandText(64 + X * TH_COLW, 14, 20, C_BLACK, S);
        end;
      EmitBand(Y, 20);
      Y := Y + 20;
    end;
    DrawBar(STAT_Y, '~e^Thesaurus^~f  ' + KeyTag('Arrows') + ' choose  ' +
            KeyTag('Enter') + ' replace  ' + KeyTag('PgUp PgDn') + ' meaning',
            KeyTag('Esc'));
    K := GetKey;
    case K of
      K_SHOT: begin
                InPreview := True;  SaveShot;  InPreview := False;
              end;
      K_DOWN:  if Sel + 1 < NS then Inc(Sel);
      K_UP:    if Sel > 0 then Dec(Sel);
      K_RIGHT: if Sel + TH_ROWS < NS then Sel := Sel + TH_ROWS;
      K_LEFT:  if Sel >= TH_ROWS then Sel := Sel - TH_ROWS;
      K_PGDN:  if Sense + 1 < NSense then
               begin
                 Inc(Sense);  Sel := 0;
               end;
      K_PGUP:  if Sense > 0 then
               begin
                 Dec(Sense);  Sel := 0;
               end;
      13: begin
            if NS > 0 then
            begin
              S := ThSyn(V^, SynO[Sel]);
              if Cap then S[1] := UpL1(S[1]);
              if Length(S) > 64 then S[0] := #64;
              FillChar(NA, SizeOf(NA), Att^[A]);
              SelA := -1;
              DeleteAt(A, B - A);
              if InsertAt(A, S[1], NA, Length(S)) then Cur := A + Length(S)
              else Cur := A;
              Modified := True;
              Msg := W + ' replaced by ' + S;
            end;
            Done := True;
          end;
      27, K_AF1: Done := True;
      K_QUIT: begin
                Quit := True;  Done := True;
              end;
    end;
  until Done;
  Dispose(V);
  ForgetScreen;
  StatOk := False;
  FullRedraw := True;
END;

{ ===============================================================
  Find and replace, word count
  =============================================================== }
{ the search text matches at P (case ignored) }
FUNCTION MatchAt(P : Word; S : STRING) : Boolean;
VAR
  I : Integer;
  M : Boolean;
BEGIN
  M := LongInt(P) + Length(S) <= TLen;
  I := 1;
  while M and (I <= Length(S)) do
  begin
    if UpL1(Txt^[P + I - 1]) <> UpL1(S[I]) then M := False;
    Inc(I);
  end;
  MatchAt := M;
END;

{ the next match of FindS at or after P, in the whole document: the
  window moves on through the text after it.  Found: selected.  Not
  found: the cursor goes back to where it was }
FUNCTION FindFrom(P : Word) : Boolean;
VAR
  Org, AbsA, Reach : LongInt;
  Found, Done : Boolean;
  L : Integer;
  C1 : Char;
BEGIN
  Org := HeadLen + Cur;
  L := Length(FindS);
  Found := False;  Done := (L = 0);
  if L > 0 then C1 := UpCase(FindS[1]);
  while not Done do
  begin
    while (P < TLen) and ((UpCase(Txt^[P]) <> C1) or
                          not MatchAt(P, FindS)) do Inc(P);
    if P < TLen then
    begin
      Found := True;  Done := True;
    end
    else if NTail > 0 then
    begin
      { a match never crosses the window's end: a paragraph starts
        there, and the search text has no paragraph mark }
      Reach := HeadLen + TLen;
      WinSeek(Reach);
      if HeadLen + TLen <= Reach then Done := True
      else P := Word(Reach - HeadLen);
    end
    else
      Done := True;
  end;
  if Found then
  begin
    SelA := P;  Cur := P + L;  MarkMode := False;
    AbsA := HeadLen + P;
    WinBalance;
    SelA := AbsA - HeadLen;  Cur := Word(SelA) + L;
    EnsureVisible;
  end
  else if (Org < HeadLen) or (Org > HeadLen + TLen) then
    WinSeek(Org)
  else
    Cur := Word(Org - HeadLen);
  FindFrom := Found;
END;

{ Ctrl+F (ask), Ctrl+G (again): from the cursor on }
PROCEDURE Find(Ask : Boolean);
VAR S : STRING;
BEGIN
  if Ask or (FindS = '') then
  begin
    S := Prompt('Find:', FindS);
    if S = '' then Exit;
    FindS := S;
  end;
  DirtySel;
  if not FindFrom(Cur) then
    Msg := 'Not found: ' + FindS
  else
    Msg := 'Found  (Ctrl+G: again)';
END;

{ Ctrl+R: each match is selected and asked for: Y replace, N skip,
  A replace this and all after it, Esc stop }
PROCEDURE Replace;
VAR
  S : STRING;
  A, P : Word;
  K : Word;
  N, I : Integer;
  All, Done : Boolean;
  NA : ARRAY[0..255] OF Byte;
BEGIN
  S := Prompt('Replace:', FindS);
  if S = '' then Exit;
  FindS := S;
  ReplS := Prompt('With:', ReplS);           { empty: delete them }
  N := 0;  All := False;  Done := False;
  P := Cur;
  repeat
    DirtySel;
    if not FindFrom(P) then Done := True
    else
    begin
      A := Word(SelA);
      K := Ord('Y');
      if not All then
      begin
        DirtySel;
        Redraw;
        DrawBar(STAT_Y, '~e^Replace?^~f  ' + KeyTag('Y') + ' yes  ' +
                KeyTag('N') + ' no  ' + KeyTag('A') + ' all',
                KeyTag('Esc') + ' stop');
        K := GetKey;
        while K = K_SHOT do
        begin
          InPreview := True;  SaveShot;  InPreview := False;
          K := GetKey;
        end;
      end;
      if K < 256 then K := Ord(UpCase(Chr(K)));
      if K = Ord('A') then
      begin
        All := True;  K := Ord('Y');
      end;
      DirtySel;
      if K = Ord('Y') then
      begin
        for I := 1 to Length(ReplS) do NA[I - 1] := Att^[A];
        SelA := -1;
        DeleteAt(A, Length(FindS));
        if InsertAt(A, ReplS[1], NA, Length(ReplS)) then
          P := A + Length(ReplS)
        else
          P := A;
        Cur := P;
        Inc(N);
      end
      else if K = Ord('N') then
      begin
        SelA := -1;  P := Cur;
      end
      else
      begin
        if K = K_QUIT then Quit := True;
        Done := True;
      end;
    end;
  until Done;
  DirtySel;
  SelA := -1;
  Msg := IntStr(N) + ' replaced';
  MarkDirtyToEnd(0);
END;

{ Ctrl+W: words, characters and pages of the whole document }
PROCEDURE WordCount;
VAR
  K : Integer;
  P, NP, ML : Word;
  TB, PT : PTextBuf;
  AB, PA : PAttBuf;
  W, C : LongInt;
  InW : Boolean;
BEGIN
  W := 0;  C := 0;  InW := False;
  if not PartBufs(TB, AB, ML) then
  begin
    Msg := 'Not enough memory to count the words';
    Exit;
  end;
  for K := 0 to DocParts - 1 do
  begin
    DocPart(K, TB, AB, PT, PA, NP);
    if NP > 0 then
      for P := 0 to NP - 1 do
      begin
        if PT^[P] >= ' ' then Inc(C);
        if IsWC(PT^[P]) then
        begin
          if not InW then Inc(W);
          InW := True;
        end
        else if PT^[P] <> '''' then
          InW := False;
      end;
  end;
  if ML > 0 then
  begin
    FreeMem(TB, ML);  FreeMem(AB, ML);
  end;
  Msg := IntStr(W) + ' words   ' + IntStr(C) + ' characters   ' +
         IntStr(NPages) + ' pages';
END;

PROCEDURE HandleJustify;
BEGIN
  Justify := not Justify;
  Modified := True;
  LayoutAll;
  FullRedraw := True;
  if Justify then Msg := 'Justified  (Alt+J: ragged right)'
  else Msg := 'Ragged right  (Alt+J: justified)';
END;

{ Shift+F8 Y: words broken at the end of a line, from the .HYP file
  next to the dictionary; the whole document is laid out again }
PROCEDURE HandleHyphen;
BEGIN
  if not Hyphen and not HyOk then
    if not HyOpen(HyFile, HyEms) then
    begin
      Msg := 'No hyphenation file (' + HyFile + ')';
      Exit;
    end;
  Hyphen := not Hyphen;
  Modified := True;
  Reflow;
  FullRedraw := True;
  if Hyphen then Msg := 'Hyphenated from ' + HyFile
  else Msg := 'Not hyphenated';
END;

{ the table row starting at PS holds nothing but tabs }
FUNCTION EmptyRow(PS : Word) : Boolean;
VAR
  Q : Word;
  E : Boolean;
BEGIN
  Q := PS + 1;  E := True;
  while (Q < TLen) and (Txt^[Q] <> CH_PARA) and E do
  begin
    if Txt^[Q] <> CH_TAB then E := False;
    Inc(Q);
  end;
  EmptyRow := E;
END;

{ Alt+T: the paragraph (or those selected) table rows, or no more }
PROCEDURE TableKey;
VAR
  A, B, PS : Word;
  F : Byte;
  Done : Boolean;
BEGIN
  if not ParaRange(A, B) then Exit;
  if FmtAt(A) AND F_KIND = F_TABLE then F := 0 else F := F_TABLE;
  PS := ParaHead(B);  Done := False;
  repeat
    if ((PS >= TLen) or (Txt^[PS] <> CH_IMG)) and
       (FmtAt(PS) AND F_KIND <> F_RULE) then SetParaFmt(PS, F);
    if PS <= A then Done := True
    else PS := ParaHead(PS - 1);
  until Done;
  if F <> 0 then Msg := 'Table: Tab goes to the next column  (Alt+T: off)'
  else Msg := 'No table';
END;

{ 1/10 mm as text }
FUNCTION MmStr(V : Integer) : STRING;
BEGIN
  if V MOD 10 = 0 then MmStr := IntStr(V DIV 10)
  else MmStr := IntStr(V DIV 10) + '.' + IntStr(V MOD 10);
END;

{ four margins in mm from S ("18.3 18.3 20 20"); False if not four
  numbers from 5 to 60 mm }
TYPE
  TMargins = ARRAY[0..3] OF Integer;

FUNCTION ParseMargins(S : STRING; VAR M : TMargins) : Boolean;
VAR
  I, K, V, D : Integer;
  Ok, Any : Boolean;
BEGIN
  S := S + ' ';
  K := 0;  V := 0;  D := -1;  Any := False;  Ok := True;
  for I := 1 to Length(S) do
    if S[I] in ['0'..'9'] then
    begin
      if D < 1 then V := V * 10 + Ord(S[I]) - 48;
      if D >= 0 then Inc(D);
      Any := True;
    end
    else if (S[I] = '.') or (S[I] = ',') then D := 0
    else if Any then
    begin
      if D <= 0 then V := V * 10;
      if (K > 3) or (V < 50) or (V > 600) then Ok := False
      else M[K] := V;
      Inc(K);  V := 0;  D := -1;  Any := False;
    end;
  ParseMargins := Ok and (K = 4);
END;

{ Shift+F8, WordPerfect's format key: justification, page numbers, a
  header, margins and paper for the whole document }
PROCEDURE FormatMenu;
VAR
  K : Word;
  S : STRING;
  M : TMargins;
BEGIN
  DrawBar(STAT_Y, '~e^Format^~f  ' + KeyTag('J') + ' justify  ' +
          KeyTag('Y') + ' hyphens  ' + KeyTag('G') + ' greys  ' +
          KeyTag('N') + ' numbers  ' + KeyTag('H') + ' header  ' +
          KeyTag('M') + ' margins  ' + KeyTag('T') + ' tabs  ' +
          KeyTag('P') + ' paper', KeyTag('Esc'));
  K := GetKey;
  while K = K_SHOT do
  begin
    InPreview := True;  SaveShot;  InPreview := False;
    K := GetKey;
  end;
  if K < 256 then K := Ord(UpCase(Chr(K)));
  case K of
    Ord('J'): HandleJustify;
    Ord('Y'): HandleHyphen;
    Ord('G'): begin
                PrnGrey := not PrnGrey;
                Modified := True;
                if PrnGrey then Msg := 'Colours print as shades of grey'
                else Msg := 'Colours print black';
              end;
    Ord('N'): begin
                NumPos := (NumPos + 1) MOD 4;
                Modified := True;
                case NumPos of
                  0: Msg := 'No page numbers';
                  1: Msg := 'Page numbers: bottom centre';
                  2: Msg := 'Page numbers: bottom right';
                  3: Msg := 'Page numbers: top right';
                end;
              end;
    Ord('H'): begin
                HeaderS := Prompt('Header (empty: none):', HeaderS);
                Modified := True;
                if HeaderS = '' then Msg := 'No header'
                else Msg := 'Header: ' + HeaderS;
              end;
    Ord('M'): begin
                S := Prompt('Margins, mm (left right top bottom):',
                            MmStr(MarginT[0]) + ' ' + MmStr(MarginT[1]) + ' ' +
                            MmStr(MarginT[2]) + ' ' + MmStr(MarginT[3]));
                if S = '' then
                else if not ParseMargins(S, M) then
                  Msg := 'Margins: four numbers from 5 to 60 mm'
                else
                begin
                  Move(M, MarginT, SizeOf(MarginT));
                  SetPage;
                  Reflow;
                  Modified := True;
                  Msg := 'Margins ' + S + ' mm';
                end;
              end;
    Ord('T'): begin
                S := Prompt('Tab stops every ... mm:', MmStr(TabMm));
                M[0] := 0;
                if S <> '' then
                  if ParseMargins(S + ' 10 10 10', M) then
                  begin
                    TabMm := M[0];
                    SetPage;
                    Reflow;
                    Modified := True;
                    Msg := 'Tab stops every ' + MmStr(TabMm) + ' mm';
                  end
                  else
                    Msg := 'Tabs: from 5 to 60 mm';
              end;
    Ord('P'): begin
                Paper := 1 - Paper;
                SetPage;
                Reflow;
                Modified := True;
                if Paper = 1 then Msg := 'Paper: Letter (8.5 x 11 in)'
                else Msg := 'Paper: A4';
              end;
    K_QUIT: Quit := True;
  end;
END;

{ the cursor is in a rule's paragraph }
FUNCTION InRule : Boolean;
BEGIN
  InRule := FmtAt(ParaHead(Cur)) AND F_KIND = F_RULE;
END;

PROCEDURE MoveTo(P : Word; Ext : Boolean);
BEGIN
  if Ext then
  begin
    if SelA < 0 then SelA := Cur;
  end
  else
    SelA := -1;
  Cur := P;
END;

VAR
  Dragging : Boolean;              { the left button went down in the text }
  ClickT : LongInt;                { the last click: time, place }
  ClickX, ClickY : Integer;

{ a click puts the cursor there (with Shift: the selection to there),
  a drag selects, a double click selects a word }
PROCEDURE MouseKey(K : Word; Ext : Boolean);
VAR
  I : Integer;
  P, A : Word;
  T : LongInt;

  FUNCTION InWord(C : Char) : Boolean;
  BEGIN
    InWord := C in ['A'..'Z', 'a'..'z', '0'..'9', ''''];
  END;

BEGIN
  MovePointer(MseX, MseY);
  if (K = K_MDOWN) and (MseY > ViewY1) then Exit;
  if (K = K_MDRAG) and not Dragging then Exit;
  I := LineAtY(MseY);
  P := PosAtX(I, MseX);
  if K = K_MDOWN then
  begin
    T := GetTicks;
    if (Abs(MseX - ClickX) <= 3) and (Abs(MseY - ClickY) <= 3) and
       (ScriptOn or (T - ClickT <= 9)) and (ClickT >= 0) then
    begin
      { a double click: the word }
      A := P;
      while (A > 0) and InWord(Txt^[A - 1]) do Dec(A);
      while (P < TLen) and InWord(Txt^[P]) do Inc(P);
      SelA := A;  Cur := P;
      ClickT := -1;
      Dragging := False;
      Exit;
    end;
    ClickT := T;  ClickX := MseX;  ClickY := MseY;
    MoveTo(P, Ext);
    Dragging := True;
  end
  else
  begin
    ClickT := -1;
    MoveTo(P, True);
  end;
END;

VAR
  AllSel : Boolean;                { Ctrl+A in a document larger than the
                                     window: the next key decides }

{ a style key for the whole document, a window at a time: each window
  from where the one before ended; on or off as for the first
  character }
PROCEDURE AllApply(K : Word);
VAR
  Pos0, Pos : LongInt;
  A, P0 : Word;
  On, Done : Boolean;
  C, Bit, Op : Byte;
BEGIN
  DrawBar(STAT_Y, '~e^Whole document^~f ...', '');
  Pos0 := HeadLen + Cur;
  UndoOpen := False;
  WinSeek(0);
  { the first character of body text decides (headings are bold) }
  P0 := 0;
  while (P0 < TLen - 1) and ((Txt^[P0] <= ' ') or (Att^[P0] SHR 6 = 1) or
        (Att^[P0] SHR 6 = 2)) do Inc(P0);
  Bit := 0;  Op := 0;  C := 0;
  case K of
    K_ALTB: Bit := A_BOLD;
    K_ALTI: Bit := A_ITAL;
    K_ALTU: Bit := ST_U;
    K_ALTK: Bit := ST_S;
  end;
  if (K = K_ALTB) or (K = K_ALTI) then On := Att^[P0] AND Bit = 0
  else if (K = K_ALTU) or (K = K_ALTK) then
  begin
    On := StyDec(Att^[P0]) AND Bit = 0;
    if On then Op := 1 else Op := 2;
  end
  else if K = K_ALTC then C := (StyCol(Att^[P0]) + 1) MOD 15
  else if K = K_ALTP then C := (StyHl(Att^[P0]) + 1) MOD (HL_N + 1);
  Pos := 0;  Done := False;
  repeat
    A := Word(Pos - HeadLen);
    if A < TLen then
      case K of
        K_ALTB, K_ALTI:
          if On then SetAttrs(A, TLen, Bit, Bit) else SetAttrs(A, TLen, Bit, 0);
        K_ALTU, K_ALTK: StyApply(A, TLen, Op, Bit);
        K_ALTC: StyApply(A, TLen, 0, C);
        K_ALTP: StyApply(A, TLen, 3, C);
        K_F5, K_F6, K_F8:
          begin
            SelA := A;  Cur := TLen;
            StyleKey(K - K_F5);
          end;
        K_F7:
          begin
            SelA := A;  Cur := TLen;
            SetHeading(2);
          end;
      end;
    Pos := HeadLen + TLen;
    if (Pos >= DocLen) or (Msg <> '') then Done := True
    else WinSeek(Pos);
  until Done;
  WinSeek(Pos0);
  FullRedraw := True;
  if Msg = '' then Msg := 'Done for the whole document';
END;

{ Del after Ctrl+A in a large document: all of it, the page settings
  kept }
PROCEDURE AllDelete;
VAR
  K : Word;
  N : STRING;
BEGIN
  DrawBar(STAT_Y, '~e^Delete the whole document?^~f  Y / N', '');
  K := GetKey;
  while K = K_SHOT do
  begin
    InPreview := True;  SaveShot;  InPreview := False;
    K := GetKey;
  end;
  if (K < 256) and (UpCase(Chr(K)) = 'Y') then
  begin
    N := DocName;
    MdSettingsOut;
    NewDoc;
    MdSettingsIn;
    DocName := N;
    Modified := True;
    LayoutAll;
    Cur := 0;
    FullRedraw := True;
    Msg := 'Deleted';
  end
  else
    SelA := -1;
END;

FUNCTION AskSave : Boolean;    { False = cancelled }
VAR
  K : Word;
  N : STRING;
BEGIN
  AskSave := True;
  if not Modified then Exit;
  DrawBar(STAT_Y, '~e^Save changes?^~f  Y / N', 'Esc cancel');
  repeat
    K := GetKey;
  until (UpCase(Chr(K AND 255)) in ['Y', 'N']) or (K = 27) or (K = K_QUIT);
  if (K = 27) then AskSave := False
  else if UpCase(Chr(K AND 255)) = 'Y' then
  begin
    N := DocName;
    if N = '' then N := Prompt('Save as:', 'DOC.CGW');
    if N = '' then AskSave := False
    else AskSave := SaveDoc(N);
  end;
END;

PROCEDURE HandleKey(K : Word);
VAR
  OldCur : Word;
  OldSel : LongInt;
  OldLine, OldTop, I, X, N : Integer;
  Ext, KeepGoal, IsStyle, Typing : Boolean;
  PS, Q : Word;
  F : Byte;
  Lo, Hi : LongInt;
  S : STRING;
  T : ARRAY[0..31] OF Char;
  A : ARRAY[0..31] OF Byte;
BEGIN
  OldCur := Cur;  OldSel := SelA;  OldLine := CurLineIdx;
  OldTop := TopLine;  LayoutTouched := False;
  if (K = K_MMOVE) or (K = K_MUP) then
  begin
    MovePointer(MseX, MseY);
    if K = K_MUP then Dragging := False;
    Exit;
  end;
  { a key starts a new action for undo; typing on stays in the last }
  Typing := IsTyped(K) and not HasSel;
  if not (Typing and WasTyping) then UndoOpen := False;
  WasTyping := Typing;
  Ext := ShiftDown;
  KeepGoal := False;
  if K <> K_SHOT then Msg := '';     { a script's screenshot shows it }
  if AllSel and (K <> K_SHOT) then
  begin
    { Ctrl+A in a document larger than the window }
    AllSel := False;
    if (K = K_ALTB) or (K = K_ALTI) or (K = K_ALTU) or (K = K_ALTK) or
       (K = K_ALTC) or (K = K_ALTP) or ((K >= K_F5) and (K <= K_F8)) then
    begin
      AllApply(K);
      K := K_NONE;
    end
    else if (K = K_DEL) or (K = 8) then
    begin
      AllDelete;
      K := K_NONE;
    end
    else if (K = 3) or (K = 24) then
    begin
      Msg := 'The whole document is too large for the clipboard';
      K := K_NONE;
    end
    else
      SelA := -1;
  end;
  case K of
    K_SHON: ScriptShift := True;
    K_SHOFF: ScriptShift := False;
    K_QUIT: Quit := True;
    K_VERIFY: Verify;
    K_SHOT: SaveShot;
    K_RT: RoundTrip;
    K_ALTM: begin
              MarkMode := not MarkMode;
              if not MarkMode then SelA := -1;
            end;
    K_LEFT: if Cur > 0 then MoveTo(Cur - 1, Ext) else MoveTo(Cur, Ext);
    K_RIGHT: if Cur < TLen then MoveTo(Cur + 1, Ext) else MoveTo(Cur, Ext);
    K_HOME: MoveTo(Lines^[CurLineIdx].Start, Ext);
    K_END: MoveTo(LineEndPos(CurLineIdx), Ext);
    K_CHOME: if NHead > 0 then WinSeek(0) else MoveTo(0, Ext);
    K_CEND: if NTail > 0 then WinSeek(DocLen) else MoveTo(TLen, Ext);
    K_UP, K_DOWN, K_PGUP, K_PGDN:
      begin
        if GoalX < 0 then GoalX := PenAt(CurLineIdx, Cur);
        KeepGoal := True;
        I := CurLineIdx;
        if (K = K_UP) or (K = K_DOWN) then N := 1 else N := 20;
        if (K = K_UP) or (K = K_PGUP) then
        begin
          I := I - N;
          if I < 0 then I := 0;
          if K = K_PGUP then
          begin
            TopLine := TopLine - N;
            if TopLine < 0 then TopLine := 0;
          end;
        end
        else
        begin
          I := I + N;
          if I > NLines - 1 then I := NLines - 1;
          if K = K_PGDN then
          begin
            TopLine := TopLine + N;
            if TopLine > MaxTop then TopLine := MaxTop;
            if TopLine > I then TopLine := I;
          end;
        end;
        MoveTo(PosAtX(I, GoalX), Ext);
      end;
    1: begin                       { Ctrl+A }
         SelA := 0;  Cur := TLen;
         if NHead + NTail > 0 then
         begin
           AllSel := True;
           Msg := 'All selected: a style key or Del for the whole document';
         end;
       end;
    3: CopySel;
    24: begin
          CopySel;  DeleteSel;
          CleanCodes(Cur, Cur);
        end;
    22: if InRule then
          Msg := 'A rule holds no text'
        else
        begin
          if HasSel and (SelA < Cur) then N := SelA else N := Cur;
          Paste;
          CleanCodes(N, Cur);
        end;
    K_CF: Find(True);
    K_CG: Find(False);
    K_CR: Replace;
    K_CW: WordCount;
    K_CZ: UndoLast;
    8: begin
         if HasSel then DeleteSel
         else if Cur > 0 then
         begin
           Dec(Cur);
           DeleteAt(Cur, 1);
         end;
         CleanCodes(Cur, Cur);
       end;
    K_DEL: begin
             if HasSel then DeleteSel
             else if Cur < TLen then DeleteAt(Cur, 1);
             CleanCodes(Cur, Cur);
           end;
    13: begin
          PS := ParaHead(Cur);
          F := FmtAt(PS);
          if (F AND F_KIND in [F_BULLET, F_NUM, F_QUOTE]) and not HasSel and
             (Cur = PS + 1) and ((Cur >= TLen) or (Txt^[Cur] = CH_PARA)) then
            SetParaFmt(PS, 0)            { Enter in an empty item: list ends }
          else if (F AND F_KIND = F_TABLE) and not HasSel and EmptyRow(PS) then
          begin
            { Enter in an empty row: the table ends }
            Q := ParaEnd(PS);
            if (Q > PS) and ((Q >= TLen) or (Txt^[Q - 1] = CH_PARA)) then
              if Txt^[Q - 1] = CH_PARA then Dec(Q);
            if Q > PS + 1 then DeleteAt(PS + 1, Q - PS - 1);
            Cur := PS + 1;
            SetParaFmt(PS, 0);
          end
          else
          begin
            N := TLen;
            TypeChar(CH_PARA, CurAttr);
            if TLen > N then CheckTyped(Cur - 1);
            { a new item, quote paragraph }
            if (F AND F_KIND in [F_BULLET, F_NUM, F_QUOTE]) and (TLen > N) then
            begin
              T[0] := CH_FMT;  A[0] := F;
              if InsertAt(Cur, T, A, 1) then Inc(Cur);
            end
            else if (F AND F_KIND = F_TABLE) and (TLen > N) then
            begin
              { a new row with as many cells as the one above }
              T[0] := CH_FMT;  A[0] := F;
              N := 1;
              Q := PS;
              while (Q < Cur - 1) and (N < 30) do
              begin
                if Txt^[Q] = CH_TAB then
                begin
                  T[N] := CH_TAB;  A[N] := CurAttr;  Inc(N);
                end;
                Inc(Q);
              end;
              Q := Cur;
              while (Q < TLen) and (Txt^[Q] <> CH_PARA) and (N < 30) do
              begin
                if Txt^[Q] = CH_TAB then N := 30;
                Inc(Q);
              end;
              if N = 30 then N := 1;    { the rest of the row came down }
              if InsertAt(Cur, T, A, N) then Inc(Cur);
            end;
          end;
        end;
    K_STAB: if not ItemLevel(False) then;
    K_ALTL: CycleFmt(False);
    K_ALTQ: CycleFmt(True);
    K_ALTH: InsertRule;
    K_ALTJ: HandleJustify;
    K_SF8: FormatMenu;
    K_AF3: ToggleReveal;
    K_AF1: Thesaurus;
    K_ALTU: ToggleDeco(ST_U);
    K_ALTK: ToggleDeco(ST_S);
    9: if not ItemLevel(True) then
       begin
         if InRule then Msg := 'No text in a rule'
         else
         begin
           DeleteSel;
           T[0] := CH_TAB;  A[0] := CurAttr;
           if InsertAt(Cur, T, A, 1) then Inc(Cur);
         end;
       end;
    K_ALTT: TableKey;
    K_MDOWN, K_MDRAG: MouseKey(K, Ext);
    27: if AskSave then Quit := True;
    K_F1: ShowHelp;
    K_F2: begin
            S := DocName;
            if S = '' then S := 'DOC.MD';
            S := Prompt('Save as:', S);
            if S <> '' then
              if SaveDoc(S) then;
          end;
    K_F3: if AskSave then
          begin
            S := Prompt('Open:', '');
            if S <> '' then
              if LoadDoc(S) then
              begin
                TopLine := 0;  SelA := -1;
              end;
          end;
    K_F4: begin
            S := Prompt('Image (GIF, PGM):', 'SPHERES.PGM');
            if S <> '' then InsertImage(S);
          end;
    K_F5: StyleKey(0);
    K_F6: StyleKey(1);
    K_F7: StyleKey(2);
    K_F8: StyleKey(3);
    K_SF7: Preview;
    K_F10: SpellCheck;
    K_ALTS: if not SpOk then Msg := 'No dictionary (' + DicName + ')'
            else
            begin
              SpellOn := not SpellOn;
              FullRedraw := True;
              if SpellOn then Msg := 'Spelling on: unknown words marked'
              else Msg := 'Spelling off';
            end;
    K_F9: begin
            ForgetScreen;
            StatOk := False;
            FullRedraw := True;
          end;
    K_ALTB: ToggleBits(A_BOLD);
    K_ALTI: ToggleBits(A_ITAL);
    K_ALTC: NextColour;
    K_ALTP: NextMark;
    K_ALTG: begin
              GammaIdx := (GammaIdx + 1) MOD NGAMMA;
              SetRamp;
              Msg := 'Image gamma ' + IntStr(GAMMA10[GammaIdx] DIV 10) + '.' +
                     IntStr(GAMMA10[GammaIdx] MOD 10) + '  (Alt+G)';
            end;
  else
    if IsTyped(K) then
      if InRule then
        Msg := 'A rule holds no text: Enter adds a paragraph after it'
      else
      begin
        N := TLen;
        TypeChar(Chr(K), CurAttr);
        if (TLen > N) and not IsWC(Chr(K)) then CheckTyped(Cur - 1);
      end;
  end;
  { the cursor never stands before a format code: it is the place
    after it (Left: the end of the paragraph before) }
  if (Cur < TLen) and (Txt^[Cur] = CH_FMT) then
    if (K = K_LEFT) and (Cur > 0) then Dec(Cur) else Inc(Cur);
  if not KeepGoal then GoalX := -1;
  IsStyle := (K = K_ALTB) or (K = K_ALTI) or (K = K_ALTC) or
             (K = K_ALTU) or (K = K_ALTK) or (K = K_ALTP) or
             ((K >= K_F5) and (K <= K_F8));
  if not IsStyle then
    if (Cur <> OldCur) or (K = 8) or (K = K_DEL) then UpdateTypeAttr;
  if Cur > TLen then Cur := TLen;

  EnsureVisible;
  { a new TopLine scrolls in hardware (Redraw) }
  MarkDirty(OldLine, OldLine);
  MarkDirty(CurLineIdx, CurLineIdx);
  if (OldSel >= 0) or (SelA >= 0) then
  begin
    Lo := OldCur;  Hi := OldCur;
    if Cur < Lo then Lo := Cur;
    if Cur > Hi then Hi := Cur;
    if OldSel >= 0 then
    begin
      if OldSel < Lo then Lo := OldSel;
      if OldSel > Hi then Hi := OldSel;
    end;
    if SelA >= 0 then
    begin
      if SelA < Lo then Lo := SelA;
      if SelA > Hi then Hi := SelA;
    end;
    MarkDirty(LineOf(Lo), LineOf(Hi));
  end;
END;

{ ===============================================================
  Benchmark
  =============================================================== }
PROCEDURE Bench;
CONST
  NFULL = 10;
  NLINE = 50;
VAR
  T0, TF, TL, TT, TS, TW, R0, TypBytes, TypMaps : LongInt;
  NW : Integer;
  PT : ARRAY[0..7] OF LongInt;
  I, NVis : Integer;
  Y : LongInt;
  C : Char;
  A : Byte;
BEGIN
  NVis := 0;  Y := DOC_Y0 + TOP_GAP;
  while (TopLine + NVis < NLines) and (Y <= DOC_Y1) do
  begin
    Y := Y + Lines^[TopLine + NVis].H;
    Inc(NVis);
  end;
  T0 := GetTicks;
  for I := 1 to NFULL do
  begin
    ForgetScreen;                  { every row written, as on a new page }
    FullRedraw := True;
    Redraw;
  end;
  TF := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to NLINE do
  begin
    MarkDirty(CurLineIdx, CurLineIdx);
    Redraw;
  end;
  TL := GetTicks - T0;
  { typing: insert and delete a character in the first line }
  TypBytes := PutBytes;
  TypMaps := EmsCalls;
  T0 := GetTicks;
  for I := 1 to NLINE DIV 2 do
  begin
    C := 'x';  A := CurAttr;
    if InsertAt(Cur, C, A, 1) then;
    EnsureVisible;
    Redraw;
    DeleteAt(Cur, 1);
    EnsureVisible;
    Redraw;
  end;
  TT := GetTicks - T0;
  TypBytes := PutBytes - TypBytes;
  TypMaps := EmsCalls - TypMaps;
  { scroll one line down and up again, 10 times }
  T0 := GetTicks;
  for I := 1 to 10 do
  begin
    Inc(TopLine);  Redraw;
    Dec(TopLine);  Redraw;
  end;
  TS := GetTicks - T0;
  { scroll through the document line by line and back, rebases
    included }
  NW := MaxTop;
  if NW > 60 then NW := 60;
  R0 := Rebases;
  T0 := GetTicks;
  for I := 1 to NW do
  begin
    Inc(TopLine);  Redraw;
  end;
  for I := 1 to NW do
  begin
    Dec(TopLine);  Redraw;
  end;
  TW := GetTicks - T0;
  { parts, 100 times each }
  T0 := GetTicks;
  for I := 1 to 100 do BuildSegs;
  PT[0] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do EmitBand(DOC_Y0, 20);
  PT[1] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do RenderLine(CurLineIdx, DOC_Y0 + TOP_GAP, 400);
  PT[2] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do
  begin
    StatOk := False;
    DrawStatus;
  end;
  PT[3] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 50 do
  begin
    Inc(Cur);  DrawStatus;
    Dec(Cur);  DrawStatus;
  end;
  PT[6] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do DrawStatus;
  PT[7] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do if LayoutLine(Lines^[CurLineIdx].Start, Lines^[NLines]) then;
  PT[4] := GetTicks - T0;
  T0 := GetTicks;
  for I := 1 to 100 do FillBg(DOC_Y0, DOC_Y0 + 19);
  PT[5] := GetTicks - T0;
  Modified := False;
  StDone;
  LeaveGraphics;
  {$IFDEF HARDWARE}
  Assign(Output, '');
  Rewrite(Output);
  {$ENDIF}
  if UsePascal then WriteLn('CEGWRITE benchmark, Pascal inner loops')
  else WriteLn('CEGWRITE benchmark, assembly inner loops');
  WriteLn('full redraw, every row written (', NVis, ' lines + bars): ',
          TF * 55 DIV NFULL, ' ms');
  WriteLn('one unchanged line + status bar (nothing to write): ',
          TL * 55 DIV NLINE, ' ms');
  WriteLn('type or delete a character: ', TT * 55 DIV NLINE, ' ms');
  WriteLn('scroll by one line (hardware): ', TS * 55 DIV 20, ' ms');
  if NW > 0 then
    WriteLn('scroll ', NW, ' lines down and back, line by line: ',
            TW * 55 DIV (2 * NW), ' ms per line, ', Rebases - R0,
            ' rebases (full redraws)');
  WriteLn('VRAM bytes written per typed character: ',
          TypBytes DIV NLINE);
  {$IFDEF HARDWARE}
  WriteLn('free heap: ', MemAvail DIV 1024, ' KB, largest block ',
          MaxAvail DIV 1024, ' KB');
  if GEms then
  begin
    WriteLn('glyph sets in EMS: ', GPages * 16, ' KB reserved; EMS free: ',
            EmsFreePages * 16, ' KB');
    WriteLn('EMS page maps per typed character: ', TypMaps DIV NLINE,
            ', in the whole benchmark: ', EmsCalls);
  end
  else if EmsOk then
    WriteLn('glyph sets in the heap (not enough EMS); EMS free: ',
            EmsFreePages * 16, ' KB')
  else
    WriteLn('no EMS: glyph sets and images in the heap');
  {$ENDIF}
  WriteLn('per call, 1/100 ms: BuildSegs ', PT[0] * 55,
          ', EmitBand 20 empty rows ', PT[1] * 55,
          ', RenderLine ', PT[2] * 55, ', DrawStatus ', PT[3] * 55,
          ', LayoutLine ', PT[4] * 55, ', FillBg 20 rows ', PT[5] * 55,
          ', status bar Col only ', PT[6] * 55,
          ', status bar unchanged ', PT[7] * 55);
  Halt;
END;

{ ===============================================================
  Startup: the 386 needs seconds from the prompt to the page, so a
  text-mode splash shows each loading step until the graphics mode,
  then the status bar says what opens.  T reports the steps' times.
  =============================================================== }
CONST
  NSTEP = 7;
  STEP_NAME : ARRAY[0..NSTEP - 1] OF STRING[10] =
    ('fonts', 'store', 'dictionary', 'mouse', 'mode', 'document',
     'screen');
  SPL_W = 52;                        { the box, inside }
  SPL_BAR = 44;
VAR
  StepT : ARRAY[0..NSTEP] OF LongInt;  { BIOS ticks as each step starts }
  ShowTimes : Boolean;
  SplX, SplY : Integer;

{$IFNDEF FRONTLINUX}
PROCEDURE SplashLine(Y : Integer; S : STRING);
VAR L : Integer;
BEGIN
  GotoXY(SplX, SplY + Y);
  Write(#186);
  L := (SPL_W - Length(S)) DIV 2;
  Write('' : L, S, '' : SPL_W - L - Length(S));
  Write(#186);
END;

PROCEDURE SplashBox;
VAR
  R : Registers;
  I : Integer;
  Line : STRING;
BEGIN
  R.AH := $01;  R.CX := $2000;       { no cursor }
  Intr($10, R);
  TextAttr := $1F;                   { white on blue }
  ClrScr;
  SplX := (80 - SPL_W - 2) DIV 2 + 1;
  SplY := (Hi(WindMax) + 1 - 11) DIV 2 + 1;
  Line[0] := Chr(SPL_W);
  FillChar(Line[1], SPL_W, #205);
  GotoXY(SplX, SplY);  Write(#201, Line, #187);
  SplashLine(1, '');
  TextAttr := $1E;                   { yellow }
  SplashLine(2, 'C E G W R I T E');
  TextAttr := $1F;
  SplashLine(3, 'a word processor for the Edsun CEG/DAC');
  SplashLine(4, '640 x 480, every glyph anti-aliased by the RAMDAC');
  SplashLine(5, '');
  SplashLine(6, '');
  SplashLine(7, '');
  SplashLine(8, '');
  GotoXY(SplX, SplY + 9);  Write(#200, Line, #188);
END;
{$ENDIF}

{ step N begins: S says what loads }
PROCEDURE Step(N : Integer; S : STRING);
{$IFNDEF FRONTLINUX}
VAR
  Bar : STRING;
  F : Integer;
{$ENDIF}
BEGIN
  StepT[N] := GetTicks;
  {$IFNDEF FRONTLINUX}
  if N = 0 then SplashBox;
  if N >= 5 then Exit;               { the graphics mode is on }
  SplashLine(6, S + ' ...');
  F := (N * SPL_BAR) DIV 4;
  Bar[0] := Chr(SPL_BAR);
  FillChar(Bar[1], F, #219);
  FillChar(Bar[F + 1], SPL_BAR - F, #176);
  SplashLine(7, Bar);
  {$ENDIF}
END;

FUNCTION Secs(T : LongInt) : STRING;
VAR S : STRING;
BEGIN
  if T < 0 then T := T + 1573040;    { midnight }
  T := (T * 1000 + 91) DIV 182;      { 1/100 s }
  S := IntStr(T MOD 100);
  if Length(S) < 2 then S := '0' + S;
  Secs := IntStr(T DIV 100) + '.' + S;
END;

PROCEDURE StepTimes;
VAR I : Integer;
BEGIN
  Write('startup:');
  for I := 0 to NSTEP - 1 do
    Write(' ', STEP_NAME[I], ' ', Secs(StepT[I + 1] - StepT[I]), ',');
  WriteLn(' total ', Secs(StepT[NSTEP] - StepT[0]), ' s');
END;

{ ===============================================================
  Main
  =============================================================== }
VAR
  I, E : Integer;
  K : Word;
  Arg, FileArg : STRING;
  DoBench, DoDump : Boolean;
  {$IFDEF HARDWARE}
  Reg : Registers;
  V : Byte;
  {$ENDIF}
BEGIN
  DoBench := False;  DoDump := False;  UsePascal := False;
  UseEms := True;  UseSwap := False;  UsePS := True;  UseDot := False;
  BodySerif := False;
  ScriptOn := False;  FileArg := '';  ShowTimes := False;
  ProgOn := False;
  DicName := DIC_NAME;  BeepN := 0;  Beeping := False;
  NBad := 0;  UlN := 0;  UlRow := 0;
  {$IFDEF HARDWARE}
  GammaIdx := 2;                     { 1.6 }
  {$ELSE}
  GammaIdx := 0;                     { the preview shows the ramp right }
  {$ENDIF}
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    if UpStr(Arg) = 'B' then DoBench := True
    else if UpStr(Arg) = 'R' then UsePascal := True
    else if UpStr(Arg) = 'D' then DoDump := True
    else if UpStr(Arg) = 'E' then UseEms := False
    else if UpStr(Arg) = 'W' then UseSwap := True
    else if UpStr(Arg) = 'T' then ShowTimes := True
    else if UpStr(Arg) = 'PS' then UsePS := True
    else if UpStr(Arg) = 'PCL' then UsePS := False
    else if UpStr(Arg) = 'SERIF' then BodySerif := True
    else if UpStr(Arg) = '9' then UseDot := True
    else if UpStr(Arg) = '9H' then
    begin
      UseDot := True;  DotH := 240;
    end
    else if UpStr(Arg) = '9D' then
    begin
      UseDot := True;  DotV := 72;
    end
    else if UpStr(Copy(Arg, 1, 2)) = 'K=' then LoadScript(Copy(Arg, 3, 79))
    else if UpStr(Copy(Arg, 1, 2)) = 'S=' then DicName := Copy(Arg, 3, 79)
    else if (Length(Arg) = 2) and (UpCase(Arg[1]) = 'G') and
            (Arg[2] >= '0') and (Arg[2] < Chr(Ord('0') + NGAMMA)) then
      GammaIdx := Ord(Arg[2]) - Ord('0')
    else FileArg := Arg;
  end;
  {$IFDEF FRONTLINUX}
  UsePascal := True;
  {$ENDIF}

  New(Txt);  New(Att);  New(Lines);  New(Tmp);  New(BCov);
  New(ClipT);  New(ClipA);  New(PosRow);
  FillChar(BCov^, SizeOf(TBand), 0);
  for I := 0 to BAND_MAX - 1 do
  begin
    RowMin[I] := SCR_W;  RowMax[I] := -1;
  end;
  for I := 0 to MAX_SETS - 1 do
  begin
    SetData[I] := NIL;  AdvT[I] := NIL;
  end;
  for I := 0 to MAX_IMG - 1 do
  begin
    Img[I].Used := False;  Img[I].Name := '';  Img[I].EH := 0;
  end;
  Step(0, 'Reading the glyph fonts');
  OpenFont;
  GlyphEms;
  LoadSets;
  BuildCodeTab;
  { the store for long documents (EMS 4.0), then the dictionary }
  New(HeadS);  New(TailS);
  New(UndoL[0]);  New(UndoL[1]);
  UndoCur := 0;  UndoClear;
  FindS := '';  ReplS := '';  WasTyping := False;  Justify := False;
  PrnGrey := False;  UseShade := False;  PrnShadeNow := 100;
  RevealOn := False;  ViewY1 := DOC_Y1;
  Step(1, 'Setting up the document store');
  WinOk := StInit(UseEms, UseSwap);
  WinMoves := 0;
  WinReset;
  { the dictionary: its leaves go to EMS after the glyphs }
  SpellOn := False;
  { the .HYP of the same name (the last dot, after any directory) }
  HyFile := DicName;
  I := Length(HyFile);
  while (I > 0) and not (HyFile[I] in ['.', '\', '/', ':']) do Dec(I);
  if (I > 0) and (HyFile[I] = '.') then HyFile := Copy(HyFile, 1, I - 1);
  ThFile := HyFile + '.THS';
  HyFile := HyFile + '.HYP';
  HyEms := UseEms;  Hyphen := False;  HyLines := 0;
  if DicName <> '' then Step(2, 'Opening the dictionary ' + DicName)
  else Step(2, 'No dictionary');
  if DicName <> '' then
    if SpOpen(DicName, UseEms) then
    begin
      SpellOn := True;
      if SpUserOpen(DIC_USER) then;
    end;

  Step(3, 'Looking for a mouse');
{$IFDEF HARDWARE}
  MouseInit;                         { before the mode: a reset may set it }
  CheckBreak := False;               { Ctrl+C is copy }
  Step(4, 'Switching to 640 x 480 with CEG');
  SetVideoMode(CEG_VMODE);           { $5F: 640x480x256 }
  Reg.AH := $0F;
  Intr($10, Reg);
  if Reg.AL AND $7F <> CEG_VMODE then
  begin
    SetVideoMode($03);
    WriteLn('CEGWRITE: the video BIOS did not set mode 5Fh');
    Halt(1);
  end;
  { start address units per row: twice the CRTC offset (160 in mode
    5Fh, doubleword addressing); the window must stay in 16 bits }
  Port[$3D4] := $13;
  RowUnits := 2 * Port[$3D5];
  VbMax := VB_MAX;
  if LongInt(VbMax) * RowUnits > 65535 then
    VbMax := Integer(65535 DIV RowUnits);
  { split screen: line compare DOC_H - 1, so scanlines DOC_H..479 show
    VRAM from address 0 (the status bar); bit 8 in CRTC 07h, bit 9 in
    09h }
  Port[$3D4] := $18;  Port[$3D5] := Lo(DOC_H - 1);
  Port[$3D4] := $07;  V := Port[$3D5];
  Port[$3D5] := (V AND $EF) OR (((DOC_H - 1) SHR 4) AND $10);
  Port[$3D4] := $09;  V := Port[$3D5];
  Port[$3D5] := (V AND $BF) OR (((DOC_H - 1) SHR 3) AND $40);
{$ELSE}
  Step(4, '');
  WindowTitle := 'CEGWRITE  640x480  CEG Mode 15';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('CEGWRITE: VESA 640x480x32 init failed');
    Halt(1);
  end;
{$ENDIF}

  CegRastInit;
  for I := 0 to 15 do
  begin
    MdPalR[I] := VGA_PAL_R[I];  MdPalG[I] := VGA_PAL_G[I];
    MdPalB[I] := VGA_PAL_B[I];
  end;
  CegBuildStops;                     { one straight grey ramp }
  SetCegMode(CEG_D + EDP_ON);
  for I := 0 to 15 do
    CegSetPal8(I, VGA_PAL_R[I], VGA_PAL_G[I], VGA_PAL_B[I]);
  SetRamp;

  FillChar(PageBg, SCR_W, DESK_C);
  FillChar(PageBg[PAGE_X0], PAGE_X1 - PAGE_X0 + 1, PAGE_C);

  DocName := '';  Msg := '';  MarkMode := False;  ScriptShift := False;
  Quit := False;  GoalX := -1;  LastMs := 0;
  DirtyA := -1;  DirtyB := -1;  DirtyEnd := False;
  LayoutTouched := False;
  LayoutMin := -1;  DrawnTop := 0;  Rebases := 0;
  VBase := VB_MIN;  DispBase := -1;
  New(Sums);
  ForgetScreen;
  New(StatRows);
  PvTabs := False;  InPreview := False;  PvN := 1;
  PutC0 := 0;  PutC1 := NCHUNK - 1;
  StatOk := False;  ClipLo := 0;  ClipHi := SCR_H - 1;
  EmitTo := NIL;  EmitClrN := 0;
  PutBytes := 0;  SkipRows := 0;
  New(PtrSave);  New(PtrRow);  New(PtrOld);
  PtrOn := False;  MouseWanted := False;
  MseX := SCR_W DIV 2;  MseY := SCR_H DIV 2;  MseB := 0;
  Dragging := False;  ClickT := -1;  ClickX := -99;  ClickY := -99;
  AllSel := False;
  VerifyN := 0;  VerifyBad := 0;  VerifyFirst := 0;
  RtN := 0;  RtBad := 0;  RtFirst := 0;  RtPos := 0;
  {$IFDEF FRONTLINUX}
  New(Vram);
  FillChar(Vram^, SizeOf(TVram), 0);
  RowUnits := 160;
  VbMax := VB_MAX;
  {$ENDIF}
  ShowBase;
  NewDoc;
  { what opens and how far, in the status bar (not in the dump) }
  Step(5, '');
  FillBg(DOC_Y0, DOC_Y1);            { the empty page, until it fills }
  ProgOn := True;  ProgPct := -1;  ProgWhat := '';
  if FileArg <> '' then DrawBar(STAT_Y, '~e^Opening^~f ' + FileArg + ' ...', '')
  else DrawBar(STAT_Y, '~e^Starting^~f ...', '');
  if FileArg <> '' then
  begin
    if not LoadDoc(FileArg) then
    begin
      LayoutAll;
      DocName := FileArg;
    end;
  end
  else
  begin
    Welcome;
    WelcomeImage;
    LayoutAll;
  end;
  ProgOn := False;
  if DoDump then CegDumpStart('CEGWRITE.VRM');
  CurLineIdx := 0;
  FullRedraw := True;
  Step(6, '');
  EnsureVisible;
  Redraw;
  StepT[NSTEP] := GetTicks;
  if DoBench then Bench;

  while not Quit do
  begin
    MouseWanted := True;
    K := GetKey;
    MouseWanted := False;
    HandleKey(K);
    { the window around the cursor; more keys waiting: handle them
      first, draw once }
    if not Quit then
    begin
      WinBalance;
      if ScriptOn or not KeyPressed then Redraw;
    end;
  end;

  CegDumpStop;
  StDone;
  LeaveGraphics;
  {$IFDEF HARDWARE}
  if (VerifyN > 0) or (RtN > 0) or ShowTimes then
  begin
    Assign(Output, '');
    Rewrite(Output);
  end;
  {$ENDIF}
  if VerifyN > 0 then
  begin
    Write('CEGWRITE verify: ', VerifyN - VerifyBad, ' of ', VerifyN,
          ' screens equal to a full redraw');
    if VerifyBad > 0 then Write(' (first bad: ', VerifyFirst, ')');
    WriteLn;
    WriteLn('window rebases (full redraws while scrolling): ', Rebases);
    if SpOk then
      WriteLn('spelling: ', SpChecks, ' words checked, ', SpProbes,
              ' lookups, ', SpReads, ' leaves read, ', BeepN, ' beeps');
    if WinMoves > 0 then
      if StDisk then
        WriteLn('document window: ', WinMoves, ' segments moved, ',
                DocLen, ' characters, swap file')
      else
        WriteLn('document window: ', WinMoves, ' segments moved, ',
                DocLen, ' characters, ', StPages, ' EMS pages');
  end;
  if ShowTimes then StepTimes;
  {$IFNDEF FPC}
  WriteLn('heap at exit: ', MemAvail, ' bytes free, largest block ', MaxAvail);
  {$ENDIF}
  if RtN > 0 then
  begin
    Write('Markdown round trips: ', RtN - RtBad, ' of ', RtN, ' equal');
    if RtBad > 0 then
      Write(' (first bad: ', RtFirst, ' at position ', RtPos, ')');
    WriteLn;
  end;
END.
