{===================================================================
  SPTEST.PAS  --  checks CEGSPELL against a word list

  SPTEST dictionary words [E]
    For each line of the word file: the word, K (known) or U, and for
    an unknown word its suggestions.  E: leaves kept in EMS.  Compare
    the output with SPTEST.PY, which reads the dictionary in Python.
  Build: FPC: fpc -Mtp SPTEST.PAS    TPC: tpc /M SPTEST.PAS
===================================================================}
PROGRAM SPTEST;

USES CEGEMS, CEGSPELL;

VAR
  T : Text;
  S : STRING;
  L : TSpList;
  I, N : Integer;
BEGIN
  if ParamCount < 2 then
  begin
    WriteLn('SPTEST dictionary words [E]');
    Halt(1);
  end;
  if (ParamCount >= 3) and ((ParamStr(3) = 'E') or (ParamStr(3) = 'e')) then
    if EmsInit then;
  if not SpOpen(ParamStr(1), EmsOk) then
  begin
    WriteLn('cannot open ', ParamStr(1));
    Halt(1);
  end;
  WriteLn(SpLang, ' ', SpWords, ' words, ', SpLeaves, ' leaves, EMS ', SpEms);
  Assign(T, ParamStr(2));
  Reset(T);
  while not Eof(T) do
  begin
    ReadLn(T, S);
    while (Length(S) > 0) and (S[Length(S)] <= ' ') do Delete(S, Length(S), 1);
    if S <> '' then
    begin
      Write(S, ' ');
      if SpKnown(S) then WriteLn('K')
      else
      begin
        Write('U');
        N := SpSuggest(S, L);
        for I := 0 to N - 1 do Write(' [', L[I], ']');
        WriteLn;
      end;
    end;
  end;
  Close(T);
  WriteLn('reads ', SpReads, ' probes ', SpProbes);
END.
