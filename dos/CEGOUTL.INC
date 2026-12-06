{===================================================================
  CEGOUTL.INC  --  outline text rasterizer (exact-area coverage)

  Taken from CEGTEXT.PAS (where it is still inline) and widened for
  800-pixel rows.  Each accumulation row is its own heap block so a
  48-row band of 802 Singles stays under TP's 64 KB per-block limit.
  Include after CEGFONT.INC and CEGMODEC.INC (uses TRowC).
  The program defines OUTL_W (row width) and OUTL_HMAX (band rows)
  and calls OutlInit once.
===================================================================}

TYPE
  TAccRow = ARRAY[0..OUTL_W + 1] OF Single;
  PAccRow = ^TAccRow;

VAR
  Acc  : ARRAY[0..OUTL_HMAX - 1] OF PAccRow;
  AccH : Integer;

PROCEDURE OutlInit;
VAR Y : Integer;
BEGIN
  for Y := 0 to OUTL_HMAX - 1 do New(Acc[Y]);
  AccH := 0;
END;

FUNCTION FloorI(V : Single) : Integer;
VAR T : Integer;
BEGIN
  T := Trunc(V);
  if T > V then Dec(T);
  FloorI := T;
END;

FUNCTION CeilI(V : Single) : Integer;
VAR T : Integer;
BEGIN
  T := Trunc(V);
  if T < V then Inc(T);
  CeilI := T;
END;

PROCEDURE ClearBand(H : Integer);
VAR I, Y : Integer;
BEGIN
  if H > OUTL_HMAX then H := OUTL_HMAX;
  AccH := H;
  for Y := 0 to H - 1 do
    for I := 0 to OUTL_W + 1 do
      Acc[Y]^[I] := 0.0;
END;

PROCEDURE AccLine(X0, Y0, X1, Y1 : Single);
VAR
  Dir, DxDy, X, XNext, D, Dy, T : Single;
  XA, XB, X0F, X1F, S, A0, A1, A2, AM, XMF : Single;
  Y, YS, YE, X0I, X1I, XI : Integer;
  Rw : PAccRow;
BEGIN
  { keep x inside the buffer: clamping points keeps the polygon
    closed, so stray area just lands in the edge column }
  if X0 < 0.0 then X0 := 0.0;
  if X1 < 0.0 then X1 := 0.0;
  if X0 > OUTL_W - 0.001 then X0 := OUTL_W - 0.001;
  if X1 > OUTL_W - 0.001 then X1 := OUTL_W - 0.001;
  if Abs(Y0 - Y1) < 1.0E-6 then Exit;
  if Y0 < Y1 then
    Dir := 1.0
  else
  begin
    Dir := -1.0;
    T := X0; X0 := X1; X1 := T;
    T := Y0; Y0 := Y1; Y1 := T;
  end;
  DxDy := (X1 - X0) / (Y1 - Y0);
  X := X0;
  if Y0 < 0.0 then
  begin
    X := X - Y0 * DxDy;
    YS := 0;
  end
  else
    YS := Trunc(Y0);
  YE := CeilI(Y1);
  if YE > AccH then YE := AccH;
  for Y := YS to YE - 1 do
  begin
    Rw := Acc[Y];
    if Y + 1 < Y1 then Dy := Y + 1 else Dy := Y1;
    if Y > Y0 then Dy := Dy - Y else Dy := Dy - Y0;
    XNext := X + DxDy * Dy;
    D := Dy * Dir;
    if X < XNext then begin XA := X; XB := XNext; end
                 else begin XA := XNext; XB := X; end;
    X0I := FloorI(XA);
    X1I := CeilI(XB);
    if X1I <= X0I + 1 then
    begin
      XMF := 0.5 * (X + XNext) - X0I;
      Rw^[X0I]     := Rw^[X0I] + D - D * XMF;
      Rw^[X0I + 1] := Rw^[X0I + 1] + D * XMF;
    end
    else
    begin
      S   := 1.0 / (XB - XA);
      X0F := XA - X0I;
      A0  := 0.5 * S * (1.0 - X0F) * (1.0 - X0F);
      X1F := XB - X1I + 1.0;
      AM  := 0.5 * S * X1F * X1F;
      Rw^[X0I] := Rw^[X0I] + D * A0;
      if X1I = X0I + 2 then
        Rw^[X0I + 1] := Rw^[X0I + 1] + D * (1.0 - A0 - AM)
      else
      begin
        A1 := S * (1.5 - X0F);
        Rw^[X0I + 1] := Rw^[X0I + 1] + D * (A1 - A0);
        for XI := X0I + 2 to X1I - 2 do
          Rw^[XI] := Rw^[XI] + D * S;
        A2 := A1 + (X1I - X0I - 3) * S;
        Rw^[X1I - 1] := Rw^[X1I - 1] + D * (1.0 - A2 - AM);
      end;
      Rw^[X1I] := Rw^[X1I] + D * AM;
    end;
    X := XNext;
  end;
END;

{ Accumulated area of band row Y -> ink coverage 0..255 }
PROCEDURE InkRow(Y : Integer; VAR Ink : TRowC);
VAR
  X : Integer;
  Sum, C : Single;
BEGIN
  Sum := 0.0;
  for X := 0 to OUTL_W - 1 do
  begin
    Sum := Sum + Acc[Y]^[X];
    C := Abs(Sum);
    if C > 1.0 then C := 1.0;
    Ink[X] := Round(C * 255.0);
  end;
END;

{ ===============================================================
  Glyph outlines -> AccLine.  Quadratics are flattened into N
  chords, N chosen from the control-point deviation in pixels.
  =============================================================== }
VAR
  GPenX, GBase, GScale : Single;    { current glyph transform }
  GCurX, GCurY : Single;            { current point, pixels   }

PROCEDURE GLineTo(FX, FY : Integer);
VAR NX, NY : Single;
BEGIN
  NX := GPenX + FX * GScale;
  NY := GBase - FY * GScale;
  AccLine(GCurX, GCurY, NX, NY);
  GCurX := NX;
  GCurY := NY;
END;

PROCEDURE GQuadTo(CX, CY, FX, FY : Integer);
VAR
  PX0, PY0, QX, QY, PX2, PY2, Dev, T, U, NX, NY : Single;
  N, I : Integer;
BEGIN
  PX0 := GCurX;  PY0 := GCurY;
  QX  := GPenX + CX * GScale;  QY  := GBase - CY * GScale;
  PX2 := GPenX + FX * GScale;  PY2 := GBase - FY * GScale;
  Dev := Abs(PX0 - 2.0 * QX + PX2) + Abs(PY0 - 2.0 * QY + PY2);
  N := 1 + Trunc(Sqrt(Dev * 2.0));
  if N > 16 then N := 16;
  for I := 1 to N do
  begin
    T := I / N;
    U := 1.0 - T;
    NX := U * U * PX0 + 2.0 * U * T * QX + T * T * PX2;
    NY := U * U * PY0 + 2.0 * U * T * QY + T * T * PY2;
    AccLine(GCurX, GCurY, NX, NY);
    GCurX := NX;
    GCurY := NY;
  end;
END;

{ Draw one glyph with its origin at (PenX, Base) in band pixels.
  Returns the advance width in pixels. }
FUNCTION DrawGlyph(C : Char; PenX, Base, Size : Single) : Single;
VAR
  P, NC, NS, I, J : Integer;
BEGIN
  if (Ord(C) < 32) or (Ord(C) > 126) then C := '?';
  GScale := Size / FNT_UPEM;
  GPenX  := PenX;
  GBase  := Base;
  P  := FNT_OFS[Ord(C)];
  DrawGlyph := FNT_DATA[P] * GScale;
  NC := FNT_DATA[P + 1];
  Inc(P, 2);
  for I := 1 to NC do
  begin
    NS := FNT_DATA[P];
    GCurX := GPenX + FNT_DATA[P + 1] * GScale;
    GCurY := GBase - FNT_DATA[P + 2] * GScale;
    Inc(P, 3);
    for J := 1 to NS do
    begin
      if FNT_DATA[P] = 0 then
      begin
        GLineTo(FNT_DATA[P + 1], FNT_DATA[P + 2]);
        Inc(P, 3);
      end
      else
      begin
        GQuadTo(FNT_DATA[P + 1], FNT_DATA[P + 2],
                FNT_DATA[P + 3], FNT_DATA[P + 4]);
        Inc(P, 5);
      end;
    end;
  end;
END;

{ Unhinted text at a fractional pen position: AA makes sub-pixel
  placement visible, so the advance is never rounded.  Glyphs that
  from the first one that would run past the right edge are dropped (clamping would smear
  them into the last column). }
FUNCTION DrawText(X, Base, Size : Single; S : STRING) : Single;
VAR
  I : Integer;
  Adv : Single;
  Full : Boolean;
BEGIN
  Full := False;
  for I := 1 to Length(S) do
  begin
    Adv := FNT_DATA[FNT_OFS[Ord(S[I])]] * Size / FNT_UPEM;
    if X + Adv > OUTL_W - 1 then Full := True;
    if not Full then
      X := X + DrawGlyph(S[I], X, Base, Size);
  end;
  DrawText := X;
END;

