{===================================================================
  HELICEG.PAS -- heli-rescue for the 386 with CEG (phase 4)

  A port of heli-rescue (Python/pygame) to a 386DX-25 with the Edsun
  CEG RAM-DAC in Mode D (Mode 15), Mode X hardware scrolling.

  Phase 1: the level and the camera.
    - level 1600 x 184 px: heli-rescue's terrain key points (x 0.4,
      y 0.3), its mountains, hills, trees, base building and helipad,
      drawn with smooth CEG gradients and encoded once in 32-px blocks
      (cached in HELICEG.LND, 294,400 bytes)
    - four themes (summer, autumn, winter, volcanic) as palette swaps
    - hardware scrolling in both directions; per row the colour pair
      at the left edge is tracked (asm) and the old pair restored
      after the retrace when the camera moves left
    - camera rules of the original, scaled: +1 px per frame while
      airborne, 0 when landed, hold in the backtrack zone, -2 px in
      return mode (key R here; later: all civilians on board)

  Phase 2: sprites.
    - guns and waiting civilians are drawn into the level bytes with
      their repair (bytes saved, put back when they leave)
    - all moving things are sprites: helicopter, bullets (fan of
      1 + passengers / 2), enemy bullets, bombs, explosions, running
      civilians.  Per frame one rectangle per changed sprite (old and
      new box, 1 column left, 2 right), merged; each row is composed
      from the level bytes and every sprite touching it, then
      repaired: clear sprite pixels get the nearest solid, after a
      sprite the run's pair is written again
    - a 700 Hz timer: one logic step per 70 Hz frame of real time.
      A new picture is shown on every second retrace (35 fps), after
      2 logic steps; the camera then moves 2 px per picture (4 px in
      return mode).  A picture that takes longer is followed by 3 or
      4 steps, so the game keeps its speed.
    - preview arg C compares the incremental picture with a full
      composition every frame (2400 frames, 1 to 3 steps)

  Phase 3: the game.
    - title, playing, victory, game over and high scores as in
      heli-rescue.  Screen text is drawn as sprite images (8x8 font,
      dark outline), one line per picture; behind the result screens
      the palette is dimmed, which with CEG dims every blended pixel
      too.  The title colour cycles through one palette entry.
    - 3 hit points (0.5 s blinking after a hit), 5 bombs, score
      (gun 200, civilian 100, rescue 500), return to base when all
      civilians are on board, landing on the helipad wins.
    - New Game+: every won game goes one rank up with more guns and
      civilians, faster and longer-ranged enemy fire, fewer bombs and
      more points; heli-rescue's formulas, scaled to this level.
    - the top ten in HELICEG.HI
    - the HUD in the two status lines; hearts are character 3 of the
      PC font
    - test modes (B, V, X, C, T, L) play phase 2's fixed game:
      autopilot, no damage, unlimited bombs

  Phase 4: sound (HELISND.INC).
    - music on the Sound Blaster's YM3812 from the 700 Hz timer:
      HELI1.OPL on the title and in the game, HELI2.OPL on even New
      Game+ ranks; made from VGM/VGZ tunes by MKOPL.PY.  The music
      stops on the result screens, as in heli-rescue.
    - heli-rescue's effects (shot, bomb, explosion, hit, pickup,
      victory jingle) as 8-bit samples by DMA; BLASTER variable.

  Keys:  title: Space start, Tab high scores, T theme, Esc quit
         game:  arrows or W A S D fly, Space fire, M or B bomb,
                T theme, F left-edge fix, P pause, Esc title
  Args:  B  benchmark (HELICEG.BEN)
         V  700 frames autopilot, full fire (400 forward, 300
            return), visible window from VRAM to HELICEG.VRM
         X  the real main loop for 1400 pictures, report in
            HELICEG.FPS
         Q  no sound
         G  a scripted session through every screen (report in
            HELICEG.GCK; the preview also checks every picture)
         R  re-render the level      N  left-edge fix off
         preview only: T edge check, C compositor check, L level
         images, M music writes to HELICEG.MUS (compare with
         MKOPL.PY --log)

  Copyright (C) 2026  Thomas Hass
  This program is free software; you can redistribute it and/or
  modify it under the terms of the GNU General Public License as
  published by the Free Software Foundation; either version 2 of the
  License, or (at your option) any later version.  It is distributed
  WITHOUT ANY WARRANTY; see the GNU General Public License.

  Hardware : 386DX-25 + IIT 3C87, WD90C00 + ADV7146 (Mode 15)
  Build    : tpc HELICEG.PAS  /  fpc -Mtp -O2 HELICEG.PAS
===================================================================}

PROGRAM HELICEG;

{$IFDEF FPC}
  {$DEFINE FRONTLINUX}
{$ENDIF}

{$IFNDEF FRONTLINUX}
  {$N+}
  {$E-}
  {$M 32768, 0, 655360}
{$ENDIF}

USES
  {$IFDEF FRONTLINUX}
  cthreads,
  ptccrt,
  ptcgraph,
  dos;
  {$ELSE}
  Crt,
  Dos;
  {$ENDIF}

{$I CEGMODE.INC}
{$I CEGRASTR.INC}
{$I CEGF8.INC}

CONST
  { ramp layout, positions relative to entry 16 }
  R_SKY = 0;     { 0..29 }
  R_MNT = 30;    { 30..54 }
  R_HIL = 55;    { 55..79 }
  R_GRS = 80;    { 80..99 }
  R_DRT = 100;   { 100..139 }
  R_FOL = 140;   { 140..159 }
  R_BLD = 160;   { 160..174 }

  { literal solids (224..255 are never blend codes) }
  L_ROOF = 231;  L_DOOR = 232;  L_WIN = 233;  L_PADD = 234;
  L_PADL = 235;  L_H = 236;

  ROWS     = CEG_DRAW_H;        { 184 }
  LW       = 1600;              { level width }
  NCH      = LW DIV CEG_SCR_W;  { 5 chunks }
  BPR      = 128;
  SCR_BASE = 2048;
  BLK      = 32;
  MAX_S    = LW - CEG_SCR_W;    { 1280 }

  { camera, scaled from heli-rescue }
  SCROLL_NORMAL = 1;
  SCROLL_RETURN = -2;
  BACKTRACK_ZONE = 48;
  CEIL_Y = 24;
  HELIPAD_X = 80;

  N_THEMES = 4;
  THEME_NAME : ARRAY[0..N_THEMES - 1] OF STRING[8] =
    ('summer', 'autumn', 'winter', 'volcanic');
  { per theme: dirt, dirt_dark, grass, grass_dark, mountain, hill,
    hill_dark, foliage, foliage_dark, building, roof (R, G, B) }
  TC : ARRAY[0..N_THEMES - 1, 0..10, 0..2] OF Byte = (
    ((140,80,30),(100,55,15),(60,180,60),(20,120,20),(60,70,100),
     (40,80,40),(30,70,30),(60,180,60),(20,120,20),(100,55,15),(220,40,40)),
    ((140,80,30),(100,55,15),(180,160,40),(140,120,20),(80,70,90),
     (160,100,40),(130,80,30),(180,120,20),(140,80,10),(100,55,15),(180,60,20)),
    ((150,150,160),(120,120,130),(200,210,220),(170,180,190),(100,110,140),
     (130,150,170),(110,130,150),(100,140,100),(60,100,60),(80,60,40),(140,40,40)),
    ((80,50,50),(50,30,30),(60,40,40),(80,30,30),(50,30,40),
     (80,40,40),(60,30,30),(40,30,20),(30,20,10),(60,40,20),(200,40,20)));

  { terrain key points of heli-rescue: (segment of 20 px at 800 px
    width, ground y at 600 px height) }
  N_KEYS = 27;
  KEY_S : ARRAY[0..N_KEYS - 1] OF Integer = (0, 20, 30, 45, 60, 65, 75,
    90, 100, 110, 120, 130, 140, 150, 160, 170, 180, 190, 200, 210, 220,
    230, 240, 250, 260, 270, 199);
  KEY_H : ARRAY[0..N_KEYS - 1] OF Integer = (460, 460, 430, 440, 440,
    420, 440, 450, 380, 360, 390, 370, 450, 440, 420, 480, 480, 440, 440,
    340, 300, 330, 310, 450, 460, 460, 460);

  { mountains (x, peak y, width) at 800 x 600, scaled on use }
  N_PEAKS = 9;
  PK_X : ARRAY[0..N_PEAKS - 1] OF Integer = (0, 300, 700, 1200, 1700, 2200, 2700, 3200, 3700);
  PK_Y : ARRAY[0..N_PEAKS - 1] OF Integer = (50, 35, 45, 30, 40, 25, 50, 35, 45);
  PK_W : ARRAY[0..N_PEAKS - 1] OF Integer = (200, 180, 220, 160, 200, 150, 190, 170, 210);

  { more literal solids for the sprites }
  L_SKIN = 237;  L_BLUE = 238;  L_DRED = 239;  L_RED = 240;
  L_ORNG = 241;  L_GRN = 242;
  { text colours: never dimmed (see DimPal) }
  L_TITLE = 243;  L_SHAD = 244;  L_TW = 245;  L_TY = 246;  L_TR = 247;
  L_TG = 248;  L_TGRY = 249;

  { images }
  IM_HELI = 0;  IM_CIV = 4;  IM_GUN = 6;  IM_BUL = 7;  IM_EBUL = 8;
  IM_BOMB = 9;  IM_EXP = 10;  IM_TXT = 15;  N_IMG = 28;  IMG_SZ = 2400;
  TXT_SZ = 40000;                        { text images, on the heap }
  EXP_R : ARRAY[0..4] OF Integer = (2, 3, 5, 6, 8);

  { sprite slots }
  SL_BUL = 1;  N_BUL = 10;  SL_EB = 11;  N_EB = 6;  SL_BOMB = 17;
  N_BOMB = 2;  SL_EXP = 19;  N_EXP = 4;  SL_CIV = 23;  SL_TXT = 39;
  N_TXT = 13;  MAX_SPR = 52;
  MAX_GUNS = 15;  MAX_CIVS = 16;         { heli-rescue's limits for high ranks }
  MAX_OBJ = 32;  SAV_SZ = 3400;  MAX_DIRTY = 16;  MAX_RECT = 24;
  POOL_SZ = 16000;

  { game states }
  GS_TITLE = 0;  GS_PLAY = 1;  GS_WIN = 2;  GS_OVER = 3;  GS_SCORES = 4;
  HELI_HP = 3;  N_HISC = 10;
  HISC_FILE = 'HELICEG.HI';
  GAM_FILE = 'HELICEG.GAM';               { the brightness choice (key G) }
  GAM_NAME : ARRAY[0..2] OF STRING[4] = ('off', 'mild', 'full');

  { helicopter, 24 x 12, facing right }
  HW_ = 24;  HH_ = 12;
  HELI_A : ARRAY[0..HH_ - 1] OF STRING[HW_] = (
    '..GGGGGGGGGGGGGGGGGGGG..',
    '............KK..........',
    '...........KKKK.........',
    '........OOOOOOOOOO......',
    'D......OOOOOOOOOOOWWW...',
    'DD...OOOOOOOOOOOOOWWWW..',
    'DDOOOOOOOOOOOOOOOOWWWWW.',
    'DDDOOOOOLLLLLLLLOOOOOOOO',
    'D......OOOOOOOOOOOOOOOO.',
    '.........OOOOOOOOOOOO...',
    '..........K.......K.....',
    '.......KKKKKKKKKKKKKKKK.');
  HELI_B : ARRAY[0..1] OF STRING[HW_] = (
    '.......KKKKKKKKKKKK.....',
    '............KK..........');

TYPE
  TBg  = ARRAY[0..ROWS - 1] OF TCegRow;
  TSeg = ARRAY[0..383] OF Byte;
  TTxtPix = ARRAY[0..TXT_SZ - 1] OF Byte;
  THisc = RECORD
    Score : LongInt;
    Rank, Civ, Guns : Integer;
    Date : STRING[8];                    { dd.mm.yy }
  END;
  PByte = ^Byte;

VAR
  Land    : ARRAY[0..NCH - 1] OF ^TBg;
  GroundY : ARRAY[0..LW - 1] OF Integer;
  Cod     : ARRAY[0..255] OF Boolean;
  FixA, FixB : ARRAY[0..ROWS - 1] OF Byte;
  NeedFix, OldNeed : ARRAY[0..ROWS - 1] OF Boolean;
  S, OldS, LoL, LoR : Integer;    { scroll, last fix, loaded columns }
  AutoSpeed, Theme, Steps : Integer;
  NFrames, NSteps : LongInt;
  Ready, Quit, DoGame, Quiet, DoMusic : Boolean;
  FixOn, Paused, DoBench, DoVerify, Fresh, DoAuto, DoLevel, DoCheck, DoComp, DoExitTest : Boolean;
  Arg     : STRING;
  I       : Integer;
  TimerT  : LongInt;                     { 700 Hz timer (DOS) }
  { the theme's colours as computed; the DAC shows them at FadeCur %,
    which moves towards FadeTo by 10 per picture }
  BaseR, BaseG, BaseB : ARRAY[0..255] OF Byte;
  FadeCur, FadeTo : Integer;
  GamF    : Integer;                     { brightness read at start (key G) }
  GamT    : Text;
  Demo    : Boolean;                     { the title's demo game runs }
  TitleIdle : Integer;                   { pictures on the title without a key }
  FpsStr  : STRING[12];
  { helicopter: world centre x, top y }
  HXw, HY, Face, Rotor : Integer;
  Grounded : Boolean;
  Tick    : LongInt;
  RowB, WRow, CvRow : TSeg;            { CvRow is all 0 between uses }
  MinK, MaxK, RpK : Integer;
  RpA, RpB, RpV, RpS : Byte;
  { images }
  ImW, ImH, ImO : ARRAY[0..N_IMG - 1] OF Integer;
  ImPix   : ARRAY[0..IMG_SZ - 1] OF Byte;
  ImTop   : Integer;
  { sprites: image (-1 none), position; O* = last frame }
  SpI, SpX, SpY, OI, OX, OY : ARRAY[0..MAX_SPR - 1] OF Integer;
  Force   : ARRAY[0..MAX_SPR - 1] OF Boolean;
  BuX, BuY, BuVX, BuVY : ARRAY[0..MAX_SPR - 1] OF Integer;   { x16 }
  ExT, ExCX, ExCY : ARRAY[0..MAX_SPR - 1] OF Integer;
  { objects patched into the level }
  ObIm, ObX, ObY, ObSav : ARRAY[0..MAX_OBJ - 1] OF Integer;
  ObOn    : ARRAY[0..MAX_OBJ - 1] OF Boolean;
  NObj, SavTop : Integer;
  SavPool : ARRAY[0..SAV_SZ - 1] OF Byte;
  LandChanged : Boolean;
  { dirty areas and frame rectangles }
  DX0, DY0, DX1, DY1 : ARRAY[0..MAX_DIRTY - 1] OF Integer;
  NDirty  : Integer;
  RX0, RY0, RX1, RY1, RPo : ARRAY[0..MAX_RECT - 1] OF Integer;
  NRect   : Integer;
  Pool    : ARRAY[0..POOL_SZ - 1] OF Byte;
  { game }
  GunX, GunY, GunHP, GunCD, GunObj : ARRAY[0..MAX_GUNS - 1] OF Integer;
  CivX, CivY, CivSt, CivObj : ARRAY[0..MAX_CIVS - 1] OF Integer;
  NGuns, NCivs : Integer;
  ShootCD, BombCD, Aboard, FirePower : Integer;
  { phase 3: game state, difficulty (heli-rescue's NG+ ranks) }
  State, Rank, HP, Invul, Bombs, MaxBombs, GunsKilled : Integer;
  GunInt, GunRange, AggroR, DeadT, MsgT : Integer;
  EbSpeed : TFloat;
  EnterT  : LongInt;
  Score   : LongInt;
  Dead, TestMode, StatusDirty, NoDamage, NoSave : Boolean;
  Msg     : STRING[26];
  { text images (title, results, high scores) }
  TxtPix  : ^TTxtPix;
  TxtTop, TxBlink : Integer;
  TxWant  : ARRAY[0..N_TXT - 1] OF Boolean;
  Hisc    : ARRAY[0..N_HISC - 1] OF THisc;
  NHisc   : Integer;
  StressFire : Boolean;            { bench / autopilot: always 5 }
  WantShoot, WantBomb : Boolean;
  RndS    : LongInt;
  {$IFDEF FRONTLINUX}
  VramM   : ARRAY[0..ROWS - 1, 0..511] OF Byte;
  {$ENDIF}
  {$IFDEF HARDWARE}
  Ticks   : LongInt ABSOLUTE $0040:$006C;
  T0, F0, LastT, NowT, TX0, TT0 : LongInt;
  FT      : Text;
  FontSeg, FontOfs : Word;
  {$ELSE}
  GraphDriver, GraphMode : Integer;
  {$ENDIF}

{ ===============================================================
  Palette: one theme = one set of ramp colours, same stops
  =============================================================== }
FUNCTION Sc(V : Integer; F : TFloat) : Integer;
VAR R : Integer;
BEGIN
  R := Round(V * F);
  if R > 255 then R := 255;
  if R < 0 then R := 0;
  Sc := R;
END;

PROCEDURE Seg2(A, B : Integer; R0, G0, B0, R1, G1, B1 : Integer);
VAR
  J : Integer;
  F : TFloat;
BEGIN
  for J := A to B do
  begin
    F := (J - A) / (B - A);
    CegSetPal8(CEG_FIRST_RAMP + J, Round(R0 + F * (R1 - R0)),
               Round(G0 + F * (G1 - G0)), Round(B0 + F * (B1 - B0)));
  end;
  CegSetStop(A);
  CegSetStop(B);
END;

PROCEDURE SegC(A, B, C0 : Integer; F0, F1 : TFloat);
{ ramp from theme colour C0 scaled by F0 to the same scaled by F1 }
BEGIN
  Seg2(A, B, Sc(TC[Theme, C0, 0], F0), Sc(TC[Theme, C0, 1], F0),
       Sc(TC[Theme, C0, 2], F0), Sc(TC[Theme, C0, 0], F1),
       Sc(TC[Theme, C0, 1], F1), Sc(TC[Theme, C0, 2], F1));
END;

PROCEDURE SegCC(A, B, C0, C1 : Integer; F0, F1 : TFloat);
BEGIN
  Seg2(A, B, Sc(TC[Theme, C0, 0], F0), Sc(TC[Theme, C0, 1], F0),
       Sc(TC[Theme, C0, 2], F0), Sc(TC[Theme, C1, 0], F1),
       Sc(TC[Theme, C1, 1], F1), Sc(TC[Theme, C1, 2], F1));
END;

PROCEDURE DimPal(Pct : Integer);
{ the theme's colours at Pct percent: fades, and the dimmed scene
  behind heli-rescue's result screens.  With CEG this is only a
  palette change: every blend is made from palette colours, so dimming
  the level and sprite colours dims every mixed pixel too.  The text
  colours stay bright (L_TITLE is TitleColour's). }
VAR I : Integer;
BEGIN
  for I := CEG_FIRST_RAMP to CEG_FIRST_RAMP + CEG_RAMP_LAST do
    CegSetPal8(I, BaseR[I] * Pct DIV 100, BaseG[I] * Pct DIV 100, BaseB[I] * Pct DIV 100);
  for I := 225 to L_GRN do
    CegSetPal8(I, BaseR[I] * Pct DIV 100, BaseG[I] * Pct DIV 100, BaseB[I] * Pct DIV 100);
  for I := L_SHAD to L_TGRY do CegSetPal8(I, BaseR[I], BaseG[I], BaseB[I]);
END;

PROCEDURE LoadTheme;
VAR I : Integer;
BEGIN
  CegPalHold := True;                    { computed first, shown faded }
  if Theme = 3 then
  begin
    Seg2(R_SKY, 15, 30, 10, 20, 120, 50, 40);       { volcanic dusk }
    Seg2(15, 29, 120, 50, 40, 230, 140, 70);
  end
  else
  begin
    Seg2(R_SKY, 15, 40, 90, 190, 100, 180, 255);    { heli-rescue sky blue }
    Seg2(15, 29, 100, 180, 255, 200, 225, 250);
  end;
  SegC(R_MNT, 54, 4, 0.55, 1.7);
  SegCC(R_HIL, 79, 6, 5, 0.8, 1.25);
  SegCC(R_GRS, 99, 3, 2, 0.9, 1.15);
  SegCC(R_DRT, 119, 1, 1, 0.55, 1.0);
  SegCC(120, 139, 1, 0, 1.0, 1.15);
  SegCC(R_FOL, 159, 8, 7, 0.7, 1.2);
  SegC(R_BLD, 174, 9, 0.6, 1.4);
  CegBuildStops;
  CegSetPal8(L_ROOF, TC[Theme, 10, 0], TC[Theme, 10, 1], TC[Theme, 10, 2]);
  CegSetPal8(L_DOOR, 80, 80, 80);
  CegSetPal8(L_WIN, 240, 220, 40);
  CegSetPal8(L_PADD, 80, 80, 80);
  CegSetPal8(L_PADL, 140, 140, 140);
  CegSetPal8(L_H, 255, 255, 255);
  { helicopter }
  CegSetPal8(225,  55,  55,  60);
  CegSetPal8(226, 145, 145, 150);
  CegSetPal8(227, 100, 130,  40);
  CegSetPal8(228, 150, 180,  70);
  CegSetPal8(229,  20, 110,  20);
  CegSetPal8(230, 120, 195, 255);
  CegSetPal8(L_SKIN, 210, 180, 140);
  CegSetPal8(L_BLUE,  60,  60, 200);
  CegSetPal8(L_DRED, 160,  20,  20);
  CegSetPal8(L_RED,  220,  40,  40);
  CegSetPal8(L_ORNG, 240, 140,  20);
  CegSetPal8(L_GRN,   60, 180,  60);
  { text }
  CegSetPal8(L_SHAD,  20,  20,  30);
  CegSetPal8(L_TW,   255, 255, 255);
  CegSetPal8(L_TY,   255, 220,  40);
  CegSetPal8(L_TR,   240,  60,  50);
  CegSetPal8(L_TG,    80, 230,  80);
  CegSetPal8(L_TGRY, 200, 200, 200);
  CegPalHold := False;
  for I := 0 to 255 do
  begin
    BaseR[I] := CegR8[I];  BaseG[I] := CegG8[I];  BaseB[I] := CegB8[I];
  end;
  DimPal(FadeCur);
END;


{ ===============================================================
  Level
  =============================================================== }
FUNCTION Clamp01(V : TFloat) : TFloat;
BEGIN
  if V < 0.0 then V := 0.0;
  if V > 1.0 then V := 1.0;
  Clamp01 := V;
END;

FUNCTION GroundF(X : TFloat) : TFloat;
{ heli-rescue's key-point interpolation per 20-px segment, here per
  pixel (smooth), plus a gentle ripple instead of random noise }
VAR
  Sg, T, H : TFloat;
  K, PK, NK : Integer;
BEGIN
  Sg := X / 8.0;                        { 20 px * 0.4 }
  { as the original: prev = last key in list order with s <= seg,
    next = first key in list order with s >= seg }
  PK := -1;  NK := -1;
  for K := 0 to N_KEYS - 1 do
  begin
    if KEY_S[K] <= Sg then PK := K;
    if (KEY_S[K] >= Sg) and (NK < 0) then NK := K;
  end;
  if (PK < 0) or (NK < 0) then H := 460
  else if KEY_S[PK] = KEY_S[NK] then H := KEY_H[PK]
  else
  begin
    T := (Sg - KEY_S[PK]) / (KEY_S[NK] - KEY_S[PK]);
    H := KEY_H[PK] + (KEY_H[NK] - KEY_H[PK]) * T;
  end;
  GroundF := H * 0.3 + 0.7 * Sin(X * 0.21) + 0.5 * Sin(X * 0.077 + 1.0);
END;

FUNCTION HillF(X : TFloat) : TFloat;
BEGIN
  HillF := 126.0 + 9.0 * Sin(X * 0.0075) + 6.0 * Sin(X * 0.0175);
END;

PROCEDURE EncodeLit(VAR Pos : TPosRow; VAR Lit : TCegRow; VAR Row : TCegRow);
{ 32-px blocks; inside a block, literal pixels split the ramp ranges }
VAR B, X, X0 : Integer;
BEGIN
  for B := 0 to CEG_SCR_W DIV BLK - 1 do
  begin
    X := B * BLK;
    while X < B * BLK + BLK do
    begin
      if Lit[X] <> 0 then
      begin
        Row[X] := Lit[X];
        Inc(X);
      end
      else
      begin
        X0 := X;
        while (X < B * BLK + BLK) and (Lit[X] = 0) do Inc(X);
        CegEncodeRange(Pos, Row, X0, X - 1);
      end;
    end;
  end;
END;

PROCEDURE Status(L1, L2 : STRING);
{$IFDEF HARDWARE}
CONST
  Old1 : STRING = '';
  Old2 : STRING = '';
  PROCEDURE Txt(S : STRING; VAR Old : STRING; Y0 : Integer; Col : Byte);
  VAR
    C, Ry, Bt, Pl : Integer;
    Bits : Byte;
    N, O : Char;
  BEGIN
    for C := 1 to CEG_SCR_W DIV 8 do
    begin
      if C <= Length(S) then N := S[C] else N := ' ';
      if C <= Length(Old) then O := Old[C] else O := ' ';
      if N <> O then
        for Pl := 0 to 3 do
        begin
          PortW[$3C4] := (1 SHL Pl) SHL 8 + $02;
          for Ry := 0 to 7 do
          begin
            Bits := Mem[FontSeg : FontOfs + Ord(N) * 8 + Ry];
            Bt := Pl;
            while Bt < 8 do
            begin
              if (Bits AND ($80 SHR Bt)) <> 0 then
                Mem[$A000 : (Y0 + Ry) * BPR + ((C - 1) * 8 + Bt) SHR 2] := Col
              else
                Mem[$A000 : (Y0 + Ry) * BPR + ((C - 1) * 8 + Bt) SHR 2] := 0;
              Inc(Bt, 4);
            end;
          end;
        end;
    end;
    Old := S;
  END;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  if Length(L1) > 40 then L1[0] := #40;
  if Length(L2) > 40 then L2[0] := #40;
  Txt(L1, Old1, 0, 15);
  Txt(L2, Old2, 8, 7);
  {$ELSE}
  SetFillStyle(SolidFill, 0);
  Bar(0, CEG_DRAW_H, CEG_SCR_W - 1, CEG_SCR_H - 1);
  SetColor($FFFFFF);
  OutTextXY(0, CEG_DRAW_H, L1);
  SetColor($A8A8A8);
  OutTextXY(0, CEG_DRAW_H + 8, L2);
  {$ENDIF}
END;

{ ===============================================================
  Loading screen.  A CEG picture drawn once: a sky made of 30 palette
  entries, a title of 25, a bar of 25.  It moves by palette alone:
  the 80 entries get new colours 50 times a second, and every blended
  pixel between two entries changes with them, so no pixel in VRAM is
  redrawn (only the bar's rows, when it grows).
  =============================================================== }
CONST
  LD_TXT : ARRAY[1..3] OF STRING[40] =
    ('HELI RESCUE', 'CEG EDITION', 'palette animation - no pixel redrawn');
  LD_SC  : ARRAY[1..3] OF Integer = (3, 2, 1);
  LD_Y   : ARRAY[1..3] OF Integer = (26, 60, 168);
  LD_BY0 = 138;  LD_BY1 = 149;  LD_BX0 = 40;  LD_BX1 = 279;
  LD_STEP = 14;                          { timer ticks per colour step }
  LD_SKY = R_SKY;  LD_BAR = R_MNT;  LD_LET = R_HIL;   { the ramps }
  LD_ROT = R_DRT;                        { 40 entries: one rotor turn }
  LD_HX = 122;  LD_HY = 81;              { helicopter, 3 times the sprite }
  LD_RX = 160;  LD_RY = 84;              { rotor disc: centre, half axes }
  LD_RA = 78.0;  LD_RB = 6.0;

VAR
  LdSA, LdCA, LdW : ARRAY[0..CEG_SCR_W - 1] OF Single;
  LdSB, LdCB : ARRAY[0..ROWS - 1] OF Single;
  LdFill, LdBright : Integer;
  LdLast, LdT0 : LongInt;
  LdOn : Boolean;
  LdDraw : LongInt;                      { ticks to draw the picture }
  LdIO, LdPalN, LdPalT : LongInt;        { of it: ticks on disk, colour updates, their ticks }
  LdCached : Boolean;                    { it came from HELICEG.LDS }
  LdCount : Boolean;                     { LdStart running: count }
  LdWhat : STRING[40];
  LdStops : ARRAY[0..CEG_RAMP_N - 1] OF Boolean;   { the theme's, kept }
  {$IFDEF FRONTLINUX}
  LdImg : ^TBg;
  LdClk : LongInt;
  {$ENDIF}

FUNCTION LdClock : LongInt;
BEGIN
  {$IFDEF HARDWARE}
  asm cli end;
  LdClock := TimerT;
  asm sti end;
  {$ELSE}
  Inc(LdClk, 2);                         { the preview has no timer }
  LdClock := LdClk;
  {$ENDIF}
END;

FUNCTION LdLetter(N, X, Y : Integer) : Boolean;
{ is (X, Y) in a letter of text N (centred, LD_SC[N] times the font)? }
VAR W, X0, C, Sc : Integer;
  Ch : Byte;
BEGIN
  LdLetter := False;
  Sc := LD_SC[N];
  if (Y < LD_Y[N]) or (Y >= LD_Y[N] + 8 * Sc) then Exit;
  W := Length(LD_TXT[N]) * 8 * Sc;
  X0 := (CEG_SCR_W - W) DIV 2;
  if (X < X0) or (X >= X0 + W) then Exit;
  C := (X - X0) DIV (8 * Sc);
  Ch := Ord(LD_TXT[N][C + 1]);
  if (Ch < 32) or (Ch > 126) then Exit;
  LdLetter := (F8[(Ch - 32) * 8 + (Y - LD_Y[N]) DIV Sc] AND
               ($80 SHR (((X - X0) MOD (8 * Sc)) DIV Sc))) <> 0;
END;

FUNCTION LdHeli(X, Y : Integer) : Byte;
{ the game's helicopter sprite, 3 times, without its rotor row }
VAR R, C : Integer;
BEGIN
  LdHeli := 0;
  R := (Y - LD_HY) DIV 3;  C := (X - LD_HX) DIV 3;
  if (Y < LD_HY + 3) or (R > HH_ - 1) or (X < LD_HX) or (C > HW_ - 1) then Exit;
  case HELI_A[R][C + 1] of
    'K': LdHeli := 225;
    'G': LdHeli := 226;
    'O': LdHeli := 227;
    'L': LdHeli := 228;
    'D': LdHeli := 229;
    'W': LdHeli := 230;
  end;
END;

FUNCTION LdRotor(X, Y : Integer; VAR P : TFloat) : Boolean;
{ inside the rotor disc: P = position on the rotor ramp by the angle
  around the hub, so that 40 entries hold one turn }
VAR U, V, A : TFloat;
BEGIN
  LdRotor := False;
  U := (X - LD_RX) / LD_RA;  V := (Y - LD_RY) / LD_RB;
  if U * U + V * V > 1.0 then Exit;
  if U > 0.0 then A := ArcTan(V / U)
  else if U < 0.0 then
  begin
    if V >= 0.0 then A := ArcTan(V / U) + Pi else A := ArcTan(V / U) - Pi;
  end
  else if V >= 0.0 then A := Pi / 2.0
  else A := -Pi / 2.0;
  P := LD_ROT + 39.0 * (A + Pi) / (2.0 * Pi);
  LdRotor := True;
END;

PROCEDURE LdCyc(U : Integer; VAR R, G, B : Integer);
{ a colour wheel through night blue, violet, rose, gold and teal;
  U counts in 1/560 turns (one turn = 8 s) }
CONST
  KR : ARRAY[0..5] OF Integer = ( 12,  80, 210, 255,  40,  12);
  KG : ARRAY[0..5] OF Integer = ( 16,  30,  60, 180, 160,  16);
  KB : ARRAY[0..5] OF Integer = ( 70, 150, 120,  60, 170,  70);
VAR K, F : Integer;
BEGIN
  U := U MOD 560;
  if U < 0 then Inc(U, 560);
  K := U DIV 112;                        { 5 keyframe steps per turn }
  F := U MOD 112;
  R := KR[K] + ((KR[K + 1] - KR[K]) * F + 56) DIV 112;
  G := KG[K] + ((KG[K + 1] - KG[K]) * F + 56) DIV 112;
  B := KB[K] + ((KB[K + 1] - KB[K]) * F + 56) DIV 112;
END;

PROCEDURE LdSet(I, R, G, B : Integer);
BEGIN
  CegSetPal8(I, R * LdBright DIV 100, G * LdBright DIV 100, B * LdBright DIV 100);
END;

PROCEDURE LdPalette(T : LongInt);
{ the colours at timer tick T: the sky turns once in 8 s, a glint runs
  down the title letters every 2 s, the rotor turns twice a second.
  16-bit integers only: with the 3C87 the same in floating point took
  18 ms, nearly all of the 20 ms between two updates, and LongInt
  division is a slow runtime call in TP }
VAR I, K, R, G, B, SR, SG, SB, Tw, F, D, W, V : Integer;
BEGIN
  Tw := T MOD 5600;               { sky 5600, glint 1400, rotor 350 ticks }
  for I := 0 to 29 do
  begin
    LdCyc(I * 448 DIV 29 - Tw DIV 10, R, G, B);    { 0.8 turn over the sky }
    LdSet(CEG_FIRST_RAMP + LD_SKY + I, R, G, B);
  end;
  { F and D in 1/1000 of the letters' height, W in 1/128 }
  D := (Tw MOD 1400) DIV 7 * 9 - 400;
  for I := 0 to 24 do
  begin
    F := I * 1000 DIV 24;
    R := 255;  G := 225 - (105 * I + 12) DIV 24;  B := 120 - (100 * I + 12) DIV 24;
    W := 1000 - Abs(F - D) * 6;
    if W > 0 then
    begin
      W := W * 16 DIV 125;
      R := R + ((255 - R) * W + 64) DIV 128;  G := G + ((255 - G) * W + 64) DIV 128;
      B := B + ((255 - B) * W + 64) DIV 128;
    end;
    LdSet(CEG_FIRST_RAMP + LD_LET + I, R, G, B);
    LdSet(CEG_FIRST_RAMP + LD_BAR + I, 30 + (150 * I + 12) DIV 24, 150 + (105 * I + 12) DIV 24,
          170 + (70 * I + 12) DIV 24);
  end;
  { the rotor: two blades with a blurred trail over a faint disc of
  sky colour; entry 39 is entry 0 again.  D in 1/3900 turn: the blade
  below 0.04 turn (156), its trail to 0.25 (975); W in 1/128 }
  LdCyc(13 * 448 DIV 29 - Tw DIV 10, R, G, B);
  SR := (R * 7 + 455) DIV 10;  SG := (G * 7 + 455) DIV 10;
  SB := (B * 7 + 485) DIV 10;
  for I := 0 to 39 do
  begin
    W := 0;
    for K := 0 to 1 do
    begin
      D := (I * 100 - (Tw MOD 350) * 78 DIV 7 - K * 1950) MOD 3900;
      if D < 0 then Inc(D, 3900);
      if D < 156 then V := 128                         { the blade }
      else if D < 975 then V := (975 - D) DIV 3 * 77 DIV 273   { its trail }
      else V := 0;
      if V > W then W := V;
    end;
    LdSet(CEG_FIRST_RAMP + LD_ROT + I, SR + (45 - SR) * W DIV 128,
          SG + (45 - SG) * W DIV 128, SB + (55 - SB) * W DIV 128);
  end;
  for I := 225 to 230 do LdSet(I, BaseR[I], BaseG[I], BaseB[I]);
  LdSet(L_SHAD, 20, 20, 30);
  LdSet(L_TW, 255, 255, 255);
  LdSet(L_TGRY, 200, 200, 200);
END;

FUNCTION LdBarPix(X, Y : Integer) : Byte;
{ the bar is made of solid colours only (24 segments from the bar
  ramp), so that it grows by writing bytes, without encoding }
VAR I : Integer;
BEGIN
  I := X - LD_BX0 - 1;
  if (Y = LD_BY0) or (Y = LD_BY1) or (X = LD_BX0) or (X = LD_BX1) then LdBarPix := L_TGRY
  else if (I >= LdFill) or (I MOD 10 = 9) then LdBarPix := L_SHAD
  else LdBarPix := CEG_FIRST_RAMP + LD_BAR + I DIV 10;
END;

PROCEDURE LdPut(Y : Integer; VAR Row : TCegRow);
{$IFDEF HARDWARE}
VAR P, X4 : Integer;
  Off : Word;
{$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  Off := SCR_BASE + Word(Y) * BPR;
  for P := 0 to 3 do
  begin
    PortW[$3C4] := (1 SHL P) SHL 8 + $02;
    for X4 := 0 to CEG_SCR_W DIV 4 - 1 do Mem[$A000 : Off + X4] := Row[X4 * 4 + P];
  end;
  {$ELSE}
  LdImg^[Y] := Row;
  CegPutRow(Y, Row);
  {$ENDIF}
END;

PROCEDURE LdBar(F : Integer);
{ the bar grows from LdFill to F: only its new bytes are written }
VAR X, Y, F0 : Integer;
  V : Byte;
BEGIN
  F0 := LdFill;
  LdFill := F;
  for Y := LD_BY0 + 1 to LD_BY1 - 1 do
    for X := LD_BX0 + 1 + F0 to LD_BX0 + F do
    begin
      V := LdBarPix(X, Y);
      {$IFDEF HARDWARE}
      PortW[$3C4] := (1 SHL (X AND 3)) SHL 8 + $02;
      Mem[$A000 : SCR_BASE + Word(Y) * BPR + Word(X SHR 2)] := V;
      {$ELSE}
      LdImg^[Y][X] := V;
      {$ENDIF}
    end;
END;

PROCEDURE LdRow(Y : Integer; VAR Row : TCegRow);
{ one row of the picture, encoded }
VAR X : Integer;
  V : Single;
  Rp : TFloat;
  Pos : TPosRow;
  Lit : TCegRow;
BEGIN
  for X := 0 to CEG_SCR_W - 1 do
  begin
    Lit[X] := 0;
    { the sky: bands along a slow diagonal wave }
    V := 0.1 + 0.78 * Y / (ROWS - 1) + 0.07 * (LdSA[X] * LdCB[Y] + LdCA[X] * LdSB[Y]) + LdW[X];
    if V < 0.0 then V := 0.0 else if V > 1.0 then V := 1.0;
    Pos[X] := LD_SKY + V * 29.0;
    if (Y >= LD_BY0) and (Y <= LD_BY1) and (X >= LD_BX0) and (X <= LD_BX1) then
      Lit[X] := LdBarPix(X, Y)
    else if LdRotor(X, Y, Rp) then
    begin
      if (Abs(X - LD_RX) <= 2) and (Abs(Y - LD_RY) <= 1) then Lit[X] := 225   { hub }
      else Pos[X] := Rp;
    end
    else if LdHeli(X, Y) <> 0 then Lit[X] := LdHeli(X, Y)
    else if LdLetter(1, X, Y) then
      Pos[X] := LD_LET + (Y - LD_Y[1]) * 24.0 / (8 * LD_SC[1] - 1)
    else if LdLetter(1, X - 2, Y - 2) then Lit[X] := L_SHAD
    else if LdLetter(2, X, Y) then Lit[X] := L_TW
    else if LdLetter(2, X - 1, Y - 1) then Lit[X] := L_SHAD
    else if LdLetter(3, X, Y) then Lit[X] := L_TGRY
    else if LdLetter(3, X - 1, Y - 1) then Lit[X] := L_SHAD;
  end;
  EncodeLit(Pos, Lit, Row);
END;

{$IFDEF FRONTLINUX}
PROCEDURE LdRedraw;
VAR Y : Integer;
BEGIN
  for Y := 0 to ROWS - 1 do CegPutRow(Y, LdImg^[Y]);
END;

PROCEDURE LdShot(Name : STRING);
VAR F : FILE;
  Y, X : Integer;
  R1, G1, B1 : TCegRow;
  Ln : ARRAY[0..3 * CEG_SCR_W - 1] OF Byte;
  H : STRING;
BEGIN
  Assign(F, Name);
  Rewrite(F, 1);
  H := 'P6' + #10 + '320 184' + #10 + '255' + #10;
  BlockWrite(F, H[1], Length(H));
  for Y := 0 to ROWS - 1 do
  begin
    CegSimRow(LdImg^[Y], R1, G1, B1);
    for X := 0 to CEG_SCR_W - 1 do
    begin
      Ln[3 * X] := R1[X];  Ln[3 * X + 1] := G1[X];  Ln[3 * X + 2] := B1[X];
    end;
    BlockWrite(F, Ln, 3 * CEG_SCR_W);
  end;
  Close(F);
END;
{$ENDIF}

PROCEDURE LdTick(Done, Total : LongInt);
{ called often while the level is loaded or built: the bar grows, and
  the colours move on when their time has come }
VAR F, Y : Integer;
  T : LongInt;
  P : STRING[4];
BEGIN
  if not LdOn then Exit;
  F := Done * (LD_BX1 - LD_BX0 - 1) DIV Total;
  if F > LdFill then
  begin
    LdBar(F);
    Str(Done * 100 DIV Total, P);
    Status('HELI RESCUE - CEG edition', LdWhat + '  ' + P + '%');
  end;
  T := LdClock;
  if T - LdLast >= LD_STEP then
  begin
    LdLast := T;
    LdPalette(T);
    if LdCount then
    begin
      Inc(LdPalN);  Inc(LdPalT, LdClock - T);
    end;
    {$IFDEF FRONTLINUX}
    LdRedraw;
    {$ENDIF}
  end;
END;

PROCEDURE LdStart;
CONST LD_CH = 23;                        { rows per disk access, 8 x 23 = 184 }
TYPE TLdBuf = ARRAY[0..LD_CH - 1] OF TCegRow;
VAR X, Y, J : Integer;
  F : FILE;
  Res : Word;
  Ok, W : Boolean;
  Buf : ^TLdBuf;
  T : LongInt;
BEGIN
  {$IFDEF FRONTLINUX}
  New(LdImg);
  LdClk := 0;
  {$ENDIF}
  for X := 0 to CEG_SCR_W - 1 do
  begin
    LdSA[X] := Sin(X * 0.045);  LdCA[X] := Cos(X * 0.045);
    LdW[X] := 0.05 * Sin(X * 0.013 + 1.1);
  end;
  for Y := 0 to ROWS - 1 do
  begin
    LdSB[Y] := Sin(Y * 0.03);  LdCB[Y] := Cos(Y * 0.03);
  end;
  { its own ramps: the theme's stops are kept and come back after }
  Move(CegIsStop, LdStops, SizeOf(LdStops));
  for X := 0 to CEG_RAMP_N - 1 do CegIsStop[X] := False;
  CegSetStop(LD_SKY);  CegSetStop(LD_SKY + 29);
  CegSetStop(LD_BAR);  CegSetStop(LD_BAR + 24);
  CegSetStop(LD_LET);  CegSetStop(LD_LET + 24);
  CegSetStop(LD_ROT);  CegSetStop(LD_ROT + 39);
  CegSetStop(0);  CegSetStop(CEG_RAMP_LAST);
  CegBuildStops;
  {$IFDEF HARDWARE}
  PortW[$3D4] := (SCR_BASE AND $FF00) + $0C;     { the window, unscrolled }
  PortW[$3D4] := ((SCR_BASE AND $FF) SHL 8) + $0D;
  {$ENDIF}
  LdFill := 0;  LdBright := 100;  LdWhat := '';
  LdT0 := LdClock;
  LdDraw := LdT0;
  LdLast := LdT0;
  LdPalette(LdT0);
  LdOn := True;
  Status('HELI RESCUE - CEG edition', '');
  { encoding the picture is slow: done once, then kept in HELICEG.LDS
    like the level; the file goes in and out 23 rows at a time }
  New(Buf);
  LdIO := 0;  LdPalN := 0;  LdPalT := 0;  LdCount := True;
  Ok := False;
  Assign(F, 'HELICEG.LDS');
  if not Fresh then
  begin
    {$I-} Reset(F, 1); {$I+}
    if IOResult = 0 then
    begin
      Ok := FileSize(F) = LongInt(ROWS) * CEG_SCR_W;
      Y := 0;
      while Ok and (Y < ROWS) do
      begin
        T := LdClock;
        BlockRead(F, Buf^, SizeOf(TLdBuf), Res);
        Inc(LdIO, LdClock - T);
        if Res <> SizeOf(TLdBuf) then Ok := False
        else
          for J := 0 to LD_CH - 1 do
          begin
            LdPut(Y, Buf^[J]);
            LdTick(0, 1);
            Inc(Y);
          end;
      end;
      Close(F);
    end;
  end;
  if not Ok then
  begin
    {$I-} Rewrite(F, 1); {$I+}
    W := IOResult = 0;
    for Y := 0 to ROWS - 1 do                   { drawn top down, animated }
    begin
      J := Y MOD LD_CH;
      LdRow(Y, Buf^[J]);
      LdPut(Y, Buf^[J]);
      if W and (J = LD_CH - 1) then
      begin
        T := LdClock;
        BlockWrite(F, Buf^, SizeOf(TLdBuf));
        Inc(LdIO, LdClock - T);
      end;
      LdTick(0, 1);
    end;
    if W then Close(F);
  end;
  LdCached := Ok;
  LdCount := False;
  Dispose(Buf);
  LdT0 := LdClock;
  {$IFDEF HARDWARE}
  LdDraw := LdT0 - LdDraw;
  {$ENDIF}
END;

PROCEDURE LdFinish(Hold : Boolean);
{ the bar full; with Hold at least 4 s on screen, then 0.4 s fade out }
VAR T, E : LongInt;
BEGIN
  LdTick(1, 1);
  if Hold then
  begin
    {$IFDEF HARDWARE}
    while LdClock - LdT0 < 2800 do LdTick(1, 1);
    T := LdClock;
    repeat
      E := LdClock - T;
      if E > 280 then E := 280;
      LdBright := 100 - E * 100 DIV 280;
      LdTick(1, 1);
    until E >= 280;
    {$ELSE}
    for E := 1 to 140 do LdTick(1, 1);
    if DoGame then
    begin
      LdShot('G_LOAD.PPM');
      LdPalette(LdClk + 2800);  LdShot('G_LOAD2.PPM');
    end;
    for E := 10 downto 1 do
    begin
      LdBright := E * 10;  LdPalette(LdClk);  LdRedraw;
    end;
    {$ENDIF}
  end;
  LdBright := 0;
  LdPalette(LdClock);
  LdOn := False;
  Move(LdStops, CegIsStop, SizeOf(LdStops));
  CegBuildStops;
END;

PROCEDURE RenderLevel;
VAR
  K, X, GX, Y, P, T : Integer;
  G, H, M, Sh, Lt, D, Cx, Hw, F : TFloat;
  MTop, MSh, HTop : ARRAY[0..CEG_SCR_W - 1] OF TFloat;
  GTop : ARRAY[0..CEG_SCR_W - 1] OF TFloat;
  Pos : TPosRow;
  Lit : TCegRow;
  TreeX : ARRAY[0..63] OF Integer;
  NT : Integer;
  G20, G80 : Integer;

  FUNCTION TreeAt(GX, Y : Integer; VAR Ps : TFloat; VAR Lt2 : Byte) : Boolean;
  VAR
    J, Dx, Gy : Integer;
    Ap, Bs, Hh, W : TFloat;
  BEGIN
    TreeAt := False;
    Lt2 := 0;
    for J := 0 to NT - 1 do
    begin
      Dx := GX - TreeX[J];
      if Abs(Dx) <= 6 then
      begin
        Gy := GroundY[TreeX[J]];
        { foliage: two triangles }
        Ap := Gy - 15.0;  Bs := Gy - 8.4;
        Hh := (Y - Ap) / (Bs - Ap);
        if (Hh >= 0.0) and (Hh <= 1.0) and (Abs(Dx) <= Hh * 6.0) then
        begin
          Ps := R_FOL + Clamp01(0.75 - 0.08 * Dx - 0.25 * Hh) * 19.0;
          TreeAt := True;
          Exit;
        end;
        Ap := Gy - 12.6;  Bs := Gy - 7.2;
        Hh := (Y - Ap) / (Bs - Ap);
        if (Hh >= 0.0) and (Hh <= 1.0) and (Abs(Dx) <= Hh * 4.8) then
        begin
          Ps := R_FOL + Clamp01(0.55 - 0.08 * Dx - 0.2 * Hh) * 19.0;
          TreeAt := True;
          Exit;
        end;
        { trunk }
        if (Dx >= -1) and (Dx <= 0) and (Y >= Gy - 9) and (Y < Gy) then
        begin
          Ps := R_BLD + 4.0 + 6.0 * (Dx + 1);
          TreeAt := True;
          Exit;
        end;
      end;
    end;
  END;

VAR
  Lb : Byte;
  Ps : TFloat;
BEGIN
  for X := 0 to LW - 1 do GroundY[X] := Round(GroundF(X));
  { trees: every 24..60 px, not on the base, not on steep ground }
  NT := 0;
  X := 170;
  while (X < LW - 10) and (NT < 64) do
  begin
    if (GroundY[X] >= 92) and (GroundY[X] <= 148) and
       (Abs(GroundY[X + 3] - GroundY[X - 3]) <= 3) then
    begin
      TreeX[NT] := X;
      Inc(NT);
    end;
    X := X + 24 + (X * 7 + 13) MOD 37;
  end;
  G20 := GroundY[20];
  G80 := GroundY[HELIPAD_X];

  for K := 0 to NCH - 1 do
  begin
    for X := 0 to CEG_SCR_W - 1 do
    begin
      GX := K * CEG_SCR_W + X;
      GTop[X] := GroundF(GX);
      HTop[X] := HillF(GX);
      MTop[X] := 999.0;  MSh[X] := 0.5;
      for P := 0 to N_PEAKS - 1 do
      begin
        Hw := PK_W[P] * 0.2;               { half width, x 0.4 }
        Cx := PK_X[P] * 0.4 + Hw;
        D := Abs(GX - Cx);
        if D < Hw then
        begin
          M := PK_Y[P] * 0.3 + (ROWS - PK_Y[P] * 0.3) * D / Hw;
          if M < MTop[X] then
          begin
            MTop[X] := M;
            { lit left face, shaded right face, darker towards the ridge }
            if GX < Cx then MSh[X] := 0.55 + 0.35 * D / Hw
            else MSh[X] := 0.35 - 0.2 * D / Hw;
          end;
        end;
      end;
    end;
    for Y := 0 to ROWS - 1 do
    begin
      for X := 0 to CEG_SCR_W - 1 do
      begin
        if (X AND 31) = 0 then LdTick(LongInt(K) * ROWS + Y, NCH * ROWS);
        GX := K * CEG_SCR_W + X;
        Lit[X] := 0;
        G := GTop[X];
        if Y >= G then
        begin
          D := Y - G;
          if D < 2.0 then
            Pos[X] := R_GRS + Clamp01(0.75 - 0.3 * D + 0.15 * Sin(GX * 0.37)) * 19.0
          else
          begin
            Sh := 0.85 - 0.6 * D / 45.0 + 0.06 * Sin(GX * 0.13 + Y * 0.9);
            Pos[X] := R_DRT + Clamp01(Sh) * 39.0;
          end;
        end
        else if TreeAt(GX, Y, Ps, Lb) then
          Pos[X] := Ps
        else if (GX >= 20) and (GX < 36) and (Y >= G20 - 15) and (Y < G20) then
        begin
          { base building: wall gradient, windows, door }
          Pos[X] := R_BLD + Clamp01(0.75 - 0.03 * (GX - 20)) * 14.0;
          if (Y >= G20 - 12) and (Y < G20 - 9) and
             (((GX >= 22) and (GX < 26)) or ((GX >= 30) and (GX < 34))) then
            Lit[X] := L_WIN;
          if (Y >= G20 - 7) and (GX >= 26) and (GX < 30) then Lit[X] := L_DOOR;
        end
        else if (GX >= 18) and (GX < 38) and (Y >= G20 - 17) and (Y < G20 - 15) then
        begin
          Pos[X] := R_BLD;  Lit[X] := L_ROOF;
        end
        else if (Abs(GX - HELIPAD_X) <= 12) and (Y >= G80 - 3) and (Y < G80) then
        begin
          { helipad: dark rim, light pad, white H }
          F := Sqr((GX - HELIPAD_X) / 12.0) + Sqr((Y - (G80 - 1.5)) / 2.0);
          if F <= 1.0 then
          begin
            Pos[X] := R_BLD;
            if F <= 0.55 then Lit[X] := L_PADL else Lit[X] := L_PADD;
            if (Y = G80 - 2) and ((GX = HELIPAD_X - 2) or (GX = HELIPAD_X + 1)) then Lit[X] := L_H;
            if (Y = G80 - 1) and (GX >= HELIPAD_X - 2) and (GX <= HELIPAD_X + 1) then Lit[X] := L_H;
          end
          else if Y >= HTop[X] then
            Pos[X] := R_HIL + Clamp01(0.7 - (Y - HTop[X]) / 30.0) * 24.0
          else
            Pos[X] := R_SKY + Clamp01(Y / 120.0) * 29.0;
        end
        else if Y >= HTop[X] then
        begin
          Sh := 0.85 - (Y - HTop[X]) / 30.0 + 0.05 * Sin(GX * 0.05 + 1.0);
          Pos[X] := R_HIL + Clamp01(Sh) * 24.0;
        end
        else if Y >= MTop[X] then
        begin
          Sh := MSh[X] - 0.25 * (Y - MTop[X]) / (ROWS - MTop[X] + 1.0);
          Pos[X] := R_MNT + Clamp01(Sh) * 24.0;
        end
        else
          Pos[X] := R_SKY + Clamp01(Y / 120.0) * 29.0;
      end;
      EncodeLit(Pos, Lit, Land[K]^[Y]);
    end;
  end;
END;

PROCEDURE GetLevel(Fresh : Boolean);
{ the encoded level is cached in HELICEG.LND; GroundY is cheap and
  always computed }
VAR
  F : FILE;
  K, R : Integer;
  Res : Word;
  Ok : Boolean;
BEGIN
  Ok := False;
  LdWhat := 'loading the level';
  if not Fresh then
  begin
    Assign(F, 'HELICEG.LND');
    {$I-} Reset(F, 1); {$I+}
    if IOResult = 0 then
    begin
      if FileSize(F) = LongInt(SizeOf(TBg)) * NCH then
      begin
        Ok := True;
        for K := 0 to NCH - 1 do
        begin
          R := 0;
          while R < ROWS do                { 8 rows at a time, for the bar }
          begin
            BlockRead(F, Land[K]^[R], 8 * CEG_SCR_W, Res);
            if Res <> 8 * CEG_SCR_W then Ok := False;
            Inc(R, 8);
            LdTick(LongInt(K) * ROWS + R, NCH * ROWS);
          end;
        end;
      end;
      Close(F);
    end;
  end;
  if Ok then
  begin
    for K := 0 to LW - 1 do GroundY[K] := Round(GroundF(K));
  end
  else
  begin
    LdWhat := 'building the level (first start)';
    RenderLevel;
    Assign(F, 'HELICEG.LND');
    {$I-} Rewrite(F, 1); {$I+}
    if IOResult = 0 then
    begin
      for K := 0 to NCH - 1 do BlockWrite(F, Land[K]^, SizeOf(TBg));
      Close(F);
    end;
  end;
END;

FUNCTION Byt(Y, C : Integer) : Byte;
BEGIN
  Byt := Land[C DIV CEG_SCR_W]^[Y][C MOD CEG_SCR_W];
END;

{ ===============================================================
  Left-edge fix: the pair of the run at the left screen edge
  =============================================================== }
VAR
  PQ : ARRAY[0..ROWS - 1] OF Integer;     { Q of the governing pair }
  PA, PB : ARRAY[0..ROWS - 1] OF Byte;    { that pair }
  TrackC : Integer;
  TrackOk : Boolean;

FUNCTION ColP(C : Integer) : PByte;
BEGIN
  ColP := @Land[C DIV CEG_SCR_W]^[0][C MOD CEG_SCR_W];
END;

{$IFDEF HARDWARE}
FUNCTION ScanBack(P : PByte; X, Lo : Integer) : Integer; assembler;
{ P = start of a chunk row.  From X down to Lo: return the first X
  whose pair (X-1, X) holds no code; Lo if none was found before it
  (that position is not checked) }
asm
        mov     bx, OFFSET Cod
        mov     cx, Lo
        mov     si, X
        les     di, P
        add     di, si                  { es:di = P[X] }
@@1:    cmp     si, cx
        jle     @@9
        mov     al, es:[di]
        xlat
        mov     ah, al
        mov     al, es:[di-1]
        xlat
        or      al, ah
        jz      @@9
        dec     si
        dec     di
        jmp     @@1
@@9:    mov     ax, si
end;
{$ENDIF}

PROCEDURE Rescan(Y, C : Integer);
{ the governing pair at column C: the last two adjacent solids at or
  left of C }
TYPE
  PRow = ^TCegRow;
VAR
  J, K, X : Integer;
  Rp : PRow;
  V0, V1 : Byte;
  Done : Boolean;
BEGIN
  J := C;
  K := J DIV CEG_SCR_W;  X := J MOD CEG_SCR_W;
  Rp := @Land[K]^[Y];
  Done := False;
  repeat
    {$IFDEF HARDWARE}
    if K = 0 then J := ScanBack(PByte(Rp), X, 1)
    else J := ScanBack(PByte(Rp), X, 0);
    X := J;  J := K * CEG_SCR_W + X;
    {$ENDIF}
    V1 := Rp^[X];
    if X > 0 then V0 := Rp^[X - 1]
    else V0 := Land[K - 1]^[Y][CEG_SCR_W - 1];
    if (J <= 1) or not (Cod[V0] or Cod[V1]) then Done := True
    else
    begin
      Dec(J);  Dec(X);
      if X < 0 then
      begin
        Dec(K);  X := CEG_SCR_W - 1;
        Rp := @Land[K]^[Y];
      end;
    end;
  until Done;
  PQ[Y] := J;
  PA[Y] := V0;
  PB[Y] := V1;
END;

{$IFDEF HARDWARE}
PROCEDURE EdgeAsm(P : PByte; FOn : Integer); assembler;
{ the per-row edge decision of ComputeFix; P = column S, row 0, with
  column S+1 in the same chunk }
asm
        push    ds
        push    bp
        les     di, P
        xor     si, si                  { row }
        mov     dx, FOn
@@1:    mov     al, es:[di]
        mov     bx, OFFSET Cod
        xlat
        mov     ah, al                  { Cod[V0] }
        mov     al, es:[di+1]
        mov     cl, al                  { V1 }
        xlat                            { Cod[V1] }
        mov     ch, al
        or      ah, al
        and     ah, dl
        mov     byte ptr NeedFix[si], ah
        or      ch, ch
        jz      @@2
        mov     al, byte ptr PA[si]
        mov     byte ptr FixA[si], al
        mov     al, byte ptr PB[si]
        mov     byte ptr FixB[si], al
        jmp     @@3
@@2:    mov     byte ptr FixA[si], cl
        mov     byte ptr FixB[si], cl
@@3:    add     di, CEG_SCR_W
        inc     si
        cmp     si, ROWS
        jb      @@1
        pop     bp
        pop     ds
end;
{$ENDIF}

PROCEDURE ComputeFix;
{ per row the pair of the run that contains S+1 is kept up to date:
  moving right looks only at the new columns, moving left rescans a
  row only when the edge passes its pair.  A row starting with a code
  gets the run's pair; a row whose second pixel is a run's P (after a
  code) gets P twice, so the run's own Q still pairs with it. }
VAR
  C, K, Y : Integer;
  P0, P1 : PByte;
  V0, V1 : Byte;
BEGIN
  C := S + 1;
  if not TrackOk then
  begin
    for Y := 0 to ROWS - 1 do Rescan(Y, C);
    TrackOk := True;
  end
  else if C > TrackC then
  begin
    for K := TrackC + 1 to C do
    begin
      P0 := ColP(K - 1);  P1 := ColP(K);
      for Y := 0 to ROWS - 1 do
      begin
        V0 := P0^;  V1 := P1^;
        if not (Cod[V0] or Cod[V1]) then
        begin
          PQ[Y] := K;  PA[Y] := V0;  PB[Y] := V1;
        end;
        {$IFDEF FPC}
        Inc(P0, CEG_SCR_W);  Inc(P1, CEG_SCR_W);
        {$ELSE}
        Inc(Word(P0), CEG_SCR_W);  Inc(Word(P1), CEG_SCR_W);
        {$ENDIF}
      end;
    end;
  end
  else if C < TrackC then
  begin
    for Y := 0 to ROWS - 1 do
      if PQ[Y] > C then Rescan(Y, C);
  end;
  TrackC := C;
  {$IFDEF HARDWARE}
  if S MOD CEG_SCR_W <> CEG_SCR_W - 1 then
  begin
    EdgeAsm(ColP(S), Ord(FixOn));
    Exit;
  end;
  {$ENDIF}
  P0 := ColP(S);  P1 := ColP(S + 1);
  for Y := 0 to ROWS - 1 do
  begin
    V0 := P0^;  V1 := P1^;
    NeedFix[Y] := FixOn and (Cod[V0] or Cod[V1]);
    if Cod[V1] then
    begin
      FixA[Y] := PA[Y];  FixB[Y] := PB[Y];
    end
    else
    begin
      FixA[Y] := V1;  FixB[Y] := V1;
    end;
    {$IFDEF FPC}
    Inc(P0, CEG_SCR_W);  Inc(P1, CEG_SCR_W);
    {$ELSE}
    Inc(Word(P0), CEG_SCR_W);  Inc(Word(P1), CEG_SCR_W);
    {$ENDIF}
  end;
END;

PROCEDURE VisibleRow(Y : Integer; VAR Row : TCegRow);
VAR X : Integer;
BEGIN
  for X := 0 to CEG_SCR_W - 1 do Row[X] := Byt(Y, S + X);
  if NeedFix[Y] then
  begin
    Row[0] := FixA[Y];
    Row[1] := FixB[Y];
  end;
END;

{ ===============================================================
  VGA Mode X, streaming
  =============================================================== }
{$IFDEF HARDWARE}
PROCEDURE ModeX;
VAR V : Byte;
BEGIN
  PortW[$3C4] := $0604;
  PortW[$3D4] := $0014;
  PortW[$3D4] := $E317;
  Port[$3D4] := $11;
  V := Port[$3D5];  Port[$3D5] := V AND $7F;
  PortW[$3D4] := (BPR DIV 2) SHL 8 + $13;
  PortW[$3D4] := $6F18;
  Port[$3D4] := $07;  V := Port[$3D5];  Port[$3D5] := V OR $10;
  Port[$3D4] := $09;  V := Port[$3D5];  Port[$3D5] := V AND $BF;
  V := Port[$3DA];  Port[$3C0] := $30;  V := Port[$3C1];
  V := V OR $20;
  I := Port[$3DA];  Port[$3C0] := $30;  Port[$3C0] := V;
  PortW[$3C4] := $0F02;
  FillChar(Mem[$A000 : 0], $FFFF, 0);
  Mem[$A000 : $FFFF] := 0;
END;

PROCEDURE SetStart;
VAR A : Word;
BEGIN
  A := SCR_BASE + Word(S SHR 2);
  PortW[$3D4] := (A AND $FF00) + $0C;
  PortW[$3D4] := (A SHL 8) + $0D;
END;

PROCEDURE SetPan;
VAR V : Byte;
BEGIN
  V := Port[$3DA];
  Port[$3C0] := $33;
  Port[$3C0] := (S AND 3) * 2;
END;

PROCEDURE CopyCol(Src : PByte; Off : Word); assembler;
asm
        push    ds
        lds     si, Src
        mov     ax, $A000
        mov     es, ax
        mov     di, Off
        mov     cx, ROWS
@@1:    mov     al, [si]
        mov     es:[di], al
        add     si, CEG_SCR_W
        add     di, BPR
        loop    @@1
        pop     ds
end;

PROCEDURE PutColumn(C : Integer);
BEGIN
  PortW[$3C4] := (1 SHL (C AND 3)) SHL 8 + $02;
  CopyCol(@Land[C DIV CEG_SCR_W]^[0][C MOD CEG_SCR_W], SCR_BASE + Word(C SHR 2));
END;

{$ELSE}
PROCEDURE PutColumn(C : Integer);
VAR Y : Integer;
BEGIN
  for Y := 0 to ROWS - 1 do VramM[Y, C AND 511] := Byt(Y, C);
END;
{$ENDIF}

PROCEDURE StreamView;
{ columns [S, S+319] must be in VRAM.  Column c and c+512 share an
  address, so the loaded window [LoL, LoR] spans at most 512.  When
  moving right, columns left of S may hold an old left-edge pair:
  they count as unloaded. }
BEGIN
  while LoR < S + CEG_SCR_W - 1 do
  begin
    Inc(LoR);
    PutColumn(LoR);
    if LoR - LoL > 511 then LoL := LoR - 511;
  end;
  while LoL > S do
  begin
    Dec(LoL);
    PutColumn(LoL);
    if LoR - LoL > 511 then LoR := LoL + 511;
  end;
  if S > LoL then LoL := S;
END;

{$IFDEF HARDWARE}
PROCEDURE MaskCol(Need : Word; Src : PByte; Stride, Off : Word); assembler;
{ for each row with Need[y] (DS offset of a Boolean array) write the
  byte at Src (advancing by Stride) to VRAM A000:Off (step BPR) }
asm
        push    ds
        mov     bx, Need
        mov     ax, $A000
        mov     es, ax
        mov     di, Off
        mov     dx, Stride
        lds     si, Src
        mov     cx, ROWS
@@1:    push    ds
        mov     ax, SEG @Data
        mov     ds, ax
        mov     al, [bx]
        pop     ds
        or      al, al
        jz      @@2
        mov     al, [si]
        mov     es:[di], al
@@2:    inc     bx
        add     si, dx
        add     di, BPR
        loop    @@1
        pop     ds
end;

PROCEDURE PutOld;
{ camera moved left: put the original bytes back where the old pair
  is still on screen.  The old frame shows that pair at x = 0, 1, so
  this must wait for the retrace. }
VAR J : Integer;
BEGIN
  if (OldS > S) and (OldS <= S + CEG_SCR_W - 2) then
    for J := OldS to OldS + 1 do
    begin
      PortW[$3C4] := (1 SHL (J AND 3)) SHL 8 + $02;
      MaskCol(Ofs(OldNeed), ColP(J), CEG_SCR_W, SCR_BASE + Word(J SHR 2));
    end;
END;

PROCEDURE PutFix;
{ the new pair at S, S+1 }
BEGIN
  PortW[$3C4] := (1 SHL (S AND 3)) SHL 8 + $02;
  MaskCol(Ofs(NeedFix), @FixA, 1, SCR_BASE + Word(S SHR 2));
  PortW[$3C4] := (1 SHL ((S + 1) AND 3)) SHL 8 + $02;
  MaskCol(Ofs(NeedFix), @FixB, 1, SCR_BASE + Word((S + 1) SHR 2));
END;
{$ELSE}
PROCEDURE PutOld;
VAR J, Y : Integer;
BEGIN
  if (OldS > S) and (OldS <= S + CEG_SCR_W - 2) then
    for J := OldS to OldS + 1 do
      for Y := 0 to ROWS - 1 do
        if OldNeed[Y] then VramM[Y, J AND 511] := Byt(Y, J);
END;

PROCEDURE PutFix;
VAR Y : Integer;
BEGIN
  for Y := 0 to ROWS - 1 do
    if NeedFix[Y] then
    begin
      VramM[Y, S AND 511] := FixA[Y];
      VramM[Y, (S + 1) AND 511] := FixB[Y];
    end;
END;
{$ENDIF}

PROCEDURE FullLoad;
BEGIN
  TrackOk := False;
  LoL := S;  LoR := S - 1;
  StreamView;
  ComputeFix;
  OldS := S;
  PutFix;
  OldNeed := NeedFix;
END;

{ ===============================================================
  Sprites: images, compositor, objects patched into the level
  =============================================================== }
PROCEDURE ImgFromArt(Im, W, H : Integer; A : STRING);
{ A holds H rows of W characters: . clear, K dark grey, G grey,
  O olive, L light olive, D dark green, W window blue, H skin,
  U blue, R dark red, E red, Y yellow, N orange, T green }
VAR X, Y : Integer;
  V : Byte;
BEGIN
  ImW[Im] := W;  ImH[Im] := H;  ImO[Im] := ImTop;
  for Y := 0 to H - 1 do
    for X := 0 to W - 1 do
    begin
      case A[Y * W + X + 1] of
        'K': V := L_DOOR;
        'G': V := L_PADL;
        'O': V := 227;
        'L': V := 228;
        'D': V := 229;
        'W': V := 230;
        'H': V := L_SKIN;
        'U': V := L_BLUE;
        'R': V := L_DRED;
        'E': V := L_RED;
        'Y': V := L_WIN;
        'N': V := L_ORNG;
        'T': V := L_GRN;
      else
        V := 0;
      end;
      ImPix[ImTop + Y * W + X] := V;
    end;
  Inc(ImTop, W * H);
END;

PROCEDURE BuildImages;
VAR
  F, Y, X, SX, R, D, I : Integer;
  Ch : Char;
  V : Byte;
  Q : TFloat;
BEGIN
  ImTop := 0;
  { helicopter: 0 right, 1 right rotor B, 2 left, 3 left rotor B }
  for F := 0 to 3 do
  begin
    ImW[IM_HELI + F] := HW_;  ImH[IM_HELI + F] := HH_;  ImO[IM_HELI + F] := ImTop;
    for Y := 0 to HH_ - 1 do
      for X := 0 to HW_ - 1 do
      begin
        if (F AND 1 = 1) and (Y < 2) then Ch := HELI_B[Y][X + 1]
        else Ch := HELI_A[Y][X + 1];
        case Ch of
          'K': V := 225;
          'G': V := 226;
          'O': V := 227;
          'L': V := 228;
          'D': V := 229;
          'W': V := 230;
        else
          V := 0;
        end;
        if F >= 2 then SX := HW_ - 1 - X else SX := X;
        ImPix[ImTop + Y * HW_ + SX] := V;
      end;
    Inc(ImTop, HW_ * HH_);
  end;
  ImgFromArt(IM_CIV, 6, 9,
    '..HH..' + '..HH..' + 'HUUUUH' + 'HUUUUH' + '.UUUU.' +
    '.K..K.' + '.K..K.' + '.K..K.' + '.K..K.');
  ImgFromArt(IM_CIV + 1, 6, 9,
    '..HH..' + '..HH..' + 'HUUUUH' + 'HUUUUH' + '.UUUU.' +
    '..KK..' + '..KK..' + '.K..K.' + 'K....K');
  ImgFromArt(IM_GUN, 12, 10,
    '....YY......' + '....RR......' + '....RR......' + '....RR......' +
    '....RRG.....' + '...GRRGG....' + '..KGGGGGKK..' + '..KKGGGKKK..' +
    '..KKKKKKKK..' + '..KKKKKKKK..');
  ImgFromArt(IM_BUL, 2, 4, 'YY' + 'NN' + 'NN' + 'YY');
  ImgFromArt(IM_EBUL, 3, 3, '.E.' + 'EYE' + '.E.');
  ImgFromArt(IM_BOMB, 4, 6, '.GG.' + 'KKKK' + 'KKKK' + 'KKKK' + 'KKKK' + '.KK.');
  { explosions: filled circles r = 2, 3, 5, 6, 8 }
  for I := 0 to 4 do
  begin
    R := EXP_R[I];  D := 2 * R;
    ImW[IM_EXP + I] := D;  ImH[IM_EXP + I] := D;  ImO[IM_EXP + I] := ImTop;
    for Y := 0 to D - 1 do
      for X := 0 to D - 1 do
      begin
        Q := Sqrt(Sqr(X + 0.5 - R) + Sqr(Y + 0.5 - R));
        V := 0;
        if Q <= R then
        begin
          if I = 0 then V := L_WIN
          else if I = 1 then V := L_ORNG
          else V := L_RED;
          if (I > 1) and (Q <= R - 2) then V := L_ORNG;
          if (I > 3) and (Q <= R - 4) then V := L_WIN;
        end;
        ImPix[ImTop + Y * D + X] := V;
      end;
    Inc(ImTop, D * D);
  end;
END;

PROCEDURE GetSeg(Y, M, N : Integer; VAR Dst : TSeg);
VAR P, L, X : Integer;
BEGIN
  P := 0;
  while N > 0 do
  begin
    X := M MOD CEG_SCR_W;
    L := CEG_SCR_W - X;
    if L > N then L := N;
    Move(Land[M DIV CEG_SCR_W]^[Y][X], Dst[P], L);
    Inc(P, L);  Dec(N, L);  Inc(M, L);
  end;
END;

PROCEDURE PutSeg(Y, M, N : Integer; VAR Src : TSeg; P : Integer);
VAR L, X : Integer;
BEGIN
  while N > 0 do
  begin
    X := M MOD CEG_SCR_W;
    L := CEG_SCR_W - X;
    if L > N then L := N;
    Move(Src[P], Land[M DIV CEG_SCR_W]^[Y][X], L);
    Inc(P, L);  Dec(N, L);  Inc(M, L);
  end;
END;

PROCEDURE DrawRow(Im, X, Y, Row, R0, L : Integer);
{ row Row of image Im at world (X, Y + Row) into WRow / CvRow; the
  buffer starts at world column R0 and is L long.  A clear pixel
  keeps what an earlier sprite drew there. }
VAR C0, C1, K0, B : Integer;
BEGIN
  K0 := X - R0;
  C0 := 0;  C1 := ImW[Im];
  if K0 < 0 then C0 := -K0;
  if K0 + C1 > L then C1 := L - K0;
  if C0 >= C1 then Exit;
  B := ImO[Im] + Row * ImW[Im];
  if K0 + C0 < MinK then MinK := K0 + C0;
  if K0 + C1 - 1 > MaxK then MaxK := K0 + C1 - 1;
  if Im >= IM_TXT then
  begin
    { text images live on the heap: plain Pascal }
    while C0 < C1 do
    begin
      if TxtPix^[B + C0] <> 0 then WRow[K0 + C0] := TxtPix^[B + C0]
      else if CvRow[K0 + C0] = 0 then WRow[K0 + C0] := 0;
      CvRow[K0 + C0] := 1;
      Inc(C0);
    end;
    Exit;
  end;
  {$IFDEF HARDWARE}
  asm
        mov     si, B
        add     si, C0
        add     si, OFFSET ImPix
        mov     di, K0
        add     di, C0
        mov     cx, C1
        sub     cx, C0
@@1:    mov     al, [si]
        or      al, al
        jnz     @@2
        cmp     byte ptr CvRow[di], 0
        jne     @@3
@@2:    mov     byte ptr WRow[di], al
@@3:    mov     byte ptr CvRow[di], 1
        inc     si
        inc     di
        loop    @@1
  end;
  {$ELSE}
  while C0 < C1 do
  begin
    if ImPix[B + C0] <> 0 then WRow[K0 + C0] := ImPix[B + C0]
    else if CvRow[K0 + C0] = 0 then WRow[K0 + C0] := 0;
    CvRow[K0 + C0] := 1;
    Inc(C0);
  end;
  {$ENDIF}
END;

PROCEDURE LookBack(K0 : Integer);
{ the chip state before pixel K0 of RowB, found backwards: B is the
  last solid, A the left one of the last two adjacent solids (a
  block always starts with two solids) }
VAR J : Integer;
  Fb, Done : Boolean;
BEGIN
  if K0 < 2 then
  begin
    RpA := 0;  RpB := 0;  RpV := 0;  RpS := 0;  RpK := 0;
    Exit;
  end;
  RpK := K0;
  RpV := RowB[K0 - 1];
  if Cod[RpV] then RpS := 0 else RpS := 1;
  {$IFDEF HARDWARE}
  asm
        mov     bx, OFFSET Cod
        mov     di, K0
        dec     di                      { J }
        xor     dx, dx                  { dl: B found }
@@1:    mov     al, byte ptr RowB[di]
        mov     ah, al
        xlat
        or      al, al
        jnz     @@3                     { code }
        or      dl, dl
        jnz     @@2
        mov     RpB, ah
        mov     dl, 1
@@2:    or      di, di
        jz      @@3
        mov     al, byte ptr RowB[di - 1]
        mov     ah, al
        xlat
        or      al, al
        jnz     @@3
        mov     RpA, ah
        jmp     @@9
@@3:    dec     di
        cmp     di, 1
        jge     @@1
@@9:
  end;
  {$ELSE}
  J := K0 - 1;  Fb := False;  Done := False;
  repeat
    if not Cod[RowB[J]] then
    begin
      if not Fb then
      begin
        RpB := RowB[J];  Fb := True;
      end;
      if (J >= 1) and not Cod[RowB[J - 1]] then
      begin
        RpA := RowB[J - 1];  Done := True;
      end;
    end;
    Dec(J);
  until Done or (J < 1);
  {$ENDIF}
END;

{$IFDEF HARDWARE}
PROCEDURE RepairRow(L : Integer); assembler;
{ see the Pascal version below for the rules; starts at RpK with the
  state RpA, RpB, RpV, RpS.  dl = A, dh = B, cl = last pixel if
  solid, ch = last pixel was solid }
asm
        mov     si, L
        push    bp                              { bp is a temporary below }
        mov     bx, OFFSET Cod
        mov     dl, RpA
        mov     dh, RpB
        mov     cl, RpV
        mov     ch, RpS
        mov     di, RpK
@@lp:   cmp     di, si
        jb      @@l1
        jmp     @@done
@@l1:   cmp     byte ptr CvRow[di], 0
        jne     @@cov
        mov     al, byte ptr RowB[di]
        mov     ah, al
        xlat
        or      al, al
        jnz     @@c1
        or      ch, ch
        jz      @@s1
        mov     dl, cl
@@s1:   mov     dh, ah
        mov     cl, ah
        mov     ch, 1
        inc     di
        jmp     @@lp
@@c1:   xor     ch, ch
        inc     di
        jmp     @@lp
@@cov:  mov     al, byte ptr RowB[di]
        mov     ah, al
        xlat
        or      al, al
        jnz     @@ka
        or      ch, ch
        jz      @@ta
        mov     dl, cl
@@ta:  mov     dh, ah
        mov     cl, ah
        mov     ch, 1
        jmp     @@ua
@@ka:  xor     ch, ch
@@ua:
        cmp     byte ptr WRow[di], 0
        jne     @@nx
        or      al, al
        jnz     @@cc
        mov     byte ptr WRow[di], ah
        jmp     @@nx
@@cc:   cmp     ah, 208
        jb      @@cb
        mov     byte ptr WRow[di], dl
        jmp     @@nx
@@cb:   mov     byte ptr WRow[di], dh
@@nx:   inc     di
        cmp     di, si
        jb      @@n1
        jmp     @@done
@@n1:   cmp     byte ptr CvRow[di], 0
        jne     @@cov
        mov     ax, di
        inc     ax
        cmp     ax, si
        jb      @@n2
        jmp     @@lp
@@n2:   cmp     byte ptr CvRow[di + 1], 0
        jne     @@gap
        mov     al, byte ptr RowB[di]           { exit at E = di }
        mov     ah, al
        xlat
        push    ax
        or      al, al
        jnz     @@kb
        or      ch, ch
        jz      @@tb
        mov     dl, cl
@@tb:  mov     dh, ah
        mov     cl, ah
        mov     ch, 1
        jmp     @@ub
@@kb:  xor     ch, ch
@@ub:
        mov     al, byte ptr RowB[di + 1]
        mov     ah, al
        xlat
        or      al, al
        jnz     @@kc
        or      ch, ch
        jz      @@tc
        mov     dl, cl
@@tc:  mov     dh, ah
        mov     cl, ah
        mov     ch, 1
        jmp     @@uc
@@kc:  xor     ch, ch
@@uc:
        pop     bp                              { low byte: code flag of E }
        or      ax, bp
        test    al, 1
        jz      @@x2
        mov     byte ptr WRow[di], dl
        mov     byte ptr WRow[di + 1], dh
@@x2:   add     di, 2
        jmp     @@lp
@@gap:  mov     al, byte ptr RowB[di]           { 1-px gap: covered, clear }
        mov     ah, al
        xlat
        or      al, al
        jnz     @@kd
        or      ch, ch
        jz      @@td
        mov     dl, cl
@@td:  mov     dh, ah
        mov     cl, ah
        mov     ch, 1
        jmp     @@ud
@@kd:  xor     ch, ch
@@ud:
        or      al, al
        jz      @@g2
        cmp     ah, 208
        jb      @@gb
        mov     byte ptr WRow[di], dl
        jmp     @@g2
@@gb:   mov     byte ptr WRow[di], dh
@@g2:   inc     di
        jmp     @@cov
@@done: pop     bp
end;
{$ELSE}
PROCEDURE RepairRow(L : Integer);
VAR
  K : Integer;
  V, A, B, PrevV : Byte;
  PrevS, CE : Boolean;

  PROCEDURE Upd(V : Byte);
  BEGIN
    if Cod[V] then PrevS := False
    else
    begin
      if PrevS then A := PrevV;
      B := V;  PrevS := True;  PrevV := V;
    end;
  END;

  FUNCTION Near(V : Byte) : Byte;
  BEGIN
    if not Cod[V] then Near := V
    else if V < 208 then Near := B
    else Near := A;
  END;

BEGIN
  A := RpA;  B := RpB;  PrevV := RpV;  PrevS := RpS <> 0;
  K := RpK;
  while K < L do
  begin
    V := RowB[K];
    Upd(V);
    if CvRow[K] <> 0 then
    begin
      if WRow[K] = 0 then WRow[K] := Near(V);
    end
    else if (K > 0) and (CvRow[K - 1] <> 0) and (K + 1 < L) then
    begin
      if CvRow[K + 1] <> 0 then WRow[K] := Near(V)
      else
      begin
        CE := Cod[V];
        Upd(RowB[K + 1]);
        if CE or Cod[RowB[K + 1]] then
        begin
          WRow[K] := A;  WRow[K + 1] := B;
        end;
        Inc(K);
      end;
    end;
    Inc(K);
  end;
END;
{$ENDIF}

{ --- objects patched into the level (guns, waiting civilians) --- }
FUNCTION PatchObj(Im, X, Y : Integer) : Integer;
{ draws image Im at world (X, Y) into the level with its repair and
  returns the handle; the bytes it changed are saved }
VAR H, R, R0, L, N : Integer;
BEGIN
  H := NObj;  Inc(NObj);
  ObIm[H] := Im;  ObX[H] := X;  ObY[H] := Y;  ObOn[H] := True;
  N := ImW[Im] + 2;
  ObSav[H] := SavTop;
  R0 := X - X MOD BLK;
  L := X + N - R0;
  for R := 0 to ImH[Im] - 1 do
  begin
    GetSeg(Y + R, R0, L, RowB);
    Move(RowB[X - R0], SavPool[SavTop], N);
    Inc(SavTop, N);
    Move(RowB, WRow, L);
    LookBack(0);
    DrawRow(Im, X, Y, R, R0, L);
    RepairRow(L);
    FillChar(CvRow, L, 0);
    PutSeg(Y + R, X, N, WRow, X - R0);
  end;
  PatchObj := H;
END;

PROCEDURE AddDirty(X0, Y0, X1, Y1 : Integer);
BEGIN
  if NDirty < MAX_DIRTY then
  begin
    DX0[NDirty] := X0;  DY0[NDirty] := Y0;
    DX1[NDirty] := X1;  DY1[NDirty] := Y1;
    Inc(NDirty);
  end;
END;

PROCEDURE UnpatchObj(H : Integer);
{ puts the saved bytes back and marks the area for this frame }
VAR R, N, P : Integer;
BEGIN
  if not ObOn[H] then Exit;
  ObOn[H] := False;
  N := ImW[ObIm[H]] + 2;
  P := ObSav[H];
  for R := 0 to ImH[ObIm[H]] - 1 do
  begin
    Move(SavPool[P], WRow, N);
    PutSeg(ObY[H] + R, ObX[H], N, WRow, 0);
    Inc(P, N);
  end;
  AddDirty(ObX[H] - 1, ObY[H], ObX[H] + N - 1, ObY[H] + ImH[ObIm[H]] - 1);
  LandChanged := True;
END;

{ --- the frame compositor --- }
PROCEDURE BuildRects;
{ one rectangle per changed sprite (old and new box, one column to
  the left, 2 columns of repair margin to the right), plus the dirty areas; overlapping ones merged;
  clipped to the loaded columns [S, LoR] }
VAR
  I, J, X0, Y0, X1, Y1, T : Integer;
  Merged : Boolean;

  PROCEDURE Add(A0, B0, A1, B1 : Integer);
  BEGIN
    if A0 < S then A0 := S;
    if A1 > LoR then A1 := LoR;
    if B0 < 0 then B0 := 0;
    if B1 > ROWS - 1 then B1 := ROWS - 1;
    if (A0 > A1) or (B0 > B1) or (NRect >= MAX_RECT) then Exit;
    RX0[NRect] := A0;  RY0[NRect] := B0;  RX1[NRect] := A1;  RY1[NRect] := B1;
    Inc(NRect);
  END;

BEGIN
  NRect := 0;
  for I := 0 to MAX_SPR - 1 do
    if (SpI[I] >= 0) or (OI[I] >= 0) then
      if (SpI[I] <> OI[I]) or (SpX[I] <> OX[I]) or (SpY[I] <> OY[I]) or Force[I] then
      begin
        X0 := 32000;  Y0 := 32000;  X1 := -32000;  Y1 := -32000;
        if SpI[I] >= 0 then
        begin
          X0 := SpX[I];  Y0 := SpY[I];
          X1 := SpX[I] + ImW[SpI[I]] - 1;  Y1 := SpY[I] + ImH[SpI[I]] - 1;
        end;
        if OI[I] >= 0 then
        begin
          if OX[I] < X0 then X0 := OX[I];
          if OY[I] < Y0 then Y0 := OY[I];
          T := OX[I] + ImW[OI[I]] - 1;  if T > X1 then X1 := T;
          T := OY[I] + ImH[OI[I]] - 1;  if T > Y1 then Y1 := T;
        end;
        { one column to the left: a 1-px gap before a sprite is filled
          instead of carrying a repair pair }
        Add(X0 - 1, Y0, X1 + 2, Y1);
      end;
  for I := 0 to NDirty - 1 do Add(DX0[I], DY0[I], DX1[I], DY1[I]);
  NDirty := 0;
  repeat
    Merged := False;
    I := 0;
    while I < NRect do
    begin
      J := I + 1;
      while J < NRect do
      begin
        if (RX0[I] <= RX1[J]) and (RX0[J] <= RX1[I]) and
           (RY0[I] <= RY1[J]) and (RY0[J] <= RY1[I]) then
        begin
          if RX0[J] < RX0[I] then RX0[I] := RX0[J];
          if RY0[J] < RY0[I] then RY0[I] := RY0[J];
          if RX1[J] > RX1[I] then RX1[I] := RX1[J];
          if RY1[J] > RY1[I] then RY1[I] := RY1[J];
          Dec(NRect);
          RX0[J] := RX0[NRect];  RY0[J] := RY0[NRect];
          RX1[J] := RX1[NRect];  RY1[J] := RY1[NRect];
          Merged := True;
        end
        else Inc(J);
      end;
      Inc(I);
    end;
  until not Merged;
  { the compose buffer holds 384 bytes: split wide rectangles }
  I := 0;
  while I < NRect do
  begin
    if (RX1[I] - RX0[I] + 1 > 256) and (NRect < MAX_RECT) then
    begin
      RX0[NRect] := RX0[I] + 256;  RX1[NRect] := RX1[I];
      RY0[NRect] := RY0[I];  RY1[NRect] := RY1[I];
      RX1[I] := RX0[I] + 255;
      Inc(NRect);
    end;
    Inc(I);
  end;
END;

PROCEDURE ComposeRects;
{ every rectangle row: level bytes, all sprites touching it, repair;
  the result goes to the pool for BlitRects }
VAR
  N, Y, I, J, R0, L, UW, Off, P, SY, NS, Last, T, K, XK, L1 : Integer;
  SL : ARRAY[0..MAX_SPR - 1] OF Integer;
  Any : Boolean;
BEGIN
  P := 0;
  N := 0;
  while N < NRect do
  begin
    UW := RX1[N] - RX0[N] + 1;
    if P + UW * (RY1[N] - RY0[N] + 1) > POOL_SZ then
    begin
      NRect := N;                       { out of pool: drop the rest }
      Exit;
    end;
    RPo[N] := P;
    { the buffer starts at the block start (chip state) and ends where
      the last sprite drawn into it has its repair margin and the
      column after; sprites up to one column past the rectangle are
      drawn because they change how a gap at its edge is filled }
    R0 := RX0[N] - RX0[N] MOD BLK;
    Last := RX1[N] + 1;
    NS := 0;
    for I := 0 to MAX_SPR - 1 do
    begin
      J := SpI[I];
      if J >= 0 then
        if (SpX[I] <= RX1[N] + 1) and (SpX[I] + ImW[J] > R0) and
           (SpY[I] <= RY1[N]) and (SpY[I] + ImH[J] > RY0[N]) then
        begin
          SL[NS] := I;  Inc(NS);
          T := SpX[I] + ImW[J] + 1;
          if T > Last then Last := T;
        end;
    end;
    if Last > LW - 1 then Last := LW - 1;
    L := Last - R0 + 1;
    Off := RX0[N] - R0;
    K := R0 DIV CEG_SCR_W;  XK := R0 MOD CEG_SCR_W;
    L1 := CEG_SCR_W - XK;
    if L1 > L then L1 := L;
    for Y := RY0[N] to RY1[N] do
    begin
      Move(Land[K]^[Y][XK], RowB, L1);
      if L1 < L then Move(Land[K + 1]^[Y][0], RowB[L1], L - L1);
      Any := False;
      for J := 0 to NS - 1 do
      begin
        I := SL[J];
        SY := Y - SpY[I];
        if (SY >= 0) and (SY < ImH[SpI[I]]) then Any := True;
      end;
      if Any then
      begin
        Move(RowB, WRow, L);
        MinK := 32767;  MaxK := -1;
        for J := 0 to NS - 1 do
        begin
          I := SL[J];
          SY := Y - SpY[I];
          if (SY >= 0) and (SY < ImH[SpI[I]]) then
            DrawRow(SpI[I], SpX[I], SpY[I], SY, R0, L);
        end;
        if MaxK >= 0 then
        begin
          { nothing changes left of the first covered pixel or more
            than two columns right of the last one }
          LookBack(MinK);
          T := MaxK + 3;
          if T > L then T := L;
          RepairRow(T);
          FillChar(CvRow[MinK], MaxK - MinK + 1, 0);
        end;
      end
      else
        Move(RowB, WRow, L);
      if NeedFix[Y] then
      begin
        if (S >= R0) and (S < R0 + L) then WRow[S - R0] := FixA[Y];
        if (S + 1 >= R0) and (S + 1 < R0 + L) then WRow[S + 1 - R0] := FixB[Y];
      end;
      Move(WRow[Off], Pool[P], UW);
      Inc(P, UW);
    end;
    Inc(N);
  end;
END;

PROCEDURE EndFrame;
VAR I : Integer;
BEGIN
  for I := 0 to MAX_SPR - 1 do
  begin
    OI[I] := SpI[I];  OX[I] := SpX[I];  OY[I] := SpY[I];
    Force[I] := False;
  end;
END;

{$IFDEF HARDWARE}
PROCEDURE BlitRects;
VAR
  N, R, P, I0, UW, Q, Cnt, Src : Integer;
  Off : Word;
BEGIN
  for N := 0 to NRect - 1 do
  begin
    UW := RX1[N] - RX0[N] + 1;
    Q := RPo[N];
    for R := RY0[N] to RY1[N] do
    begin
      for P := 0 to 3 do
      begin
        I0 := (P - (RX0[N] AND 3)) AND 3;
        if I0 < UW then
        begin
          PortW[$3C4] := (1 SHL P) SHL 8 + $02;
          Off := SCR_BASE + Word((RX0[N] + I0) SHR 2) + Word(R) * BPR;
          Cnt := (UW - I0 + 3) SHR 2;
          Src := Q + I0;
          asm
                mov     si, OFFSET Pool
                add     si, Src
                mov     ax, $A000
                mov     es, ax
                mov     di, Off
                mov     cx, Cnt
        @@1:    mov     al, [si]
                mov     es:[di], al
                inc     di
                add     si, 4
                loop    @@1
          end;
        end;
      end;
      Inc(Q, UW);
    end;
  end;
END;
{$ELSE}
PROCEDURE BlitRects;
VAR N, R, I, UW, Q : Integer;
BEGIN
  for N := 0 to NRect - 1 do
  begin
    UW := RX1[N] - RX0[N] + 1;
    Q := RPo[N];
    for R := RY0[N] to RY1[N] do
    begin
      for I := 0 to UW - 1 do VramM[R, (RX0[N] + I) AND 511] := Pool[Q + I];
      Inc(Q, UW);
    end;
  end;
END;
{$ENDIF}

PROCEDURE ModelRow(Y : Integer; VAR Row : TCegRow);
{ preview: what VRAM shows in the visible window }
VAR X : Integer;
BEGIN
  {$IFDEF FRONTLINUX}
  for X := 0 to CEG_SCR_W - 1 do Row[X] := VramM[Y, (S + X) AND 511];
  {$ENDIF}
END;

{ ===============================================================
  Keyboard (INT 9 key state)
  =============================================================== }
CONST
  SC_ESC = $01;  SC_W = $11;  SC_A = $1E;  SC_S = $1F;  SC_D = $20;
  SC_F = $21;  SC_R = $13;  SC_T = $14;  SC_SPACE = $39;
  SC_M = $32;  SC_B = $30;  SC_P = $19;  SC_TAB = $0F;
  SC_G = $22;
  PIT_DIV = 1704;                    { 1193182 / 1704 = 700.2 Hz }
  SC_UP = $48;  SC_LEFT = $4B;  SC_RIGHT = $4D;  SC_DOWN = $50;

VAR
  KeyDown, Pressed : ARRAY[0..127] OF Boolean;   { Pressed: latched new press }
  IdleT   : Integer;
  {$IFDEF HARDWARE}
  OldInt9, OldExit, OldInt8, OldExitT : Pointer;
  FlipT   : LongInt;                     { timer at the last picture }
  BiosAcc : Word;
  {$ELSE}
  Hold    : ARRAY[0..127] OF Integer;
  {$ENDIF}

{$I HELISND.INC}

{$IFDEF HARDWARE}
{$F+}
PROCEDURE KbdInt; INTERRUPT;
VAR B : Byte;
BEGIN
  B := Port[$60];
  if (B AND $80) = 0 then
  begin
    if not KeyDown[B] then Pressed[B] := True;    { ignore typematic repeats }
    KeyDown[B] := True;
  end
  else
    KeyDown[B AND $7F] := False;
  Port[$20] := $20;
END;

PROCEDURE KbdExit;
BEGIN
  SetIntVec($09, OldInt9);
  ExitProc := OldExit;
END;

{ 700 Hz timer: the game runs one logic step per 10 ticks (one
  70 Hz frame), whatever the frame rate; the BIOS clock still gets
  its 18.2 Hz from the accumulator }
PROCEDURE TimerInt; INTERRUPT;
VAR Old : Word;
BEGIN
  Inc(TimerT);
  MusicTick;
  Old := BiosAcc;
  Inc(BiosAcc, PIT_DIV);
  if BiosAcc < Old then
  begin
    asm
        pushf
        call    dword ptr OldInt8
    end;
  end
  else
    Port[$20] := $20;
END;

PROCEDURE TimerExit;
BEGIN
  MusOn := False;
  if HasOpl then OplSilence;
  asm cli end;
  Port[$43] := $36;  Port[$40] := 0;  Port[$40] := 0;
  SetIntVec($08, OldInt8);
  asm sti end;
  ExitProc := OldExitT;
END;
{$F-}

PROCEDURE TimerInstall;
BEGIN
  TimerT := 0;  BiosAcc := 0;  FlipT := 0;
  GetIntVec($08, OldInt8);
  OldExitT := ExitProc;
  ExitProc := @TimerExit;
  asm cli end;
  SetIntVec($08, @TimerInt);
  Port[$43] := $36;  Port[$40] := Lo(PIT_DIV);  Port[$40] := Hi(PIT_DIV);
  asm sti end;
END;
{$ENDIF}

PROCEDURE KbdInstall;
BEGIN
  FillChar(KeyDown, SizeOf(KeyDown), 0);
  FillChar(Pressed, SizeOf(Pressed), 0);
  {$IFDEF HARDWARE}
  GetIntVec($09, OldInt9);
  OldExit := ExitProc;
  ExitProc := @KbdExit;
  SetIntVec($09, @KbdInt);
  {$ELSE}
  FillChar(Hold, SizeOf(Hold), 0);
  {$ENDIF}
END;

PROCEDURE KbdPoll;
{$IFDEF FRONTLINUX}
VAR
  C : Char;
  K : Integer;
{$ENDIF}
BEGIN
  {$IFDEF FRONTLINUX}
  for K := 0 to 127 do
    if Hold[K] > 0 then Dec(Hold[K]);
  while KeyPressed do
  begin
    C := ReadKey;
    K := 0;
    if C = #0 then
    begin
      C := ReadKey;
      case C of
        'H': K := SC_UP;
        'K': K := SC_LEFT;
        'M': K := SC_RIGHT;
        'P': K := SC_DOWN;
      end;
    end
    else
      case UpCase(C) of
        #27: K := SC_ESC;
        'W': K := SC_W;
        'A': K := SC_A;
        'S': K := SC_S;
        'D': K := SC_D;
        'F': K := SC_F;
        'R': K := SC_R;
        'T': K := SC_T;
        'G': K := SC_G;
        ' ': K := SC_SPACE;
        'M': K := SC_M;
        'B': K := SC_B;
        'P': K := SC_P;
      end;
    if K <> 0 then
    begin
      if Hold[K] = 0 then
      begin
        Hold[K] := 2;
        Pressed[K] := True;
      end
      else Hold[K] := 12;
    end;
  end;
  for K := 0 to 127 do KeyDown[K] := Hold[K] > 0;
  {$ENDIF}
END;

FUNCTION Hit(K : Integer) : Boolean;
BEGIN
  { reads and clears the latch, so a press made while a frame was
    being drawn is never lost }
  Hit := Pressed[K];
  Pressed[K] := False;
END;

{ ===============================================================
  Status (split screen)
  =============================================================== }

FUNCTION Num(V : LongInt; W : Integer) : STRING;
{ V with leading zeros to W digits }
VAR T : STRING;
BEGIN
  Str(V, T);
  while Length(T) < W do T := '0' + T;
  Num := T;
END;

FUNCTION Pad(T : STRING; W : Integer) : STRING;
BEGIN
  while Length(T) < W do T := T + ' ';
  Pad := T;
END;

PROCEDURE ShowStatus;
{ the two 40-column lines under the playfield; heli-rescue's HUD }
VAR L1, L2, T : STRING;
  I : Integer;
BEGIN
  StatusDirty := False;
  if State = GS_TITLE then
  begin
    if NHisc > 0 then T := Num(Hisc[0].Score, 6) else T := '000000';
    L1 := 'HELI RESCUE  CEG edition      HI ' + T;
    L2 := 'Space  Tab scores  T theme  G ' + Pad(GAM_NAME[CegGamMode], 5) + 'Esc';
  end
  else if State = GS_PLAY then
  begin
    { hearts (character 3 of the PC font) }
    L1 := '';
    for I := 1 to HELI_HP do
      if I <= HP then L1 := L1 + #3 else L1 := L1 + ' ';
    Str(Bombs, T);  L1 := L1 + '  B' + T;
    Str(Aboard, T);  L1 := L1 + '  C' + T;
    Str(NCivs, T);  L1 := L1 + '/' + T;
    Str(FirePower, T);  L1 := L1 + '  F' + T;
    L1 := Pad(L1, 24) + Num(Score, 6);
    if Rank > 1 then
    begin
      Str(Rank, T);  L1 := L1 + '  R' + T;
    end;
    L2 := Pad(Msg, 31) + FpsStr + 'fps';
  end
  else
  begin
    Str(Rank, T);
    L1 := 'SCORE ' + Num(Score, 6) + '  RANK ' + T;
    L2 := Pad('', 31) + FpsStr + 'fps';
  end;
  Status(L1, L2);
END;

{ ===============================================================
  Frame
  =============================================================== }
PROCEDURE WaitDisplay;
BEGIN
  {$IFDEF HARDWARE}
  while (Port[$03DA] AND 8) <> 0 do ;
  {$ENDIF}
END;

PROCEDURE WaitRetrace;
BEGIN
  {$IFDEF HARDWARE}
  while (Port[$03DA] AND 8) = 0 do ;
  {$ELSE}
  Delay(14);
  {$ENDIF}
END;

FUNCTION GroundUnder(X : Integer) : Integer;
{ highest ground under the skids }
VAR J, G, M : Integer;
BEGIN
  M := 999;
  J := X - 8;
  while J <= X + 8 do
  begin
    if (J >= 0) and (J < LW) then
    begin
      G := GroundY[J];
      if G < M then M := G;
    end;
    Inc(J, 4);
  end;
  GroundUnder := M;
END;

PROCEDURE MoveHeli;
VAR VX, VY, G : Integer;
BEGIN
  Inc(Tick);
  Rotor := (Tick SHR 1) AND 1;
  VX := 0;  VY := 0;
  if KeyDown[SC_LEFT] or KeyDown[SC_A] then VX := -2;
  if KeyDown[SC_RIGHT] or KeyDown[SC_D] then VX := 2;
  if KeyDown[SC_UP] or KeyDown[SC_W] then VY := -2;
  if KeyDown[SC_DOWN] or KeyDown[SC_S] then VY := 2;
  if (VX <> 0) or (VY <> 0) then
  begin
    DoAuto := False;
    IdleT := 0;
  end
  else if not DoAuto and TestMode then
  begin
    Inc(IdleT);
    if IdleT > 350 then DoAuto := True;
  end;
  if DoAuto then
  begin
    { keep the helicopter at about screen x 140, cruising height }
    VX := S + 140 + Round(40.0 * Sin(Tick * 0.011)) - HXw;
    VY := 50 + Round(25.0 * Sin(Tick * 0.017)) - HY;
    if VX > 2 then VX := 2;
    if VX < -2 then VX := -2;
    if VY > 2 then VY := 2;
    if VY < -2 then VY := -2;
  end;
  if KeyDown[SC_SPACE] or DoAuto then WantShoot := True;
  if Hit(SC_M) or Hit(SC_B) or (DoAuto and (Tick MOD 30 = 0)) then WantBomb := True;
  HXw := HXw + VX;
  HY := HY + VY;
  if HXw < HW_ DIV 2 + 1 then HXw := HW_ DIV 2 + 1;
  if HXw > LW - HW_ DIV 2 - 3 then HXw := LW - HW_ DIV 2 - 3;
  if HY < CEIL_Y then HY := CEIL_Y;
  G := GroundUnder(HXw);
  if HY + HH_ >= G then
  begin
    HY := G - HH_;
    Grounded := True;
  end
  else
    Grounded := False;
  if VX > 0 then Face := 0
  else if VX < 0 then Face := 1
  else if AutoSpeed >= 0 then Face := 0
  else Face := 1;
END;

PROCEDURE Camera;
{ heli-rescue's _update_camera, scaled }
VAR Sp, Hs : Integer;
BEGIN
  Sp := AutoSpeed;
  if (Sp > 0) and Grounded then Sp := 0;
  S := S + Sp;
  Hs := HXw - S;
  if (Hs < BACKTRACK_ZONE) and (AutoSpeed > 0) then S := S - 1;
  if (Hs > CEG_SCR_W - BACKTRACK_ZONE) and (AutoSpeed < 0) then
    S := S + (Hs - (CEG_SCR_W - BACKTRACK_ZONE)) DIV 2;
  if S < 0 then S := 0;
  if S > MAX_S then S := MAX_S;
  Hs := HXw - S;
  if Hs < HW_ DIV 2 + 2 then S := HXw - HW_ DIV 2 - 2
  else if Hs > CEG_SCR_W - HW_ DIV 2 - 4 then S := HXw - (CEG_SCR_W - HW_ DIV 2 - 4);
  if S < 0 then S := 0;
  if S > MAX_S then S := MAX_S;
END;

{ ===============================================================
  Objects and projectiles (phase 2: enough game to load the
  compositor; damage, score and game states follow in phase 3)
  =============================================================== }
{$IFDEF FPC} {$PUSH} {$Q-} {$R-} {$ENDIF}
FUNCTION Rnd(N : Integer) : Integer;
BEGIN
  RndS := RndS * 1103515245 + 12345;     { wraps, as in TP }
  Rnd := Integer((RndS SHR 16) AND $7FFF) MOD N;
END;
{$IFDEF FPC} {$POP} {$ENDIF}

FUNCTION GroundAt(X : Integer) : Integer;
BEGIN
  if X < 0 then X := 0;
  if X > LW - 1 then X := LW - 1;
  GroundAt := GroundY[X];
END;

FUNCTION FreeSpot(X, W : Integer) : Boolean;
VAR I : Integer;
BEGIN
  FreeSpot := True;
  for I := 0 to NObj - 1 do
    if (X < ObX[I] + ImW[ObIm[I]] + 2 + 6) and (ObX[I] < X + W + 2 + 6) then
      FreeSpot := False;
END;

PROCEDURE PlaceObjects;
{ heli-rescue: guns and civilians at random between x 600 and 3700
  (here 240 .. 1480), on the ground; boxes kept apart so that their
  patches never touch }
VAR I, X, T : Integer;
BEGIN
  NObj := 0;  SavTop := 0;
  I := 0;
  while I < NGuns do
  begin
    T := 0;
    repeat
      X := 240 + Rnd(1240);  Inc(T);
    until FreeSpot(X, ImW[IM_GUN]) or (T > 200);
    if T > 200 then NGuns := I;          { no room left: fewer guns }
  if I < NGuns then
  begin
    GunX[I] := X;
    GunY[I] := GroundAt(X + 6) - ImH[IM_GUN] + 1;
    GunHP[I] := 3;  GunCD[I] := Rnd(50);
    GunObj[I] := PatchObj(IM_GUN, GunX[I], GunY[I]);
    Inc(I);
  end;
  end;
  I := 0;
  while I < NCivs do
  begin
    T := 0;
    repeat
      X := 240 + Rnd(1240);  Inc(T);
    until FreeSpot(X, ImW[IM_CIV]) or (T > 200);
    if T > 200 then NCivs := I;
  if I < NCivs then
  begin
    CivX[I] := X;
    CivY[I] := GroundAt(X + 3) - ImH[IM_CIV] + 1;
    CivSt[I] := 0;
    CivObj[I] := PatchObj(IM_CIV, CivX[I], CivY[I]);
    Inc(I);
  end;
  end;
END;

FUNCTION FreeSlot(A, N : Integer) : Integer;
VAR I, R : Integer;
BEGIN
  R := -1;
  for I := A + N - 1 downto A do
    if SpI[I] < 0 then R := I;
  FreeSlot := R;
END;

PROCEDURE Explode(CX, CY : Integer);
VAR I : Integer;
BEGIN
  I := FreeSlot(SL_EXP, N_EXP);
  if I < 0 then Exit;
  ExT[I] := 0;  ExCX[I] := CX;  ExCY[I] := CY;
  SpI[I] := IM_EXP;
  SpX[I] := CX - EXP_R[0];  SpY[I] := CY - EXP_R[0];
END;

PROCEDURE AddScore(Base : Integer);
{ heli-rescue: points x (1 + 0.5 x (rank - 1)) }
BEGIN
  Score := Score + LongInt(Base) * (Rank + 1) DIV 2;
  StatusDirty := True;
END;

PROCEDURE KillGun(G : Integer);
BEGIN
  GunHP[G] := 0;
  UnpatchObj(GunObj[G]);
  Explode(GunX[G] + 6, GunY[G] + 5);
  Inc(GunsKilled);
  AddScore(200);
  Sfx(SFX_EXPL);
END;

PROCEDURE Damage;
{ one hit point, then 0.5 s without damage (the sprite blinks) }
BEGIN
  if TestMode or NoDamage or Dead or (Invul > 0) then Exit;
  Dec(HP);
  Invul := 35;
  Sfx(SFX_HIT);
  Explode(HXw, HY + HH_ DIV 2);
  StatusDirty := True;
  if HP <= 0 then
  begin
    Dead := True;  DeadT := 0;
    AutoSpeed := 0;
    Explode(HXw - 6, HY + 2);
    Explode(HXw + 6, HY + 8);
  end;
END;

PROCEDURE Shoot;
{ heli-rescue's fan of 1..5 bullets (1 + passengers / 2), 25 degrees,
  down and forward }
VAR N, K, I : Integer;
  A, St, Bs : TFloat;
BEGIN
  N := FirePower;
  if N > 1 then St := 25.0 * Pi / 180.0 / (N - 1) else St := 0.0;
  if Face = 0 then Bs := Pi / 4.0 else Bs := 3.0 * Pi / 4.0;
  for K := 0 to N - 1 do
  begin
    I := FreeSlot(SL_BUL, N_BUL);
    if I >= 0 then
    begin
      if N > 1 then A := Bs - 12.5 * Pi / 180.0 + St * K else A := Bs;
      { 14.14 px/frame at 800 x 600, 60 Hz -> 0.343 / 0.263 here }
      BuVX[I] := Round(14.142 * Cos(A) * 0.343 * 16.0);
      BuVY[I] := Round(14.142 * Sin(A) * 0.263 * 16.0);
      BuX[I] := (HXw - 1) * 16;  BuY[I] := (HY + HH_) * 16;
      SpI[I] := IM_BUL;
      SpX[I] := HXw - 1;  SpY[I] := HY + HH_;
    end;
  end;
END;

PROCEDURE DropBomb;
VAR I : Integer;
BEGIN
  I := FreeSlot(SL_BOMB, N_BOMB);
  if I < 0 then Exit;
  if not TestMode then
  begin
    if Bombs <= 0 then Exit;
    Dec(Bombs);
    StatusDirty := True;
  end;
  Sfx(SFX_BOMB);
  BuX[I] := (HXw - 2) * 16;  BuY[I] := (HY + HH_) * 16;
  BuVX[I] := 0;  BuVY[I] := 28;          { 1.75 px per frame }
  SpI[I] := IM_BOMB;
  SpX[I] := HXw - 2;  SpY[I] := HY + HH_;
END;

PROCEDURE GunFire(G : Integer);
VAR I : Integer;
  DX, DY, D : TFloat;
BEGIN
  I := FreeSlot(SL_EB, N_EB);
  if I < 0 then Exit;
  DX := HXw - (GunX[G] + 6);
  DY := (HY + HH_ DIV 2) - GunY[G];
  D := Sqrt(DX * DX + DY * DY);
  if D < 1.0 then D := 1.0;
  BuVX[I] := Round(DX / D * EbSpeed);
  BuVY[I] := Round(DY / D * EbSpeed);
  BuX[I] := (GunX[G] + 5) * 16;  BuY[I] := (GunY[G] - 2) * 16;
  SpI[I] := IM_EBUL;
  SpX[I] := GunX[G] + 5;  SpY[I] := GunY[G] - 2;
END;

FUNCTION Gone(X, Y, W, H : Integer) : Boolean;
{ out of the loaded columns, off the bottom, or into the ground }
BEGIN
  Gone := (X < S) or (X + W > LoR) or (Y < 0) or (Y + H > ROWS) or
          (Y + H > GroundAt(X + W DIV 2));
END;

PROCEDURE UpdateObjects;
VAR I, G, X, Y, R, D : Integer;
  Hit : Boolean;
BEGIN
  if ShootCD > 0 then Dec(ShootCD);
  if BombCD > 0 then Dec(BombCD);
  if StressFire then FirePower := 5
  else
  begin
    FirePower := 1 + Aboard DIV 2;
    if FirePower > 5 then FirePower := 5;
  end;
  if WantShoot and (ShootCD = 0) then
  begin
    Shoot;  ShootCD := 9;
    Sfx(SFX_SHOOT);
  end;
  if WantBomb and (BombCD = 0) then
  begin
    DropBomb;  BombCD := 23;
  end;
  WantShoot := False;  WantBomb := False;

  { player bullets: hit a gun or vanish }
  for I := SL_BUL to SL_BUL + N_BUL - 1 do
    if SpI[I] >= 0 then
    begin
      Inc(BuX[I], BuVX[I]);  Inc(BuY[I], BuVY[I]);
      X := BuX[I] DIV 16;  Y := BuY[I] DIV 16;
      SpX[I] := X;  SpY[I] := Y;
      Hit := False;
      for G := 0 to NGuns - 1 do
        if (GunHP[G] > 0) and (X + 2 > GunX[G] + 2) and (X < GunX[G] + 10) and
           (Y + 4 > GunY[G]) and (Y < GunY[G] + 10) then
        begin
          Hit := True;
          Dec(GunHP[G]);
          if GunHP[G] = 0 then KillGun(G);
        end;
      if Hit or Gone(X, Y, 2, 4) then SpI[I] := -1;
    end;

  { bombs: explode on the ground, destroy guns within 20 px }
  for I := SL_BOMB to SL_BOMB + N_BOMB - 1 do
    if SpI[I] >= 0 then
    begin
      Inc(BuY[I], BuVY[I]);
      X := BuX[I] DIV 16;  Y := BuY[I] DIV 16;
      SpX[I] := X;  SpY[I] := Y;
      if Y + 6 >= GroundAt(X + 2) then
      begin
        SpI[I] := -1;
        Explode(X + 2, GroundAt(X + 2) - 4);
        Sfx(SFX_EXPL);
        for G := 0 to NGuns - 1 do
          if (GunHP[G] > 0) and (Abs(GunX[G] + 6 - (X + 2)) < 20) then KillGun(G);
      end
      else if Y > ROWS then SpI[I] := -1;
    end;

  { guns fire at the helicopter when it is airborne and in range }
  for G := 0 to NGuns - 1 do
    if GunHP[G] > 0 then
    begin
      if GunCD[G] > 0 then Dec(GunCD[G]);
      if (State = GS_PLAY) and not Dead and
         (GunX[G] >= S - 20) and (Abs(GunX[G] + 6 - HXw) <= GunRange) and
         not Grounded and (GunCD[G] = 0) then
      begin
        GunCD[G] := GunInt;
        GunFire(G);
      end;
    end;

  { enemy bullets }
  for I := SL_EB to SL_EB + N_EB - 1 do
    if SpI[I] >= 0 then
    begin
      Inc(BuX[I], BuVX[I]);  Inc(BuY[I], BuVY[I]);
      X := BuX[I] DIV 16;  Y := BuY[I] DIV 16;
      SpX[I] := X;  SpY[I] := Y;
      if Gone(X, Y, 3, 3) then SpI[I] := -1
      else if not Dead and (State = GS_PLAY) and (Abs(X + 1 - HXw) < 11) and
         (Y + 1 >= HY) and (Y + 1 < HY + HH_) then
      begin
        SpI[I] := -1;
        Damage;
      end;
    end;

  { explosions: 5 frames of 4 ticks }
  for I := SL_EXP to SL_EXP + N_EXP - 1 do
    if SpI[I] >= 0 then
    begin
      Inc(ExT[I]);
      D := ExT[I] DIV 4;
      if D > 4 then SpI[I] := -1
      else
      begin
        R := EXP_R[D];
        SpI[I] := IM_EXP + D;
        SpX[I] := ExCX[I] - R;  SpY[I] := ExCY[I] - R;
      end;
    end;

  { civilians run to the landed helicopter and board it }
  for I := 0 to NCivs - 1 do
  if State = GS_PLAY then
  begin
    G := SL_CIV + I;
    if (CivSt[I] = 0) and Grounded and not Dead and (Abs(CivX[I] + 3 - HXw) < AggroR) then
    begin
      UnpatchObj(CivObj[I]);
      CivSt[I] := 1;
      SpI[G] := IM_CIV;  SpX[G] := CivX[I];  SpY[G] := CivY[I];
    end
    else if CivSt[I] = 1 then
    begin
      if Grounded then
      begin
        D := HXw - (CivX[I] + 3);
        if Abs(D) < 3 then
        begin
          CivSt[I] := 2;  SpI[G] := -1;  Inc(Aboard);
          AddScore(100);
          Sfx(SFX_PICK);
          if (Aboard = NCivs) and not TestMode then
          begin
            { all on board: heli-rescue scrolls back to the base }
            AutoSpeed := SCROLL_RETURN;
            Msg := 'RETURN TO BASE!';  MsgT := -1;
          end;
        end
        else
        begin
          if (Tick AND 3) <> 0 then
            if D > 0 then Inc(CivX[I]) else Dec(CivX[I]);
          CivY[I] := GroundAt(CivX[I] + 3) - ImH[IM_CIV] + 1;
          SpI[G] := IM_CIV + (Tick SHR 3) AND 1;
          SpX[G] := CivX[I];  SpY[G] := CivY[I];
        end;
      end
      else SpI[G] := IM_CIV;
    end;
  end;

  { the helicopter: gone when shot down, blinking after a hit }
  if Invul > 0 then Dec(Invul);
  if Dead then SpI[0] := -1
  else if (Invul > 0) and (((Invul SHR 2) AND 1) = 1) then SpI[0] := -1
  else SpI[0] := IM_HELI + Face * 2 + Rotor;
  SpX[0] := HXw - HW_ DIV 2;  SpY[0] := HY;
  if Dead then Inc(DeadT);
  if MsgT > 0 then
  begin
    Dec(MsgT);
    if MsgT = 0 then
    begin
      Msg := '';  StatusDirty := True;
    end;
  end;
END;

PROCEDURE ForceTouched(A, B : Integer);
{ sprites over columns [A, B], which were just rewritten from the
  level, must be drawn again this frame }
VAR I : Integer;
BEGIN
  if A > B then Exit;
  for I := 0 to MAX_SPR - 1 do
    if (SpI[I] >= 0) and (SpX[I] <= B) and (SpX[I] + ImW[SpI[I]] + 1 >= A) then
      Force[I] := True;
END;

{ ===============================================================
  Text images: screen text drawn through the sprite compositor
  =============================================================== }
FUNCTION GlyphRow(C : Char; R : Integer) : Byte;
BEGIN
  if (Ord(C) < 32) or (Ord(C) > 126) then GlyphRow := 0
  else GlyphRow := F8[(Ord(C) - 32) * 8 + R];
END;

PROCEDURE SetText(Slot, Y : Integer; T : STRING; Col : Byte; Sc : Integer);
{ text line Slot, centred, at playfield row Y, letters Sc times the
  8x8 font, with a dark outline.  It appears with RevealText, one line
  per picture, so that one picture never has to compose much. }
VAR W, H, X, R, B, Im, P, DX, DY : Integer;
  Bits : Byte;
BEGIN
  Im := IM_TXT + Slot;
  W := Length(T) * 8 * Sc + 2;  H := 8 * Sc + 2;
  if TxtTop + W * H > TXT_SZ then Exit;
  ImW[Im] := W;  ImH[Im] := H;  ImO[Im] := TxtTop;
  FillChar(TxtPix^[TxtTop], W * H, 0);
  { the letters }
  for R := 0 to 8 * Sc - 1 do
    for X := 0 to Length(T) * 8 - 1 do
    begin
      Bits := GlyphRow(T[X DIV 8 + 1], R DIV Sc);
      if (Bits AND ($80 SHR (X MOD 8))) <> 0 then
        for B := 0 to Sc - 1 do
          TxtPix^[TxtTop + (R + 1) * W + X * Sc + B + 1] := Col;
    end;
  { the outline: every clear pixel next to a letter pixel }
  for R := 0 to H - 1 do
    for X := 0 to W - 1 do
      if TxtPix^[TxtTop + R * W + X] = Col then
        for DY := -1 to 1 do
          for DX := -1 to 1 do
          begin
            P := TxtTop + (R + DY) * W + X + DX;
            if (R + DY >= 0) and (R + DY < H) and (X + DX >= 0) and (X + DX < W) then
              if TxtPix^[P] = 0 then TxtPix^[P] := L_SHAD;
          end;
  Inc(TxtTop, W * H);
  SpX[SL_TXT + Slot] := S + (CEG_SCR_W - W) DIV 2;
  SpY[SL_TXT + Slot] := Y;
  TxWant[Slot] := True;
END;

PROCEDURE RevealText;
{ one waiting text line per picture; the blinking line toggles every
  half second }
VAR I : Integer;
  Done : Boolean;
BEGIN
  Done := False;
  for I := 0 to N_TXT - 1 do
    if TxWant[I] and not Done then
    begin
      SpI[SL_TXT + I] := IM_TXT + I;
      TxWant[I] := False;
      Done := True;
    end;
  if (TxBlink >= 0) and not TxWant[TxBlink] then
    if (Tick MOD 70) < 35 then SpI[SL_TXT + TxBlink] := IM_TXT + TxBlink
    else SpI[SL_TXT + TxBlink] := -1;
END;

PROCEDURE ClearTexts;
VAR I : Integer;
BEGIN
  for I := 0 to N_TXT - 1 do
  begin
    SpI[SL_TXT + I] := -1;  TxWant[I] := False;
  end;
  TxtTop := 0;  TxBlink := -1;
END;

{$IFDEF FRONTLINUX}
PROCEDURE DrawPreview;
VAR
  Y : Integer;
  Row : TCegRow;
BEGIN
  for Y := 0 to ROWS - 1 do
  begin
    ModelRow(Y, Row);
    CegPutRow(Y, Row);
  end;
END;
{$ENDIF}

PROCEDURE Advance(Sync : Boolean);
{ Steps logic steps (one per 70 Hz frame of real time), then one
  picture }
VAR Moved, Early : Boolean;
  A0, K : Integer;
  TNow : LongInt;
BEGIN
  for K := 1 to Steps do
  begin
    if (State <> GS_PLAY) or Dead then
    begin
      { screens and the shot-down helicopter: the camera stands }
      Inc(Tick);
      Rotor := (Tick SHR 1) AND 1;
    end
    else
    begin
      MoveHeli;
      Camera;
    end;
    UpdateObjects;
  end;
  RevealText;
  Moved := S <> OldS;
  A0 := LoR;
  StreamView;
  if LandChanged then
  begin
    TrackOk := False;  LandChanged := False;
    ComputeFix;
  end
  else if Moved then ComputeFix;
  { sprites over columns that were rewritten from the level }
  if Moved then
  begin
    if S > OldS then ForceTouched(A0 + 1, LoR)
    else
    begin
      ForceTouched(S, OldS - 1);
      ForceTouched(OldS, OldS + 1);
    end;
  end;
  BuildRects;
  ComposeRects;
  {$IFDEF HARDWARE}
  { the new pair may go in during the display unless it lands on the
    old frame's left-edge pair (camera 1 px left) }
  Early := Moved and ((S > OldS) or (OldS - S >= 2));
  if Sync then
  begin
    { 35 fps: a new picture only every second retrace.  Wait until
      1.5 frames (15 timer ticks) have passed since the last one; the
      next retrace is then the second one, or the third one if this
      picture took too long. }
    repeat
      asm cli end;
      TNow := TimerT;
      asm sti end;
    until TNow - FlipT >= 15;
    WaitDisplay;
  end;
  SetStart;
  if Early then PutFix;
  if Sync then
  begin
    WaitRetrace;
    { no interrupt from here until the old left-edge pair is back: the
      music writes in the timer interrupt would make these late, and
      late ones show as streaks at the left edge.  About 1 ms at most,
      shorter than one timer tick, so no tick is lost. }
    asm cli end;
    FlipT := TimerT;
  end;
  SetPan;
  if Moved and (OldS > S) then PutOld;
  asm sti end;
  if Moved and not Early then PutFix;
  BlitRects;
  {$ELSE}
  if Moved and (OldS > S) then PutOld;
  if Moved then PutFix;
  BlitRects;
  if Sync then
  begin
    DrawPreview;
    WaitRetrace;
    WaitRetrace;                               { 35 fps }
  end;
  {$ENDIF}
  EndFrame;
  OldS := S;
  OldNeed := NeedFix;
END;

{ ===============================================================
  Game states (heli-rescue: title, playing, victory, game over,
  high scores) and the high-score file
  =============================================================== }
FUNCTION RJ(V : LongInt; W : Integer) : STRING;
VAR T : STRING;
BEGIN
  Str(V, T);
  while Length(T) < W do T := ' ' + T;
  RJ := T;
END;

PROCEDURE LoadHisc;
VAR F : FILE OF THisc;
BEGIN
  NHisc := 0;
  Assign(F, HISC_FILE);
  {$I-} Reset(F); {$I+}
  if IOResult <> 0 then Exit;
  while not Eof(F) and (NHisc < N_HISC) do
  begin
    Read(F, Hisc[NHisc]);
    Inc(NHisc);
  end;
  Close(F);
END;

PROCEDURE AddHisc;
{ heli-rescue records every finished game that makes the top ten }
VAR F : FILE OF THisc;
  I, P : Integer;
  E : THisc;
  Y, M, D, W : Word;
  T : STRING;
BEGIN
  if TestMode then Exit;
  P := NHisc;
  while (P > 0) and (Score > Hisc[P - 1].Score) do Dec(P);
  if P >= N_HISC then Exit;
  E.Score := Score;  E.Rank := Rank;  E.Civ := Aboard;  E.Guns := GunsKilled;
  GetDate(Y, M, D, W);
  E.Date := Num(D, 2) + '.' + Num(M, 2) + '.' + Num(Y MOD 100, 2);
  if NHisc < N_HISC then Inc(NHisc);
  for I := NHisc - 1 downto P + 1 do Hisc[I] := Hisc[I - 1];
  Hisc[P] := E;
  if NoSave then Exit;
  Assign(F, HISC_FILE);
  {$I-} Rewrite(F); {$I+}
  if IOResult <> 0 then Exit;
  for I := 0 to NHisc - 1 do Write(F, Hisc[I]);
  Close(F);
END;

PROCEDURE Refresh;
{ a new screen: the whole window again from the level bytes (about
  0.14 s on the 386, more than 9 pictures), then every sprite redrawn.
  The palette is black meanwhile, so the half-written window is never
  seen; start address and panning change in step with the retrace, as
  in every picture.  Then the colours fade in (StateKeys), in the test
  modes at once. }
VAR I : Integer;
BEGIN
  ClearTexts;
  FadeCur := 0;
  DimPal(0);
  FullLoad;
  {$IFDEF HARDWARE}
  WaitDisplay;
  SetStart;
  WaitRetrace;
  SetPan;
  T0 := Ticks;  F0 := 0;                 { fps of the new screen only }
  {$ENDIF}
  FadeTo := 100;
  if TestMode then FadeCur := 100;
  LoadTheme;
  for I := 0 to MAX_SPR - 1 do
  begin
    OI[I] := -1;  Force[I] := False;
  end;
  NDirty := 0;
  LandChanged := False;
  StatusDirty := True;
END;

PROCEDURE ResetLevel(NewRank : Integer);
{ heli-rescue's new_game: guns and civilians at new places, more of
  them and more dangerous at higher ranks, a random theme }
VAR I, Ho, Mi, Se, Hu : Word;
BEGIN
  for I := NObj downto 1 do UnpatchObj(I - 1);
  NDirty := 0;
  for I := 0 to MAX_SPR - 1 do SpI[I] := -1;
  Rank := NewRank;
  NGuns := 5 + 2 * (Rank - 1);
  if NGuns > MAX_GUNS then NGuns := MAX_GUNS;
  NCivs := 8 + 2 * (Rank - 1);
  if NCivs > MAX_CIVS then NCivs := MAX_CIVS;
  GunInt := 52 - 6 * (Rank - 1);                  { 45 frames at 60 Hz }
  if GunInt < 17 then GunInt := 17;
  GunRange := 120 - 8 * (Rank - 1);               { 300 px x 0.4 }
  if GunRange < 60 then GunRange := 60;
  AggroR := 48 - 4 * (Rank - 1);                  { 120 px x 0.4 }
  if AggroR < 24 then AggroR := 24;
  EbSpeed := 1.4 * 16.0;                          { x16 fixed point }
  if Rank > 1 then
    if Rank + 3 < 10 then EbSpeed := EbSpeed * (Rank + 3) / 4.0
    else EbSpeed := EbSpeed * 10.0 / 4.0;
  MaxBombs := 5 - (Rank - 1);
  if MaxBombs < 1 then MaxBombs := 1;
  if TestMode then
    RndS := 12345
  else
  begin
    GetTime(Ho, Mi, Se, Hu);
    RndS := LongInt(Mi) * 6000 + Se * 100 + Hu;
    Theme := Rnd(N_THEMES);
  end;
  LoadTheme;
  PlaceObjects;
  HP := HELI_HP;  Invul := 0;  Dead := False;  DeadT := 0;
  Bombs := MaxBombs;  Aboard := 0;  Score := 0;  GunsKilled := 0;
  ShootCD := 0;  BombCD := 0;  FirePower := 1;
  WantShoot := False;  WantBomb := False;
  S := 0;
  AutoSpeed := SCROLL_NORMAL;
  Face := 0;
  if TestMode then
  begin
    HXw := 140;  HY := 50;  Grounded := False;
    Msg := '';  MsgT := 0;
  end
  else
  begin
    HXw := HELIPAD_X;  HY := GroundUnder(HXw) - HH_;  Grounded := True;
    Msg := 'Return here with all civilians';  MsgT := 280;
  end;
  Refresh;
END;

PROCEDURE WaitKeysUp;
{ a press made before the screen changed must not count on it }
BEGIN
  FillChar(Pressed, SizeOf(Pressed), False);
  EnterT := Tick;
END;

PROCEDURE TitleTexts;
BEGIN
  SetText(0, 6, 'HELI RESCUE', L_TITLE, 2);
  SetText(1, 28, '~ CEG edition for the 386 ~', L_TW, 1);
  SetText(2, 46, 'W A S D  move helicopter', L_TGRY, 1);
  SetText(3, 57, 'SPACE    shoot bullets   ', L_TGRY, 1);
  SetText(4, 68, 'M        drop bomb       ', L_TGRY, 1);
  SetText(5, 79, 'TAB      high scores     ', L_TGRY, 1);
  SetText(6, 96, 'SPACE TO START', L_TY, 1);
  TxBlink := 6;
END;

PROCEDURE EnterTitle(NewLevel : Boolean);
BEGIN
  State := GS_TITLE;
  TitleIdle := 0;
  if NewLevel then ResetLevel(1)
  else
  begin
    LoadTheme;
    Refresh;
  end;
  TitleTexts;
  if not MusOn or (MusCur <> Tune[1]) then MusicStart(1);
  WaitKeysUp;
END;

PROCEDURE ResultTexts(Won : Boolean);
VAR T, U : STRING;
BEGIN
  FadeTo := 40;                          { the scene dims behind the text }
  if Won then
  begin
    SetText(0, 16, 'MISSION COMPLETE', L_TG, 2);
    SetText(1, 40, 'All civilians rescued!', L_TW, 1);
  end
  else
  begin
    SetText(0, 16, 'GAME OVER', L_TR, 2);
    SetText(1, 40, 'The helicopter was shot down', L_TW, 1);
  end;
  SetText(2, 57, 'Score: ' + RJ(Score, 6) + '        ', L_TGRY, 1);
  Str(Aboard, T);  Str(NCivs, U);
  SetText(3, 68, 'Civilians: ' + Pad(T + '/' + U, 5) + '     ', L_TGRY, 1);
  Str(GunsKilled, T);
  SetText(4, 79, 'Guns destroyed: ' + Pad(T, 5), L_TGRY, 1);
  if Won then
  begin
    Str(Rank + 1, T);
    SetText(5, 96, 'SPACE - continue (rank ' + T + ')', L_TY, 1);
    SetText(6, 107, 'ESC - return to title', L_TGRY, 1);
    TxBlink := 5;
  end
  else
  begin
    SetText(5, 96, 'Press SPACE to continue', L_TY, 1);
    TxBlink := 5;
  end;
END;

PROCEDURE EnterResult(Won : Boolean);
BEGIN
  MusicStop;                             { heli-rescue stops the music }
  if Won then
  begin
    AddScore(500);
    State := GS_WIN;
    Sfx(SFX_WIN);
  end
  else State := GS_OVER;
  AddHisc;
  ResultTexts(Won);
  StatusDirty := True;
  WaitKeysUp;
END;

FUNCTION RowCol(I : Integer) : Byte;
BEGIN
  if I = 0 then RowCol := L_TY else RowCol := L_TGRY;   { the best one in yellow }
END;

PROCEDURE EnterScores;
VAR I : Integer;
BEGIN
  State := GS_SCORES;
  Refresh;
  FadeTo := 35;
  SetText(0, 2, 'HIGH SCORES', L_TY, 2);
  if NHisc = 0 then
    SetText(1, 70, 'No scores yet!', L_TW, 1)
  else
  begin
    SetText(1, 25, ' #   Score  Civ  Guns  Rank  Date    ', L_TW, 1);
    for I := 0 to NHisc - 1 do
      SetText(2 + I, 37 + I * 12,
        RJ(I + 1, 2) + '  ' + RJ(Hisc[I].Score, 6) + '  ' + RJ(Hisc[I].Civ, 3) + '  ' +
        RJ(Hisc[I].Guns, 4) + '  ' + RJ(Hisc[I].Rank, 4) + '  ' + Hisc[I].Date,
        RowCol(I), 1);
  end;
  SetText(12, 162, 'Press SPACE to return', L_TY, 1);
  TxBlink := 12;
  WaitKeysUp;
END;

PROCEDURE Bot;
{ flies for GameCheck: civilians first (land beside each), then back
  to the helipad; with NoDamage off it waits above a gun instead }
VAR I, T, TX, TY, D : Integer;
BEGIN
  KeyDown[SC_LEFT] := False;  KeyDown[SC_RIGHT] := False;
  KeyDown[SC_UP] := False;  KeyDown[SC_DOWN] := False;  KeyDown[SC_SPACE] := False;
  TY := 40;  TX := HXw;
  if not NoDamage then
  begin
    { rank 2: hover in front of the first gun that is left }
    T := -1;
    for I := NGuns - 1 downto 0 do
      if GunHP[I] > 0 then T := I;
    if T >= 0 then TX := GunX[T] - 40;
    TY := 60;
  end
  else if Aboard < NCivs then
  begin
    T := -1;  D := 32767;
    for I := 0 to NCivs - 1 do
    begin
      if CivSt[I] = 1 then D := -1;                { someone is running: stay down }
      if (CivSt[I] = 0) and (Abs(CivX[I] - HXw) < D) then
      begin
        D := Abs(CivX[I] - HXw);  T := I;
      end;
    end;
    if D < 0 then TY := 200
    else if T >= 0 then
    begin
      TX := CivX[T] + 3 + 20;
      if TX > LW - 20 then TX := CivX[T] + 3 - 20;
      if Abs(HXw - TX) <= 2 then TY := 200;          { land }
    end;
  end
  else
  begin
    TX := HELIPAD_X;
    if Abs(HXw - TX) <= 2 then TY := 200;
  end;
  if Grounded and (TY = 200) then Exit;             { wait on the ground }
  if HXw < TX - 1 then KeyDown[SC_RIGHT] := True
  else if HXw > TX + 1 then KeyDown[SC_LEFT] := True;
  if HY < TY - 1 then KeyDown[SC_DOWN] := True
  else if HY > TY + 1 then KeyDown[SC_UP] := True;
  KeyDown[SC_SPACE] := (Tick MOD 20) = 0;
END;

CONST
  DEMO_WAIT = 700;                       { pictures on the title: 20 s }
  DEMO_LEN  = 6300;                      { logic steps: 90 s }

PROCEDURE StartDemo;
{ a game flown by Bot (it cannot be hit), on a new level }
BEGIN
  Demo := True;
  NoDamage := True;
  ResetLevel(1);
  State := GS_PLAY;
  Msg := 'DEMO - press any key';  MsgT := -1;
  SetText(0, 4, 'DEMO', L_TY, 2);
  TxBlink := 0;
  StatusDirty := True;
  WaitKeysUp;
END;

PROCEDURE EndDemo;
BEGIN
  Demo := False;
  NoDamage := False;
  KeyDown[SC_LEFT] := False;  KeyDown[SC_RIGHT] := False;
  KeyDown[SC_UP] := False;  KeyDown[SC_DOWN] := False;  KeyDown[SC_SPACE] := False;
  EnterTitle(True);
END;

PROCEDURE FadeStep;
{ one step of a fade, once per picture }
BEGIN
  if FadeCur < FadeTo then
  begin
    Inc(FadeCur, 10);
    if FadeCur > FadeTo then FadeCur := FadeTo;
    DimPal(FadeCur);
  end
  else if FadeCur > FadeTo then
  begin
    Dec(FadeCur, 10);
    if FadeCur < FadeTo then FadeCur := FadeTo;
    DimPal(FadeCur);
  end;
END;

PROCEDURE StateKeys;
VAR K : Integer;
  AnyKey : Boolean;
BEGIN
  FadeStep;
  AnyKey := False;
  for K := 1 to 127 do
    if Pressed[K] then AnyKey := True;
  { the demo: any key, or its time up, ends it; Bot flies }
  if Demo then
  begin
    if AnyKey or (State <> GS_PLAY) or (Tick - EnterT > DEMO_LEN) then
    begin
      FillChar(Pressed, SizeOf(Pressed), False);
      EndDemo;
    end
    else Bot;
    Exit;
  end;
  if State = GS_TITLE then
  begin
    Inc(TitleIdle);
    if AnyKey then TitleIdle := 0
    else if (TitleIdle > DEMO_WAIT) and not TestMode then
    begin
      StartDemo;
      Exit;
    end;
  end;
  { keys of every state; Space and Esc only count after a short
    pause on a new screen }
  Ready := Tick - EnterT > 35;
  case State of
    GS_TITLE:
      if Ready and Hit(SC_SPACE) then
      begin
        State := GS_PLAY;
        Refresh;
        WaitKeysUp;
      end
      else if Hit(SC_TAB) then EnterScores
      else if Hit(SC_ESC) then Quit := True;
    GS_PLAY:
      if Hit(SC_ESC) then EnterTitle(True);
    GS_WIN:
      if Ready and Hit(SC_SPACE) then
      begin
        ResetLevel(Rank + 1);             { heli-rescue's New Game+ }
        State := GS_PLAY;
        MusicStart(2 - Rank MOD 2);       { tune 2 on even ranks }
        WaitKeysUp;
      end
      else if Ready and Hit(SC_ESC) then EnterTitle(True);
    GS_OVER:
      if Ready and (Hit(SC_SPACE) or Hit(SC_ESC)) then EnterTitle(True);
    GS_SCORES:
      if Ready and (Hit(SC_SPACE) or Hit(SC_ESC)) then EnterTitle(False);
  end;
  if State = GS_PLAY then
  begin
    if Hit(SC_F) then
    begin
      FixOn := not FixOn;
      {$IFDEF HARDWARE}
      if not FixOn then
      begin
        PutColumn(S);
        PutColumn(S + 1);
      end;
      {$ENDIF}
      ComputeFix;
      {$IFDEF HARDWARE}
      PutFix;
      {$ENDIF}
    end;
    if Hit(SC_P) then Paused := not Paused;
  end;
  if Hit(SC_G) then
  begin
    { brightness correction for the card's bright output: off, mild,
      full; only the DAC values change, no pixel }
    CegSetGamma((CegGamMode + 1) MOD 3);
    if State = GS_PLAY then
    begin
      Msg := 'brightness ' + GAM_NAME[CegGamMode];  MsgT := 140;
    end;
    StatusDirty := True;
  end;
  if ((State = GS_PLAY) or (State = GS_TITLE)) and Hit(SC_T) then
  begin
    Theme := (Theme + 1) MOD N_THEMES;
    LoadTheme;
  end;
END;

PROCEDURE CheckEnd;
BEGIN
  { end of a game }
  if Demo then
  begin
    if (Aboard = NCivs) and (AutoSpeed < 0) and Grounded and
       (Abs(HXw - HELIPAD_X) < 24) then EndDemo;
    Exit;
  end;
  if (State = GS_PLAY) and not TestMode then
  begin
    if Dead and (DeadT > 70) then EnterResult(False)
    else if not Dead and (Aboard = NCivs) and (AutoSpeed < 0) and Grounded and
            (Abs(HXw - HELIPAD_X) < 24) then EnterResult(True);
  end;
END;

PROCEDURE TitleColour;
{ heli-rescue cycles the title colour through the hues: one palette
  entry, so nothing is redrawn }
VAR T : TFloat;
BEGIN
  T := Tick * 0.0214;
  CegSetPal8(L_TITLE, Round(128 + 127 * Sin(T)), Round(128 + 127 * Sin(T + 2.094)),
             Round(128 + 127 * Sin(T + 4.188)));
END;

{$IFDEF FRONTLINUX}
PROCEDURE LevelPPM;
{ preview arg L: the whole level, all four themes, as HELICEG<n>.PPM }
VAR
  F : FILE;
  T, Y, K, X : Integer;
  R1, G1, B1 : TCegRow;
  Ln : ARRAY[0..3 * LW - 1] OF Byte;
  H : STRING;
BEGIN
  for T := 0 to N_THEMES - 1 do
  begin
    Theme := T;
    LoadTheme;
    Assign(F, 'HELICEG' + Chr(48 + T) + '.PPM');
    Rewrite(F, 1);
    H := 'P6' + #10 + '1600 184' + #10 + '255' + #10;
    BlockWrite(F, H[1], Length(H));
    for Y := 0 to ROWS - 1 do
    begin
      for K := 0 to NCH - 1 do
      begin
        CegSimRow(Land[K]^[Y], R1, G1, B1);
        for X := 0 to CEG_SCR_W - 1 do
        begin
          Ln[3 * (K * CEG_SCR_W + X)] := R1[X];
          Ln[3 * (K * CEG_SCR_W + X) + 1] := G1[X];
          Ln[3 * (K * CEG_SCR_W + X) + 2] := B1[X];
        end;
      end;
      BlockWrite(F, Ln, 3 * LW);
    end;
    Close(F);
  end;
  Theme := 0;
  LoadTheme;
END;
{$ENDIF}

{$IFDEF FRONTLINUX}
PROCEDURE EdgeCheck;
{ preview arg T: walk the camera right over the whole level and back
  left in steps of 1, 2 and 3 px; at every position every visible
  pixel from x = 2 on must show the colour the full scanline shows }
VAR
  Bad, Stp, N : LongInt;
  Row : TCegRow;
  R1, G1, B1, R2, G2, B2 : TCegRow;
  TR, TG, TB : ARRAY[0..NCH - 1, 0..CEG_SCR_W - 1] OF Byte;

  PROCEDURE Check;
  VAR K, C, Y, X : Integer;
  BEGIN
    ComputeFix;
    for Y := 0 to ROWS - 1 do
    begin
      for K := 0 to NCH - 1 do
      begin
        CegSimRow(Land[K]^[Y], R2, G2, B2);
        for X := 0 to CEG_SCR_W - 1 do
        begin
          TR[K, X] := R2[X];  TG[K, X] := G2[X];  TB[K, X] := B2[X];
        end;
      end;
      VisibleRow(Y, Row);
      CegSimRow(Row, R1, G1, B1);
      for X := 2 to CEG_SCR_W - 2 do      { x = 319: the simulator cannot see column 320 }
      begin
        C := S + X;
        if (R1[X] <> TR[C DIV CEG_SCR_W, C MOD CEG_SCR_W]) or
           (G1[X] <> TG[C DIV CEG_SCR_W, C MOD CEG_SCR_W]) or
           (B1[X] <> TB[C DIV CEG_SCR_W, C MOD CEG_SCR_W]) then Inc(Bad);
      end;
    end;
    Inc(N);
  END;

BEGIN
  Bad := 0;  N := 0;
  for Stp := 1 to 3 do
  begin
    S := 0;  TrackOk := False;
    while S + Stp <= MAX_S do
    begin
      S := S + Stp;
      if S MOD 7 = 0 then Check else ComputeFix;
    end;
    while S - Stp >= 0 do
    begin
      S := S - Stp;
      if S MOD 7 = 0 then Check else ComputeFix;
    end;
  end;
  WriteLn('HELICEG edge check: ', N, ' positions, wrong pixels at x = 2..318: ', Bad);
END;
{$ENDIF}

{$IFDEF FRONTLINUX}
FUNCTION CompareFull(N : Integer; VAR First : Boolean) : LongInt;
{ the incrementally built VRAM model against a composition of the
  whole visible window from scratch: the number of wrong pixels }
VAR Y, X, I, R0, L, SY : Integer;
  Bad : LongInt;
BEGIN
  Bad := 0;
  R0 := S - S MOD BLK;
  L := S + 340;
  if L > LW then L := LW;
  L := L - R0;
  for Y := 0 to ROWS - 1 do
  begin
    GetSeg(Y, R0, L, RowB);
    Move(RowB, WRow, L);
    for I := 0 to MAX_SPR - 1 do
      if SpI[I] >= 0 then
      begin
        SY := Y - SpY[I];
        if (SY >= 0) and (SY < ImH[SpI[I]]) then
          DrawRow(SpI[I], SpX[I], SpY[I], SY, R0, L);
      end;
    LookBack(0);
    RepairRow(L);
    FillChar(CvRow, SizeOf(CvRow), 0);
    if NeedFix[Y] then
    begin
      WRow[S - R0] := FixA[Y];  WRow[S + 1 - R0] := FixB[Y];
    end;
    for X := 0 to CEG_SCR_W - 2 do
      if WRow[S - R0 + X] <> VramM[Y, (S + X) AND 511] then
      begin
        Inc(Bad);
        if First then
        begin
          WriteLn('first mismatch: frame ', N, ' state ', State, ' S=', S, ' y=', Y, ' x=', X,
                  ' want ', WRow[S - R0 + X], ' have ', VramM[Y, (S + X) AND 511]);
          First := False;
        end;
      end;
  end;
  CompareFull := Bad;
END;

PROCEDURE CompCheck;
{ preview arg C: 2400 frames (forward, landing, forward, return);
  every frame the incrementally built VRAM model is compared with a
  composition of the whole visible window from scratch }
VAR
  N, Y, X, I, R0, L, SY : Integer;
  Bad, BadF : LongInt;
  First : Boolean;
BEGIN
  StressFire := True;
  Bad := 0;  BadF := 0;  First := True;
  for N := 1 to 2400 do
  begin
    if (N = 601) or (N = 751) then
      for I := NCivs - 1 downto 0 do                 { land next to a civilian }
        if (CivSt[I] = 0) and (CivX[I] > S + 20) and (CivX[I] < LW - 60) then
          HXw := CivX[I] + 30;
    if (N > 600) and (N <= 900) then
    begin
      DoAuto := False;  IdleT := 0;
      KeyDown[SC_DOWN] := (N MOD 150) < 120;
      KeyDown[SC_SPACE] := (N MOD 150) >= 120;
    end
    else
    begin
      KeyDown[SC_DOWN] := False;  KeyDown[SC_SPACE] := False;
      if N = 901 then DoAuto := True;
    end;
    if N = 1601 then AutoSpeed := SCROLL_RETURN;
    { from frame 1200 on, 1 to 3 logic steps per picture, as when the
      386 falls behind the retrace }
    if N > 1200 then Steps := 1 + (N DIV 7) MOD 3 else Steps := 1;
    Advance(False);
    Bad := Bad + CompareFull(N, First);
    if Bad > 0 then Inc(BadF);
  end;
  Steps := 1;
  WriteLn('HELICEG compositor check: 2400 frames, wrong pixels ', Bad,
          ', aboard ', Aboard, ', guns left ', GunHP[0] > 0, GunHP[1] > 0,
          GunHP[2] > 0, GunHP[3] > 0, GunHP[4] > 0);
END;
{$ENDIF}


{$IFDEF FRONTLINUX}
PROCEDURE ShotPPM(Name : STRING);
{ the visible playfield as the chip shows it, for checking screens }
VAR
  F : FILE;
  Y, X : Integer;
  Row, R1, G1, B1 : TCegRow;
  Ln : ARRAY[0..3 * CEG_SCR_W - 1] OF Byte;
  H : STRING;
BEGIN
  Assign(F, Name);
  Rewrite(F, 1);
  H := 'P6' + #10 + '320 184' + #10 + '255' + #10;
  BlockWrite(F, H[1], Length(H));
  for Y := 0 to ROWS - 1 do
  begin
    ModelRow(Y, Row);
    CegSimRow(Row, R1, G1, B1);
    for X := 0 to CEG_SCR_W - 1 do
    begin
      Ln[3 * X] := R1[X];  Ln[3 * X + 1] := G1[X];  Ln[3 * X + 2] := B1[X];
    end;
    BlockWrite(F, Ln, 3 * CEG_SCR_W);
  end;
  Close(F);
END;

{$ENDIF}

PROCEDURE GameCheck(VAR GF : Text);
{ arg G: a scripted session through every state: title, high
  scores, title, a won game (rank 1, no damage), New Game+ (rank 2)
  until shot down, game over, title.  In the preview every picture is
  compared with a full composition; on DOS (report in HELICEG.GCK) it
  runs the real screens and writes the high-score file. }
VAR N, Ph : Integer;
  Bad, BadF : LongInt;
  First : Boolean;
  PhN : LongInt;
  {$IFDEF HARDWARE}
  TL, TLast : LongInt;
  TPic : ARRAY[1..120] OF Integer;
  K : Integer;
  {$ENDIF}
BEGIN
  {$IFDEF HARDWARE}
  TLast := 0;
  {$ENDIF}
  {$IFDEF FRONTLINUX}
  NoSave := True;
  {$ENDIF}
  NoDamage := True;
  Bad := 0;  BadF := 0;  First := True;
  Ph := 0;  PhN := 0;
  N := 0;
  Steps := 2;
  repeat
    Inc(N);  Inc(PhN);
    FillChar(Pressed, SizeOf(Pressed), False);
    case Ph of
      0: begin
           { key G three times: every brightness, back to the start }
           if (PhN = 20) or (PhN = 30) or (PhN = 40) then Pressed[SC_G] := True;
           if (PhN = 21) or (PhN = 31) or (PhN = 41) then
             WriteLn(GF, 'brightness ', GAM_NAME[CegGamMode], ': 42 -> ', CegGam[42],
                     ', 100 -> ', CegGam[100], ', 255 -> ', CegGam[255]);
           if PhN = 80 then begin Pressed[SC_TAB] := True; Ph := 1; PhN := 0; end;
         end;
      1: if PhN = 120 then begin Pressed[SC_SPACE] := True; Ph := 2; PhN := 0; end;
      2: if PhN = 60 then begin Pressed[SC_SPACE] := True; Ph := 3; PhN := 0; end;
      3: begin
           Bot;
           if State = GS_WIN then
           begin
             WriteLn(GF, 'won at picture ', N, ', score ', Score, ', aboard ', Aboard, '/', NCivs,
                     ', guns ', GunsKilled, ', bombs ', Bombs);
             Ph := 4;  PhN := 0;
           end;
         end;
      4: if PhN = 120 then
         begin
           Pressed[SC_SPACE] := True;  NoDamage := False;  Ph := 5;  PhN := 0;
         end;
      5: begin
           Bot;
           if State = GS_OVER then
           begin
             WriteLn(GF, 'shot down at picture ', N, ', rank ', Rank, ', score ', Score);
             Ph := 6;  PhN := 0;
           end;
         end;
      6: if PhN = 120 then begin Pressed[SC_SPACE] := True; Ph := 7; PhN := 0; end;
      7: if PhN = 60 then Ph := 8;
      8: if Demo then
         begin
           WriteLn(GF, 'demo started after ', PhN, ' pictures on the title');
           Ph := 9;  PhN := 0;
         end
         else if PhN > 2000 then Ph := 11;
      9: if PhN = 400 then begin Pressed[SC_SPACE] := True; Ph := 10; PhN := 0; end;
     10: if (State = GS_TITLE) and not Demo then
         begin
           WriteLn(GF, 'demo ended by a key, back on the title');
           Ph := 11;
         end
         else if PhN > 100 then Ph := 11;
    end;
    if (Ph <> 3) and (Ph <> 5) then
    begin
      KeyDown[SC_LEFT] := False;  KeyDown[SC_RIGHT] := False;
      KeyDown[SC_UP] := False;  KeyDown[SC_DOWN] := False;  KeyDown[SC_SPACE] := False;
    end;
    StateKeys;
    if State = GS_TITLE then TitleColour;
    {$IFDEF HARDWARE}
    { on DOS in real time, with the 35 fps cap, and the timer ticks of
      the first pictures after the start of the game logged }
    Advance(True);
    if (Ph = 3) and (PhN <= 120) then
    begin
      { kept in memory: a disk write here would itself stall the game }
      asm cli end;
      TL := TimerT;
      asm sti end;
      TPic[PhN] := TL - TLast;
      TLast := TL;
    end;
    {$ELSE}
    Advance(False);
    {$ENDIF}
    CheckEnd;
    if StatusDirty then ShowStatus;
    {$IFDEF FRONTLINUX}
    Bad := Bad + CompareFull(N, First);
    if PhN = 100 then
      case Ph of
        1: ShotPPM('G_SCORES.PPM');
        4: ShotPPM('G_WIN.PPM');
        6: ShotPPM('G_OVER.PPM');
      end;
    if (Ph = 3) and (PhN = 300) then ShotPPM('G_PLAY.PPM');
    if (Ph = 0) and (PhN = 70) then ShotPPM('G_TITLE.PPM');
    if (Ph = 5) and (PhN = 150) then ShotPPM('G_RANK2.PPM');
    if (Ph = 9) and (PhN = 300) then ShotPPM('G_DEMO.PPM');
    {$ENDIF}
  until (Ph = 11) or (N > 30000);
  {$IFDEF HARDWARE}
  WriteLn(GF, 'timer ticks per picture (20 = 35 fps), pictures 2 to 120 of the game:');
  for K := 2 to 120 do Write(GF, TPic[K], ' ');
  WriteLn(GF);
  {$ENDIF}
  {$IFDEF HARDWARE}
  if LdCached then WriteLn(GF, 'loading screen read from HELICEG.LDS in ', LdDraw / 700.2 : 0 : 2, ' s')
  else WriteLn(GF, 'loading screen encoded in ', LdDraw / 700.2 : 0 : 2, ' s');
  WriteLn(GF, '  of it on disk ', LdIO / 700.2 : 0 : 2, ' s, ', LdPalN, ' colour updates ', LdPalT / 700.2 : 0 : 2, ' s');
  {$ENDIF}
  WriteLn(GF, 'sound: FM chip ', HasOpl, ', tunes ', NTunes, ', music writes ', NMusW,
          ', Sound Blaster ', HasSb, ' (', SbFrom, ' A', SbBase, ' I', SbIrq, ' D', SbDma, '), effects ', NSfx,
          ', end interrupts ', NSbIrq);
  WriteLn(GF, 'HELICEG game check: ', N, ' pictures, phase ', Ph, ', wrong pixels ', Bad,
          ', high scores ', NHisc);
END;

PROCEDURE Verify;
{ arg V: 400 frames forward, 300 frames return mode, autopilot }
VAR
  F : FILE;
  N, Y, X : Integer;
  Row : TCegRow;
BEGIN
  StressFire := True;
  DoAuto := True;
  for N := 1 to 700 do
  begin
    if N = 401 then AutoSpeed := SCROLL_RETURN;
    Advance(False);
  end;
  Assign(F, 'HELICEG.VRM');
  Rewrite(F, 1);
  for Y := 0 to ROWS - 1 do
  begin
    {$IFDEF HARDWARE}
    for X := 0 to CEG_SCR_W - 1 do
    begin
      PortW[$3CE] := ((S + X) AND 3) SHL 8 + $04;
      Row[X] := Mem[$A000 : SCR_BASE + Word((S + X) SHR 2) + Y * BPR];
    end;
    {$ELSE}
    ModelRow(Y, Row);
    {$ENDIF}
    BlockWrite(F, Row, CEG_SCR_W);
  end;
  Close(F);
END;

{$IFDEF HARDWARE}
PROCEDURE Bench;
CONST
  PNAME : ARRAY[1..5] OF STRING[24] = ('stream columns         ', '+ ComputeFix           ',
    '+ PutFix               ', '+ objects + compose    ', '+ blit                 ');
  SNAME : ARRAY[1..4] OF STRING[24] = ('objects                ', '+ rectangles           ',
    '+ compose              ', '+ blit                 ');
VAR
  F : Text;
  N, P : Integer;
  T : LongInt;

  FUNCTION Ms(Nf : Integer) : TFloat;
  BEGIN
    Ms := (Ticks - T) * 54.925 / Nf;
  END;

  PROCEDURE Sync0;
  BEGIN
    T := Ticks;  while Ticks = T do ;
    T := Ticks;
  END;

BEGIN
  Assign(F, 'HELICEG.BEN');
  Rewrite(F);
  WriteLn(F, 'HELICEG p2 bench, no retrace wait, autopilot, full fire (5 bullets)');
  StressFire := True;
  DoAuto := True;
  AutoSpeed := SCROLL_NORMAL;
  Sync0;
  for N := 1 to 400 do Advance(False);
  WriteLn(F, 'forward +1 px, heli      ms/frame: ', Ms(400) : 0 : 2, '  (S = ', S, ')');
  AutoSpeed := SCROLL_RETURN;
  Sync0;
  for N := 1 to 190 do Advance(False);
  WriteLn(F, 'return -2 px, heli       ms/frame: ', Ms(190) : 0 : 2, '  (S = ', S, ')');
  AutoSpeed := 0;
  Sync0;
  for N := 1 to 300 do Advance(False);
  WriteLn(F, 'camera still, heli       ms/frame: ', Ms(300) : 0 : 2);
  Sync0;
  for N := 1 to 10 do FullLoad;
  WriteLn(F, 'full window load         ms      : ', Ms(10) : 0 : 2);
  WriteLn(F, 'return -2 px, cumulative parts (ms/frame):');
  for P := 1 to 5 do
  begin
    S := MAX_S;  FullLoad;  OldS := S;  ComputeFix;  OldNeed := NeedFix;
    Sync0;
    for N := 1 to 190 do
    begin
      S := S - 2;
      StreamView;
      if P >= 2 then ComputeFix;
      if P >= 3 then begin PutOld;  PutFix; end;
      if P >= 4 then
      begin
        UpdateObjects;  BuildRects;  ComposeRects;
      end;
      if P >= 5 then BlitRects;
      if P >= 4 then EndFrame;
      OldS := S;  OldNeed := NeedFix;
    end;
    WriteLn(F, '  ', PNAME[P], Ms(190) : 0 : 2);
  end;
  StressFire := False;
  AutoSpeed := SCROLL_NORMAL;
  S := 0;  HXw := 140;  FullLoad;
  Sync0;
  for N := 1 to 400 do Advance(False);
  WriteLn(F, 'forward, 1 bullet per shot ms/frame: ', Ms(400) : 0 : 2, '  (S = ', S, ')');
  StressFire := True;
  WriteLn(F, 'camera still, full fire, cumulative parts (ms/frame):');
  AutoSpeed := 0;
  for P := 1 to 4 do
  begin
    Sync0;
    for N := 1 to 200 do
    begin
      MoveHeli;  UpdateObjects;
      if P >= 2 then BuildRects;
      if P >= 3 then ComposeRects;
      if P >= 4 then BlitRects;
      if P >= 2 then EndFrame;
    end;
    WriteLn(F, '  ', SNAME[P], Ms(200) : 0 : 2, '  (rects ', NRect, ')');
  end;
  WriteLn(F, 'one frame at 70 Hz: 14.29 ms');
  Close(F);
  AutoSpeed := SCROLL_NORMAL;
END;
{$ENDIF}

{ ===============================================================
  Main
  =============================================================== }
{$IFDEF HARDWARE}
VAR
  Reg : Registers;
{$ENDIF}
BEGIN
  FixOn := True;  Paused := False;  DoBench := False;  DoVerify := False;
  Fresh := False;  DoLevel := False;  DoCheck := False;  DoComp := False;
  DoExitTest := False;  NFrames := 0;  NSteps := 0;  Quit := False;
  DoGame := False;  NoDamage := False;  NoSave := False;
  Quiet := False;  DoMusic := False;
  for I := 1 to ParamCount do
  begin
    Arg := ParamStr(I);
    if UpCase(Arg[1]) = 'B' then DoBench := True;
    if UpCase(Arg[1]) = 'V' then DoVerify := True;
    if UpCase(Arg[1]) = 'N' then FixOn := False;
    if UpCase(Arg[1]) = 'R' then Fresh := True;
    if UpCase(Arg[1]) = 'L' then DoLevel := True;
    if UpCase(Arg[1]) = 'T' then DoCheck := True;
    if UpCase(Arg[1]) = 'C' then DoComp := True;
    if UpCase(Arg[1]) = 'X' then DoExitTest := True;
    if UpCase(Arg[1]) = 'G' then DoGame := True;
    if UpCase(Arg[1]) = 'Q' then Quiet := True;
    if UpCase(Arg[1]) = 'M' then DoMusic := True;
  end;
  {$IFDEF HARDWARE}
  if MaxAvail < LongInt(SizeOf(TBg)) * NCH + 1024 then
  begin
    WriteLn('HELICEG: not enough memory (', LongInt(SizeOf(TBg)) * NCH,
            ' bytes needed, ', MaxAvail, ' free)');
    Halt;
  end;
  {$ENDIF}
  for I := 0 to NCH - 1 do New(Land[I]);
  for I := 0 to 255 do Cod[I] := CegIsCode(I);

{$IFDEF HARDWARE}
  SetVideoMode($13);
  Reg.AX := $1130;  Reg.BX := $0300;
  Intr($10, Reg);
  FontSeg := Reg.ES;  FontOfs := Reg.BP;
  ModeX;
{$ELSE}
  WindowTitle := 'HELICEG  heli-rescue on CEG Mode 15 (phase 4)';
  GraphDriver := VESA;
  GraphMode   := CEG_M_VESA_32BPP;
  InitGraph(GraphDriver, GraphMode, '');
  if GraphResult <> grOk then
  begin
    WriteLn('HELICEG: VESA 320x200 true-colour mode not available');
    Halt;
  end;
{$ENDIF}

  CegRastInit;
  LdCount := False;
  { the brightness chosen last time (key G), before the first colour;
    mild unless chosen otherwise }
  GamF := 1;
  Assign(GamT, GAM_FILE);
  {$I-} Reset(GamT); {$I+}
  if IOResult = 0 then
  begin
    {$I-} ReadLn(GamT, GamF); {$I+}
    if (IOResult <> 0) or (GamF < 0) or (GamF > 2) then GamF := 1;
    Close(GamT);
  end;
  CegSetGamma(GamF);
  SetCegMode(CEG_D + EDP_ON);
  Theme := 0;
  FadeCur := 0;  FadeTo := 100;
  Demo := False;  TitleIdle := 0;
  LoadTheme;
  BuildImages;
  FpsStr := '--';
  Steps := 1;
  AutoSpeed := SCROLL_NORMAL;
  DoAuto := True;  IdleT := 0;  Tick := 0;
  Grounded := False;
  S := 0;
  HXw := 140;  HY := 50;  Face := 0;  Rotor := 0;
  for I := 0 to MAX_SPR - 1 do
  begin
    SpI[I] := -1;  OI[I] := -1;  Force[I] := False;
  end;
  NDirty := 0;  NRect := 0;  LandChanged := False;
  FillChar(CvRow, SizeOf(CvRow), 0);
  StressFire := False;
  NObj := 0;
  New(TxtPix);
  ClearTexts;
  TestMode := DoVerify or DoBench or DoCheck or DoComp or DoLevel or DoExitTest;
  SoundOn := not (TestMode or Quiet);                { G plays with sound on DOS }
  HasOpl := False;  HasSb := False;  MusOn := False;  NTunes := 0;
  {$IFDEF HARDWARE}
  TimerInstall;                          { the sound set-up times with it }
  {$ENDIF}
  if SoundOn then SoundInit;
  DoAuto := TestMode;
  State := GS_PLAY;
  LoadHisc;
  LdStart;
  GetLevel(Fresh);
  LdFinish(not TestMode);
  FadeCur := 0;
  ResetLevel(1);
  if not TestMode then EnterTitle(False);
  ShowStatus;
  KbdInstall;

  {$IFDEF FRONTLINUX}
  if DoCheck then
  begin
    EdgeCheck;
    CloseGraph;
    Halt;
  end;
  if DoComp then
  begin
    CompCheck;
    CloseGraph;
    Halt;
  end;

  if DoLevel then
  begin
    LevelPPM;
    CloseGraph;
    Halt;
  end;
  {$ENDIF}
  {$IFDEF FRONTLINUX}
  if DoMusic then
  begin
    MusicCheck;
    CloseGraph;
    Halt;
  end;
  {$ENDIF}
  if DoGame then
  begin
    {$IFDEF FRONTLINUX}
    GameCheck(Output);
    CloseGraph;
    {$ELSE}
    Assign(FT, 'HELICEG.GCK');
    Rewrite(FT);
    GameCheck(FT);
    Close(FT);
    SetCegMode(NO_CEG);
    SetVideoMode($03);
    {$ENDIF}
    Halt;
  end;
  if DoVerify or DoBench then
  begin
    if DoVerify then Verify;
    {$IFDEF HARDWARE}
    if DoBench then Bench;
    {$ENDIF}
    SetCegMode(NO_CEG);
    {$IFDEF HARDWARE}
    SetVideoMode($03);
    {$ELSE}
    CloseGraph;
    {$ENDIF}
    Halt;
  end;

  {$IFDEF HARDWARE}
  T0 := Ticks;  F0 := 0;
  asm cli end;
  LastT := TimerT;
  asm sti end;
  TX0 := Ticks;
  TT0 := LastT;
  {$ENDIF}
  repeat
    {$IFDEF HARDWARE}
    asm cli end;
    NowT := TimerT;
    asm sti end;
    Steps := (NowT - LastT + 5) DIV 10;
    if Steps < 1 then Steps := 1;
    if Steps > 4 then Steps := 4;
    LastT := NowT;
    {$ENDIF}
    KbdPoll;
    StateKeys;
    if State = GS_TITLE then TitleColour;
    if not Paused or (State <> GS_PLAY) then
    begin
      I := Ord(Grounded);
      Advance(True);
      if Ord(Grounded) <> I then StatusDirty := True;
    end
    else
      WaitRetrace;
    CheckEnd;
    if StatusDirty then ShowStatus;
    {$IFDEF HARDWARE}
    Inc(F0);
    if Ticks - T0 >= 36 then
    begin
      Str(F0 * 18.2065 / (Ticks - T0) : 0 : 1, FpsStr);
      StatusDirty := True;
      T0 := Ticks;  F0 := 0;
    end;
    {$ENDIF}
    Inc(NFrames);  Inc(NSteps, Steps);
  until Quit or (TestMode and KeyDown[SC_ESC]) or (DoExitTest and (NFrames >= 1400));
  {$IFDEF HARDWARE}
  if DoExitTest then
  begin
    { arg X: the real loop for 1400 pictures, then a report }
    Assign(FT, 'HELICEG.FPS');
    Rewrite(FT);
    WriteLn(FT, 'HELICEG p3 main loop: ', NFrames, ' pictures, ', NSteps, ' logic steps, ',
            (Ticks - TX0) / 18.2065 : 0 : 1, ' s, timer ', (TimerT - TT0) / 700.2 : 0 : 1, ' s');
    Close(FT);
  end;
  {$ENDIF}

  if (CegGamMode <> GamF) and not TestMode then
  begin
    Assign(GamT, GAM_FILE);
    {$I-} Rewrite(GamT); {$I+}
    if IOResult = 0 then
    begin
      WriteLn(GamT, CegGamMode);
      Close(GamT);
    end;
  end;
  SetCegMode(NO_CEG);
  {$IFDEF HARDWARE}
  SetVideoMode($03);
  {$ELSE}
  CloseGraph;
  {$ENDIF}
END.
