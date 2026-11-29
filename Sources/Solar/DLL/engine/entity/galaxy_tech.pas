unit galaxy_tech;
(* ============================================================================
  galaxy_tech -- the galactic technology level (GTL) with a quorum that scales with the galaxy: Lang block GalaxyTech (the rules and the keys: common\galaxy_tech_logic).

  The engine recomputes GTL once a day in TGalaxy_RecalcTechLevel (RefreshTechLevel; EAX = the galaxy): it walks Galaxy.Planets, takes the planets of the coalition
  (byte +75h) or of the pirates (owner +74h = 7), reads their main technology (byte +4Fh) and writes GTL into the galaxy byte +0F0h. This unit wraps that entry:
    mode 0 (default, or no block)  the engine's own function runs untouched;
    mode 1 / 2                     the same planets are counted into a histogram, galaxy_tech_logic gives the level, the unit writes it into +0F0h itself.
  The special simulation mode (byte +1D8h) is the engine's own path in every mode. The parameters are read again after every Lang reload (lang_reload). A change of
  GTL is written to the SolHook log (channel GalaxyTech) with the size of the histogram -- the way to verify the calibration in the game. Nothing is stored in a save.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}
{$POINTERMATH ON}

interface

function GalaxyTech_Install: Boolean;

{$IFDEF GE_TESTHOOKS}
{ test builds only: drives the installed entity on a fake galaxy. 0 = all checks passed, else the number of the first failed check. }
function GalaxyTech_SelfTest: LongInt;
{$ENDIF}

implementation

uses SysUtils, gh_types, gh_client, sol_engine, sol_lang, sol_log, log_logic, lang_reload, galaxy_tech_logic;

const
  OFS_PLANETS = $38;     { TList of the planets }
  OFS_TECH    = $F0;     { TechLevel: Byte }
  OFS_SPECIAL = $1D8;    { SpecialSimulationMode: Byte }
  P_MAINTECH  = $4F;     { TPlanet: InventionLevels[7] }
  P_OWNER     = $74;     { TPlanet.OwnerId (7 = the pirates) }
  P_COALITION = $75;     { TPlanet.IsCoalitionOwned }
  OWNER_PIRATE = 7;

type
  TFnGalaxy = function(Self: Pointer): Byte; register;

var
  gLog: PLogChannel = nil;
  gInstalled: Boolean = False;
  gOrig: Pointer = nil;
  gP: TGtParams;
  gLast: LongInt = -1;
  {$IFDEF GE_TESTHOOKS}
  gTestOn: Boolean = False;
  gTestLang: array of WideString;
  {$ENDIF}

function Rd(const path: WideString; out value: WideString): Boolean;
var p: Pointer;
    {$IFDEF GE_TESTHOOKS}i, k: LongInt;{$ENDIF}
begin
  {$IFDEF GE_TESTHOOKS}
  if gTestOn then
  begin
    Result := False; value := '';
    for i := 0 to High(gTestLang) do
    begin
      k := Pos('=', gTestLang[i]);
      if Copy(gTestLang[i], 1, k - 1) = path then begin value := Copy(gTestLang[i], k + 1, Length(gTestLang[i])); Exit(True); end;
    end;
    Exit;
  end;
  {$ENDIF}
  p := LangGetStr(path);
  Result := p <> nil;
  if Result then value := WideString(PWideChar(p)) else value := '';
end;

procedure Apply;
var problems: WideString; n: LongInt;
begin
  try
    GtDefaults(gP);
    n := GtApply(gP, @Rd, problems);
    if problems <> '' then LogProblem(gLog, 'Lang: ' + StringReplace(UTF8Encode(problems), #10, ' | ', [rfReplaceAll]));
    LogAt(gLog, LV_INFO, 'GTL mode ' + IntToStr(gP.Mode) + ' (' + IntToStr(n) + ' key(s) from Lang)');
    gLast := -1;
  except
    LogProblem(gLog, 'exception while reading the GalaxyTech block -> the engine rule');
    GtDefaults(gP);
  end;
end;

{ the histogram of the planets the engine counts; returns the number of them }
function Collect(galaxy: PByte; out h: TGtHist): LongInt;
var lst, items: PByte; cnt, i: LongInt; pl: PByte; lv: LongInt;
begin
  FillChar(h, SizeOf(h), 0);
  Result := 0;
  lst := PPointer(galaxy + OFS_PLANETS)^;
  if lst = nil then Exit;
  cnt := PLongInt(lst + 8)^;
  items := PPointer(lst + 4)^;
  if (cnt <= 0) or (items = nil) then Exit;
  for i := 0 to cnt - 1 do
  begin
    pl := PPointer(items + i * 4)^;
    if pl = nil then Continue;
    if (PByte(pl + P_COALITION)^ = 0) and (PByte(pl + P_OWNER)^ <> OWNER_PIRATE) then Continue;
    lv := PByte(pl + P_MAINTECH)^;
    if lv > GT_MAXLEVEL then lv := GT_MAXLEVEL;
    Inc(h[lv]);
    Inc(Result);
  end;
end;

function Hk(Self: Pointer): Byte; register;
var h: TGtHist; n, lvl: LongInt; g: PByte;
begin
  g := PByte(Self);
  if (gP.Mode = GT_MODE_VANILLA) or (PByte(g + OFS_SPECIAL)^ <> 0) then
  begin
    Result := TFnGalaxy(gOrig)(Self);
    Exit;
  end;
  try
    n := Collect(g, h);
    lvl := GtCompute(gP, h);
    PByte(g + OFS_TECH)^ := Byte(lvl);
    Result := 0;
    if lvl <> gLast then
    begin
      LogAt(gLog, LV_INFO, 'GTL ' + IntToStr(gLast) + ' -> ' + IntToStr(lvl) + ' on ' + IntToStr(n) + ' planets (levels 1..8: ' +
        IntToStr(h[1]) + ' ' + IntToStr(h[2]) + ' ' + IntToStr(h[3]) + ' ' + IntToStr(h[4]) + ' ' + IntToStr(h[5]) + ' ' + IntToStr(h[6]) + ' ' +
        IntToStr(h[7]) + ' ' + IntToStr(h[8]) + ')');
      gLast := lvl;
    end;
  except
    Result := TFnGalaxy(gOrig)(Self);                    { whatever went wrong: the engine's own rule }
  end;
end;

function GalaxyTech_Install: Boolean;
begin
  Result := False;
  if gInstalled then begin Result := True; Exit; end;
  gLog := LogChannel('GalaxyTech');
  GtDefaults(gP);
  if not GeSymsOk(['F_TGalaxy_RecalcTechLevel']) then
  begin LogProblem(gLog, 'F_TGalaxy_RecalcTechLevel is missing -> the engine rule'); Exit; end;
  if SolHookEntryAuto(Api, 'GalaxyTech', GE_OWNER, GeSym('F_TGalaxy_RecalcTechLevel'), '', @Hk, @gOrig) <> GH_OK then
  begin LogProblem(gLog, 'the hook was refused -> the engine rule'); Exit; end;
  Result := LangReload_Subscribe(@Apply);
  gInstalled := Result;
end;

{$IFDEF GE_TESTHOOKS}
var
  gTestCalls: LongInt = 0;

function TestOrig(Self: Pointer): Byte; register;
begin
  Inc(gTestCalls);
  PByte(PByte(Self) + OFS_TECH)^ := 77;
  Result := 0;
end;

procedure TestLangSet(const lines: array of WideString);
var i: LongInt;
begin
  SetLength(gTestLang, Length(lines));
  for i := 0 to High(lines) do gTestLang[i] := lines[i];
end;

function GalaxyTech_SelfTest: LongInt;
var
  gal, listObj, planets, pl: PByte;
  arr: array[0..399] of Pointer;
  i, k: LongInt;
  saveOrig: Pointer;

  procedure Fill(const levels: array of LongInt);
  var j: LongInt;
  begin
    for j := 0 to High(levels) do
    begin
      pl := planets + j * 128;
      FillChar(pl^, 128, 0);
      PByte(pl + P_COALITION)^ := 1;
      PByte(pl + P_MAINTECH)^ := Byte(levels[j]);
      arr[j] := pl;
    end;
    PLongInt(listObj + 8)^ := Length(levels);
  end;

begin
  Result := 1;
  if gOrig = nil then Exit;                                         { not installed }
  GetMem(gal, 1024); FillChar(gal^, 1024, 0);
  GetMem(listObj, 32); FillChar(listObj^, 32, 0);
  GetMem(planets, 128 * 400); FillChar(planets^, 128 * 400, 0);
  PPointer(gal + OFS_PLANETS)^ := listObj;
  PPointer(listObj + 4)^ := @arr[0];
  saveOrig := gOrig;
  gOrig := @TestOrig;
  gTestOn := True;
  try
    { mode 0 / no block: the engine's own function runs }
    TestLangSet([]); Apply;
    Fill([4, 4, 4]);
    gTestCalls := 0;
    Hk(gal);
    Inc(Result);                                                    { 2 }
    if (gTestCalls <> 1) or (PByte(gal + OFS_TECH)^ <> 77) then Exit;

    { the special simulation mode is the engine's path in every mode }
    TestLangSet(['GalaxyTech.Mode=2']); Apply;
    PByte(gal + OFS_SPECIAL)^ := 1; gTestCalls := 0;
    Hk(gal);
    PByte(gal + OFS_SPECIAL)^ := 0;
    Inc(Result);                                                    { 3 }
    if gTestCalls <> 1 then Exit;

    { quantile mode: 100 planets, 3 % -> 3 planets needed (MinCount 2); the level is the highest one with enough planets at or above it }
    for i := 0 to 99 do arr[i] := nil;
    k := 0;
    for i := 0 to 99 do
    begin
      pl := planets + i * 128; FillChar(pl^, 128, 0);
      PByte(pl + P_COALITION)^ := 1;
      if i < 2 then PByte(pl + P_MAINTECH)^ := 6 else if i < 5 then PByte(pl + P_MAINTECH)^ := 4 else PByte(pl + P_MAINTECH)^ := 2;
      arr[i] := pl;
    end;
    PLongInt(listObj + 8)^ := 100;
    Hk(gal);
    Inc(Result);                                                    { 4 }
    if PByte(gal + OFS_TECH)^ <> 4 then Exit;                       { 2 planets on 6 < 3; 5 planets >= 4 >= 3 }

    { a pirate planet counts, a foreign one does not }
    PByte(planets + 0 * 128 + P_COALITION)^ := 0;                   { planet 0: level 6, not coalition, owner 0 -> out }
    PByte(planets + 1 * 128 + P_COALITION)^ := 0;
    PByte(planets + 1 * 128 + P_OWNER)^ := OWNER_PIRATE;            { planet 1: level 6, pirate -> in }
    Hk(gal);
    Inc(Result);                                                    { 5 }
    if PByte(gal + OFS_TECH)^ <> 4 then Exit;                       { 99 planets, 1 on level 6: still 4 }

    { fraction mode with N = RefPlanets is the engine's own rule: 170 planets, 5 on level 7 -> 7 }
    for i := 0 to 399 do arr[i] := nil;
    for i := 0 to 169 do
    begin
      pl := planets + i * 128; FillChar(pl^, 128, 0);
      PByte(pl + P_COALITION)^ := 1;
      if i < 5 then PByte(pl + P_MAINTECH)^ := 7 else PByte(pl + P_MAINTECH)^ := 3;
      arr[i] := pl;
    end;
    PLongInt(listObj + 8)^ := 170;
    TestLangSet(['GalaxyTech.Mode=1']); Apply;
    Hk(gal);
    Inc(Result);                                                    { 6 }
    if PByte(gal + OFS_TECH)^ <> 7 then Exit;
    PByte(planets + 4 * 128 + P_MAINTECH)^ := 3;                    { four on 7: the engine says 6 (>= 2) }
    Hk(gal);
    Inc(Result);                                                    { 7 }
    if PByte(gal + OFS_TECH)^ <> 6 then Exit;

    { twice the planets, the quorum doubles: 340 planets and 5 on level 7 are not enough for 7 any more (needs 10) }
    for i := 170 to 339 do
    begin
      pl := planets + i * 128; FillChar(pl^, 128, 0);
      PByte(pl + P_COALITION)^ := 1;
      PByte(pl + P_MAINTECH)^ := 3;
      arr[i] := pl;
    end;
    PLongInt(listObj + 8)^ := 340;
    PByte(planets + 4 * 128 + P_MAINTECH)^ := 7;                    { five on 7 again }
    Hk(gal);
    Inc(Result);                                                    { 8 }
    if PByte(gal + OFS_TECH)^ <> 6 then Exit;                       { 5 < 10; 5 >= 4 (Mid scaled) -> 6 }

    { a refused value keeps the default (mode stays 0 -> the engine's function) }
    TestLangSet(['GalaxyTech.Mode=7']); Apply;
    gTestCalls := 0;
    Hk(gal);
    Inc(Result);                                                    { 9 }
    if gTestCalls <> 1 then Exit;

    { an empty galaxy gives 1 in quantile mode }
    TestLangSet(['GalaxyTech.Mode=2']); Apply;
    PLongInt(listObj + 8)^ := 0;
    Hk(gal);
    Inc(Result);                                                    { 10 }
    if PByte(gal + OFS_TECH)^ <> 1 then Exit;
  finally
    gOrig := saveOrig;
    TestLangSet([]);
    Apply;
    gTestOn := False;
    FreeMem(gal); FreeMem(listObj); FreeMem(planets);
  end;
  Result := 0;
end;
{$ENDIF}

end.
