unit progress_text;
{ ============================================================================
  progress_text -- the TEXT of the galaxy-generation progress (its own unit: it only turns the generator's
  progress record (gen_progress.GP) into a line for the screen; it knows nothing about the screen).

  Message template of a generator phase: Lang key GalProgress.<name> (placeholders %1..%6), else an English
  default; cached per phase -- the lookup runs only when the phase changes.
    phase 1 Sectors  2 Stars  3 Check  4 Grow  5 Merge  6 Reseed
  Moved out of the legacy GalaxyGrowth.pas (GenTemplate / GenFormat / GenProgressText) unchanged.
  ============================================================================ }

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

{ substitute %1..%5 by numbers }
function GenFormat(const tpl: WideString; const v: array of LongInt): WideString;

{ the line for the current generator phase; '' when the generator is idle }
function GenProgressText: WideString;

implementation

uses sol_engine, sol_lang, gen_progress;

var
  gTplPhase: LongInt = -1;
  gTplText: WideString = '';

function GenTemplate(phase: LongInt): WideString;
var key: WideString; p: Pointer;
begin
  if phase = gTplPhase then begin Result := gTplText; Exit; end;
  case phase of
    1: begin key := 'Sectors'; Result := 'Arm %1/%2: sectors %5/%6, try %3 (pass %4)'; end;
    2: begin key := 'Stars';   Result := 'Arm %1/%2: stars %3/%4, try %5'; end;
    3: begin key := 'Check';   Result := 'Arm %1/%2: checking layout, try %3'; end;
    4: begin key := 'Grow';    Result := 'Arm %1/%2: map enlarged to %3x%4, retry'; end;
    5: begin key := 'Merge';   Result := 'Arm %1/%2: merging into the galaxy'; end;
    6: begin key := 'Reseed';  Result := 'Arm %1/%2: all attempts failed, new seed (%3)'; end;
  else
    begin key := ''; Result := ''; end;
  end;
  if key <> '' then
  begin
    p := LangGetStr('GalProgress.' + key);
    if p <> nil then Result := WideString(PWideChar(p));
  end;
  gTplPhase := phase; gTplText := Result;
end;

function GenFormat(const tpl: WideString; const v: array of LongInt): WideString;
var i, d: LongInt;
begin
  Result := '';
  i := 1;
  while i <= Length(tpl) do
  begin
    if (tpl[i] = '%') and (i < Length(tpl)) then
    begin
      d := Ord(tpl[i + 1]) - Ord('0');
      if (d >= 1) and (d <= Length(v)) then
      begin
        Result := Result + GeIntToWS(v[d - 1]);
        Inc(i, 2);
        Continue;
      end;
    end;
    Result := Result + tpl[i];
    Inc(i);
  end;
end;

function GenProgressText: WideString;
begin
  Result := '';
  case GP.Phase of
    1: Result := GenFormat(GenTemplate(1), [GP.Arm, GP.Arms, GP.Try_, GP.Pass, GP.SecIdx, GP.SecTot]);
    2: Result := GenFormat(GenTemplate(2), [GP.Arm, GP.Arms, GP.Idx + 1, GP.Tot, GP.Try_]);
    3: Result := GenFormat(GenTemplate(3), [GP.Arm, GP.Arms, GP.Try_]);
    4: Result := GenFormat(GenTemplate(4), [GP.Arm, GP.Arms, GP.MapX, GP.MapY]);
    5: Result := GenFormat(GenTemplate(5), [GP.Arm, GP.Arms]);
    6: Result := GenFormat(GenTemplate(6), [GP.Arm, GP.Arms, GP.SeedRound]);
  end;
end;

end.
