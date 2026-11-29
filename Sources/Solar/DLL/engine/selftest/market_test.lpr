program market_test;
{$mode objfpc}{$H+}
uses SysUtils, market_logic;

var
  cfg: TMarketConfig;
  problem: WideString;
  lines: array of WideString;

function Rd(const path: WideString; out value: WideString): Boolean;
var i, p: LongInt;
begin
  Result := False; value := '';
  for i := 0 to High(lines) do
  begin
    p := Pos('=', lines[i]);
    if Copy(lines[i], 1, p - 1) = path then
    begin value := Copy(lines[i], p + 1, Length(lines[i])); Exit(True); end;
  end;
end;

procedure SetLines(const values: array of WideString);
var i: LongInt;
begin
  SetLength(lines, Length(values));
  for i := 0 to High(values) do lines[i] := values[i];
end;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin WriteLn('FAIL: ', what); Halt(1); end;
end;

function VanillaDivisor(stockRatio: Double): Double;
begin
  if stockRatio <= 0.1 then Exit(0.8);
  Result := 0.8 + (stockRatio - 0.1) / 4.5;
end;

procedure CheckMultiple(ratio, wanted: Double);
var divisor: Double;
begin
  divisor := MarketShortageDivisor(cfg, VanillaDivisor(ratio), 100, 100);
  Check(Abs(1 / divisor - wanted) < 0.0001, 'shortage ratio ' + FloatToStr(ratio));
end;

begin
  MarketDefaults(cfg);
  CheckMultiple(1, 1);
  CheckMultiple(0.7, 1.15);
  CheckMultiple(0.5, 1.4);
  CheckMultiple(0.25, 1.8);
  CheckMultiple(0.1, 2.2);
  Check(MarketShortageDivisor(cfg, 0.8, 50, 100) <= 50 / 112 + 0.0001, 'deep shortage reaches galactic average');
  Check(Abs(MarketShortageDivisor(cfg, 0.7, 100, 100) - 0.7) < 0.0001, 'invalid divisor is unchanged');
  Check(MarketRestorationStep(cfg, -100, 1.15) = -115, 'positive factor adds a small restoration bonus');
  Check(MarketRestorationStep(cfg, -100, 1.8) = -125, 'restoration bonus capped at 25%');
  Check(MarketRestorationStep(cfg, -100, 0.8) = -100, 'negative factor has no bonus');
  Check(MarketRestorationStep(cfg, 100, 1.8) = 100, 'stock removal is unchanged');
  SetLines(['SolPlanets.Market.ShortagePrice.Stock70=1,3',
    'SolPlanets.Market.ShortagePrice.Stock50=1.6',
    'SolPlanets.Market.AverageFloor.Stock10=1.4',
    'SolPlanets.Market.RestockBonusMax=0.1']);
  Check(MarketLoadConfig(@Rd, cfg, problem), 'valid Lang coefficients');
  CheckMultiple(0.7, 1.3);
  CheckMultiple(0.5, 1.6);
  Check(MarketShortageDivisor(cfg, 0.8, 50, 100) <= 50 / 140 + 0.0001,
    'configured average-price floor');
  Check(MarketRestorationStep(cfg, -100, 1.8) = -110, 'configured restock cap');
  SetLines(['SolPlanets.Market.ShortagePrice.Stock70=2']);
  Check(not MarketLoadConfig(@Rd, cfg, problem), 'nonmonotonic curve rejected');
  SetLines(['SolPlanets.Market.RestockBonusMax=0.4']);
  Check(not MarketLoadConfig(@Rd, cfg, problem), 'bonus over 25% rejected');
  SetLines(['SolPlanets.Market.ShortagePrice.Stock70=bad']);
  Check(not MarketLoadConfig(@Rd, cfg, problem), 'malformed Lang number rejected');
  SetLines([]);
  Check(MarketLoadConfig(@Rd, cfg, problem), 'missing values use defaults');
  CheckMultiple(0.7, 1.15);
  WriteLn('ALL PASSED');
end.
