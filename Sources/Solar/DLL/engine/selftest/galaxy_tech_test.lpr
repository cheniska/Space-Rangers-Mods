program galaxy_tech_test;
{ Host test of the pure GTL rules (galaxy_tech_logic, lang_num). Exit code 0 = all passed. }
{$mode objfpc}{$H+}

uses SysUtils, galaxy_tech_logic;

var
  gFails: LongInt = 0;
  gCfg: array of WideString;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(gFails); WriteLn('FAIL: ', what); end;
end;

procedure Cfg(const lines: array of WideString);
var i: LongInt;
begin
  SetLength(gCfg, Length(lines));
  for i := 0 to High(lines) do gCfg[i] := lines[i];
end;

function Rd(const path: WideString; out value: WideString): Boolean;
var i, k: LongInt;
begin
  Result := False; value := '';
  for i := 0 to High(gCfg) do
  begin
    k := Pos('=', gCfg[i]);
    if Copy(gCfg[i], 1, k - 1) = path then begin value := Copy(gCfg[i], k + 1, Length(gCfg[i])); Exit(True); end;
  end;
end;

procedure Hist(out h: TGtHist; const c: array of LongInt);
var i: LongInt;
begin
  FillChar(h, SizeOf(h), 0);
  for i := 0 to High(c) do if i <= GT_MAXLEVEL then h[i] := c[i];
end;

var
  p: TGtParams; h: TGtHist; pr: WideString; n, lvl, a, b, c: LongInt;
begin
  { defaults }
  GtDefaults(p);
  Check((p.Mode = 0) and (p.RefPlanets = 170) and (p.Top = 5) and (p.Mid = 2) and (p.Sum = 5) and (p.MinCount = 2) and (p.Quantile[3] = 3), 'defaults');
  Cfg([]);
  n := GtApply(p, @Rd, pr);
  Check((n = 0) and (pr = ''), 'no keys: nothing is taken');

  { the engine rule on histograms }
  Hist(h, [0, 0, 0, 0, 0, 5]);   Check(GtEngineRule(h) = 5, 'five on level 5 -> 5');
  Hist(h, [0, 0, 0, 0, 0, 4]);   Check(GtEngineRule(h) = 4, 'four on the top -> top - 1');
  Hist(h, [0, 0, 0, 0, 0, 1]);   Check(GtEngineRule(h) = 3, 'one on the top -> top - 2');
  Hist(h, [0, 0, 0, 0, 3, 1]);   Check(GtEngineRule(h) = 3, 'one on the top + 3 below = 4 < 5 -> top - 2');
  Hist(h, [0, 0, 0, 0, 4, 1]);   Check(GtEngineRule(h) = 4, 'one on the top + 4 below = 5 -> top - 1');
  Hist(h, [0, 0, 0, 0, 0, 0]);   Check(GtEngineRule(h) = 1, 'empty -> 1');
  Hist(h, [0, 0, 1]);            Check(GtEngineRule(h) = 1, 'level 2 alone -> 1 (never below 1)');

  { fraction mode with N = RefPlanets is the engine's own rule, for every histogram of 170 planets }
  p.Mode := GT_MODE_FRACTION;
  for a := 0 to 7 do
    for b := 0 to 7 do
      for c := 2 to 8 do
      begin
        Hist(h, [0, 0, 0, 0, 0, 0, 0, 0, 0]);
        h[c] := a; h[c - 1] := b;
        h[0] := 170 - a - b;
        lvl := GtCompute(p, h);
        if lvl <> GtEngineRule(h) then Check(False, 'fraction mode at N = Ref differs from the engine rule: ' + IntToStr(a) + ',' + IntToStr(b) + ',' + IntToStr(c));
      end;

  { fraction mode scales the numbers: N = 340 doubles them }
  Hist(h, [0, 330, 0, 0, 0, 0, 0, 10]);
  Check(GtCompute(p, h) = 7, 'N = 340: ten on 7 are the (scaled) five');
  Hist(h, [0, 331, 0, 0, 0, 0, 0, 9]);
  Check(GtCompute(p, h) = 6, 'N = 340: nine on 7 are not');
  { and half of them: N = 85 }
  Hist(h, [0, 82, 0, 0, 0, 0, 0, 3]);
  Check(GtCompute(p, h) = 7, 'N = 85: three (round(2.5) = 3) on 7');
  Hist(h, [0, 83, 0, 0, 0, 0, 0, 2]);
  Check(GtCompute(p, h) = 6, 'N = 85: two on 7 are not');

  { quantile mode }
  GtDefaults(p); p.Mode := GT_MODE_QUANTILE;
  Hist(h, [0, 0, 0, 0, 0, 0, 0, 0, 0]);
  Check(GtCompute(p, h) = 1, 'quantile: empty -> 1');
  Hist(h, [0, 98, 0, 0, 0, 0, 2]);
  Check(GtCompute(p, h) = 1, 'quantile: 100 planets, 2 on 6 (need 3): not 6, only level 1 has the planets');
  Hist(h, [0, 97, 0, 0, 0, 0, 3]);
  Check(GtCompute(p, h) = 6, 'quantile: 100 planets, 3 on 6 (need 3): 6');
  Hist(h, [0, 400, 0, 0, 0, 0, 11]);
  Check(GtCompute(p, h) = 1, 'quantile: 411 planets need 13 on a level, 11 on 6 are not enough');
  Hist(h, [0, 400, 0, 0, 0, 0, 13]);
  Check(GtCompute(p, h) = 6, 'quantile: 13 on 6 of 413 (need 13)');
  Hist(h, [0, 10, 0, 0, 0, 0, 0, 0, 1]);
  Check(GtCompute(p, h) = 1, 'quantile: MinCount 2 -> one planet on 8 is not enough');
  Hist(h, [0, 10, 0, 0, 0, 0, 0, 1, 1]);
  Check(GtCompute(p, h) = 7, 'quantile: levels count cumulatively (7 and 8 together = 2)');

  { keys }
  GtDefaults(p);
  Cfg(['GalaxyTech.Mode=2', 'GalaxyTech.Quantile=5', 'GalaxyTech.Quantile.8=1,5', 'GalaxyTech.MinCount=3', 'GalaxyTech.RefPlanets=200', 'GalaxyTech.Top=6']);
  n := GtApply(p, @Rd, pr);
  Check((n = 6) and (pr = ''), 'six keys taken');
  Check((p.Mode = 2) and (p.Quantile[3] = 5) and (Abs(p.Quantile[8] - 1.5) < 0.0001) and (p.MinCount = 3) and (p.RefPlanets = 200) and (p.Top = 6), 'values taken');
  GtDefaults(p);
  Cfg(['GalaxyTech.Mode=3', 'GalaxyTech.Quantile=0', 'GalaxyTech.Quantile.9=5', 'GalaxyTech.MinCount=x', 'GalaxyTech.Top=-1', 'GalaxyTech.RefPlanets=5']);
  n := GtApply(p, @Rd, pr);
  Check(n = 0, 'refused values are not counted');
  Check(Pos('Mode', string(pr)) > 0, 'a refused mode is reported');
  Check((p.Mode = 0) and (p.Quantile[3] = 3) and (p.MinCount = 2) and (p.Top = 5) and (p.RefPlanets = 170), 'refused values keep the defaults');

  if gFails = 0 then WriteLn('galaxy_tech_test: all passed') else WriteLn('galaxy_tech_test: ', gFails, ' failed');
  if gFails <> 0 then Halt(1);
end.
