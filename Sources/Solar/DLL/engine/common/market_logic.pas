unit market_logic;
{ Pure market adjustments for the optional SolPlanets economy extension.
  No game state, random stream or goods table is changed here. }
{$mode objfpc}{$H+}
{$R-}{$Q-}

interface

type
  TMarketConfig = record
    Price70, Price50, Price25, Price10: Double;
    Floor25, Floor10: Double;
    RestockBonusMax: Double;
  end;
  TMarketReader = function(const path: WideString; out value: WideString): Boolean;

procedure MarketDefaults(out cfg: TMarketConfig);
{ Missing values use defaults. A malformed or out-of-range value rejects the
  entire block, so a Lang reload cannot install a partly edited curve. }
function MarketLoadConfig(rd: TMarketReader; out cfg: TMarketConfig;
  out problem: WideString): Boolean;

{ The vanilla shortage remap returns 0.8..1.0. Return a replacement divisor.
  basePrice is the target before the shortage adjustment; averagePrice is the
  game's galactic reference price for this good. Invalid inputs pass through. }
function MarketShortageDivisor(const cfg: TMarketConfig;
  vanillaDivisor: Double; basePrice: Single;
  averagePrice: LongInt): Double;

{ Apply the configured bonus only to a positive stock restoration. The caller
  supplies the already computed effective economy factor, including pirate
  factor where applicable. A negative step means the vanilla subtraction
  restores stock. }
function MarketRestorationStep(const cfg: TMarketConfig;
  vanillaStep: LongInt; economyFactor: Single): LongInt;

implementation

uses lang_num;

const
  ROOT = 'SolPlanets.Market.';

procedure MarketDefaults(out cfg: TMarketConfig);
begin
  cfg.Price70 := 1.15;
  cfg.Price50 := 1.4;
  cfg.Price25 := 1.8;
  cfg.Price10 := 2.2;
  cfg.Floor25 := 1.0;
  cfg.Floor10 := 1.12;
  cfg.RestockBonusMax := 0.25;
end;

function MarketLoadConfig(rd: TMarketReader; out cfg: TMarketConfig;
  out problem: WideString): Boolean;
var s: WideString; v: Double;
  function ReadNumber(const key: WideString; var target: Double): Boolean;
  begin
    Result := True;
    if not rd(ROOT + key, s) then Exit;
    Result := LnPositive(s, v) and (v >= 0) and (v <= 4);
    if Result then target := v else problem := ROOT + key + ': expected a number from 0 to 4';
  end;
begin
  MarketDefaults(cfg);
  problem := '';
  Result := False;
  try
    if not ReadNumber('ShortagePrice.Stock70', cfg.Price70) then Exit;
    if not ReadNumber('ShortagePrice.Stock50', cfg.Price50) then Exit;
    if not ReadNumber('ShortagePrice.Stock25', cfg.Price25) then Exit;
    if not ReadNumber('ShortagePrice.Stock10', cfg.Price10) then Exit;
    if not ReadNumber('AverageFloor.Stock25', cfg.Floor25) then Exit;
    if not ReadNumber('AverageFloor.Stock10', cfg.Floor10) then Exit;
    if not ReadNumber('RestockBonusMax', cfg.RestockBonusMax) then Exit;
    if (cfg.Price70 < 1) or (cfg.Price50 < cfg.Price70) or
       (cfg.Price25 < cfg.Price50) or (cfg.Price10 < cfg.Price25) then
    begin
      problem := ROOT + 'ShortagePrice: multipliers must rise as stock falls, starting at 1';
      Exit;
    end;
    if cfg.Floor10 < cfg.Floor25 then
    begin
      problem := ROOT + 'AverageFloor: Stock10 must be at least Stock25';
      Exit;
    end;
    if cfg.RestockBonusMax > 0.25 then
    begin
      problem := ROOT + 'RestockBonusMax: maximum is 0.25';
      Exit;
    end;
    Result := True;
  except
    problem := ROOT + 'invalid numeric value';
  end;
  if not Result then MarketDefaults(cfg);
end;

function MarketShortageDivisor(const cfg: TMarketConfig;
  vanillaDivisor: Double; basePrice: Single;
  averagePrice: LongInt): Double;
var
  stockRatio, multiple, target, floorPrice: Double;
begin
  Result := vanillaDivisor;
  if (vanillaDivisor < 0.7999) or (vanillaDivisor > 1.0001) or
     (basePrice <= 0) or (averagePrice <= 0) then Exit;
  { In the engine 0.8 means <=10% of target stock, 1.0 means 100%.
    The exact quantity below 10% is unavailable at this call site. }
  stockRatio := 0.1 + (vanillaDivisor - 0.8) * 4.5;
  if stockRatio < 0.1 then stockRatio := 0.1;
  if stockRatio > 1 then stockRatio := 1;
  if stockRatio <= 0.25 then
    multiple := cfg.Price10 + (stockRatio - 0.1) * (cfg.Price25 - cfg.Price10) / 0.15
  else if stockRatio <= 0.5 then
    multiple := cfg.Price25 + (stockRatio - 0.25) * (cfg.Price50 - cfg.Price25) / 0.25
  else if stockRatio <= 0.7 then
    multiple := cfg.Price50 + (stockRatio - 0.5) * (cfg.Price70 - cfg.Price50) / 0.2
  else
    multiple := cfg.Price70 + (stockRatio - 0.7) * (1 - cfg.Price70) / 0.3;
  target := basePrice * multiple;
  if stockRatio <= 0.25 then
  begin
    floorPrice := averagePrice *
      (cfg.Floor25 + (0.25 - stockRatio) * (cfg.Floor10 - cfg.Floor25) / 0.15);
    if target < floorPrice then target := floorPrice;
  end;
  if target > 0 then Result := basePrice / target;
end;

function MarketRestorationStep(const cfg: TMarketConfig;
  vanillaStep: LongInt; economyFactor: Single): LongInt;
var bonus, magnitude: Double;
begin
  Result := vanillaStep;
  if (vanillaStep >= 0) or (economyFactor <= 1) or
     (economyFactor > 100) or (vanillaStep = Low(LongInt)) then Exit;
  bonus := economyFactor - 1;
  if bonus > cfg.RestockBonusMax then bonus := cfg.RestockBonusMax;
  magnitude := -Double(vanillaStep) * (1 + bonus);
  if magnitude >= High(LongInt) then Exit(-High(LongInt));
  Result := -Round(magnitude);
end;

end.
