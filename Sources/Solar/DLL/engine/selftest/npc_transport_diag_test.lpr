program npc_transport_diag_test;
{$mode objfpc}{$H+}
uses SysUtils, npc_transport_diag_logic;

procedure Check(ok: Boolean; const msg: string);
begin if not ok then begin WriteLn('FAIL: ', msg); Halt(1); end; end;

var s: TNpcStats; b, a, sb, sa, costs, endCosts, exportedGoods, imported: TGoodsCounts;
    cycle: TNpcCycleState; cycles: TNpcCycleStats;
    market: TNpcRouteMarket; profit, wealth: Int64;
    i, selected: LongInt;
begin
  NpcStatsReset(s);
  NpcRouteAdd(s, 1, 1);
  NpcRouteAdd(s, 4, 3);
  NpcRouteAdd(s, 0, 0);
  Check((s.RouteCalls = 3) and (s.RouteHome = 1) and (s.RouteJump = 1) and
    (s.RouteNone = 1) and (s.QueueZero = 1) and (s.QueueOne = 1) and
    (s.QueueMany = 1), 'routes and queue sizes');
  FillChar(b, SizeOf(b), 0); FillChar(a, SizeOf(a), 0);
  FillChar(sb, SizeOf(sb), 0); FillChar(sa, SizeOf(sa), 0);
  b[0] := 3; a[0] := 8; sb[0] := 100; sa[0] := 95;
  b[1] := 10; a[1] := 4; sb[1] := 20; sa[1] := 26;
  NpcTradeAdd(s, b, a, sb, sa, 1000, 950);
  Check((s.Bought[0] = 5) and (s.Sold[1] = 6) and (s.StockMismatch = 0), 'trade and stock conservation');
  Check((s.TradeCalls = 1) and (s.CashMin = 1000) and (s.CashMax = 1000) and
    (s.TradeMoneyDelta = -50), 'cash sample');
  sa[0] := 94;
  NpcTradeAdd(s, b, a, sb, sa, 900, 850);
  Check(s.StockMismatch = 1, 'scripted stock change is counted, not hidden');
  Check(Pos('type=2', NpcSummary(s, 100, 104, 2, 37)) > 0, 'stable subtype field');
  Check(Pos('g0=10/0', NpcGoodsSummary(s, 100, 104, 2)) > 0, 'goods totals');
  FillChar(cycles, SizeOf(cycles), 0);
  FillChar(costs, SizeOf(costs), 0);
  FillChar(endCosts, SizeOf(endCosts), 0);
  FillChar(exportedGoods, SizeOf(exportedGoods), 0);
  FillChar(b, SizeOf(b), 0); FillChar(a, SizeOf(a), 0);
  exportedGoods[0] := 10;
  costs[0] := 100;
  NpcCycleStart(cycle, 20, 12, 34, 900, costs, exportedGoods);
  b[0] := 10; a[0] := 0;
  NpcCycleAwayTrade(cycle, b, a, 50);
  b[1] := 0; a[1] := 5;
  NpcCycleAwayTrade(cycle, b, a, NpcTradeProfit(costs, costs, 500, 500));
  endCosts[1] := 80;
  b[0] := 0; b[1] := 5; a[0] := 0; a[1] := 0;
  NpcCycleFinish(cycle, 30, 1070, endCosts, b, a, 20, cycles,
    imported, profit, wealth);
  Check((cycles.Completed = 1) and (cycles.DurationSum = 10) and
    (cycles.TradeProfitSum = 70) and (cycles.WealthDeltaSum = 150) and
    (cycles.Exported[0] = 10) and (cycles.Imported[1] = 5) and
    (cycles.NoExport = 0) and (cycles.NoImport = 0) and
    (cycles.AwayTradeCalls = 2) and (not cycle.Active), 'home cycle accounting');
  Check((profit = 70) and (wealth = 150) and (imported[1] = 5), 'cycle result');
  Check(NpcTradeProfit(costs, endCosts, 900, 920) = 0, 'book-value purchase is not profit');
  Check(Pos('completed=1', NpcCycleSummary(cycles, 26, 30, 0)) > 0,
    'cycle summary');
  FillChar(market, SizeOf(market), 0);
  market.Cargo[0] := 10;
  market.CargoCost[0] := 100;
  market.TargetSell[0] := 20;
  market.TargetStock[1] := 5;
  market.TargetBuy[1] := 30;
  market.AveragePrice[1] := 40;
  market.HomeSell[1] := 50;
  market.HomePriceWeightPercent := 90;
  market.FreeSpace := 5;
  market.Money := 900;
  market.JumpRange := 100;
  Check(NpcRouteScore(market) = 175, 'full-cycle candidate includes outward sale and home import');
  market.Distance := 100;
  Check(NpcRouteScore(market) = 88, 'travel time discounts the route');
  market.Distance := 0;
  market.TargetBuy[1] := 40;
  Check(NpcRouteScore(market) = 100, 'no purchase at the reference price');
  market.TargetStock[7] := 100;
  market.TargetBuy[7] := 1;
  market.AveragePrice[7] := 400;
  market.HomeSell[7] := 500;
  Check(NpcRouteScore(market) = 100, 'trial does not rank narcotics');
  selected := 0;
  for i := 1 to 1000 do if NpcTrialShip(i, 10) then Inc(selected);
  Check((selected >= 80) and (selected <= 120), 'stable ten-percent cohort');
  selected := 0;
  for i := 1 to 1000 do if NpcTrialShip(i, 50) then Inc(selected);
  Check((selected >= 470) and (selected <= 530), 'stable half cohort');
  for i := 0 to 7 do
  begin
    Check(NpcCanTradeGood(0, i), 'transport good set');
    Check(NpcCanTradeGood(1, i) = ((i <= 3) or (i = 5) or (i = 7)),
      'liner good set');
    Check(NpcCanTradeGood(2, i) = ((i = 2) or (i = 3) or (i >= 5)),
      'diplomat good set');
  end;
  Check(not NpcCanTradeGood(3, 2), 'unknown subtype good set');
  WriteLn('ALL PASSED');
end.
