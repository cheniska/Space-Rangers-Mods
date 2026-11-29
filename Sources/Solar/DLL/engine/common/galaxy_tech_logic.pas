unit galaxy_tech_logic;
(* ============================================================================
  galaxy_tech_logic -- PURE rules of the galactic technology level, GTL (no game, no Lang calls: a reader callback is passed in).

  The engine recomputes GTL (TGalaxy.TechLevel) every day from the main technology of the planets that belong to the coalition or to the pirates
  (RefreshTechLevel): with H the highest level found, C(H) the planets on it and C(H-1) the planets one level below
      C(H) >= 5                          -> GTL = H
      C(H) >= 2  or  C(H) + C(H-1) >= 5  -> GTL = H - 1
      otherwise                          -> GTL = H - 2                   (never below 1)
  The numbers 5 / 2 / 5 are absolute: they were tuned for a galaxy of ~170 such planets, so a bigger galaxy, or a mix of economies with a wider spread of the
  invention speed, moves the moment every level is reached (the fast tail alone fills the quorum). Lang block GalaxyTech:

      GalaxyTech.Mode        0 = the engine's own count (default; nothing is replaced), 1 = FRACTION, 2 = QUANTILE
      GalaxyTech.RefPlanets  the galaxy size the quorum numbers are written for (default 170 planets)          10 .. 100000   (mode 1)
      GalaxyTech.Top/Mid/Sum the three quorum numbers 5 / 2 / 5 of the list above, at RefPlanets             1 .. 1000       (mode 1)
      GalaxyTech.Quantile    the share of the eligible planets that must stand on a level for GTL to be that level, percent   0.1 .. 100  (mode 2)
      GalaxyTech.Quantile.<L> the same for the level L = 1..8 only (default: GalaxyTech.Quantile)
      GalaxyTech.MinCount    at least this many planets on the level, whatever the share says (default 2)       1 .. 1000       (mode 2)

  FRACTION keeps the engine's rule and scales its numbers with the number of eligible planets N: the number is round(x * N / RefPlanets), never below 1.
  At N = RefPlanets it is the engine's rule exactly. QUANTILE: GTL = the highest level L such that at least max(MinCount, ceil(q(L) * N / 100)) eligible
  planets have the main technology >= L. It does not depend on the galaxy size and a few fast planets cannot lift it. 3 % with MinCount 2 reproduces the
  engine's timeline of a 170-planet galaxy within ~5 % and keeps it within ~10 % from 60 to 800 planets, for the engine's economies and for the six of SolPlanets.
  A value that is not a number or lies out of the range is refused (one line in `problems`) and the default stays.
  ============================================================================ *)

{$mode objfpc}{$H+}
{$A8}{$R-}{$Q-}{$B-}

interface

const
  GT_MODE_VANILLA  = 0;
  GT_MODE_FRACTION = 1;
  GT_MODE_QUANTILE = 2;
  GT_MAXLEVEL = 8;

type
  TGtParams = record
    Mode: LongInt;
    RefPlanets: LongInt;
    Top, Mid, Sum: LongInt;
    Quantile: array[1..GT_MAXLEVEL] of Double;
    MinCount: LongInt;
  end;

  { reads the Lang key `path`; False = absent }
  TGtReader = function(const path: WideString; out value: WideString): Boolean;

  { number of eligible planets by main technology level; index 0 collects level 0, index 8 level 8 and higher }
  TGtHist = array[0..GT_MAXLEVEL] of LongInt;

procedure GtDefaults(out p: TGtParams);

{ the keys replace the defaults; returns how many were taken; `problems` lists what was refused ('' = none) }
function GtApply(var p: TGtParams; rd: TGtReader; out problems: WideString): LongInt;

{ the level that goes with the histogram (1 .. 8); only for modes 1 and 2 (mode 0 gives the engine's own rule with the engine's numbers) }
function GtCompute(const p: TGtParams; const h: TGtHist): LongInt;

{ the engine's own rule on a histogram (for the tests: it must give what RefreshTechLevel gives) }
function GtEngineRule(const h: TGtHist): LongInt;

implementation

uses lang_num;

var
  gNote: WideString;

procedure Note(const text: WideString);
begin
  if gNote <> '' then gNote := gNote + #10;
  gNote := gNote + text;
end;

function IStr(v: LongInt): WideString;
var s: ShortString;
begin
  Str(v, s);
  Result := WideString(string(s));
end;

procedure GtDefaults(out p: TGtParams);
var l: LongInt;
begin
  p.Mode := GT_MODE_VANILLA;
  p.RefPlanets := 170;
  p.Top := 5; p.Mid := 2; p.Sum := 5;
  for l := 1 to GT_MAXLEVEL do p.Quantile[l] := 3;
  p.MinCount := 2;
end;

function TakeInt(rd: TGtReader; const key: WideString; lo, hi: LongInt; var dest: LongInt): Boolean;
var v: LongInt; val: WideString;
begin
  Result := False;
  if not rd(key, val) then Exit;
  if (not LnInt(val, v)) or (v < lo) or (v > hi) then
  begin
    Note(key + '="' + val + '" is not a whole number ' + IStr(lo) + ' .. ' + IStr(hi) + ' -> the default stays');
    Exit;
  end;
  dest := v;
  Result := True;
end;

function TakeFloat(rd: TGtReader; const key: WideString; lo, hi: Double; var dest: Double): Boolean;
var v: Double; val: WideString;
begin
  Result := False;
  if not rd(key, val) then Exit;
  if (not LnPositive(val, v)) or (v < lo) or (v > hi) then
  begin
    Note(key + '="' + val + '" is not a number in the allowed range -> the default stays');
    Exit;
  end;
  dest := v;
  Result := True;
end;

function GtApply(var p: TGtParams; rd: TGtReader; out problems: WideString): LongInt;
var l: LongInt; q: Double;
begin
  gNote := '';
  Result := 0;
  if TakeInt(rd, 'GalaxyTech.Mode', 0, 2, p.Mode) then Inc(Result);
  if TakeInt(rd, 'GalaxyTech.RefPlanets', 10, 100000, p.RefPlanets) then Inc(Result);
  if TakeInt(rd, 'GalaxyTech.Top', 1, 1000, p.Top) then Inc(Result);
  if TakeInt(rd, 'GalaxyTech.Mid', 1, 1000, p.Mid) then Inc(Result);
  if TakeInt(rd, 'GalaxyTech.Sum', 1, 1000, p.Sum) then Inc(Result);
  if TakeInt(rd, 'GalaxyTech.MinCount', 1, 1000, p.MinCount) then Inc(Result);
  q := p.Quantile[1];
  if TakeFloat(rd, 'GalaxyTech.Quantile', 0.1, 100, q) then
  begin
    for l := 1 to GT_MAXLEVEL do p.Quantile[l] := q;
    Inc(Result);
  end;
  for l := 1 to GT_MAXLEVEL do
    if TakeFloat(rd, 'GalaxyTech.Quantile.' + IStr(l), 0.1, 100, p.Quantile[l]) then Inc(Result);
  problems := gNote;
end;

function Clamp1(v: LongInt): LongInt;
begin
  if v < 1 then Result := 1 else if v > GT_MAXLEVEL then Result := GT_MAXLEVEL else Result := v;
end;

function EngineRule(const h: TGtHist; top, mid, sum: LongInt): LongInt;
var hi, c1, c2: LongInt;
begin
  hi := GT_MAXLEVEL;
  while (hi > 0) and (h[hi] = 0) do Dec(hi);
  if hi = 0 then Exit(1);                                  { no eligible planet: the engine leaves highest = 0 and writes 1 }
  c1 := h[hi];
  if hi > 0 then c2 := h[hi - 1] else c2 := 0;
  if c1 >= top then Result := hi
  else if (c1 >= mid) or (c1 + c2 >= sum) then Result := hi - 1
  else Result := hi - 2;
  Result := Clamp1(Result);
end;

function GtEngineRule(const h: TGtHist): LongInt;
begin
  Result := EngineRule(h, 5, 2, 5);
end;

function Scaled(x, n, ref: LongInt): LongInt;
begin
  Result := (Int64(x) * n + ref div 2) div ref;
  if Result < 1 then Result := 1;
end;

function GtCompute(const p: TGtParams; const h: TGtHist): LongInt;
var n, l, cnt, need, i: LongInt; q: Double;
begin
  n := 0;
  for i := 0 to GT_MAXLEVEL do n := n + h[i];
  case p.Mode of
    GT_MODE_FRACTION:
      Result := EngineRule(h, Scaled(p.Top, n, p.RefPlanets), Scaled(p.Mid, n, p.RefPlanets), Scaled(p.Sum, n, p.RefPlanets));
    GT_MODE_QUANTILE:
      begin
        Result := 1;
        cnt := 0;
        for l := GT_MAXLEVEL downto 1 do
        begin
          cnt := cnt + h[l];                                     { planets with the main technology >= l }
          q := p.Quantile[l] * n / 100;
          need := Trunc(q);
          if need < q - 0.000001 then Inc(need);                 { ceil }
          if need < p.MinCount then need := p.MinCount;
          if cnt >= need then begin Result := l; Break; end;
        end;
      end;
  else
    Result := GtEngineRule(h);
  end;
end;

end.
