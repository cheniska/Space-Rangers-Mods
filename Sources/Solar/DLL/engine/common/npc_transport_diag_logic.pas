unit npc_transport_diag_logic;
{ Pure counters for the opt-in SolNPC transport baseline. }
{$mode objfpc}{$H+}
interface

uses SysUtils;

const NPC_GOODS = 8;
type
  TGoodsCounts = array[0..NPC_GOODS - 1] of LongInt;
  TNpcStats = record
    Observed, RouteCalls, RouteNone, RouteHome, RouteSameStar, RouteJump: LongInt;
    QueueZero, QueueOne, QueueMany, TradeCalls, StockMismatch: LongInt;
    Bought, Sold: array[0..NPC_GOODS - 1] of Int64;
    CashSum, CashMin, CashMax, TradeMoneyDelta: Int64;
  end;
  TNpcCycleState = record
    Active: Boolean;
    Comparable, TrialGroup: Boolean;
    StartTurn, HomeId, FirstTargetId, AwayTradeCalls: LongInt;
    StartWealth, TradeProfitAway: Int64;
    Exported, AwayBought, AwaySold: TGoodsCounts;
  end;
  TNpcCycleStats = record
    Completed, PositiveTradeProfit, NoExport, NoImport: LongInt;
    DurationSum, TradeProfitSum, WealthDeltaSum, AwayTradeCalls: Int64;
    Exported, Imported: array[0..NPC_GOODS - 1] of Int64;
  end;
  TNpcRouteMarket = record
    Cargo, CargoCost, TargetStock, TargetBuy, TargetSell,
      HomeSell, AveragePrice: TGoodsCounts;
    FreeSpace, Money, HomePriceWeightPercent: LongInt;
    Distance, JumpRange: Double;
  end;

procedure NpcStatsReset(var s: TNpcStats);
procedure NpcRouteAdd(var s: TNpcStats; queueCount, choiceKind: LongInt);
procedure NpcTradeAdd(var s: TNpcStats; const beforeCargo, afterCargo,
  beforeStock, afterStock: TGoodsCounts; moneyBefore, moneyAfter: LongInt);
function NpcSummary(const s: TNpcStats; firstTurn, lastTurn, subtype,
  galaxyTransports: LongInt): AnsiString;
function NpcGoodsSummary(const s: TNpcStats; firstTurn, lastTurn,
  subtype: LongInt): AnsiString;
function NpcCargoCost(const costs: TGoodsCounts): Int64;
function NpcTradeProfit(const beforeCosts, afterCosts: TGoodsCounts;
  moneyBefore, moneyAfter: LongInt): Int64;
procedure NpcCycleStart(var c: TNpcCycleState; turn, homeId, firstTargetId,
  money: LongInt; const costs, exported: TGoodsCounts);
procedure NpcCycleAwayTrade(var c: TNpcCycleState; const beforeCargo,
  afterCargo: TGoodsCounts; tradeProfit: Int64);
procedure NpcCycleFinish(var c: TNpcCycleState; turn, money: LongInt;
  const costs, homeBeforeCargo, homeAfterCargo: TGoodsCounts;
  homeTradeProfit: Int64; var stats: TNpcCycleStats;
  out imported: TGoodsCounts; out tradeProfit, wealthDelta: Int64);
function NpcCycleSummary(const s: TNpcCycleStats; firstTurn, lastTurn,
  subtype: LongInt): AnsiString;
function NpcCycleGoodsSummary(const s: TNpcCycleStats; firstTurn, lastTurn,
  subtype: LongInt): AnsiString;
function NpcRouteScore(const m: TNpcRouteMarket): Int64;
function NpcTrialShip(id: LongWord; percent: LongInt): Boolean;
function NpcCanTradeGood(subtype, good: LongInt): Boolean;

implementation

procedure NpcStatsReset(var s: TNpcStats);
begin FillChar(s, SizeOf(s), 0); end;

procedure NpcRouteAdd(var s: TNpcStats; queueCount, choiceKind: LongInt);
begin
  Inc(s.RouteCalls);
  if queueCount <= 0 then Inc(s.QueueZero)
  else if queueCount = 1 then Inc(s.QueueOne)
  else Inc(s.QueueMany);
  case choiceKind of
    0: Inc(s.RouteNone);
    1: Inc(s.RouteHome);
    2: Inc(s.RouteSameStar);
    3: Inc(s.RouteJump);
  end;
end;

procedure NpcTradeAdd(var s: TNpcStats; const beforeCargo, afterCargo,
  beforeStock, afterStock: TGoodsCounts; moneyBefore, moneyAfter: LongInt);
var g, delta: LongInt;
begin
  Inc(s.TradeCalls);
  s.CashSum := s.CashSum + moneyBefore;
  if (s.TradeCalls = 1) or (moneyBefore < s.CashMin) then s.CashMin := moneyBefore;
  if (s.TradeCalls = 1) or (moneyBefore > s.CashMax) then s.CashMax := moneyBefore;
  s.TradeMoneyDelta := s.TradeMoneyDelta + Int64(moneyAfter) - moneyBefore;
  for g := 0 to NPC_GOODS - 1 do
  begin
    delta := afterCargo[g] - beforeCargo[g];
    if delta > 0 then s.Bought[g] := s.Bought[g] + delta
    else if delta < 0 then s.Sold[g] := s.Sold[g] - delta;
    if Int64(afterStock[g]) - beforeStock[g] + delta <> 0 then
      Inc(s.StockMismatch);
  end;
end;

function NpcSummary(const s: TNpcStats; firstTurn, lastTurn, subtype,
  galaxyTransports: LongInt): AnsiString;
var avg: Int64;
begin
  avg := 0;
  if s.TradeCalls > 0 then avg := s.CashSum div s.TradeCalls;
  Result := 'NPC_BASELINE v=1 turn=' + IntToStr(firstTurn) + '..' + IntToStr(lastTurn) +
    ' type=' + IntToStr(subtype) + ' galaxy_transports=' + IntToStr(galaxyTransports) +
    ' observed=' + IntToStr(s.Observed) + ' routes=' + IntToStr(s.RouteCalls) +
    ' none=' + IntToStr(s.RouteNone) + ' home=' + IntToStr(s.RouteHome) +
    ' same=' + IntToStr(s.RouteSameStar) + ' jump=' + IntToStr(s.RouteJump) +
    ' queue0=' + IntToStr(s.QueueZero) + ' queue1=' + IntToStr(s.QueueOne) +
    ' queueMany=' + IntToStr(s.QueueMany) + ' trade_calls=' + IntToStr(s.TradeCalls) +
    ' cash_avg=' + IntToStr(avg) + ' cash_min=' + IntToStr(s.CashMin) +
    ' cash_max=' + IntToStr(s.CashMax) + ' trade_money_delta=' +
    IntToStr(s.TradeMoneyDelta) + ' stock_mismatch=' + IntToStr(s.StockMismatch);
end;

function NpcGoodsSummary(const s: TNpcStats; firstTurn, lastTurn,
  subtype: LongInt): AnsiString;
var g: LongInt;
begin
  Result := 'NPC_GOODS v=1 turn=' + IntToStr(firstTurn) + '..' + IntToStr(lastTurn) +
    ' type=' + IntToStr(subtype);
  for g := 0 to NPC_GOODS - 1 do
    Result := Result + ' g' + IntToStr(g) + '=' + IntToStr(s.Bought[g]) + '/' + IntToStr(s.Sold[g]);
end;

function NpcCargoCost(const costs: TGoodsCounts): Int64;
var g: LongInt;
begin
  Result := 0;
  for g := 0 to NPC_GOODS - 1 do Result := Result + costs[g];
end;

function NpcTradeProfit(const beforeCosts, afterCosts: TGoodsCounts;
  moneyBefore, moneyAfter: LongInt): Int64;
begin
  Result := Int64(moneyAfter) - moneyBefore +
    NpcCargoCost(afterCosts) - NpcCargoCost(beforeCosts);
end;

procedure NpcCycleStart(var c: TNpcCycleState; turn, homeId, firstTargetId,
  money: LongInt; const costs, exported: TGoodsCounts);
begin
  FillChar(c, SizeOf(c), 0);
  c.Active := True;
  c.StartTurn := turn;
  c.HomeId := homeId;
  c.FirstTargetId := firstTargetId;
  c.StartWealth := Int64(money) + NpcCargoCost(costs);
  c.Exported := exported;
end;

procedure NpcCycleAwayTrade(var c: TNpcCycleState; const beforeCargo,
  afterCargo: TGoodsCounts; tradeProfit: Int64);
var g, delta: LongInt;
begin
  if not c.Active then Exit;
  Inc(c.AwayTradeCalls);
  c.TradeProfitAway := c.TradeProfitAway + tradeProfit;
  for g := 0 to NPC_GOODS - 1 do
  begin
    delta := afterCargo[g] - beforeCargo[g];
    if delta > 0 then Inc(c.AwayBought[g], delta)
    else if delta < 0 then Inc(c.AwaySold[g], -delta);
  end;
end;

procedure NpcCycleFinish(var c: TNpcCycleState; turn, money: LongInt;
  const costs, homeBeforeCargo, homeAfterCargo: TGoodsCounts;
  homeTradeProfit: Int64; var stats: TNpcCycleStats;
  out imported: TGoodsCounts; out tradeProfit, wealthDelta: Int64);
var g, delta: LongInt;
begin
  FillChar(imported, SizeOf(imported), 0);
  tradeProfit := 0; wealthDelta := 0;
  if not c.Active then Exit;
  tradeProfit := c.TradeProfitAway + homeTradeProfit;
  wealthDelta := Int64(money) + NpcCargoCost(costs) - c.StartWealth;
  Inc(stats.Completed);
  if tradeProfit > 0 then Inc(stats.PositiveTradeProfit);
  if NpcCargoCost(c.Exported) = 0 then Inc(stats.NoExport);
  stats.DurationSum := stats.DurationSum + (turn - c.StartTurn);
  stats.TradeProfitSum := stats.TradeProfitSum + tradeProfit;
  stats.WealthDeltaSum := stats.WealthDeltaSum + wealthDelta;
  stats.AwayTradeCalls := stats.AwayTradeCalls + c.AwayTradeCalls;
  for g := 0 to NPC_GOODS - 1 do
  begin
    delta := homeAfterCargo[g] - homeBeforeCargo[g];
    if delta < 0 then imported[g] := -delta;
    stats.Exported[g] := stats.Exported[g] + c.Exported[g];
    stats.Imported[g] := stats.Imported[g] + imported[g];
  end;
  if NpcCargoCost(imported) = 0 then Inc(stats.NoImport);
  c.Active := False;
end;

function NpcCycleSummary(const s: TNpcCycleStats; firstTurn, lastTurn,
  subtype: LongInt): AnsiString;
var avg: Int64;
begin
  avg := 0;
  if s.Completed > 0 then avg := s.DurationSum div s.Completed;
  Result := 'NPC_CYCLE v=1 turn=' + IntToStr(firstTurn) + '..' + IntToStr(lastTurn) +
    ' type=' + IntToStr(subtype) + ' completed=' + IntToStr(s.Completed) +
    ' duration_sum=' + IntToStr(s.DurationSum) +
    ' duration_avg=' + IntToStr(avg) + ' trade_profit=' +
    IntToStr(s.TradeProfitSum) + ' wealth_delta=' + IntToStr(s.WealthDeltaSum) +
    ' other_delta=' + IntToStr(s.WealthDeltaSum - s.TradeProfitSum) +
    ' positive=' + IntToStr(s.PositiveTradeProfit) +
    ' no_export=' + IntToStr(s.NoExport) + ' no_import=' + IntToStr(s.NoImport) +
    ' away_trade_calls=' + IntToStr(s.AwayTradeCalls);
end;

function NpcCycleGoodsSummary(const s: TNpcCycleStats; firstTurn, lastTurn,
  subtype: LongInt): AnsiString;
var g: LongInt;
begin
  Result := 'NPC_CYCLE_GOODS v=1 turn=' + IntToStr(firstTurn) + '..' +
    IntToStr(lastTurn) + ' type=' + IntToStr(subtype);
  for g := 0 to NPC_GOODS - 1 do
    Result := Result + ' g' + IntToStr(g) + '=' +
      IntToStr(s.Exported[g]) + '/' + IntToStr(s.Imported[g]);
end;

function NpcRouteScore(const m: TNpcRouteMarket): Int64;
var g, free, qty: LongInt; cash, margin, raw: Int64;
    homePrice: Int64; travelFactor: Double;
begin
  free := m.FreeSpace;
  if free < 0 then free := 0;
  cash := m.Money;
  if cash < 0 then cash := 0;
  raw := 0;
  for g := 0 to NPC_GOODS - 2 do { narcotics remain vanilla; the trial scores legal staples }
  begin
    if (m.TargetStock[g] > 0) and (m.TargetBuy[g] > 0) and
       (m.TargetBuy[g] < m.AveragePrice[g]) and (free > 0) then
    begin
      qty := m.TargetStock[g];
      if qty > free then qty := free;
      if qty > cash div m.TargetBuy[g] then qty := cash div m.TargetBuy[g];
      if qty > 0 then
      begin
        homePrice := Int64(m.HomeSell[g]) * m.HomePriceWeightPercent div 100;
        raw := raw + Int64(qty) * (homePrice - m.TargetBuy[g]);
        Dec(free, qty);
        cash := cash - Int64(qty) * m.TargetBuy[g];
      end;
    end
    else if m.Cargo[g] > 0 then
    begin
      margin := Int64(m.TargetSell[g]) * m.Cargo[g] - m.CargoCost[g];
      if margin > 0 then
      begin
        raw := raw + margin;
        Inc(free, m.Cargo[g]);
        cash := cash + Int64(m.TargetSell[g]) * m.Cargo[g];
      end
      else raw := raw + margin div 5; { vanilla sometimes sells at a loss }
    end;
  end;
  if m.JumpRange > 0 then
    travelFactor := 1 + m.Distance / m.JumpRange
  else travelFactor := 2;
  if travelFactor < 1 then travelFactor := 1;
  Result := Round(raw / travelFactor);
end;

function NpcTrialShip(id: LongWord; percent: LongInt): Boolean;
var hash: LongWord;
begin
  if percent <= 0 then Exit(False);
  if percent >= 100 then Exit(True);
  hash := id * 2654435761;
  Result := (hash shr 24) < LongWord((Int64(percent) * 256) div 100);
end;

function NpcCanTradeGood(subtype, good: LongInt): Boolean;
begin
  Result := False;
  if (good < 0) or (good >= NPC_GOODS) then Exit;
  case subtype of
    0: Result := True;
    1: Result := (good <= 3) or (good = 5) or (good = 7);
    2: Result := (good = 2) or (good = 3) or (good >= 5);
  end;
end;

end.
